#!/bin/sh
# Installs the latest UNIVERSE release: curl -fsSL https://othmaneblial.github.io/universe/install.sh | sh
# UNIVERSE_INSTALL chooses the directory (default ~/.local/bin), UNIVERSE_VERSION a release such as v0.5.0.
set -eu

main() {
    case "$(uname -s) $(uname -m)" in
        'Darwin arm64') target=macos-arm64 ;;
        'Darwin x86_64')
            # Rosetta terminals report x86_64 on Apple silicon.
            if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || true)" = 1 ]; then target=macos-arm64; else
                fail 'Intel Macs have no prebuilt binary yet. Build from source with Zig 0.16: zig build -Doptimize=ReleaseSafe'
            fi ;;
        'Linux aarch64' | 'Linux arm64') target=linux-arm64 ;;
        'Linux x86_64') target=linux-x86_64 ;;
        *) fail "No prebuilt binary for $(uname -s) $(uname -m)." ;;
    esac
    directory=${UNIVERSE_INSTALL:-$HOME/.local/bin}
    base=${UNIVERSE_BASE:-https://github.com/OthmaneBlial/universe/releases}
    if [ -n "${UNIVERSE_VERSION:-}" ]; then base=$base/download/$UNIVERSE_VERSION; else base=$base/latest/download; fi
    archive=universe-$target.tar.gz
    temporary=$(mktemp -d)
    trap 'rm -rf "$temporary"' EXIT

    echo "Downloading $archive"
    download "$base/$archive" "$temporary/$archive"
    download "$base/SHA256SUMS" "$temporary/SHA256SUMS"
    expected=$(awk -v name="$archive" '$2 == name || $2 == "*" name { print $1 }' "$temporary/SHA256SUMS")
    if command -v shasum >/dev/null; then actual=$(shasum -a 256 "$temporary/$archive"); else actual=$(sha256sum "$temporary/$archive"); fi
    actual=${actual%% *}
    [ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "The checksum of $archive does not match. Nothing was installed."

    tar -xzf "$temporary/$archive" -C "$temporary"
    mkdir -p "$directory"
    # A new file, not an overwrite: a running copy keeps working.
    cp "$temporary/universe" "$directory/.universe.new"
    chmod 755 "$directory/.universe.new"
    mv -f "$directory/.universe.new" "$directory/universe"
    echo "Installed $("$directory/universe" --version) in $directory"
    case ":$PATH:" in
        *":$directory:"*) echo 'Try: universe run alpine' ;;
        *) echo "Add it to your PATH, then try it:"
           echo "  export PATH=\"$directory:\$PATH\""
           echo '  universe run alpine' ;;
    esac
}

download() {
    if command -v curl >/dev/null; then curl -fsSL --retry 2 -o "$2" "$1" || fail "Could not download $1"
    elif command -v wget >/dev/null; then wget -qO "$2" "$1" || fail "Could not download $1"
    else fail 'curl or wget is required.'; fi
}

fail() {
    echo "universe: $1" >&2
    exit 1
}

main
