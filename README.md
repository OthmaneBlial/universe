<h1 align="center">UNIVERSE</h1>

<p align="center">
  <strong>Run Linux containers and foreign binaries on a Mac. No VM, no Docker, no QEMU.</strong>
</p>

<p align="center">
  <a href="https://othmaneblial.github.io/universe/#playground"><b>Try it in your browser</b></a> &nbsp;·&nbsp;
  <a href="https://othmaneblial.github.io/universe/">Website</a> &nbsp;·&nbsp;
  <a href="https://github.com/OthmaneBlial/universe/releases/latest">Download</a> &nbsp;·&nbsp;
  <a href="docs/images.md">Images</a> &nbsp;·&nbsp;
  <a href="docs/compatibility.md">Compatibility</a>
</p>

<p align="center">
  <img src="docs/assets/images.svg" width="760" alt="Recorded terminal on an ARM64 Mac: universe run starts Alpine for x86-64 and RISC-V, then Python, Node.js and Debian images, and each prints its output">
  <br><sub>A real session on an Apple M2 (<a href="scripts/demo.py">recorded with this script</a>, waits shortened).</sub>
  <br><a href="https://othmaneblial.github.io/universe/#film"><b>Watch the 74-second film</b></a>, with sound.
</p>

```sh
curl -fsSL https://othmaneblial.github.io/universe/install.sh | sh
universe run alpine
```

