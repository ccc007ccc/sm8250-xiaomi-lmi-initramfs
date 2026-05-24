#!/usr/bin/env bash
set -euo pipefail

MARKER_PATH=${MARKER_PATH:-lmi/next-root}
PERSIST_PART=${PERSIST_PART:-}

usage() {
  cat >&2 <<EOF
usage: $0 <LABEL=name|PARTLABEL=name|UUID=uuid|PARTUUID=uuid|/dev/block|menu-index>
       $0 --clear

Examples:
  $0 LABEL=fedora-rootfs
  $0 LABEL=ubuntu-rootfs
  $0 /dev/sda35
  $0 2
EOF
}

if [ $# -ne 1 ]; then
  usage
  exit 2
fi

TOKEN=$1

if [ "$(id -u)" -ne 0 ]; then
  exec sudo -E "$0" "$@"
fi

ensure_block_node() {
  name=$1
  [ -e "/dev/$name" ] && return 0
  [ -r "/sys/class/block/$name/dev" ] || return 1
  majmin=$(cat "/sys/class/block/$name/dev")
  maj=${majmin%:*}
  min=${majmin#*:}
  mknod "/dev/$name" b "$maj" "$min" 2>/dev/null || true
  [ -e "/dev/$name" ]
}

find_persist_part() {
  if [ -n "$PERSIST_PART" ]; then
    printf '%s\n' "$PERSIST_PART"
    return 0
  fi

  for uevent in /sys/class/block/*/uevent; do
    [ -r "$uevent" ] || continue
    grep -q '^PARTNAME=persist$' "$uevent" || continue
    name=${uevent%/uevent}
    name=${name##*/}
    ensure_block_node "$name" || return 1
    printf '/dev/%s\n' "$name"
    return 0
  done

  return 1
}

PERSIST_PART=$(find_persist_part) || {
  printf 'persist partition not found; set PERSIST_PART=/dev/...\n' >&2
  exit 1
}

[ -b "$PERSIST_PART" ] || {
  printf 'persist partition is not a block device: %s\n' "$PERSIST_PART" >&2
  exit 1
}

MNT=$(mktemp -d)
cleanup() {
  set +e
  umount "$MNT" 2>/dev/null
  rmdir "$MNT" 2>/dev/null
}
trap cleanup EXIT

mount -t ext4 -o rw,noatime "$PERSIST_PART" "$MNT"

if [ "$TOKEN" = --clear ]; then
  rm -f "$MNT/$MARKER_PATH"
  sync
  printf 'cleared=%s:%s\n' "$PERSIST_PART" "$MARKER_PATH"
  exit 0
fi

case "$TOKEN" in
  LABEL=*|UUID=*|PARTUUID=*|PARTLABEL=*|/dev/*|[0-9]*) ;;
  *)
    printf 'unsupported next-root token: %s\n' "$TOKEN" >&2
    usage
    exit 2
    ;;
esac

mkdir -p "$MNT/${MARKER_PATH%/*}"
printf '%s\n' "$TOKEN" > "$MNT/$MARKER_PATH"
sync
printf 'next_root=%s marker=%s:%s\n' "$TOKEN" "$PERSIST_PART" "$MARKER_PATH"
