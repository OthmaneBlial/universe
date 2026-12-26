"use strict";
const $ = (id) => document.getElementById(id);

// Copy buttons
for (const button of document.querySelectorAll("[data-copy]")) {
  const label = button.textContent;
  button.addEventListener("click", async () => {
    const target = $(button.dataset.copy);
    try {
      await navigator.clipboard.writeText(target.textContent);
      button.textContent = "Copied";
      $("copy-status").textContent = "Copied to clipboard";
    } catch {
      getSelection().selectAllChildren(target);
      button.textContent = "Selected";
      $("copy-status").textContent = "Clipboard unavailable. The command is selected for manual copying.";
    }
    setTimeout(() => (button.textContent = label), 1800);
  });
}

// Playground
const guests = {
  "linux-x86_64": { file: "playground/linux-x86_64", argv: ["mandelbrot"] },
  "linux-aarch64": { file: "playground/linux-aarch64", argv: ["mandelbrot"] },
  "linux-riscv64": { file: "playground/linux-riscv64", argv: ["mandelbrot"] },
  "windows-x86_64": { file: "playground/windows-x86_64.exe", argv: ["mandelbrot.exe"] },
  "macos-aarch64": { file: "playground/macos-aarch64", argv: ["mandelbrot"] },
  jq: {
    file: "playground/jq",
    argv: ["jq", ".guests | map(.cpu) | unique"],
    input: '{"guests":[{"os":"Linux","cpu":"x86-64"},{"os":"Windows","cpu":"x86-64"},{"os":"Linux","cpu":"RISC-V"},{"os":"macOS","cpu":"ARM64"}]}\n',
  },
};
if ($("screen")) playground();

