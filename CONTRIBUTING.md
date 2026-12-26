# Contributing

The most useful contribution is a real program that fails, with the command that
shows it. The second most useful is the missing instruction or system call that
fixes it.

## Set up

You need [Zig 0.16.0](https://ziglang.org/download/) and Python 3. There are no
other dependencies.

```sh
git clone https://github.com/OthmaneBlial/universe.git
cd universe
zig build -Doptimize=ReleaseSafe
zig build test --summary all
```

`./scripts/check.sh` is the full check. It takes 10 to 20 minutes, mostly on
exact floating-point comparisons. GitHub Actions is off, so results come from
your machine.

## Find the missing piece

```sh
./zig-out/bin/universe trace ./program          # every system call
./zig-out/bin/universe debug ./program          # step, registers, memory
./zig-out/bin/universe inspect --ir ./program   # decoded instructions
```

A stop names the first thing that is missing: an instruction with its bytes and
address, or a system call number.

| To add | Look at |
| :--- | :--- |
| An instruction | `src/cpu/<architecture>.zig` decodes it to `src/ir.zig`; `src/interpreter.zig` or `src/vector.zig` executes it |
| A Linux system call | `src/syscall/linux.zig`: the number tables, then `perform` |
| A Win32 function | `src/syscall/windows.zig` |
| A faster operation | `src/jit.zig`. The random-block test compares it with the interpreter |
| Image handling | `src/oci.zig` |

## Rules that keep it honest

- Implement what the operating system or CPU manual says, never a special case
  for one program.
- Add a test that fails without your change. Unit tests sit beside the code.
- The interpreter and the JIT must agree on every register, flag and byte.
- An unsupported case stops with a named error. It never guesses.
- Do not commit downloaded binaries. Scripts fetch them by SHA-256.
- Claims in the README and on the site need a command or test behind them.

Good places to start are the issues labelled
[good first issue](https://github.com/OthmaneBlial/universe/labels/good%20first%20issue).
