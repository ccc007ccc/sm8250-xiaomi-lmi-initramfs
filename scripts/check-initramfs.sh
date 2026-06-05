#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ARCHIVE=${1:-"$REPO_DIR/out/initramfs-sm8250-xiaomi-lmi.cpio.gz"}
BANNER='LMI_MAINLINE M3n-ubuntu-acm'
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

ARCHIVE_LIST="$TMP/archive.list"
gzip -dc "$ARCHIVE" | "$CPIO" -t --quiet >"$ARCHIVE_LIST"

archive_has() {
  grep -Fxq "$1" "$ARCHIVE_LIST" || grep -Fxq "./$1" "$ARCHIVE_LIST"
}

extract_archive_paths() {
  (
    cd "$TMP"
    gzip -dc "$ARCHIVE" | "$CPIO" -id --quiet "$@"
  )
}

extract_archive_paths init bin/busybox bin/sh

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

camera_helpers=0
for rel in bin/lmi-camera bin/lmi-isp bin/lmi-uvc-gadget bin/lmi-venus-enc; do
  if archive_has "$rel"; then
    camera_helpers=$((camera_helpers + 1))
  fi
done

if archive_has bin/lmi-camera-web-preview.py; then
  printf 'archive still contains removed production Python camera helper: bin/lmi-camera-web-preview.py\n' >&2
  exit 1
fi

if grep -Fq '/usr/bin/python3' "$REPO_DIR/init" || grep -Fq 'lmi-camera-web-preview.py' "$REPO_DIR/init"; then
  printf 'init still references Python production camera path\n' >&2
  exit 1
fi

if [ "$camera_helpers" -ne 0 ] && [ "$camera_helpers" -ne 4 ]; then
  printf 'archive has an incomplete UVC helper set: %s/4 files present\n' "$camera_helpers" >&2
  exit 1
fi

if [ "$camera_helpers" -eq 4 ]; then
  extract_archive_paths bin/lmi-camera bin/lmi-isp bin/lmi-uvc-gadget bin/lmi-venus-enc
  for rel in bin/lmi-camera bin/lmi-isp bin/lmi-uvc-gadget bin/lmi-venus-enc; do
    if [ ! -x "$TMP/$rel" ]; then
      printf 'archive /%s is missing or not executable while packaged for UVC demand-start\n' "$rel" >&2
      exit 1
    fi
  done
fi

printf 'initramfs check passed\n'
printf 'archive=%s\n' "$ARCHIVE"
printf 'size=%s\n' "$size"
printf 'sha256='
sha256sum "$ARCHIVE" | cut -d' ' -f1
