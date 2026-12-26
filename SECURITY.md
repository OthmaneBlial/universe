# Security

UNIVERSE is experimental and **is not a sandbox**. Do not run programs or images
you do not trust. With `universe run <image>`, or with `--allow-files`, a guest can
reach files with your user's permissions. Details are in
[docs/security.md](docs/security.md).

## Reporting

Please report these privately through
[GitHub security advisories](https://github.com/OthmaneBlial/universe/security/advisories/new):

- a guest or a malformed binary that reads or writes UNIVERSE's own memory;
- file access without `--allow-files`;
- an image that writes outside `~/.universe` while it is being unpacked, or one
  accepted with a wrong digest.

A guest that uses permissions you gave it is expected behaviour. The latest
release is the only supported version.
