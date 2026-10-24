import { expect, test } from "@playwright/test";

const tenant = process.env.ADMIN_TENANT_ID;
const email = process.env.ADMIN_EMAIL;
const password = process.env.ADMIN_PASSWORD;

test("current owner pages retain responsive, private and keyboard accessible controls", async ({ page }) => {
  test.skip(!tenant || !email || !password, "provide an owned local HTTPS owner/tenant fixture");
  test.setTimeout(120_000);
  await page.emulateMedia({ reducedMotion: "reduce" });
  const errors = [];
  page.on("pageerror", error => errors.push(error.name));
  await page.goto("/admin/login");
  await page.getByLabel("Email", { exact: true }).fill(email);
  await page.getByLabel("Password", { exact: true }).fill(password);
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(page).toHaveURL(/\/admin$/);

  for (const path of ["/admin", `/admin/tenants/${tenant}`, `/admin/tenants/${tenant}/settings`,
    `/admin/tenants/${tenant}/knowledge/catalog`, `/admin/tenants/${tenant}/conversations`,
    "/admin/runtime/models", "/admin/agent-runs", "/admin/economics"]) {
    await page.goto(path);
    await expect(page.locator("main#admin-main")).toHaveAttribute("tabindex", "-1");
    await expect(page.getByRole("heading", { level: 1 })).toHaveCount(1);
    await expect(page.getByRole("navigation", { name: "Breadcrumb", exact: true })).toBeVisible();
    const checks = await page.evaluate(() => {
      const main = document.querySelector("main");
      const visible = element => !!(element.getBoundingClientRect().width && element.getBoundingClientRect().height);
      const unnamed = [...main.querySelectorAll("input,select,textarea")].filter(visible)
        .filter(element => element.type !== "hidden" && !element.getAttribute("aria-label") &&
          !element.getAttribute("aria-labelledby") && ![...(element.labels || [])].some(label => label.textContent.trim()))
        .map(element => ({tag: element.tagName, id: element.id}));
      const small = [...main.querySelectorAll("button,summary,a.btn")].filter(visible)
        .filter(element => { const box = element.getBoundingClientRect(); return box.width < 24 || box.height < 24; })
        .map(element => ({tag: element.tagName, id: element.id}));
      return {overflow: document.documentElement.scrollWidth - document.documentElement.clientWidth,
        overflowElements: [...document.querySelectorAll("*")].map(element => ({
          tag: element.tagName, id: element.id, classes: element.className,
          right: Math.round(element.getBoundingClientRect().right)
        })).filter(element => element.right > document.documentElement.clientWidth).slice(0, 12),
        unnamed, small, scroll: getComputedStyle(document.documentElement).scrollBehavior,
        motion: [...main.querySelectorAll("*")].filter(visible).some(element => {
          const style = getComputedStyle(element);
          return [style.transitionDuration, style.animationDuration].some(value =>
            value.split(",").some(duration => parseFloat(duration) > 0.001));
        }),
        privateMarkup: /\bBearer\s+[A-Za-z0-9._~+/=-]{8,}|aapv_(?:int|adm|wgt)_[A-Za-z0-9_-]{16,}/i.test(main.innerHTML)};
    });
    expect(checks.overflow, JSON.stringify({path, elements: checks.overflowElements})).toBeLessThanOrEqual(2);
    expect(checks.unnamed).toEqual([]);
    expect(checks.small).toEqual([]);
    expect(checks.scroll).toBe("auto");
    expect(checks.motion).toBe(false);
    expect(checks.privateMarkup).toBe(false);
    if (page.viewportSize().width < 1024) {
      const disclosure = page.locator("details.admin-mobile-menu");
      const trigger = disclosure.locator("summary");
      await trigger.focus();
      await expect(trigger).toBeFocused();
      await trigger.press("Enter");
      await expect(page.locator('[data-admin-nav="mobile"]')).toBeVisible();
      await trigger.press("Enter");
      await expect.poll(() => disclosure.evaluate(element => element.open)).toBe(false);
    } else {
      await expect(page.locator('[data-admin-nav="desktop"]')).toBeVisible();
    }
  }
  expect(errors).toEqual([]);
});
