#!/usr/bin/env python3
"""Fetch unchanged Alpine 3.22 x86-64 packages into a verified sysroot: git, vim, htop, bash, Lua, Perl, Ruby,
SQLite, jq, make, nano, tree and file; --gcc adds GCC and --node adds Node.js.
Requires Python 3.12+. Packages are extracted, never executed on the host; no upstream code is bundled.
"""
import argparse
import base64
import gzip
import hashlib
import io
import pathlib
import tarfile
import urllib.request
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[1]
BASE = ROOT / 'artifacts/alpine-x86_64'
MIRROR = 'https://dl-cdn.alpinelinux.org/alpine/v3.22'
MINIROOTFS = ('releases/x86_64/alpine-minirootfs-3.22.6-x86_64.tar.gz',
              '27694aaa55fd7a9e3ef596e0ad4eb66802308bb20172b17030cd5f4d8ae9bac2')
# The applications above with their runtime dependency closure, excluding alternative /bin/sh providers so
# Alpine's BusyBox shell stays in place. Alpine deletes superseded builds from its mirrors, so versions are
# not pinned here: they come from the v3.22 index, checked against the signing keys of the pinned minirootfs.
PACKAGES = """
brotli-libs c-ares ca-certificates-bundle git libcrypto3 libcurl libexpat libidn2 libpsl libssl3
libunistring nghttp2-libs pcre2 zlib zstd-libs htop libncursesw lua5.4 lua5.4-libs
ncurses-terminfo-base readline vim vim-common xxd bash make nano sqlite sqlite-libs tree file
libmagic jq oniguruma perl libbz2 ruby ruby-libs libffi libucontext yaml
""".split()
# Optional GCC 14.2 toolchain (about 60 MiB): gcc, binutils, musl-dev and their libraries.
GCC = """
binutils gcc gmp isl26 jansson libatomic libgcc libgomp libstdc++ mpc1 mpfr4 musl-dev
""".split()
# Optional Node.js 22 (about 35 MiB with ICU data), without alternative /bin/sh providers.
NODE = """
ada-libs icu-data-full icu-libs nodejs simdjson simdutf ca-certificates libgcc libstdc++
""".split()


def fetch(path, expected):
    archive = BASE / pathlib.PurePosixPath(path).name
    if not archive.exists():
        with urllib.request.urlopen(f'{MIRROR}/{path}', timeout=120) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != expected:
            raise RuntimeError(f'SHA-256 mismatch: {archive.name}')
        archive.write_bytes(data)
    data = archive.read_bytes()
    if hashlib.sha256(data).hexdigest() != expected:
        raise RuntimeError(f'SHA-256 mismatch: {archive.name}')
    return data


def members(data):
    """Split concatenated gzip members into (raw, decompressed) pairs."""
    while data:
        stream = zlib.decompressobj(31)
        content = stream.decompress(data)
        yield data[:len(data) - len(stream.unused_data)], content
        data = stream.unused_data


def rsa_verify(pem, algorithm, message, signature):
    """RSASSA-PKCS1-v1_5 with a SubjectPublicKeyInfo key, as used by apk."""
    der = base64.b64decode(''.join(pem.split('-----')[2].split()))

    def field(data):
        size, at = data[1], 2
        if size & 0x80:
            at += size & 0x7f
            size = int.from_bytes(data[2:at], 'big')
        return data[at:at + size], data[at + size:]
    bits = field(field(field(der)[0])[1])[0]
    modulus, rest = field(field(bits[1:])[0])
    n, e = int.from_bytes(modulus, 'big'), int.from_bytes(field(rest)[0], 'big')
    size = (n.bit_length() + 7) // 8
    prefix = {'sha1': '3021300906052b0e03021a05000414', 'sha256': '3031300d060960864801650304020105000420'}[algorithm]
    digest = bytes.fromhex(prefix) + hashlib.new(algorithm, message).digest()
    padded = b'\0\1' + b'\xff' * (size - len(digest) - 3) + b'\0' + digest
    return len(signature) == size and pow(int.from_bytes(signature, 'big'), e, n).to_bytes(size, 'big') == padded