Or `brew install othmaneblial/tap/universe`, or [build it](#build-from-source) with Zig.

UNIVERSE is one 2 MB program with no dependencies. It pulls the image, loads the
binary, runs the machine code with its own CPU engine and answers the system calls
itself. It is **experimental and not a sandbox**: run only what you trust.

## What you can do

```sh
universe run --platform linux/riscv64 alpine uname -m        # riscv64
universe run python:3.13-alpine python -c 'print(6 * 7)'     # 42
universe run node:22-alpine node -p 'process.arch'           # x64
universe ./hello.exe                                         # a Windows console program
universe trace ./program                                     # every system call it makes
```

- **Any of three CPUs.** x86-64, ARM64 and RISC-V Linux programs, on the same Mac.
- **No daemon.** Nothing runs in the background, and every run gets a clean copy of
  the image.
- **Runs in a web page.** The same engine compiles to WebAssembly. The
  [playground](https://othmaneblial.github.io/universe/#playground) runs Linux,
  Windows and macOS binaries, including one you drop on it.
- **Readable.** Loaders, decoders, interpreter, JIT and OS layers, all in Zig with only
  the standard library.

## What works today

Every line below is an unchanged download, checked for exact output in both the
interpreter and the JIT.

| Programs | What is checked |
| :--- | :--- |
| **Container images** — Alpine (x86-64, ARM64, RISC-V), Debian, Python 3.13, Node.js 22, Ruby, Perl | Pulled from Docker Hub and started with their own entrypoint, environment and user; output compared with the expected result |
| **Node.js 22** — Alpine Linux x86-64 | V8 runs and its generated x86-64 code executes: fs, crypto, zlib, BigInt, timers, promises and exit codes |
| **fzf · Hugo · bat · eza · glow** — Go and Rust, Linux x86-64 | Static release binaries; fzf rankings, bat highlighting and glow rendering match the native macOS builds byte for byte, and Hugo builds a real site |
| **CPython 3.13** — Linux x86-64 (musl) | The official python-build-standalone interpreter: interactive REPL, json, re, sqlite3, threads, Unicode files and `subprocess` pipelines |
| **git · vim · htop · bash · Perl · Ruby · Lua · SQLite · GCC** — Alpine Linux x86-64 | git commits with object IDs checked against an independent SHA-1 oracle; full-screen vim and htop; Ruby threads; GCC compiling C programs that then run too |
| **jq · ripgrep · fd** — Linux x86-64 | JSON processing, text searches, file discovery and selected threaded traversal |
| **7-Zip** — Linux and Windows x86-64 | ZIP/7z creation, extraction, hashing, Unicode paths and application error exits |
| **BusyBox** — Linux x86-64 | Utilities, file operations, selected shell scripts, external pipelines, background jobs and signal traps |
| **GNU Hello · coreutils** — dynamic Linux x86-64 | Unchanged glibc loader and libraries; greetings, text/binary processing, sorting, counting, Base64, sleeps, SHA-256, listings and file metadata |
| **Source-built guests** — x86-64, AArch64, RISC-V64 | CPU instructions, memory, threads, processes and selected Linux/Windows/Darwin APIs |

It runs on Apple silicon Macs and on ARM64 and x86-64 Linux. The JIT needs an ARM64
host. The x86-64 Linux build has only been run under emulation so far.

## How fast is it?

Far slower than native code, and much faster than it was. CPU times on an
Apple M2, start-up included:

| x86-64 program | Interpreter | JIT |
| :--- | ---: | ---: |
| Python 3.13: JSON and SHA-256 of 5,000 numbers | 36.5 s | 3.4 s |
| Bash 5.2: 20,000 additions in a loop | 20.4 s | 1.6 s |
| Node.js 22: start, sort and print | 10.4 s | 2.2 s |
| C integer loop, 1.3 million instructions | 59.3 ms | 13.4 ms |

That C loop takes 2.5 ms natively. The first three run in unchanged container images.

[All numbers and how to repeat them](benchmarks/results.md).

## How it compares

| Project | Runs | How | Choose it for |
| :--- | :--- | :--- | :--- |
| **UNIVERSE** | Linux x86-64, ARM64, RISC-V; Windows x86-64 console programs; small macOS programs; images | Its own CPU engine and OS layer | One small tool for foreign binaries and images, and readable internals |
| [Blink](https://github.com/jart/blink) | Linux x86-64 | Its own CPU engine and OS layer | A tiny, mature way to run x86-64 Linux programs |
| [Sogen](https://github.com/momo5502/sogen) | Windows, Linux and macOS programs | Several CPU backends with real system DLLs | Analysing Windows programs, including graphical ones |
| [box64](https://github.com/ptitSeb/box64) | Linux x86-64, on Linux hosts | JIT plus the host's native libraries | Games and desktop programs on ARM Linux |
| [Apple container](https://github.com/apple/container) | Linux images, macOS 26 | A light VM for each container | A real Linux kernel, networking and isolation |
| [dockless](https://github.com/tnayuki/dockless) | Linux images, macOS 26 | Native ARM64 code, system calls answered by macOS | Fast local containers with the Docker CLI and networking |

## Limits

- **Not a security sandbox.** Guests act with your user's permissions. [Details](docs/security.md).
- **No networking.** Servers and package managers inside an image do not work.
- **No graphical programs.** Windows support is a tested part of the Win32 console API,
  and macOS support covers small programs that do not use system libraries.
- **Incomplete CPUs.** Many ARM64 images stop on a missing vector instruction. A stop
  names the instruction, so please [report it](https://github.com/OthmaneBlial/universe/issues/new/choose).

The [compatibility page](docs/compatibility.md) has the exact list.

## Build from source

Install [Zig 0.16.0](https://ziglang.org/download/):

```sh
git clone https://github.com/OthmaneBlial/universe.git
cd universe
zig build -Doptimize=ReleaseSafe
./zig-out/bin/universe run alpine cat /etc/os-release
```

With Python 3 you can also build a tiny foreign guest and run it as a plain binary:

```sh
python3 scripts/fixtures.py --arch x86_64
./zig-out/bin/universe artifacts/guests/x86_64/hello-asm
# Hello from x86-64 Linux!
```

Binaries get no file access and a limited run time unless you ask:
`--allow-files` grants your own file access, `--unlimited` removes the limits, `--jit`
turns on translation. For example, Linux `jq` and the Windows build of 7-Zip:

```sh
python3 scripts/public-apps.py
printf '{"answer":42}\n' | ./zig-out/bin/universe artifacts/public-apps/jq '.answer'
# 42
python3 scripts/public-apps.py --windows
./zig-out/bin/universe --allow-files artifacts/public-apps/7za.exe \
  a -tzip -mmt=off -mx=1 artifacts/readme.zip README.md
# Everything is Ok
```

More walkthroughs: [Python](docs/python.md) · [Node.js, Go and Rust](docs/node-and-go.md) ·
[git, vim, GCC on Alpine](docs/git.md) · [Debian and glibc](docs/debian.md) ·
[Windows](docs/windows.md)

## How it works

```text
ELF / PE / Mach-O
        ↓
Checked guest memory → CPU decoder → Universal IR
                                         ↓
                              Interpreter / ARM64 JIT
                                         ↓
                              OS compatibility layer
                                         ↓
                                  Host services
```

Guest Linux threads have separate CPU/TLS state and futex wait queues. Forked
processes have private memory and descriptors, with shared execution limits.
Windows guests use UNIVERSE's API implementations and execute their own DLL,
TLS and supported C++ cleanup/catch code. macOS guests currently use a small
Darwin syscall subset; dyld and LibSystem remain unsupported.

[Architecture](docs/architecture.md) · [CPU baseline](docs/x86-baseline.md) ·
[Guest memory](docs/memory-model.md) · [Threads](docs/linux-threads.md) ·
[Processes](docs/linux-processes.md) · [JIT](docs/jit.md) · [macOS](docs/macos.md)

## Inspect and debug

```sh
./zig-out/bin/universe inspect artifacts/guests/x86_64/hello-asm
./zig-out/bin/universe inspect --ir --count 8 artifacts/guests/x86_64/hello-asm
./zig-out/bin/universe --stats --jit artifacts/guests/x86_64/hello-asm
./zig-out/bin/universe debug artifacts/guests/x86_64/hello-asm
```

The debugger supports stepping, breakpoints, registers, memory, stack,
disassembly, IR and syscall inspection. [Debugger commands](docs/debugger.md).

## Contributing

A program that fails is a good contribution: [open an issue](https://github.com/OthmaneBlial/universe/issues/new/choose)
with the command. To fix one, start with [CONTRIBUTING.md](CONTRIBUTING.md) and the
[good first issues](https://github.com/OthmaneBlial/universe/labels/good%20first%20issue).
`./scripts/check.sh` runs the full local check; GitHub Actions is off.
[Validation evidence](docs/validation.md) · [Roadmap](docs/roadmap.md)

[Apache-2.0](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
