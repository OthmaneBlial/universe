# Local benchmark evidence

Measured 2026-12-26T07:33:13.809593+01:00 on Apple M2, macOS-26.6-arm64-arm-64bit-Mach-O; Zig 0.16.0, runtime ReleaseSafe, guest/native C `-O1`.

100,000 iterations of the same 64-bit xorshift-and-sum C workload. All outputs equal `ba690c62ba5fb61d`. Each measurement starts a new process. One warm-up run is discarded; the median uses seven runs. Runtime statistics also use seven-run medians. CPU time (user and system) includes startup, guest loading, JIT compilation, execution and shutdown. Guest machine code differs between architectures.

| Execution | Median CPU ms | Instructions | JIT compile ms | Cached block hits |
|---|---:|---:|---:|---:|
| native host | 2.530 | — | 0.000 | — |
| x86_64 interpreter | 59.318 | 1300238 | 0.000 | — |
| x86_64 jit | 13.425 | 1300238 | 0.128 | 333 |
| riscv64 interpreter | 47.177 | 1000172 | 0.000 | — |
| riscv64 jit | 14.459 | 1000172 | 0.087 | 259 |
| aarch64 interpreter | 50.222 | 800189 | 0.000 | — |
| aarch64 jit | 16.433 | 800189 | 0.044 | 200 |

| Runtime | Instructions per CPU second | Guest mapped KiB | JIT code KiB |
|---|---:|---:|---:|
| x86_64 interpreter | 21919788 | 17420 | 0 |
| x86_64 jit | 96851993 | 17420 | 5 |
| riscv64 interpreter | 21200415 | 17420 | 0 |
| riscv64 jit | 69172972 | 17420 | 2 |
| aarch64 interpreter | 15933037 | 17420 | 0 |
| aarch64 jit | 48694030 | 17420 | 1 |

Hello World cold process medians (startup + loading + trivial execution + shutdown): x86_64 13.018 ms, riscv64 12.460 ms, aarch64 14.200 ms. This is an end-to-end startup baseline, not an isolated loader timer.

Native runs the same C algorithm compiled for the actual host OS/CPU and uses host libc for output. It is an algorithm baseline, not native execution of the foreign ELF on this Mac. The JIT translates blocks as they become hot and calls the interpreter for operations it has no native form for. The loop numbers describe this microbenchmark only.

JIT `compile_ns` includes decoding and cache setup. `guest_memory_bytes` is mapped guest backing storage, not host RSS. JIT code cache size is allocated host pages. No peak-RSS or whole-ISA throughput claim is made.

## Programs from public container images

x86-64 images on the same Mac, cached beforehand. CPU time of the whole command, median of three runs after one warm-up.

| Program | Interpreter s | JIT s | Instructions |
|---|---:|---:|---:|
| Python 3.13: JSON and SHA-256 of 5,000 numbers | 36.46 | 3.38 | 521 M |
| Bash 5.2: 20,000 additions in a loop | 20.45 | 1.59 | 367 M |
| Node.js 22: start, sort and print | 10.36 | 2.22 | 135 M |

Reproduce: `./scripts/check.sh && python3 scripts/benchmark.py --images`. Raw JSON is written to ignored `artifacts/benchmark.json`.
