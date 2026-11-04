const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const ts = require("typescript");
const { join } = require("node:path");

const source = ts.transpileModule(fs.readFileSync(join(__dirname, "../src/bridge.ts"), "utf8"), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;

function client({ result = { success: true, message: "Ring command sent" }, cold = false, moved = false } = {}) {
  const toasts = [], requests = [], launches = [];
  let reads = 0, probes = 0;
  const bridge = { port: 54321, token: "test-credential", appPath: "/Some Path/PixelBudsBar.app" };
  const exports = {};
  const context = {
    exports, AbortSignal, setTimeout,
    require(name) {
      if (name === "@raycast/api") return {
        showToast: async (toast) => { toasts.push(toast); },
        Toast: { Style: { Animated: "animated", Success: "success", Failure: "failure" } },
      };
      if (name === "node:fs/promises") return {
        readFile: async () => { if (cold && reads++ === 0) throw Error("No discovery yet"); return JSON.stringify(bridge); },
      };
      if (name === "node:child_process") return {
        execFile: (path, args, options, callback) => { launches.push({ path, args }); callback(moved && args[1] === bridge.appPath ? Error("Missing app") : null, "", ""); },
      };
      return require(name);
    },
    fetch: async (url, options) => {
      requests.push({ url, options });
      const probe = url.endsWith("/probe");
      if (probe && moved && probes++ === 0) throw Error("Stale endpoint");
      return { ok: probe ? false : result.success, json: async () => probe ? { message: "Unknown or malformed command." } : result };
    },
  };
  vm.runInNewContext(source, context);
  return { run: exports.run, toasts, requests, launches };
}

test("authenticates dispatch, includes expiry, and reports the actual result", async () => {
  const c = client();
  await c.run("stop-ringing");
  assert.equal(c.launches.length, 0);
  const request = c.requests.at(-1);
  assert.equal(request.url, "http://127.0.0.1:54321/command/stop-ringing");
  assert.equal(request.options.headers.Authorization, "Bearer test-credential");
  assert.ok(Number(request.options.headers["X-Command-Deadline"]) > Date.now() / 1000);
  assert.equal(c.toasts.at(-1).title, "Ring command sent");
});

test("shows a device rejection without claiming success", async () => {
  const c = client({ result: { success: false, message: "Ringing is unavailable on the current connection." } });
  await c.run("ring-left");
  assert.equal(c.toasts.at(-1).style, "failure");
  assert.equal(c.toasts.at(-1).message, "Ringing is unavailable on the current connection.");
});

test("cold launch opens the registered app before discovering its bridge", async () => {
  const c = client({ cold: true });
  await c.run("off");
  assert.equal(c.launches.length, 1);
  assert.equal(c.launches[0].path, "/usr/bin/open");
  assert.equal(c.launches[0].args.join("|"), "-g|-b|com.kshmlg.PixelBudsBar");
  assert.equal(c.toasts.at(-1).style, "success");
});

test("falls back to the registered app when a stored bundle path moved", async () => {
  const c = client({ moved: true });
  await c.run("off");
  assert.equal(c.launches.length, 2);
  assert.equal(c.launches[0].args[1], "/Some Path/PixelBudsBar.app");
  assert.equal(c.launches[1].args.join("|"), "-g|-b|com.kshmlg.PixelBudsBar");
  assert.equal(c.toasts.at(-1).style, "success");
});