def index(sysroot):
    """Package name -> (version, control checksum) from the signed v3.22 main index."""
    with urllib.request.urlopen(f'{MIRROR}/main/x86_64/APKINDEX.tar.gz', timeout=120) as response:
        data = response.read()
    (raw, header), *_ = members(data)
    with tarfile.open(fileobj=io.BytesIO(header), ignore_zeros=True) as source:
        entry = source.next()
        signature = source.extractfile(entry).read()
    _, _, kind, key = entry.name.split('.', 3)
    algorithm = {'RSA': 'sha1', 'RSA256': 'sha256'}[kind]
    if '/' in key or not rsa_verify((sysroot / 'etc/apk/keys' / key).read_text(), algorithm, data[len(raw):], signature):
        raise RuntimeError('The Alpine package index signature is not valid')
    with tarfile.open(fileobj=io.BytesIO(gzip.decompress(data[len(raw):])), ignore_zeros=True) as source:
        text = source.extractfile('APKINDEX').read().decode()
    records = (dict(line.split(':', 1) for line in record.splitlines() if ':' in line) for record in text.split('\n\n'))
    return {r['P']: (r['V'], r['C']) for r in records if 'P' in r}


def package(entries, name):
    """The package's tar data, checked against the signed index as apk does."""
    version, checksum = entries[name]
    archive = BASE / f'{name}-{version}.apk'
    if not archive.exists():
        with urllib.request.urlopen(f'{MIRROR}/main/x86_64/{archive.name}', timeout=120) as response:
            archive.write_bytes(response.read())
    data = archive.read_bytes()
    _, (control, info), *_ = members(data)
    payload = data[data.index(control) + len(control):]
    with tarfile.open(fileobj=io.BytesIO(info), ignore_zeros=True) as source:
        fields = source.extractfile('.PKGINFO').read().decode().splitlines()
    datahash = next(line.split(' = ')[1] for line in fields if line.startswith('datahash'))
    if checksum != 'Q1' + base64.b64encode(hashlib.sha1(control).digest()).decode() or hashlib.sha256(payload).hexdigest() != datahash:
        archive.unlink()
        raise RuntimeError(f'Checksum mismatch: {archive.name}')
    return gzip.decompress(payload)


def inside(sysroot, name):
    """Resolve a member's parent directories as under chroot, so absolute links never reach the host."""
    parts, resolved, hops = list(pathlib.PurePosixPath(name).parts), [], 0
    while len(parts) > 1:
        part = parts.pop(0)
        if part == '..':
            resolved = resolved[:-1]
            continue
        candidate = sysroot.joinpath(*resolved, part)
        if candidate.is_symlink():
            hops += 1
            if hops > 40:
                raise RuntimeError(f'Symlink loop: {name}')
            target = pathlib.PurePosixPath(candidate.readlink())
            if target.is_absolute():
                resolved = []
            parts = [p for p in target.parts if p != '/'] + parts
            continue
        if part not in ('', '.'):
            resolved.append(part)
    return '/'.join(resolved + parts)


def place(sysroot, member, path):
    member = member.replace(name=inside(sysroot, member.name))
    target = sysroot / member.name
    if target.is_symlink() and not member.isdir():
        target.unlink()  # Replaced by this package; never follow an old absolute link to the host.
    return tarfile.tar_filter(member, path)


def extract(sysroot, entries, name):
    with tarfile.open(fileobj=io.BytesIO(package(entries, name)), ignore_zeros=True) as source:
        files = [m for m in source.getmembers() if not m.name.startswith('.')]
        source.extractall(sysroot, members=files, filter=lambda m, path: place(sysroot, m, path))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--gcc', action='store_true', help='also install the GCC 14.2 toolchain (about 60 MiB)')
    parser.add_argument('--node', action='store_true', help='also install Node.js 22 (about 35 MiB)')
    args = parser.parse_args()
    BASE.mkdir(parents=True, exist_ok=True)
    sysroot = BASE / 'sysroot'
    wanted = []
    if not all((sysroot / tool).is_file() for tool in ('usr/bin/git', 'usr/bin/vim', 'usr/bin/htop', 'bin/bash', 'usr/bin/ruby')):
        # Alpine's BusyBox applets and library links are absolute symlinks, resolved inside the sysroot.
        with tarfile.open(fileobj=io.BytesIO(fetch(*MINIROOTFS))) as source:
            source.extractall(sysroot, filter=lambda m, path: place(sysroot, m, path))
        wanted += PACKAGES
    if args.gcc and not (sysroot / 'usr/bin/gcc').is_file():
        wanted += GCC
    if args.node and not (sysroot / 'usr/bin/node').is_file():
        wanted += NODE
    if wanted:
        entries = index(sysroot)
        for name in wanted:
            extract(sysroot, entries, name)
    extras = [name for name, tool in (('GCC 14.2', 'usr/bin/gcc'), ('Node.js 22', 'usr/bin/node')) if (sysroot / tool).is_file()]
    tools = ', '.join(['git, vim, htop, bash, Lua, Perl, Ruby, SQLite, jq, make, nano, tree, file', *extras])
    print(f'Verified Alpine 3.22.6 sysroot with {tools}: {sysroot}', flush=True)


if __name__ == '__main__':
    main()
