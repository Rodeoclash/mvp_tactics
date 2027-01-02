import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
  testDir: "./tests",
  forbidOnly: true,
  retries: 0,
  reporter: "list",
  // The board is drawn without a graphics card here, and a page can be seconds behind when
  // other runs share the machine.
  timeout: 90_000,
  expect: { timeout: 15_000 },
  use: {
    baseURL: "http://localhost:4000",
    // The trace has the console, the network, and a picture of every moment.
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
  },
  projects: [{ name: "chromium", use: { ...devices["Desktop Chrome"] } }],
});
