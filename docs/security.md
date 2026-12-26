# Security status

Experimental, not independently reviewed and **not a security sandbox**. Do not
run hostile binaries outside a separately isolated operating system environment.

Guest addresses index bounded allocations; they never become arbitrary host
pointers. Mappings enforce permissions for reads, writes and instruction fetch.
The loader checks file ranges, integer overflows, segment sizes, alignment and
entry permissions. The default guest memory cap is 256 MiB, file input cap 512 MiB,
stack 1 MiB, heap reservation 16 MiB, mapping count 1024. Execution defaults to
10 million instructions and 10 seconds, checked every 4096 instructions.
Binary inputs open without blocking on a FIFO and must be regular files.
A blocking host stdin read or regular-file operation is not interrupted by this timeout.

Host environment is not inherited. Linux and macOS guest environment entries require
`--env`; Windows guest environment entries are currently rejected.
Host files are denied by default. **`--allow-files` gives the guest host-user file
privileges**, including creation and truncation. It is not a confined virtual
filesystem. Linux absolute `/dev/null` and `/dev/zero` are internal guest devices
and need no file grant; no native device FD or sysroot entry is created. Their
[bounded profile](linux-devices.md) does not provide a general device filesystem.
Networking is not implemented. Linux fork and exec create or replace
checked guest contexts, never native host processes. Exec requires this file grant,
a regular executable file and a same-architecture ELF; PT_INTERP uses the same
permission checks. Failed loading preserves the old process. Arguments and
environment are copied from guest memory, without inheriting host environment.
The default mapped-memory, instruction and time budgets cover the entire guest
process tree; child faults
currently stop the whole run. Linux
shared-memory guest threads execute serially within this same access profile;
Windows and Mach-O guest thread creation remain unsupported.
`--sysroot` lexically prefixes absolute Linux/macOS paths, including Linux PT_INTERP, and
absolute host-style Windows file paths;
relative paths still use the host working directory or an open directory FD.
Windows DLL dependencies and runtime loads use bare filenames within the explicit sysroot.
Host symlink targets can escape that prefix. It is not chroot or a security policy.
Guest standard streams are attached to host standard streams.

Host I/O validates guest buffers before performing side effects. Native pointers
and host structure layouts are not exposed. Unsupported CPU instructions and
syscalls stop with an explicit diagnostic (runtime status 125). Implemented
syscall failures return Linux negative errno values or Darwin positive errno
with carry set; Windows API failures use
Win32 return values and guest last-error state. File sharing checks cover open
handles within one runtime, not other host processes.

Parser and decoder fuzz seed tests are built into `zig build test`. The local
check additionally runs `zig build fuzz -- 10000 <corpus paths>`: deterministic
mutations of valid ELF/PE files, checked export lookup on loadable DLL mutations,
Mach-O loading into checked memory (macOS corpus builds), and random
decoding/interpreting for every CPU. No guest syscalls run from mutated loaders.
Guest DLL attach/detach callbacks are subject
to the normal execution limits; module graphs and forwarding depth are bounded.
The Zig 0.16.0 coverage-guided `--fuzz` runner failed to compile in the installed
toolchain (StackTrace type mismatch in its test_runner); it is not reported as
a successful fuzz campaign. Reproducible malformed-input and invalid-memory
integration cases are also run by the local check script. Passing these is not
a claim that all malicious inputs have been ruled out.

The ARM64 JIT keeps its code region writable or executable, never both at once.
After a permission check its native code accesses guest memory directly, so a JIT bug
could reach host memory. [JIT design](jit.md). Windows API gateways validate guest
buffers and serialize arguments explicitly.

## Container images

`universe run <image>` gives the guest file access inside a private copy of the image
and removes the default instruction and time limits. The copy is a path prefix, not a
security boundary. Every blob is checked against its digest, and layers are unpacked
with paths resolved inside the image directory, but a hostile program is still running
with your user's permissions.
