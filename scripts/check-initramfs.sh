#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ARCHIVE=${1:-"$REPO_DIR/out/initramfs-sm8250-xiaomi-lmi.cpio.gz"}
BANNER='sm8250-xiaomi-lmi mainline initramfs reached'
CPIO=${CPIO:-}

need() {
  if printf '%s' "$1" | grep -q /; then
    [ -x "$1" ] && return 0
  elif command -v "$1" >/dev/null 2>&1; then
    return 0
  fi
  printf 'missing required command: %s\n' "$1" >&2
  exit 1
}

for cmd in gzip grep mktemp rm wc sha256sum file; do
  need "$cmd"
done

if [ -z "$CPIO" ]; then
  if [ -x "$REPO_DIR/tools/host-cpio/cpio" ]; then
    CPIO="$REPO_DIR/tools/host-cpio/cpio"
  else
    CPIO=$(command -v cpio || true)
  fi
fi
need "$CPIO"

if [ ! -x "$REPO_DIR/init" ]; then
  printf 'init is not executable: %s\n' "$REPO_DIR/init" >&2
  exit 1
fi

if ! grep -Fq "$BANNER" "$REPO_DIR/init"; then
  printf 'init is missing banner: %s\n' "$BANNER" >&2
  exit 1
fi

if [ ! -f "$ARCHIVE" ]; then
  printf 'archive does not exist: %s\n' "$ARCHIVE" >&2
  exit 1
fi

size=$(wc -c <"$ARCHIVE")
if [ "$size" -lt 4096 ]; then
  printf 'archive is unexpectedly small: %s bytes\n' "$size" >&2
  exit 1
fi

if [ "$size" -gt $((64 * 1024 * 1024)) ]; then
  printf 'archive is too large for M2 baseline: %s bytes\n' "$size" >&2
  exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

(
  cd "$TMP"
  gzip -dc "$ARCHIVE" | "$CPIO" -id --quiet
)

if [ ! -x "$TMP/init" ]; then
  printf 'archive /init is missing or not executable\n' >&2
  exit 1
fi

if ! grep -Fq "$BANNER" "$TMP/init"; then
  printf 'archive /init is missing banner\n' >&2
  exit 1
fi

if [ ! -x "$TMP/bin/busybox" ]; then
  printf 'archive /bin/busybox is missing or not executable\n' >&2
  exit 1
fi

busybox_info=$(file -L "$TMP/bin/busybox" 2>/dev/null || true)
if ! printf '%s\n' "$busybox_info" | grep -qi 'statically linked'; then
  printf 'archive /bin/busybox is not static: %s\n' "$busybox_info" >&2
  exit 1
fi
if ! printf '%s\n' "$busybox_info" | grep -Eqi 'ARM aarch64|aarch64'; then
  printf 'archive /bin/busybox is not arm64/aarch64: %s\n' "$busybox_info" >&2
  exit 1
fi

if [ ! -e "$TMP/bin/sh" ]; then
  printf 'archive /bin/sh is missing\n' >&2
  exit 1
fi

printf 'initramfs check passed\n'
printf 'archive=%s\n' "$ARCHIVE"
printf 'size=%s\n' "$size"
printf 'sha256='
sha256sum "$ARCHIVE" | cut -d' ' -f1
