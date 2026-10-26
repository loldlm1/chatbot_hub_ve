import { expect, test } from "@playwright/test";

const TENANT_ID = process.env.PHASE51_TENANT_ID;
const ADMIN_EMAIL = process.env.PHASE51_ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.PHASE51_ADMIN_PASSWORD;

const requiredFixture = [TENANT_ID, ADMIN_EMAIL, ADMIN_PASSWORD];

async function login(page) {
  await page.goto("/admin/login", { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/admin$/);
}

async function expectNamedVisibleFields(page) {
  const unnamed = await page.locator("main input:visible, main select:visible, main textarea:visible")
    .evaluateAll((elements) =>
      elements
        .filter((element) => {
          if (element.type === "hidden") return false;
          const labels = Array.from(element.labels || []).map((label) => label.textContent?.trim());
          return !element.getAttribute("aria-label") && !element.getAttribute("aria-labelledby") &&
            labels.filter(Boolean).length === 0;
        })
        .map((element) => element.outerHTML.slice(0, 180))
    );

  expect(unnamed, unnamed.join("\n")).toEqual([]);
}

async function expectTouchTargets(page) {
  const undersized = await page.locator("main button:visible, main summary:visible, main a.btn:visible")
    .evaluateAll((elements) =>
      elements
        .map((element) => {
          const rect = element.getBoundingClientRect();
          return {
            label: element.getAttribute("aria-label") || element.textContent?.trim() || element.tagName,
            width: rect.width,
            height: rect.height
          };
        })
        .filter((target) => target.width < 24 || target.height < 24)
    );

  expect(undersized, JSON.stringify(undersized)).toEqual([]);
}

function maximumDurationSeconds(value) {
  return Math.max(
    ...value.split(",").map((part) => {
      const duration = part.trim();
      const numeric = Number.parseFloat(duration);
      return duration.endsWith("ms") ? numeric / 1000 : numeric;
    })
  );
}

test("admin settings and runtime controls preserve practical WCAG behavior", async ({ page }) => {
  test.skip(requiredFixture.some((value) => !value), "run the local Phase 51 fixture runner");
  test.setTimeout(90_000);
  await page.emulateMedia({ reducedMotion: "reduce" });
  await login(page);

  await page.goto(`/admin/tenants/${TENANT_ID}/settings`, {
    waitUntil: "domcontentloaded"
  });

  await expect(page.locator("main#admin-main")).toHaveAttribute("tabindex", "-1");
  await expect(page.getByRole("navigation", { name: "Breadcrumb" })).toBeVisible();
  await expect(page.getByRole("heading", { level: 1, name: "Settings" })).toHaveCount(1);
  await expect(page.getByRole("heading", { level: 2, name: "Widget origins" })).toBeVisible();
  await expectNamedVisibleFields(page);
  await expectTouchTargets(page);

  const firstDisclosure = page.locator("#effective-prompt-preview summary").first();
  await firstDisclosure.focus();
  await expect(firstDisclosure).toBeFocused();
  const details = firstDisclosure.locator("..");
  const wasOpen = await details.evaluate((element) => element.open);
  await firstDisclosure.press("Enter");
  await expect.poll(() => details.evaluate((element) => element.open)).toBe(!wasOpen);

  const motion = await page.evaluate(() => {
    const button = document.querySelector("main button");
    const style = button ? getComputedStyle(button) : null;
    return {
      scrollBehavior: getComputedStyle(document.documentElement).scrollBehavior,
      transitionDuration: style?.transitionDuration || "0s",
      animationDuration: style?.animationDuration || "0s"
    };
  });

  expect(motion.scrollBehavior).toBe("auto");
  expect(maximumDurationSeconds(motion.transitionDuration)).toBeLessThanOrEqual(0.00001);
  expect(maximumDurationSeconds(motion.animationDuration)).toBeLessThanOrEqual(0.00001);

  await page.goto("/admin/runtime/models", { waitUntil: "domcontentloaded" });
  await expect(page.getByRole("navigation", { name: "Model status filters" })).toBeVisible();
  await expectNamedVisibleFields(page);
  await expectTouchTargets(page);

  const viewport = page.viewportSize();
  if (viewport && viewport.width < 1024) {
    const menu = page.locator("details.admin-mobile-menu > summary");
    await menu.focus();
    await expect(menu).toBeFocused();
    await menu.press("Enter");
    await expect(page.locator('[data-admin-nav="mobile"]')).toBeVisible();
  } else {
    await expect(page.locator('[data-admin-nav="desktop"]')).toBeVisible();
  }
});
