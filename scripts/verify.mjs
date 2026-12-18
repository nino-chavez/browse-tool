import { run } from "node:test";
import { spec } from "node:test/reporters";
import { mkdirSync, mkdtempSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { stateFile } from "../lib/state.js";
import { findChrome, launchChrome } from "./test-chrome.mjs";

const release = process.argv[2] === "--release";
if (process.argv.length !== (release ? 3 : 2)) throw new Error("Usage: node scripts/verify.mjs [--release]");
const chrome = findChrome();
if (release && !chrome) throw new Error("Release incomplete: install Chrome for Testing or set CHROME_PATH.");
const scratch = mkdtempSync(join(tmpdir(), "browse-verify-"));
const home = join(scratch, "home");
let browser;

async function check(files) {
  const passed = new Map();
  let failed = false;
  // Keep CPU ratio measurements and browser tab ownership isolated across files.
  const stream = run({ files, concurrency: 1, timeout: 120_000 });
  stream.on("test:fail", () => { failed = true; });
  stream.on("test:pass", ({ file, skip, todo }) => {
    if (skip || todo) {
      if (release) failed = true;
    } else if (file) passed.set(resolve(file), (passed.get(resolve(file)) || 0) + 1);
  });
  for await (const line of stream.compose(spec)) process.stdout.write(line);
  if (failed) throw new Error("Verification failed. Release checks must also have no skips or todos.");
  for (const file of files) {
    const minimum = file === "test/cdp-hold.test.mjs" ? (release ? 5 : 0) : 1;
    if ((passed.get(resolve(file)) || 0) < minimum) throw new Error(`Incomplete verification of ${file}`);
  }
}

try {
  mkdirSync(home);
  delete process.env.BROWSE_PORT;
  delete process.env.ANNOTATION_EVIDENCE_DIR;
  Object.assign(process.env, { HOME: home, TMPDIR: scratch });
  if (chrome) process.env.CHROME_PATH = chrome;
  const core = readdirSync("test").filter((f) => f.endsWith(".test.mjs")).map((f) => join("test", f));
  if (!core.includes("test/cdp-hold.test.mjs")) throw new Error("Missing CDP hold test file");
  await check([...core, "tests/feedback-integration.test.js"]);
  if (release) {
    const profile = join(scratch, "profile");
    mkdirSync(profile);
    browser = await launchChrome(chrome, profile, home);
    process.env.BROWSE_PORT = String(browser.port);
    process.env.BROWSE_VERIFY_PROFILE = profile;
    writeFileSync(stateFile(browser.port), JSON.stringify({ pid: browser.pid, port: browser.port }), { flag: "wx" });
    await check(["tests/annotations.test.js", "tests/extension-browser.test.js"]);
  }
} finally {
  try { await browser?.close(); } finally {
    rmSync(scratch, { recursive: true, force: true, maxRetries: 3 });
  }
}
