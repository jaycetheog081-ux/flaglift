#!/usr/bin/env bash
# Fetches the pinned AirliftFFI static library (device arm64) and its header.
# Source: iOSVNNews/M7C10 vendor/AirliftFFI, commit de592e4e9abbcc66ec8ea4d8221f90bc24565774.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT="de592e4e9abbcc66ec8ea4d8221f90bc24565774"
BASE="https://raw.githubusercontent.com/iOSVNNews/M7C10/${COMMIT}/vendor/AirliftFFI/ios-arm64"
DEST="${ROOT}/vendor/AirliftFFI/ios-arm64"
LIB="${DEST}/libairlift_ffi.a"
HEADER="${DEST}/Headers/airlift.h"

LIB_SHA="1ec4b02710aedab8215a7d41bb70ff54d1de80e5c63d594cf8cd98f34a59808c"
HEADER_SHA="581d764cc10aaa381b532c4f873a0b976a2b148d10a21e635d5dd5d598ea03ce"

file_sha() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        sha256sum "$1" | awk '{print $1}'
    fi
}

fetch() {
    local url="$1"
    local out="$2"
    local expected="$3"
    mkdir -p "$(dirname "$out")"
    if [[ -f "$out" ]] && [[ "$(file_sha "$out")" == "$expected" ]]; then
        echo "ok: ${out#"$ROOT/"}"
        return 0
    fi
    echo "fetching: ${out#"$ROOT/"}"
    curl -fL --retry 3 --output "$out" "$url"
    local actual
    actual="$(file_sha "$out")"
    if [[ "$actual" != "$expected" ]]; then
        echo "checksum mismatch for $out" >&2
        echo "expected: $expected" >&2
        echo "actual:   $actual" >&2
        exit 1
    fi
}

fetch "${BASE}/libairlift_ffi.a" "$LIB" "$LIB_SHA"
fetch "${BASE}/Headers/airlift.h" "$HEADER" "$HEADER_SHA"
