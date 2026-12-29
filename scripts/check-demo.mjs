// Creates and deletes a sample in a brand-new, isolated demo workspace.
import { chromium, expect } from "@playwright/test";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import assert from "node:assert/strict";

const origin = new URL(process.argv[2] || "http://localhost:10000").origin;
const browser = await chromium.launch({
  channel: process.env.PLAYWRIGHT_CHANNEL || undefined,
});
const check = expect.configure({ timeout: 45000 });
try {
  const page = await browser.newPage();
  const mobile = await browser.newPage({
    viewport: { width: 390, height: 844 },
  });
  const errors = [];
  const transfers = [];
  for (const client of [page, mobile]) {
    client.on("pageerror", (error) => errors.push(error.name));
    client.on("response", (res) => {
      const url = new URL(res.url());
      if (url.pathname.startsWith("/clouddrive/")) {
        transfers.push([url.origin, res.request().method(), res.status()]);
      }
    });
  }
  const health = await page.request.get(origin + "/api/health", {
    timeout: 120000,
  });
  assert.equal(health.status(), 200);
  assert.equal((await health.json()).status, "ok");
  assert.equal((await page.request.get(origin + "/api/files")).status(), 401);
  await page.goto(origin);
  await check(page.locator("#sample")).toBeEnabled();
  await page.getByRole("button", { name: "Upload a sample" }).click();
  const row = page.locator("tbody tr", { hasText: "upload-check.txt" });
  await check(row.getByText("Verified", { exact: true })).toBeVisible();
  await row.getByText("upload-check.txt", { exact: true }).click();
  await check(page.locator(".preview")).toContainText(
    "CloudDrive · Upload check",
  );
  const pending = page.waitForEvent("download");
  await page
    .getByRole("button", { name: "Download file", exact: true })
    .click();
  const file = await pending;
  assert.equal(file.suggestedFilename(), "upload-check.txt");
  const bytes = await readFile(await file.path());
  assert.equal(bytes.toString(), await page.locator(".preview").textContent());
  assert.equal(
    createHash("sha256").update(bytes).digest("hex"),
    await page.locator(".hash").textContent(),
  );
  await page.getByLabel("Close file details").click();
  // A key from a previous demo instance must not strand a returning visitor.
  await mobile.addInitScript(() =>
    localStorage.setItem("clouddrive.access", "expired-demo-key"),
  );
  await mobile.goto(origin);
  await check(mobile.locator("#sample")).toBeEnabled();
  await check(mobile.locator("tbody tr")).toHaveCount(0);
  assert.ok(
    await mobile.evaluate(
      () => document.documentElement.scrollWidth <= innerWidth,
    ),
  );
  page.once("dialog", (dialog) => dialog.accept());
  await row.getByRole("button", { name: "Delete upload-check.txt" }).click();
  await check(row).toHaveCount(0);
  assert.ok(
    transfers.some(
      ([host, method, status]) =>
        host === origin && method === "PUT" && status === 200,
    ),
  );
  assert.deepEqual(errors, []);
  console.log(
    "Passed sample upload, SHA-256 verification, preview, download, workspace isolation, expired key, mobile layout and deletion.",
  );
} finally {
  await browser.close();
}
