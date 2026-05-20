import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.ADMIN_TENANT_ID;

test("admin tenant expertise renders renamed fields and Spanish prompt preview", async ({ page }) => {
  test.skip(!TENANT_ID, "ADMIN_TENANT_ID is required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill("qa-admin@example.test");
  await page.getByLabel("Password").fill("valid-password-123");
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}#assistant-expertise`, {
    waitUntil: "domcontentloaded"
  });

  await expect(page.getByRole("heading", { name: "Assistant expertise" })).toBeVisible();
  await expect(page.getByLabel("Store domain")).toBeVisible();
  await expect(page.getByText("Language guidance")).toBeVisible();
  await expect(page.getByText("Niche boundaries")).toBeVisible();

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

  await page.getByRole("button", { name: "Save expertise" }).click();
  await expect(page.getByText("Assistant expertise updated.")).toBeVisible();

  const finalAnswerExpertise = page.locator("details", { hasText: "Final-answer tenant expertise" });

  await page.getByText("Final-answer tenant expertise").click();
  await expect(finalAnswerExpertise.getByText("Dominio: Ferreteria y herramientas")).toBeVisible();
  await expect(finalAnswerExpertise.getByText("Lenguaje del cliente: tolerar errores ortograficos")).toBeVisible();
});
