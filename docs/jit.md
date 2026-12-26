# ARM64 JIT

On ARM64 hosts UNIVERSE translates guest machine code to native ARM64 code while it
runs. It is on by default for container images and enabled with `--jit` for binaries.
Other hosts use the interpreter; `--jit` there fails with `UnsupportedJitHost`.

## How it works

1. The interpreter runs first. A block that is reached four times is translated: up
   to 64 guest instructions, decoded to UIR like any other.
2. Sixteen guest registers live in host registers for as long as native code runs.
   Guest flags are kept in the host's flags where the two agree, and computed only
   when a later instruction reads them. A compare and its branch become one pair.
3. Memory operands go through a 1,024-entry software TLB. An entry holds the page,
   the permissions and the distance to the host bytes. A miss, a page crossing or a
   write to translated code takes a slower path that applies every normal check.
4. Common SSE moves, logic, integer lanes and scalars have native forms. Any other
   operation calls the interpreter for that one instruction and continues.
5. Direct branches are patched to jump from block to block. Indirect branches use a
   small jump cache. Native code returns to the runtime when its instruction budget
   ends, for system calls and for faults.

A fault reports the same guest address and instruction count in both engines.

## Safety of the code region

On macOS the code lives in one `MAP_JIT` region that is writable or executable, never
both, for the running thread. Elsewhere `mprotect` switches it. Guest writes to a page
that holds translated code, mapping and permission changes drop the affected code.

Native code reads and writes guest memory directly after the TLB check. A bug there
could reach host memory, which is one more reason UNIVERSE
[is not a sandbox](security.md).

## Checks

The unit test runs 6,000 random blocks, including memory, flags and vectors, in both
engines and compares every register, flag and byte. The integration and application
suites run each workflow twice, once per engine.

Tracing and single stepping always use the interpreter.
[Measured results](../benchmarks/results.md).
