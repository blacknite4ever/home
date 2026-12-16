#!/usr/bin/env bash
set -euo pipefail

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "Usage: $0 <source.bas | source.asm> [output.hxp]"
    exit 1
fi

SRC="$1"
if [ ! -f "$SRC" ]; then
    echo "Error: Source file not found: $SRC"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

BASE="$(basename "$SRC")"
EXT="${BASE##*.}"
STEM="${BASE%.*}"
OUT="${2:-${STEM}.hxp}"

if [ "$EXT" = "asm" ] || [ "$EXT" = "ASM" ]; then
    nasm -f bin "$SRC" -o "$OUT"
elif [ "$EXT" = "bas" ] || [ "$EXT" = "BAS" ]; then
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    nasm -f elf32 "$REPO_ROOT/apps/hxp_crt.asm" -o "$TMP_DIR/hxp_crt.o"
    fbc -arch 486 -O 1 -c "$SRC" -o "$TMP_DIR/app.o"
    # Verify freestanding contract (only hxp_syscall3 may be undefined)
    BAD_SYMS="$(nm -u "$TMP_DIR/app.o" | awk '{print $2}' | grep -vx 'hxp_syscall3' || true)"
    if [ -n "$BAD_SYMS" ]; then
        echo "Error: Freestanding violation! Unexpected undefined symbols:"
        echo "$BAD_SYMS"
        exit 1
    fi
    ld -m elf_i386 -T "$REPO_ROOT/apps/hxp.ld" "$TMP_DIR/hxp_crt.o" "$TMP_DIR/app.o" -o "$OUT"
else
    echo "Error: Unsupported source extension '.$EXT' (expected .bas or .asm)"
    exit 1
fi

SIZE="$(stat -c%s "$OUT")"
if [ "$SIZE" -gt 16384 ]; then
    echo "Warning: $OUT is $SIZE bytes (exceeds 16,384 B HouseFS file limit)"
    exit 1
fi

echo "Built $OUT ($SIZE bytes) cleanly."
