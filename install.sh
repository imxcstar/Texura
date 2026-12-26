#!/bin/sh
# Texura CLI. All work runs inside main so a truncated download cannot start an install.
set -eu

fail() { printf 'Texura CLI: %s\n' "$*" >&2; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }

download() {
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 20 \
        --max-time 600 --retry 3 --max-filesize "$3" -o "$2" "$1" || fail "Download failed: $1"
}

digest() {
    if has sha256sum; then value=$(sha256sum < "$1")
    else value=$(shasum -a 256 < "$1"); fi
    printf '%s\n' "${value%% *}"
}

# Use a real JSON parser, including the built-in one on macOS.
field() {
    case $parser in
        plutil) plutil -extract "$1" raw -o - "$stage/feed.json" ;;
        jq) jq -er --arg key "$1" 'getpath($key | split(".")) | select(type=="string" or type=="number")' "$stage/feed.json" ;;
        python3) python3 -I -c '
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    item = json.load(f)
for key in sys.argv[2].split("."):
    item = item[key]
if type(item) not in (str, int): sys.exit(1)
print(item)' "$stage/feed.json" "$1" ;;
    esac
}

configure_path() {
    [ "$modify" = yes ] || return 0
    case ":$PATH:" in *":$bin:"*) return 0 ;; esac
    if [ "$prefix" != "$HOME/.local" ]; then
        printf 'Add %s to PATH to run texura-cli from other directories.\n' "$bin"
        return 0
    fi
    line='case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac # Texura CLI'
    case ${SHELL##*/} in
        zsh) profile="${ZDOTDIR:-$HOME}/.zshrc" ;;
        bash)
            profile="$HOME/.bashrc"
            if [ "$os" = Darwin ]; then
                profile="$HOME/.bash_profile"
                for file in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
                    if [ -f "$file" ]; then profile=$file; break; fi
                done
            fi ;;
        fish)
            profile="${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"
            mkdir -p "$(dirname "$profile")"
            line='contains -- "$HOME/.local/bin" $PATH; or set -gx PATH "$HOME/.local/bin" $PATH # Texura CLI' ;;
        *) profile="$HOME/.profile" ;;
    esac
    if ! grep -Fqx "$line" "$profile" 2>/dev/null; then
        printf '\n%s\n' "$line" >> "$profile" || fail "Add $bin to PATH manually."
        printf 'Added %s to PATH in %s\n' "$bin" "$profile"
    fi
    printf 'Open a new terminal or run "%s" directly.\n' "$link"
}

check_runtime() {
    [ -x "$1/texura-cli" ] && [ -f "$1/libe_sqlite3.$ext" ] && [ -f "$1/libporta_pty.$ext" ] &&
        [ "$(digest "$1/texura-cli")" = "$exe_hash" ] &&
        [ "$("$1/texura-cli" --update-identity)" = "$version $rid standard" ] ||
        fail "Runtime verification failed for $rid. Check the OS and native libraries."
}