function playground() {
  const screen = $("screen");
  const trace = $("trace");
  const tabs = [...document.querySelectorAll("[data-guest]")];
  const traceLimit = 3000;
  let engine; // The compiled module, shared by every run.
  let worker, chosen, dropped, traced, style, pending;

  // The 256-color ANSI palette, enough for what the demo guests and most command-line tools print.
  function color(n) {
    const base = ["#1b2126", "#e0634f", "#7fb069", "#e6b450", "#5b9bd5", "#b48ead", "#6cc0c0", "#d6d2c4", "#6b7680", "#ff8a73", "#a3d08c", "#ffd57a", "#83bdf0", "#d3aed0", "#92dede", "#fffdf5"];
    if (n < 16) return base[n];
    if (n > 231) return `rgb(${Array(3).fill(8 + (n - 232) * 10)})`;
    const level = (v) => (v ? 55 + v * 40 : 0);
    return `rgb(${[Math.floor((n - 16) / 36), Math.floor((n - 16) / 6) % 6, (n - 16) % 6].map(level)})`;
  }
  function print(text, error) {
    text = pending + text;
    pending = "";
    const cut = text.lastIndexOf("\x1b");
    if (cut >= 0 && !/^\x1b(\[[\d;?]*[@-~]|[^[])/.test(text.slice(cut))) {
      pending = text.slice(cut); // An escape sequence split between two writes.
      text = text.slice(0, cut);
    }
    const fragment = document.createDocumentFragment();
    for (const part of text.split(/(\x1b\[[\d;?]*[@-~])/)) {
      const code = /^\x1b\[([\d;]*)m$/.exec(part);
      if (code) {
        const n = code[1].split(";").map(Number);
        for (let i = 0; i < n.length; i++) {
          if (n[i] === 0) style = {};
          else if (n[i] === 1) style.fontWeight = "700";
          else if (n[i] === 38 || n[i] === 48) {
            const key = n[i] === 38 ? "color" : "backgroundColor";
            if (n[i + 1] === 5) (style[key] = color(n[i + 2])), (i += 2);
            else if (n[i + 1] === 2) (style[key] = `rgb(${n.slice(i + 2, i + 5)})`), (i += 4);
          } else if (n[i] === 39) delete style.color;
          else if (n[i] === 49) delete style.backgroundColor;
          else if (n[i] >= 30 && n[i] < 38) style.color = color(n[i] - 30);
          else if (n[i] >= 40 && n[i] < 48) style.backgroundColor = color(n[i] - 40);
          else if (n[i] >= 90 && n[i] < 98) style.color = color(n[i] - 82);
        }
      } else if (part && !part.startsWith("\x1b")) {
        const span = document.createElement("span");
        span.textContent = part;
        Object.assign(span.style, style);
        if (error) span.className = "stderr";
        fragment.append(span);
      }
    }
    screen.append(fragment);
    if (screen.childNodes.length > 20000) {
      stop();
      finish("stopped: this page keeps the first 20,000 pieces of output");
    }
  }
  const lines = { buffer: "", syscalls: 0 };
  function log(text) {
    const parts = (lines.buffer + text).split("\n");
    lines.buffer = parts.pop();
    const fragment = document.createDocumentFragment();
    for (const line of parts) {
      if (!line) continue;
      const row = document.createElement("div");
      const step = /^([0-9a-f]{16}) {2}(\S+) (.*)$/.exec(line);
      if (step) {
        const address = document.createElement("i");
        address.textContent = step[1].replace(/^0+(?=.{8})/, "") + " ";
        const operation = document.createElement("b");
        operation.textContent = step[2] + " ";
        row.append(address, operation, step[3].replace(/ \[\w+\]$/, ""));
      } else {
        lines.syscalls++;
        row.className = "call";
        row.textContent = line;
      }
      if (traced++ < traceLimit) fragment.append(row);
    }
    trace.append(fragment);
  }
  function stop() {
    worker?.terminate();
    worker = undefined;
    $("run").textContent = "Run again";
  }
  function finish(text) {
    $("state").textContent = text;
  }
  async function run() {
    if (worker) {
      stop();
      return finish("stopped");
    }
    stop();
    screen.textContent = trace.textContent = lines.buffer = pending = "";
    traced = lines.syscalls = 0;
    style = {};
    $("count").textContent = "0";
    $("calls").textContent = "0";
    $("speed").textContent = "…";
    $("run").textContent = "Stop";
    finish("loading");
    const current = (worker = new Worker("worker.js"));
    current.onerror = () => {
      stop();
      finish("this browser could not start the engine");
    };
    current.onmessage = ({ data }) => {
      if (worker !== current) return;
      if (data.started) finish("running");
      for (const [fd, text] of data.output ?? []) fd === 3 ? log(text) : print(text, fd === 2);
      if (data.instructions) $("count").textContent = Math.round(data.instructions).toLocaleString("en");
      $("calls").textContent = lines.syscalls.toLocaleString("en");
      if (data.failure !== undefined) {
        print("\n" + data.failure + "\n", true);
        stop();
        finish("the engine stopped");
      }
      if (data.status !== undefined) {
        $("speed").textContent = `${Math.round(data.ms)} ms`;
        stop();
        finish(data.status === 125 ? "stopped by a fault, see the trace" : `exit status ${data.status}`);
      }
    };
    try {
      engine ??= WebAssembly.compileStreaming(fetch("playground/universe.wasm"));
      const module = await engine.catch((error) => {
        engine = undefined;
        throw error;
      });
      let guest = dropped;
      if (!guest) {
        const response = await fetch(chosen.file);
        if (!response.ok) throw new Error(`Could not load the guest (HTTP ${response.status})`);
        guest = await response.arrayBuffer();
      }
      if (worker !== current) return;
      current.postMessage({ module, guest, argv: words($("argv").value), input: $("stdin").value, traced: 600 });
    } catch (error) {
      if (worker !== current) return;
      print(error.message + "\n", true);
      stop();
      finish("not started");
    }
  }
  // Splits the arguments field like a shell would, without expansions.
  function words(text) {
    const found = [];
    for (const match of text.matchAll(/(?:'[^']*'|"[^"]*"|[^\s'"])+/g)) found.push(match[0].replace(/'([^']*)'|"([^"]*)"/g, (_, a, b) => a ?? b));
    return found.length ? found : ["guest"];
  }
  const quote = (word) => (/^[\w./-]+$/.test(word) ? word : `'${word}'`);
  function choose(name) {
    chosen = guests[name];
    dropped = undefined;
    for (const tab of tabs) {
      const selected = tab.dataset.guest === name;
      tab.setAttribute("aria-pressed", String(selected));
    }
    for (const pin of document.querySelectorAll("[data-pin]")) pin.classList.toggle("on", pin.dataset.pin === name);
    $("argv").value = chosen.argv.map(quote).join(" ");
    $("stdin").value = chosen.input ?? "";
    if (worker) stop();
    run();
  }
  async function load(file) {
    if (!file) return;
    dropped = await file.arrayBuffer();
    const magic = new DataView(dropped.slice(0, 4).buffer ?? dropped.slice(0, 4));
    const known = dropped.byteLength > 4 && (magic.getUint32(0) === 0x7f454c46 || magic.getUint16(0) === 0x4d5a || magic.getUint32(0, true) === 0xfeedfacf);
    for (const tab of tabs) tab.setAttribute("aria-pressed", "false");
    if (worker) stop();
    $("argv").value = quote(file.name);
    $("stdin").value = "";
    if (!known) {
      screen.textContent = `${file.name} is not an ELF, PE or Mach-O program.`;
      return finish("not a program");
    }
    run();
  }
  for (const tab of tabs) tab.addEventListener("click", () => choose(tab.dataset.guest));
  for (const pin of document.querySelectorAll("[data-pin]"))
    pin.addEventListener("click", (event) => {
      event.preventDefault();
      choose(pin.dataset.pin);
      $("playground").scrollIntoView();
    });
  $("run").addEventListener("click", run);
  $("file").addEventListener("change", (event) => load(event.target.files[0]));
  const zone = $("bench");
  zone.addEventListener("dragover", (event) => {
    event.preventDefault();
    zone.classList.add("over");
  });
  zone.addEventListener("dragleave", () => zone.classList.remove("over"));
  zone.addEventListener("drop", (event) => {
    event.preventDefault();
    zone.classList.remove("over");
    load(event.dataTransfer.files[0]);
  });
  // Start by itself once the bench is on screen; nothing is downloaded before that.
  new IntersectionObserver((entries, observer) => {
    if (!entries.some((entry) => entry.isIntersecting) || chosen) return;
    observer.disconnect();
    choose("linux-x86_64");
  }, { threshold: 0.2 }).observe(zone);
}
