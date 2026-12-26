# Launch plan

Drafts and a schedule. Nothing here is posted automatically: the maintainer posts each
one from their own account. Never ask for stars or votes, never post the same text in two
places, and answer every technical question.

The aim is 1,000 stars in a week. That is an ambition; no post or page may claim it.

## Before day 1

- Upload [site/assets/social.png](../site/assets/social.png) in the repository's
  Settings → General → Social preview.
- On a second Mac, run the install line and `universe run alpine`.
- Open the [playground](https://othmaneblial.github.io/universe/#playground) on a phone.
- Copy current numbers from [benchmarks/results.md](../benchmarks/results.md).

## Seven days

| Day | Action | Why |
| :--- | :--- | :--- |
| 1, Tuesday, 14:00–16:00 UTC | Show HN. Stay for the next six hours and answer. | Readers there care about how it works and will try the playground |
| 2 | Fix what the first users hit. Release 0.5.1 if anything is broken. | Fast fixes are the best second impression |
| 3 | r/Zig, with the design notes | A technical post for people who will read the source |
| 4 | lobste.rs, if you have an account or an invitation; tag `zig` and mark it as your own work | A small, expert audience |
| 5 | X or Bluesky thread with the video | The recording explains the project in 30 seconds |
| 6 | Publish one short technical article: how the JIT handles x86 flags on ARM64 | A new reason to look, useful even without the project |
| 7 | Write down what failed for users as issues; label the small ones `good first issue` | Turns visitors into contributors |

Watch issues, playground reports and install failures every day. Stars are the result.

## Show HN

**Title:** Show HN: Run Linux containers on a Mac without a VM, using my own CPU engine

**URL:** https://othmaneblial.github.io/universe/

**First comment:**

I wrote UNIVERSE, a runtime in Zig that runs binaries built for another CPU and
operating system. On an ARM Mac, `universe run alpine` pulls the image from Docker Hub and
runs its x86-64 programs. `--platform linux/riscv64` does the same for RISC-V. Python,
Node and Debian images work, and so do some Windows console programs such as 7-Zip.

There is no VM, Docker, QEMU, Rosetta or Wine behind it. It parses ELF, PE and Mach-O,
decodes x86-64, ARM64 and RISC-V into one internal representation, runs that in an
interpreter or an ARM64 JIT, and answers the system calls itself. No dependencies outside
the Zig standard library, and the binary is about 2 MB.

The same engine compiles to WebAssembly, so the page can run Linux, Windows and macOS
programs in your browser and show each system call. You can drop your own binary on it.

What it does not do: it is not a sandbox, guests have no networking, and it is much slower
than native code. Many ARM64 images still stop on vector instructions I have not written.
If you want fast containers for daily work, use Apple's container tool, OrbStack or Docker.

I would like to know which program you tried and where it stopped. The error names the
instruction or system call.

## r/Zig

**Title:** A binary runtime in Zig: three CPUs, three OS layers and an ARM64 JIT, standard library only

UNIVERSE runs foreign binaries and container images on a Mac. Some things about writing it
in Zig that may interest you:

- One instruction representation serves x86-64, ARM64 and RISC-V. The interpreter is a
  `switch` over it, and the JIT falls back to that interpreter for any single operation.
- The JIT keeps guest registers in host registers and uses the host's flags for x86 flags
  where the two agree. A test runs 6,000 random blocks in both engines and compares every
  register, flag and byte.
- `zig build playground` compiles the same source to wasm32. The work was mostly `usize`
  against `u64`.
- Passing a 1.2 KiB CPU state by value was once the hottest path in the program.

I would value criticism of the code, especially `src/jit.zig`. There are good first issues
that add one instruction and its test.

https://github.com/OthmaneBlial/universe

## lobste.rs

**Title:** UNIVERSE: running foreign binaries and container images with one engine

**Tags:** `zig`, `compilers`, `show`

**Text:** I am the author. It loads ELF, PE and Mach-O files for three CPUs, runs them in an
interpreter or an ARM64 JIT, and answers Linux, Windows and Darwin system calls in user
space. The [JIT notes](https://github.com/OthmaneBlial/universe/blob/main/docs/jit.md) cover
flags, the software TLB and block chaining. It is not a sandbox and has no networking.

## X or Bluesky

1. Run an x86-64 or RISC-V Linux container on an ARM Mac. No VM, no Docker, no QEMU.
   *[attach site/assets/film.mp4, 74 seconds, with sound]*
2. It is one 2 MB program in Zig with its own loaders, CPU engine, JIT and OS layer.
3. It also runs in a web page. This one executes Linux, Windows and macOS binaries in your
   browser: https://othmaneblial.github.io/universe/#playground
4. It is slower than native, has no networking yet and is not a sandbox. Tell me what breaks:
   https://github.com/OthmaneBlial/universe

## Likely questions

- **Why not Docker, OrbStack or Apple's container tool?** For daily work, use them: they run
  a real Linux kernel. UNIVERSE is for trying a foreign program with one small tool, for
  seeing what it does, and for reading how such a runtime works.
- **Is it safe for untrusted programs?** No. [Security](security.md).
- **How fast is it?** [Measured numbers](../benchmarks/results.md), with the script.
- **Why not QEMU's user mode?** It does not run on macOS.
- **Did you use AI tools?** Answer truthfully.