install_runtime() {
    download "https://media.githubusercontent.com/media/imxcstar/Texura/main/$path" "$stage/cli.tar.gz" "$size"
    [ "$(wc -c < "$stage/cli.tar.gz" | tr -d '[:space:]')" = "$size" ] || fail 'Archive size mismatch.'
    [ "$(digest "$stage/cli.tar.gz")" = "$archive_hash" ] || fail 'Archive SHA-256 mismatch.'

    # Reject links, special files, duplicate entries and any paths outside the CLI layout.
    # Some cross-built archives carry macOS provenance metadata. GNU tar
    # ignores these optional PAX keys but otherwise prints one warning per file.
    unset TAR_OPTIONS
    if tar --version 2>/dev/null | grep -q 'GNU tar'; then
        export TAR_OPTIONS=--warning=no-unknown-keyword
    fi
    tar -tzf "$stage/cli.tar.gz" > "$stage/names"
    tar -tvzf "$stage/cli.tar.gz" > "$stage/types"
    awk -v ext="$ext" '
        NR > 32 { exit 1 }
        { sub(/^\.\//,""); if (++seen[$0] > 1) exit 1 }
        $0 == "" || /^(\.|examples\/?|examples\/(README\.md|config\.json|plugins\.json)|texura-cli)$/ { next }
        $0 == "libe_sqlite3." ext || $0 == "libporta_pty." ext { next }
        { exit 1 }
    ' "$stage/names" || fail 'Unexpected CLI archive paths.'
    if grep -q '^[^d-]' "$stage/types"; then fail 'Unsupported CLI archive entry.'; fi
    mkdir "$stage/runtime"
    tar -xozf "$stage/cli.tar.gz" -C "$stage/runtime"
    check_runtime "$stage/runtime"
    mv "$stage/runtime" "$runtime"
}

main() {
    umask 077
    : "${HOME:?HOME is required}"
    prefix="$HOME/.local"
    modify=yes
    SHELL=${SHELL:-sh}
    while [ "$#" -gt 0 ]; do
        case $1 in
            --prefix) [ "$#" -ge 2 ] || fail 'Missing --prefix directory.'; prefix=$2; shift ;;
            --no-modify-path) modify=no ;;
            -h|--help) printf '%s\n' 'Usage: sh install.sh [--prefix /absolute/path] [--no-modify-path]'; return 0 ;;
            *) fail "Unknown option: $1" ;;
        esac
        shift
    done
    case "$prefix" in /*) ;; *) fail 'Use an absolute installation prefix.' ;; esac
    os=$(uname -s)
    arch=$(uname -m)
    case "$os" in
        Darwin)
            system=osx
            ext=dylib
            if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then arch=arm64; fi ;;
        Linux) system=linux; ext=so ;;
        *) fail "Unsupported OS: $os" ;;
    esac
    case "$arch" in
        x86_64|amd64) rid=$system-x64 ;;
        arm64|aarch64) rid=$system-arm64 ;;
        *) fail "Unsupported architecture: $arch" ;;
    esac
    for tool in curl tar awk grep mktemp wc tr; do has "$tool" || fail "Missing command: $tool"; done
    has sha256sum || has shasum || fail 'Install sha256sum or shasum.'
    if [ "$os" = Darwin ] && has plutil; then parser=plutil
    elif has jq; then parser=jq
    elif has python3; then parser=python3
    else fail 'Install jq or Python 3 to read the CLI manifest.'; fi

    bin="$prefix/bin"
    link="$bin/texura-cli"
    root="$prefix/lib/texura-cli"
    if [ -L "$link" ]; then
        case "$(readlink "$link")" in "$root"/*/texura-cli) ;; *) fail "Unmanaged link at $link. Choose another --prefix." ;; esac
    elif [ -e "$link" ]; then fail "A file exists at $link. Choose another --prefix."; fi
    mkdir -p "$bin" "$root"
    stage=$(mktemp -d "$root/.install.XXXXXXXX")
    trap 'rm -rf "$stage"' EXIT
    trap 'exit 1' HUP INT TERM
    download 'https://raw.githubusercontent.com/imxcstar/Texura/main/updates/texura-cli-update.json' "$stage/feed.json" 2097152
    [ "$(field schemaVersion)" = 1 ] || fail 'Unsupported manifest format.'
    key="platforms.$rid.standard"
    version=$(field "$key.version") || fail "No CLI release found for $rid."
    file="texura-cli-$rid-standard.tar.gz"
    path="updates/cli/$version/$file"
    size=$(field "$key.size")
    archive_hash=$(field "$key.sha256")
    exe_hash=$(field "$key.executableSha256")
    case $version in *[!0-9a-zA-Z+.-]*|'') fail 'Invalid release version.' ;; esac
    [ "${#version}" -le 80 ] && printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(\+[a-zA-Z0-9]+([.-][a-zA-Z0-9]+)*)?$' || fail 'Invalid version.'
    [ "$(field "$key.file")" = "$file" ] && [ "$(field "$key.path")" = "$path" ] || fail 'Invalid package path.'
    case "$size" in ''|*[!0-9]*) fail 'Invalid archive size.' ;; esac
    [ "$size" -gt 0 ] && [ "$size" -le 536870912 ] || fail 'Archive size out of range.'
    for hash in "$archive_hash" "$exe_hash"; do
        case "$hash" in *[!a-f0-9]*) fail 'Invalid checksum.' ;; esac
        [ "${#hash}" -eq 64 ] || fail 'Invalid checksum length.'
    done
    printf 'Texura CLI %s (%s, standard)\n' "$version" "$rid"
    runtime="$root/$rid-$version"
    [ ! -L "$runtime" ] || fail "Unexpected link at $runtime"
    if [ -e "$runtime" ]; then check_runtime "$runtime"; else install_runtime; fi
    ln -s "$runtime/texura-cli" "$stage/texura-cli"
    mv -f "$stage/texura-cli" "$link"
    printf 'Installed %s\n' "$link"
    configure_path
    printf 'Run: texura-cli init\n'
}

main "$@"
