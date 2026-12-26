# Container images

```sh
universe run alpine                                   # a shell
universe run alpine cat /etc/alpine-release
universe run --platform linux/riscv64 alpine uname -m # riscv64
universe run python:3.13-alpine python -c 'print(6 * 7)'
universe run node:22-alpine node -e 'console.log(process.arch)'
universe run -e NAME=value -w /tmp debian:stable-slim bash -c 'echo $NAME $PWD'
```

A name after `run` that is not an existing file is an image. Short names mean
Docker Hub; `ghcr.io/owner/name:tag` and `name@sha256:…` work too. There is no
daemon and no Docker installation involved.

## What happens

1. UNIVERSE asks the registry for the image index and picks the platform:
   `linux/amd64` by default, or `--platform linux/arm64` or `linux/riscv64`.
2. It downloads the manifest, configuration and layers, and checks the SHA-256 of
   each one before using it. Redirects are followed without the registry token,
   and never from HTTPS to HTTP.
3. Layers (gzip, zstd or plain tar) are unpacked in order with their whiteouts.
   Every path is resolved inside the image directory.
4. Each run gets its own copy of the files: an APFS clone on macOS, which takes
   no extra space, and a plain copy elsewhere. It is deleted at the end.
5. The entrypoint, command, environment and working directory come from the
   image. `--entrypoint`, `-e` and `-w` change them.

Images are kept in `~/.universe` (`UNIVERSE_HOME` changes that). `--pull` checks the
registry again. Remove the directory to free the space.

## Limits

- **Not a sandbox.** The image is a file prefix, not a security boundary. See
  [security.md](security.md).
- **No networking.** Package managers and servers inside an image do not work.
- **No volumes, ports, `build` or background containers.** Changes are discarded.
- **No private registries.** Only anonymous pulls are implemented.
- `linux/arm64` images work when their programs avoid vector instructions
  UNIVERSE does not have yet. Alpine's shell runs; Ubuntu's bash stops.
- Files keep your user as owner on the host, while the guest sees root.

Checked on an Apple M2 with Alpine 3.25 (three platforms), Debian stable, Python
3.13, Node.js 22, Ruby 4.0, Perl 5.44 and Redis (`--version` only).
