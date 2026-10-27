import { defineConfig } from '@playwright/test';
import { lstatSync, readFileSync } from 'node:fs';
import { dirname, isAbsolute, join } from 'node:path';

const path = process.env.OWNER_WIDGET_QA_CONFIG;
if (!path || !isAbsolute(path) || !lstatSync(path).isFile() || (lstatSync(path).mode & 0o077)) {
  throw new Error('Private absolute owner/widget fixture required');
}
const fixture = JSON.parse(readFileSync(path, 'utf8'));
const origin = new URL(fixture.origin);
if (origin.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(origin.hostname) || origin.origin !== fixture.origin) {
  throw new Error('Loopback owner/widget fixture required');
}
export default defineConfig({
  testDir: './tests/owner-widget',
  outputDir: join(dirname(path), 'owner-widget-results'),
  workers: 1,
  fullyParallel: false,
  retries: 0,
  timeout: 45_000,
  reporter: 'line',
  use: {
    baseURL: fixture.origin,
    browserName: 'chromium',
    viewport: { width: 1440, height: 1000 },
    trace: 'off', screenshot: 'off', video: 'off',
    launchOptions: { executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH },
  },
});
