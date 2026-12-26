#!/usr/bin/env python3
"""Build the browser playground: the engine as WebAssembly, one demo program compiled for five foreign targets, and Linux jq."""
import pathlib, platform, shutil, subprocess, sys
ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / 'site/playground'
SOURCE = str(ROOT / 'examples/playground/mandelbrot.c')
COMMON = ['-nostdlib', '-ffreestanding', '-fno-stack-protector', '-fno-vectorize', '-fno-slp-vectorize', '-O2', '-s']
LINUX = [*COMMON, '-static', '-fno-pie', '-no-pie', '-Wl,-e,_start', '-Wl,--build-id=none']
NO_SSE = ['-mno-sse', '-mno-sse2', '-mno-mmx']
TARGETS = {
    'linux-x86_64': ['zig', 'cc', '-target', 'x86_64-linux-musl', *LINUX, *NO_SSE],
    'linux-aarch64': ['zig', 'cc', '-target', 'aarch64-linux-musl', *LINUX, '-mgeneral-regs-only'],
    'linux-riscv64': ['zig', 'cc', '-target', 'riscv64-linux-musl', *LINUX, '-mcpu=baseline_rv64-a-d-f-zaamo-zalrsc', '-mabi=lp64', '-mno-relax'],
    'windows-x86_64.exe': ['zig', 'cc', '-target', 'x86_64-windows-gnu', *COMMON, *NO_SSE, '-lkernel32', '-Wl,-e,mainCRTStartup'],
}
if platform.system() == 'Darwin':  # Only Apple's linker makes a static Mach-O without LibSystem.
    TARGETS['macos-aarch64'] = ['clang', '-target', 'arm64-apple-macos11', *COMMON, '-static', '-mgeneral-regs-only', '-Wl,-e,_start']


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for name, command in TARGETS.items():
        subprocess.run([*command, SOURCE, '-o', str(OUT / name)], check=True, cwd=ROOT)
    for extra in OUT.glob('*.pdb'):
        extra.unlink()
    jq = ROOT / 'artifacts/public-apps/jq'
    if not jq.exists():
        subprocess.run([sys.executable, str(ROOT / 'scripts/public-apps.py')], check=True, cwd=ROOT)
    shutil.copyfile(jq, OUT / 'jq')
    subprocess.run(['zig', 'build', 'playground'], check=True, cwd=ROOT)
    shutil.copyfile(ROOT / 'zig-out/bin/playground.wasm', OUT / 'universe.wasm')
    for path in sorted(OUT.iterdir()):
        print(f'{path.stat().st_size:>9,} {path.relative_to(ROOT)}')


if __name__ == '__main__':
    main()
