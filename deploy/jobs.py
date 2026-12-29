"""Only the disposable demo schedules expiry. Never load this in a persistent deployment."""

import os
from pathlib import Path

from clouddrive.db import engine
from clouddrive.service import delete_file, query
from clouddrive.worker import celery

directory = Path(os.environ["DEMO_DIR"])
if (
    os.environ["CLOUDDRIVE_DATABASE_URL"]
    != f"postgresql+psycopg://clouddrive@/clouddrive?host={directory}"
):
    raise RuntimeError("Demo jobs require the private demo database")

celery.conf.beat_schedule.update(
    {
        "demo-heartbeat": {"task": "demo.heartbeat", "schedule": 5.0},
        "demo-expiry": {"task": "demo.expire", "schedule": 60.0},
    }
)


@celery.task(name="demo.heartbeat")
def heartbeat():
    (directory / "beat").touch()


@celery.task(name="demo.expire")
def expire():
    with engine().connect() as conn:
        expired = query(
            conn,
            """
            SELECT workspace_id, id FROM files
            WHERE created_at < now() - interval '1 hour'
              AND status NOT IN ('DELETED','DELETING')
            ORDER BY created_at LIMIT 50
        """,
        ).all()
    for workspace_id, file_id in expired:
        delete_file(workspace_id, file_id)
