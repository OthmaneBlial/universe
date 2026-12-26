// Runs the browser engine under Node with the same calls as site/worker.js.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const site = new URL("../site/playground/", import.meta.url);
const module = new WebAssembly.Module(readFileSync(new URL("universe.wasm", site)));
function run(name, argv, input = "", traced = 0) {
  const output = ["", "", "", ""];
  let api;
  const memory = () => Buffer.from(api.memory.buffer);
  const page = {
    output: (fd, address, length) => (output[fd] += memory().toString("latin1", address, address + length)),
    now: (realtime) => (realtime ? Date.now() : performance.now()),
    random: (address, length) => crypto.getRandomValues(new Uint8Array(api.memory.buffer, address, length)),
  };
  const env = {};
  for (const { module: from, name: symbol } of WebAssembly.Module.imports(module))
    if (from === "env")
      env[symbol] = () => {
        memory().writeInt32LE(38, api.__errno_location());
        return -1;
      };
  api = new WebAssembly.Instance(module, { page, env }).exports;
  const put = (bytes) => {
    const address = api.allocate(bytes.length || 1);
    memory().set(bytes, address);
    return [address, bytes.length];
  };
  const guest = typeof name === "string" ? readFileSync(new URL(name, site)) : name;
  const status = api.run(...put(guest), ...put(Buffer.from(argv.map((word) => word + "\0").join(""))), ...put(Buffer.from(input)), true, traced, 1e9);
  return { status, out: output[1], err: output[2], trace: output[3], instructions: api.instructions() };
}

let picture;
for (const [name, title] of [
  ["linux-x86_64", "x86-64 machine code, built for Linux."],
  ["linux-aarch64", "ARM64 machine code, built for Linux."],
  ["linux-riscv64", "RISC-V machine code, built for Linux."],
  ["windows-x86_64.exe", "x86-64 machine code, built for Windows."],
  ...(process.platform === "darwin" ? [["macos-aarch64", "ARM64 machine code, built for macOS."]] : []),
]) {
  const result = run(name, [name], "", 100);
  assert.equal(result.status, 0, name + result.trace.slice(-500));
  assert.equal(result.err, "");
  assert.ok(result.out.startsWith(title), name);
  assert.ok(result.trace.split("\n").length > 100, name);
  const body = result.out.slice(title.length);
  assert.equal(body, (picture ??= body), `${name} draws a different picture`);
  assert.match(body, /81032 Mandelbrot steps/);
}
const jq = run("jq", ["jq", "-c", "map(.a) | add"], '[{"a":1.5},{"a":2}]');
assert.deepEqual([jq.status, jq.out], [0, "3.5\n"]);
const damaged = readFileSync(new URL("linux-x86_64", site)).fill(0x0f, 400);
assert.equal(run(damaged, ["damaged"]).status, 125);
assert.equal(run(Buffer.from("not a program"), ["text"]).status, 125);
console.log("Browser engine: identical pictures from every target, jq on standard input and fault reports passed");
