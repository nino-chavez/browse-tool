// Test browsers never adopt a running instance or copy an everyday profile.
import { spawn } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";

// Same lookup as browse-start: CHROME_PATH, else the newest Chrome for Testing.
export function findChrome() {
  if (process.env.CHROME_PATH) return process.env.CHROME_PATH;
  const root = join(process.env.BROWSE_CHROME_HOME || join(homedir(), ".browse-tool", "chrome"), "chrome");
  let versions = [];
  try { versions = readdirSync(root).sort().reverse(); } catch {}
  for (const v of versions) {
    for (const arch of ["chrome-mac-arm64", "chrome-mac-x64"]) {
      const p = join(root, v, arch, "Google Chrome for Testing.app", "Contents", "MacOS", "Google Chrome for Testing");
      if (existsSync(p)) return p;
    }
  }
  return null;
}

// Chrome chooses a free port and publishes it only inside this fresh profile.
export async function launchChrome(executable, profile, home) {
  const child = spawn(executable, [
    "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`,
    "--no-first-run", "--no-default-browser-check", "--disable-background-networking",
    // A headless tab on a sleeping display must not get a second source of throttling.
    "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows",
    "--disable-background-timer-throttling",
    ...(process.platform === "darwin" ? ["--use-mock-keychain"] : []),
    "about:blank",
  ], { env: { ...process.env, HOME: home }, stdio: "ignore" });
  let failure;
  child.on("error", (err) => { failure = err; });
  const closed = new Promise((resolve) => child.once("close", resolve));
  async function close() {
    if (child.pid && child.exitCode === null && !child.signalCode) child.kill();
    const deadline = setTimeout(() => child.kill("SIGKILL"), 3000);
    await closed;
    clearTimeout(deadline);
  }
  try {
    const portFile = join(profile, "DevToolsActivePort");
    for (let i = 0; i < 150; i++) {
      if (failure) throw failure;
      if (child.exitCode !== null || child.signalCode) throw new Error(`Test Chrome exited before startup (${child.signalCode || child.exitCode}). Check CHROME_PATH and the browser installation.`);
      if (existsSync(portFile)) {
        const port = Number(readFileSync(portFile, "utf8").split("\n")[0]);
        if (Number.isInteger(port) && port > 0 && port <= 65535) return { port, pid: child.pid, close };
      }
      await sleep(100);
    }
    throw new Error("Test Chrome did not advertise its port within 15 seconds");
  } catch (error) {
    await close();
    throw error;
  }
}
