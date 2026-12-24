"""Workspace-bound keyset cursors and compact file summaries."""

import base64
import hashlib
import json
import re
from datetime import datetime
from uuid import UUID

from fastapi import HTTPException

from .db import engine
from .service import describe, query


def decode_cursor(value, workspace_id, filters, sort="newest"):
    try:
        if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,2048}", value):
            raise ValueError()
        raw = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
        if base64.urlsafe_b64encode(raw).decode().rstrip("=") != value:
            raise ValueError()
        data = json.loads(raw)
        if not isinstance(data, dict) or not isinstance(data.get("id"), str):
            raise ValueError()
        if data["workspace"] != str(workspace_id) or data["filters"] != filters:
            raise ValueError()
        marker = data["value"]
        if sort == "newest":
            marker = datetime.fromisoformat(marker)
            if marker.tzinfo is None:
                raise ValueError()
        elif sort == "size":
            if type(marker) is not int or not 0 < marker < 2**63:
                raise ValueError()
        elif not isinstance(marker, str) or not 0 < len(marker) <= 4096:
            raise ValueError()
        else:
            if "\x00" in marker:
                raise ValueError()
            marker.encode("utf-8")
        return marker, UUID(data["id"])
    except (ValueError, KeyError, TypeError, RecursionError, OverflowError):
        raise HTTPException(400, "Invalid cursor for this workspace and filter") from None


def list_files(
    workspace_id, limit=50, cursor=None, search="", view="all", compact=True, sort="newest"
):
    # Keep cursors bounded even for 240-character non-ASCII search strings.
    filters = hashlib.sha256(
        json.dumps({"search": search, "view": view, "sort": sort}).encode()
    ).hexdigest()
    expression, direction, comparison = {
        "newest": ("created_at", "DESC", "<"),
        "name": ("lower(name)", "ASC", ">"),
        "size": ("size", "DESC", "<"),
    }[sort]
    params = {"workspace": workspace_id, "limit": limit + 1}
    conditions = ["workspace_id=:workspace", "status NOT IN ('DELETING','DELETED')"]
    if "\x00" in search:
        raise HTTPException(400, "Search cannot contain a null character")
    if search:
        conditions.append("strpos(lower(name),lower(:search)) > 0")
        params["search"] = search
    if view == "uploads":
        conditions.append("status <> 'READY'")
    elif view == "recent":
        conditions.append("created_at >= now()-interval '7 days'")
    if cursor is not None:
        params["marker"], params["id"] = decode_cursor(cursor, workspace_id, filters, sort)
        conditions.append(f"({expression},id) {comparison} (:marker,:id)")
    with engine().connect() as conn:
        rows = (
            query(
                conn,
                f"SELECT *,{expression} AS sort_value FROM files WHERE "
                + " AND ".join(conditions)
                + f" ORDER BY {expression} {direction},id {direction} LIMIT :limit",
                **params,
            )
            .mappings()
            .all()
        )
        more = len(rows) > limit
        rows = rows[:limit]
        stats = dict(
            query(
                conn,
                """SELECT count(*) AS total,
            count(*) FILTER (WHERE status='READY') AS ready,
            coalesce(sum(size) FILTER (WHERE status='READY'),0) AS bytes,
            count(*) FILTER (WHERE status IN ('UPLOADING','FINALIZING','PROCESSING')) AS pending
            FROM files WHERE workspace_id=:workspace AND status NOT IN ('DELETING','DELETED')""",
                workspace=workspace_id,
            )
            .mappings()
            .one()
        )
        parts = {}
        if rows and not compact:
            for part in query(
                conn,
                "SELECT file_id,number,checksum,etag FROM upload_parts WHERE file_id=ANY(:ids) ORDER BY file_id,number",
                ids=[row["id"] for row in rows],
            ).mappings():
                parts.setdefault(part["file_id"], []).append(
                    {key: part[key] for key in ("number", "checksum", "etag")}
                )
        confirmed = {}
        if rows and compact:
            confirmed = dict(
                query(
                    conn,
                    "SELECT file_id,count(*) FILTER (WHERE etag IS NOT NULL) FROM upload_parts WHERE file_id=ANY(:ids) GROUP BY file_id",
                    ids=[row["id"] for row in rows],
                ).all()
            )
        files = []
        for row in rows:
            result = describe(conn, row, parts.get(row["id"], []))
            if compact:
                result.pop("parts")
                result["confirmed_parts"] = confirmed.get(row["id"], 0)
                result["result"] = None
            files.append(result)
        next_cursor = None
        if more:
            row = rows[-1]
            next_cursor = (
                base64.urlsafe_b64encode(
                    json.dumps(
                        {
                            "workspace": str(workspace_id),
                            "filters": filters,
                            "value": (
                                row["sort_value"].isoformat()
                                if sort == "newest"
                                else row["sort_value"]
                            ),
                            "id": str(row["id"]),
                        },
                        ensure_ascii=False,
                    ).encode()
                )
                .decode()
                .rstrip("=")
            )
        return {
            "files": files,
            "stats": stats,
            "limit": limit,
            "next_cursor": next_cursor,
            "compact": compact,
            "sort": sort,
        }
