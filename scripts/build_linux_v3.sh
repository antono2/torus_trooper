#!/bin/sh
# Bootstrap V for the Linux setup on a machine that has no V compiler yet.
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
case "${1:-}" in
    -h|--help) echo "Usage: $0 [--tested-v]"; exit 0 ;;
esac
if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != --tested-v ]; }; then
    echo "Usage: $0 [--tested-v]" >&2
    exit 2
fi
if [ "$#" -eq 0 ] && command -v v >/dev/null 2>&1; then
    exec v run "$project_dir/scripts/build_linux_v3.vsh"
fi

bootstrap_version=0.5.3
case $(uname -m) in
    x86_64) asset=v_linux.zip; checksum=e4af4b5a14bba7c070e1a0fdf504b28e96ed9a040a7c6ffdbe7d4c9fed7501e7 ;;
    aarch64) asset=v_linux_arm64.zip; checksum=049c967fbac0e8e350480453cda380f1ef2ae43ace96a9c5fbb80f4509e96f5d ;;
    *) echo 'Install V and add v to PATH to continue on this architecture.' >&2; exit 1 ;;
esac
cache="${XDG_CACHE_HOME:-$HOME/.cache}/torus-trooper-v3"
bootstrap="$cache/bootstrap-$bootstrap_version-${asset%.zip}"
if [ ! -x "$bootstrap/v" ]; then
    for tool in curl unzip sha256sum; do
        command -v "$tool" >/dev/null 2>&1 || {
            echo "Install V or add $tool to PATH to bootstrap the pinned release." >&2
            exit 1
        }
    done
    mkdir -p -- "$cache"
    stage=$(mktemp -d "$cache/.bootstrap.XXXXXXXX")
    trap 'find "$stage" -depth -delete' EXIT HUP INT TERM
    curl --fail --location --retry 3         "https://github.com/vlang/v/releases/download/$bootstrap_version/$asset"         --output "$stage/$asset"
    printf '%s  %s\n' "$checksum" "$stage/$asset" | sha256sum --check --status
    unzip -q "$stage/$asset" -d "$stage"
    [ -x "$stage/v/v" ]
    mv -T -- "$stage/v" "$bootstrap" || [ -x "$bootstrap/v" ]
    find "$stage" -depth -delete
    trap - EXIT HUP INT TERM
fi
exec "$bootstrap/v" run "$project_dir/scripts/build_linux_v3.vsh" --tested-v
