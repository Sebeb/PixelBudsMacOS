import { showToast, Toast } from "@raycast/api";
import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const execute = promisify(execFile);
const discoveryPath = join(homedir(), "Library/Application Support/PixelBudsBar/raycast-bridge.json");
type Bridge = { port: number; token: string; appPath: string };

async function discovery(): Promise<Bridge | undefined> {
  try {
    const bridge = JSON.parse(await readFile(discoveryPath, "utf8"));
    if (Number.isInteger(bridge.port) && bridge.port > 0 && bridge.port <= 65535 &&
        typeof bridge.token === "string" && typeof bridge.appPath === "string") return bridge;
  } catch { /* A cold launch has not published its endpoint yet. */ }
}

async function isAlive(bridge: Bridge): Promise<boolean> {
  try {
    // A malformed command proves the authenticated bridge is listening without changing the buds.
    const result = await fetch(`http://127.0.0.1:${bridge.port}/command/probe`, {
      method: "POST", headers: { Authorization: `Bearer ${bridge.token}` },
      signal: AbortSignal.timeout(500),
    });
    const response = await result.json() as { message?: string };
    return response.message === "Unknown or malformed command.";
  } catch { return false; }
}

export async function run(command: string) {
  await showToast({ style: Toast.Style.Animated, title: "Pixel Buds Bar" });
  try {
    let bridge = await discovery();
    if (!bridge || !(await isAlive(bridge))) {
      // Use the exact app that installed the bridge, including apps outside /Applications.
      if (bridge?.appPath.endsWith(".app")) {
        try {
          await execute("/usr/bin/open", ["-g", bridge.appPath], { timeout: 3000 });
        } catch {
          // A moved app can leave a stale bundle path in discovery.
          await execute("/usr/bin/open", ["-g", "-b", "com.kshmlg.PixelBudsBar"], { timeout: 3000 });
        }
      } else {
        await execute("/usr/bin/open", ["-g", "-b", "com.kshmlg.PixelBudsBar"], { timeout: 3000 });
      }
      const launchDeadline = Date.now() + 4000;
      bridge = undefined;
      while (Date.now() < launchDeadline) {
        const candidate = await discovery();
        if (candidate && await isAlive(candidate)) { bridge = candidate; break; }
        await new Promise((resolve) => setTimeout(resolve, 150));
      }
    }
    if (!bridge) throw new Error("Pixel Buds Bar did not start. Open the app and try again.");
    const response = await fetch(`http://127.0.0.1:${bridge.port}/command/${command}`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${bridge.token}`,
        "X-Command-Deadline": String(Date.now() / 1000 + 8),
      },
      signal: AbortSignal.timeout(14500),
    });
    const result = await response.json() as { success: boolean; message: string };
    if (!response.ok || !result.success) throw new Error(result.message);
    await showToast({ style: Toast.Style.Success, title: result.message });
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure, title: "Pixel Buds command failed",
      message: error instanceof Error ? error.message : String(error),
    });
  }
}
