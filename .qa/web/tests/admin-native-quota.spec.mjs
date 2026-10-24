import { readFileSync, statSync } from "node:fs";
import { expect, test } from "@playwright/test";

const fixturePath = process.env.ADMIN_NATIVE_FIXTURE;
const fixture = fixturePath ? JSON.parse(readFileSync(fixturePath, "utf8")) : null;
if (fixture && ((statSync(fixturePath).mode & 0o077) !== 0 || fixture.origin !== "https://localhost:3443" ||
  fixture.assistant_origin !== "https://localhost:4443")) throw new Error("Private owned native HTTPS fixture required");

test("native provider quota is announced in the private admin frame", async ({ page }) => {
  test.skip(!fixture, "provide the owned native Rails/Phoenix cohort");
  test.setTimeout(180_000);
  await page.goto(`${fixture.origin}/dashboard/login`);
  await page.locator("#email").fill(fixture.staff.a.email);
  await page.locator("#password").fill(fixture.staff.a.password);
  await page.locator("form button[type=submit]").click();
  await expect(page).toHaveURL(/\/dashboard\/store_/);
  await page.goto(`${fixture.origin}/dashboard/${fixture.stores.a.public_id}/ve/assistant`);
  const popupPromise = page.waitForEvent("popup");
  await page.getByRole("button", { name: "Conectar mi cuenta de Spree" }).click();
  const popup = await popupPromise;
  await expect(popup.getByRole("button", { name: "Permitir acceso", exact: true })).toBeEnabled();
  await popup.getByRole("button", { name: "Permitir acceso", exact: true }).click();
  await expect.poll(() => new URL(popup.url()).origin === fixture.assistant_origin &&
    new URL(popup.url()).pathname === "/admin-assistant/oauth/callback").toBe(true);
  const frame = page.frameLocator('iframe[title="Asistente administrativo de la tienda"]');
  await expect(frame.locator("#assistant-input")).toBeEnabled();
  await popup.close();
  const accepted = page.waitForResponse(response => response.request().method() === "POST" &&
    /^\/api\/admin-assistant\/conversations\/[^/]+\/turns$/.test(new URL(response.url()).pathname));
  await frame.locator("#assistant-input").fill("CUOTA-SINTETICA comprueba el límite del proveedor");
  await frame.locator("#assistant-send").click();
  const response = await accepted;
  expect(response.status()).toBe(202);
  const { run } = await response.json();
  await frame.locator("#assistant-traces").click();
  await expect.poll(async () => {
    await frame.locator("#assistant-traces").click();
    return frame.getByRole("button", { name: `admin · unavailable · ${run.id}`, exact: true }).count();
  }, {timeout: 30_000}).toBe(1);
  await expect(frame.locator("#assistant-input")).toBeEnabled();
  await expect(frame.locator("#assistant-status")).toContainText("El servicio no está disponible o alcanzó un límite.");
  await expect(frame.locator("#assistant-messages")).not.toContainText("Consulta sintética completada");
  await expect(page.getByRole("switch")).toHaveCount(0);
});
