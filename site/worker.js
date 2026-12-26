"use strict";
// Runs one guest per worker: closing the worker is how a run is stopped.
let api;
const memory = () => new Uint8Array(api.memory.buffer);
const decoders = [0, 1, 2, 3].map(() => new TextDecoder());
let queue = [];
let sent = 0;
function flush() {
  if (queue.length) postMessage({ output: queue, instructions: api.instructions() });
  queue = [];
  sent = performance.now();
}
const page = {
  output(fd, address, length) {
    queue.push([fd, decoders[fd].decode(memory().subarray(address, address + length), { stream: true })]);
    if (performance.now() - sent > 40) flush();
  },
  now: (realtime) => (realtime ? Date.now() : performance.now()),
  random(address, length) {
    for (let at = 0; at < length; at += 65536)
      crypto.getRandomValues(memory().subarray(address + at, address + Math.min(length, at + 65536)));
  },
};
function put(bytes) {
  const address = api.allocate(bytes.length || 1);
  if (!address) throw new Error("This file needs more memory than the page can get.");
  memory().set(bytes, address);
  return [address, bytes.length];
}
onmessage = async ({ data }) => {
  try {
    const { module } = data;
    // Files, directories and processes of the visitor's computer do not exist here: those calls report ENOSYS.
    const env = {};
    for (const { module: from, name } of WebAssembly.Module.imports(module))
      if (from === "env")
        env[name] = () => {
          new DataView(api.memory.buffer).setInt32(api.__errno_location(), 38, true);
          return -1;
        };
    api = (await WebAssembly.instantiate(module, { page, env })).exports;
    const text = new TextEncoder();
    const guest = put(new Uint8Array(data.guest));
    const argv = put(text.encode(data.argv.map((word) => word + "\0").join("")));
    const input = put(text.encode(data.input));
    postMessage({ started: true });
    const start = performance.now();
    const status = api.run(...guest, ...argv, ...input, true, data.traced, 2e10);
    flush();
    postMessage({ status, instructions: api.instructions(), ms: performance.now() - start });
  } catch (error) {
    if (api) flush();
    postMessage({ failure: String(error.message ?? error) });
  }
};
