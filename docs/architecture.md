# Architecture

UNIVERSE owns the execution path. It never launches a guest with an emulator,
virtual machine, container or host executable loader.

```mermaid
flowchart TD
    Image[OCI image reference] --> Pull[Registry pull, digest checks, layer unpacking]
    Pull --> Binary
    Binary --> ELF[Validated ELF64 parser]
    Binary --> PE[Validated PE32+ parser]
    Binary --> MachO[Validated Mach-O64 parser]
    MachO --> Memory
    PE --> Memory
    ELF --> Memory[Bounded guest virtual memory]
    Memory --> Decode[x86-64 / RV64IMAC + F/D/CSR subset / AArch64 decoders]
    Decode --> UIR[Typed instruction IR]
    UIR --> Interpreter[Zig interpreter]
    UIR --> JIT[ARM64 host JIT]
    Interpreter --> Linux[Linux syscall ABI translation]
    Linux --> Host[POSIX host services]
    Linux --> Devices[Guest null and zero devices]
    Interpreter --> Windows[Windows API subset]
    Windows --> Host
    Interpreter --> Darwin[Darwin BSD syscall subset]
    Darwin --> Host
```

`universe run <image>` lives in `src/oci.zig`: it resolves the platform's manifest,
checks each blob against its digest, unpacks layers and whiteouts into the cache and
starts the image's entrypoint in a private copy. [Image guide](images.md).

The website's playground is the same source compiled for WebAssembly by
`zig build playground`. `src/wasm.zig` supplies the few C functions that a web page can
answer, such as output, input and the clock; file, process and thread calls report that
they are unavailable. It uses the interpreter.

The file bytes remain owned by the CLI until the runtime is destroyed. Loaders
copy loadable segment/section data into separately allocated guest regions. BSS starts at zero.
In the interpreter no guest address is cast to a host pointer; the [JIT](jit.md) uses
translations that passed the same permission checks. Decoders fetch from executable
regions; interpreted loads and stores enforce read/write permissions.

Registers, operand addressing, integer widths and control transfers are explicit
in UIR. Architecture decoders supply the guest instruction boundaries and CPU
specific operand semantics. The interpreter applies the register model (x86
partial writes, RISC-V x0, AArch64 SP/ZR), and executes the resulting operations.
The syscall translator reads the architecture's syscall argument registers and
serializes Linux structures instead of exposing host structs. Internal null/zero
devices reuse the guest descriptor slots with shared, owned open descriptions;
their I/O and private zero mappings need no native device descriptors.

RISC-V compressed integer encodings expand to the existing 32-bit decoder while
retaining their original two-byte fallthrough address. UIR execution and JIT
instruction accounting therefore remain shared with the uncompressed path.
Word/doubleword RISC-V atomics reuse checked UIR memory operations and the
AArch64 conservative reservation model; atomic operations stay interpreted.
The current F/D subset uses dedicated guest floating-point register state for
transfers, five-mode arithmetic and fused operations, compares, classification
and integer/cross-format conversions; Zicsr access is limited to `fflags`, `frm` and `fcsr`.
These operations fall back to the interpreter when a JIT block reaches them.

Linux shared-memory clone creates separate guest CPU/TLS contexts. A bounded
round-robin scheduler runs them serially, with futex queues for blocking/waking
and per-thread signal masks, alternate stacks and clear-TID registration.
Standard pending signals select a live unmasked context, serialize a checked
Linux frame and restore guest-edited ucontext on return. Guest pipe/wait calls
can restart; sleeps, poll and timed futex waits return EINTR after a caught handler.
The instruction
budget and execution deadline remain process-wide. No host pthread executes
guest code. See [linux-threads.md](linux-threads.md) for checked behavior and limits.

The Darwin layer translates its register, flag, errno and mapping conventions
to the existing checked POSIX services in `src/syscall/linux.zig`. Those services
receive canonical Linux encodings and a guest page size; they never invoke guest
code through the host Mach-O loader. Mach-O mappings retain segment maximum
protections, and the guest stack has argv, explicit environment and Apple path
entries. See [macos.md](macos.md).

Windows runtime DLL operations reuse the PE import/export linker. A bounded
dependency graph retains imported modules; explicit loads add references. Guest
attach/detach callbacks run through the same instruction pipeline before API
return, and image unmapping invalidates JIT code. See [windows.md](windows.md).

Host file metadata is normalized once in `src/host.zig`: Linux uses `statx`,
while macOS uses Zig's target-native `std.c.Stat`. Linux guest stat structures
are serialized from that normalized record rather than exposing host libc
layouts. Monotonic and realtime host clocks use Zig's target-native timespec.

The local validation command is `./scripts/check.sh`. GitHub Actions is disabled
at repository level and no workflow is installed, at the owner's request.
