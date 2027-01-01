import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
  testDir: "./tests",
  forbidOnly: true,
  retries: 0,
  reporter: "list",
  use: { baseURL: "http://localhost:4000" },
  projects: [{ name: "chromium", use: { ...devices["Desktop Chrome"] } }],
});
