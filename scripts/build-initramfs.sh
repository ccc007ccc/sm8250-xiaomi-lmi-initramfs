#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT_DIR=${1:-"$REPO_DIR/out"}
ARCHIVE="$OUT_DIR/initramfs-sm8250-xiaomi-lmi.cpio.gz"
MANIFEST="$OUT_DIR/initramfs-sm8250-xiaomi-lmi.manifest"
BUSYBOX=${BUSYBOX:-}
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

for cmd in gzip find sort install ln mkdir mktemp rm sha256sum wc file grep; do
  need "$cmd"
done

if [ -z "$CPIO" ]; then
  if [ -x "$REPO_DIR/tools/host-cpio/cpio" ]; then
    CPIO="$REPO_DIR/tools/host-cpio/cpio"
  else
    CPIO=$(command -v cpio || true)
  fi
fi

if [ -z "$BUSYBOX" ]; then
  if [ -x "$REPO_DIR/tools/arm64-busybox/busybox" ]; then
    BUSYBOX="$REPO_DIR/tools/arm64-busybox/busybox"
  else
    BUSYBOX=$(command -v busybox || true)
  fi
fi

need "$CPIO"

if [ -z "$BUSYBOX" ] || [ ! -x "$BUSYBOX" ]; then
  cat >&2 <<'EOF'
Set BUSYBOX to an executable static arm64 busybox path, for example:
  BUSYBOX=/path/to/busybox scripts/build-initramfs.sh
EOF
  exit 1
fi

busybox_info=$(file -L "$BUSYBOX" 2>/dev/null || true)
if ! printf '%s\n' "$busybox_info" | grep -qi 'statically linked'; then
  if [ "${ALLOW_DYNAMIC_BUSYBOX:-}" != "1" ]; then
    printf 'busybox is not reported as static: %s\n' "$busybox_info" >&2
    exit 1
  fi
fi
if ! printf '%s\n' "$busybox_info" | grep -Eqi 'ARM aarch64|aarch64'; then
  if [ "${ALLOW_NON_AARCH64_BUSYBOX:-}" != "1" ]; then
    printf 'busybox is not arm64/aarch64: %s\n' "$busybox_info" >&2
    exit 1
  fi
fi

mkdir -p "$OUT_DIR"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ROOT="$STAGE/root"

mkdir -p \
  "$ROOT/bin" \
  "$ROOT/sbin" \
  "$ROOT/proc" \
  "$ROOT/sys" \
  "$ROOT/dev" \
  "$ROOT/run" \
  "$ROOT/tmp" \
  "$ROOT/mnt" \
  "$ROOT/sys/kernel/debug" \
  "$ROOT/sys/fs/pstore"

install -m 0755 "$REPO_DIR/init" "$ROOT/init"
install -m 0755 "$BUSYBOX" "$ROOT/bin/busybox"

for applet in sh mount umount cat echo uname sleep dmesg ls mkdir mknod grep sed awk ps cut head tail printf sync tr date blkid findfs readlink realpath stat df mountpoint setsid cttyhack switch_root chroot losetup reboot poweroff halt true false; do
  ln -sf busybox "$ROOT/bin/$applet"
done

mknod -m 600 "$ROOT/dev/console" c 5 1 2>/dev/null || true
mknod -m 666 "$ROOT/dev/null" c 1 3 2>/dev/null || true

(
  cd "$ROOT"
  find . -print0 | LC_ALL=C sort -z | "$CPIO" --null -o --format=newc --owner=0:0 2>"$OUT_DIR/cpio.log" | gzip -9 >"$ARCHIVE"
)

{
  printf 'artifact=%s\n' "$ARCHIVE"
  printf 'busybox=%s\n' "$BUSYBOX"
  printf 'busybox_file=%s\n' "$busybox_info"
  printf 'cpio=%s\n' "$CPIO"
  printf 'archive_sha256='
  sha256sum "$ARCHIVE" | cut -d' ' -f1
  printf 'archive_size='
  wc -c <"$ARCHIVE"
} >"$MANIFEST"

printf 'built %s\n' "$ARCHIVE"
cat "$MANIFEST"
