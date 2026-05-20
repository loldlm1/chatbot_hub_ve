import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.ADMIN_TENANT_ID;
const ADMIN_EMAIL = process.env.ADMIN_EMAIL || "qa-admin@example.test";
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || "valid-password-123";

async function signInAndOpenExpertise(page) {
  test.skip(!TENANT_ID, "ADMIN_TENANT_ID is required");
  test.skip(!ADMIN_EMAIL, "ADMIN_EMAIL is required");
  test.skip(!ADMIN_PASSWORD, "ADMIN_PASSWORD is required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}#assistant-expertise`, {
    waitUntil: "domcontentloaded"
  });
  await page.waitForFunction(() => window.liveSocket?.isConnected?.(), null, { timeout: 15_000 });
}

async function expectExpertiseFields(page) {
  await expect(page.getByRole("heading", { name: "Assistant expertise" })).toBeVisible();
  await expect(page.getByLabel("Store domain")).toBeVisible();
  await expect(page.getByLabel("Language guidance")).toBeVisible();
  await expect(page.getByLabel("Niche boundaries")).toBeVisible();
}

test("admin tenant expertise renders renamed fields", async ({ page }) => {
  await signInAndOpenExpertise(page);
  await expectExpertiseFields(page);
});

test("admin tenant expertise saves and renders Spanish prompt preview", async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== "chromium", "tenant expertise mutation smoke runs once");

  await signInAndOpenExpertise(page);
  await expectExpertiseFields(page);

  await page.getByLabel("Expertise enabled").check();
  await page.getByLabel("Store domain").fill("Ferreteria y herramientas");
  await page.getByLabel("Customer segments").fill("hogares\ncontratistas\npersonal de mantenimiento");
  await page.getByLabel("Jobs to be done").fill("reparar fugas\nfijar objetos\npintar superficies");
  await page.getByLabel("Language guidance").fill("tolerar errores ortograficos y venezolanismos");
  await page.getByLabel("Selection dimensions").fill("medida\nmaterial\ncompatibilidad");
  await page
    .getByLabel("Disambiguation policy")
    .fill("preguntar solo cuando el dato faltante cambie la recomendacion");
  await page
    .getByLabel("Niche boundaries")
    .fill("no inferir compatibilidad electrica, presion o carga sin evidencia");
  await expect(page.getByLabel("Jobs to be done")).toHaveValue(/reparar fugas/);
  await expect(page.getByLabel("Language guidance")).toHaveValue(/venezolanismos/);

  await page.getByRole("button", { name: "Save expertise" }).click();
  await expect(page.getByText("Assistant expertise updated.")).toBeVisible();

  const finalAnswerExpertise = page.locator("details", { hasText: "Final-answer tenant expertise" });

  await page.getByText("Final-answer tenant expertise").click();
  await expect(finalAnswerExpertise.getByText("Dominio: Ferreteria y herramientas")).toBeVisible();
  await expect(finalAnswerExpertise.getByText("Lenguaje del cliente: tolerar errores ortograficos")).toBeVisible();
});
