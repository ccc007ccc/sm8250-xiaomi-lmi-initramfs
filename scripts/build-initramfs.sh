#!/usr/bin/env bash
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT_DIR=${1:-"$REPO_DIR/out"}
ARCHIVE="$OUT_DIR/initramfs-sm8250-xiaomi-lmi.cpio.gz"
MANIFEST="$OUT_DIR/initramfs-sm8250-xiaomi-lmi.manifest"
BUSYBOX=${BUSYBOX:-}
CPIO=${CPIO:-}
FIRMWARE_SRC_DIR=${FIRMWARE_SRC_DIR:-"$REPO_DIR/local/firmware"}
BTMGMT_HELPER=${BTMGMT_HELPER:-}
BTMGMT_CC=${BTMGMT_CC:-}
KEYWAIT_HELPER=${KEYWAIT_HELPER:-}
KEYWAIT_CC=${KEYWAIT_CC:-}
BLKID_HELPER=${BLKID_HELPER:-}
BLKID_CC=${BLKID_CC:-}
REBOOT_HELPER=${REBOOT_HELPER:-}
REBOOT_CC=${REBOOT_CC:-}
LMI_CAMERA_UVC=${LMI_CAMERA_UVC:-auto}
LMI_KERNEL_REPO=${LMI_KERNEL_REPO:-"$REPO_DIR/../linux-sm8250-xiaomi-lmi"}
LMI_CAMERA_RUNTIME=${LMI_CAMERA_RUNTIME:-}
LMI_CAMERA_CARGO=${LMI_CAMERA_CARGO:-cargo}
LMI_CAMERA_RUST_TARGET=${LMI_CAMERA_RUST_TARGET:-aarch64-unknown-linux-musl}
LMI_CAMERA_RUST_LINKER=${LMI_CAMERA_RUST_LINKER:-}
LMI_CAMERA_ISP=${LMI_CAMERA_ISP:-}
LMI_CAMERA_UVC_GADGET=${LMI_CAMERA_UVC_GADGET:-}
LMI_CAMERA_VENUS_ENC=${LMI_CAMERA_VENUS_ENC:-}
LMI_CAMERA_CC=${LMI_CAMERA_CC:-}
LMI_CAMERA_RUNTIME_RESOLVED=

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

find_aarch64_cc() {
  if command -v aarch64-linux-android35-clang >/dev/null 2>&1; then
    command -v aarch64-linux-android35-clang
  elif [ -x /home/ccc007/Android/android-ndk-r27d/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android35-clang ]; then
    printf '%s\n' /home/ccc007/Android/android-ndk-r27d/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android35-clang
  elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
    command -v aarch64-linux-gnu-gcc
  fi
}

if [ -z "$BTMGMT_HELPER" ]; then
  [ -n "$BTMGMT_CC" ] || BTMGMT_CC=$(find_aarch64_cc || true)
  [ -n "$BTMGMT_CC" ] || {
    printf 'missing aarch64 compiler for lmi-btmgmt-public-addr; set BTMGMT_CC or BTMGMT_HELPER\n' >&2
    exit 1
  }
else
  need "$BTMGMT_HELPER"
fi

if [ -z "$KEYWAIT_HELPER" ]; then
  [ -n "$KEYWAIT_CC" ] || KEYWAIT_CC=${BTMGMT_CC:-}
  [ -n "$KEYWAIT_CC" ] || KEYWAIT_CC=$(find_aarch64_cc || true)
  [ -n "$KEYWAIT_CC" ] || {
    printf 'missing aarch64 compiler for lmi-key-wait; set KEYWAIT_CC or KEYWAIT_HELPER\n' >&2
    exit 1
  }
else
  need "$KEYWAIT_HELPER"
fi

if [ -z "$BLKID_HELPER" ]; then
  [ -n "$BLKID_CC" ] || BLKID_CC=${KEYWAIT_CC:-${BTMGMT_CC:-}}
  [ -n "$BLKID_CC" ] || BLKID_CC=$(find_aarch64_cc || true)
  [ -n "$BLKID_CC" ] || {
    printf 'missing aarch64 compiler for lmi-blkid; set BLKID_CC or BLKID_HELPER\n' >&2
    exit 1
  }
else
  need "$BLKID_HELPER"
fi

if [ -z "$REBOOT_HELPER" ]; then
  [ -n "$REBOOT_CC" ] || REBOOT_CC=${BLKID_CC:-${KEYWAIT_CC:-${BTMGMT_CC:-}}}
  [ -n "$REBOOT_CC" ] || REBOOT_CC=$(find_aarch64_cc || true)
  [ -n "$REBOOT_CC" ] || {
    printf 'missing aarch64 compiler for lmi-reboot-mode; set REBOOT_CC or REBOOT_HELPER\n' >&2
    exit 1
  }
else
  need "$REBOOT_HELPER"
fi

case "$LMI_CAMERA_UVC" in
  1|yes|true|on|auto) ;;
  0|no|false|off) LMI_CAMERA_UVC=0 ;;
  *) printf 'invalid LMI_CAMERA_UVC=%s\n' "$LMI_CAMERA_UVC" >&2; exit 2 ;;
esac

if [ "$LMI_CAMERA_UVC" != 0 ]; then
  if [ -n "$LMI_CAMERA_RUNTIME" ]; then
    need "$LMI_CAMERA_RUNTIME"
    LMI_CAMERA_RUNTIME_RESOLVED=$LMI_CAMERA_RUNTIME
  elif [ -f "$LMI_KERNEL_REPO/lmi/camera-rs/Cargo.toml" ]; then
    need "$LMI_CAMERA_CARGO"
    LMI_CAMERA_RUNTIME_RESOLVED="$LMI_KERNEL_REPO/lmi/camera-rs/target/$LMI_CAMERA_RUST_TARGET/release/lmi-camera"
  elif [ "$LMI_CAMERA_UVC" = auto ]; then
    LMI_CAMERA_UVC=0
  else
    printf 'missing lmi camera Rust runtime: %s\n' "$LMI_KERNEL_REPO/lmi/camera-rs/Cargo.toml" >&2
    exit 1
  fi
fi

if [ "$LMI_CAMERA_UVC" != 0 ] && { [ -z "$LMI_CAMERA_ISP" ] || [ -z "$LMI_CAMERA_UVC_GADGET" ] || [ -z "$LMI_CAMERA_VENUS_ENC" ]; }; then
  [ -n "$LMI_CAMERA_CC" ] || LMI_CAMERA_CC=${REBOOT_CC:-${BLKID_CC:-${KEYWAIT_CC:-${BTMGMT_CC:-}}}}
  [ -n "$LMI_CAMERA_CC" ] || LMI_CAMERA_CC=$(find_aarch64_cc || true)
  [ -n "$LMI_CAMERA_CC" ] || {
    printf 'missing aarch64 compiler for lmi camera helpers; set LMI_CAMERA_CC or LMI_CAMERA_ISP/LMI_CAMERA_UVC_GADGET/LMI_CAMERA_VENUS_ENC\n' >&2
    exit 1
  }
fi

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
  "$ROOT/lib/firmware" \
  "$ROOT/proc" \
  "$ROOT/sys" \
  "$ROOT/dev" \
  "$ROOT/dev/input" \
  "$ROOT/run" \
  "$ROOT/tmp" \
  "$ROOT/mnt" \
  "$ROOT/sys/kernel/debug" \
  "$ROOT/sys/fs/pstore"

install -m 0755 "$REPO_DIR/init" "$ROOT/init"
install -m 0755 "$BUSYBOX" "$ROOT/bin/busybox"

for applet in sh mount umount cat echo uname sleep dmesg ls mkdir mknod grep sed awk ps cut head tail printf sync tr date blkid findfs readlink realpath stat df mountpoint setsid cttyhack switch_root chroot losetup reboot poweroff halt true false ip cp chmod; do
  ln -sf busybox "$ROOT/bin/$applet"
done

if [ -n "$BTMGMT_HELPER" ]; then
  install -m 0755 "$BTMGMT_HELPER" "$ROOT/bin/lmi-btmgmt-public-addr"
else
  "$BTMGMT_CC" -Os -static -s -o "$ROOT/bin/lmi-btmgmt-public-addr" "$REPO_DIR/tools/lmi-btmgmt-public-addr.c"
fi

if [ -n "$KEYWAIT_HELPER" ]; then
  install -m 0755 "$KEYWAIT_HELPER" "$ROOT/bin/lmi-key-wait"
else
  "$KEYWAIT_CC" -Os -static -s -o "$ROOT/bin/lmi-key-wait" "$REPO_DIR/tools/lmi-key-wait.c"
fi

if [ -n "$BLKID_HELPER" ]; then
  install -m 0755 "$BLKID_HELPER" "$ROOT/bin/lmi-blkid"
else
  "$BLKID_CC" -Os -static -s -o "$ROOT/bin/lmi-blkid" "$REPO_DIR/tools/lmi-blkid.c"
fi
ln -sf lmi-blkid "$ROOT/bin/blkid"
ln -sf lmi-blkid "$ROOT/bin/findfs"

if [ -n "$REBOOT_HELPER" ]; then
  install -m 0755 "$REBOOT_HELPER" "$ROOT/bin/lmi-reboot-mode"
else
  "$REBOOT_CC" -Os -static -s -o "$ROOT/bin/lmi-reboot-mode" "$REPO_DIR/tools/lmi-reboot-mode.c"
fi

if [ "$LMI_CAMERA_UVC" != 0 ]; then
  if [ -z "$LMI_CAMERA_RUNTIME" ]; then
    cargo_env=()
    cargo_target_env=${LMI_CAMERA_RUST_TARGET^^}
    cargo_target_env=${cargo_target_env//-/_}
    if [ -n "$LMI_CAMERA_RUST_LINKER" ]; then
      cargo_env+=("CARGO_TARGET_${cargo_target_env}_LINKER=$LMI_CAMERA_RUST_LINKER")
    elif [ "$LMI_CAMERA_RUST_TARGET" = "aarch64-unknown-linux-musl" ]; then
      cargo_env+=("CARGO_TARGET_${cargo_target_env}_LINKER=rust-lld")
    elif [ "$LMI_CAMERA_RUST_TARGET" = "aarch64-unknown-linux-gnu" ] && command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
      cargo_env+=("CARGO_TARGET_${cargo_target_env}_LINKER=$(command -v aarch64-linux-gnu-gcc)")
    fi
    env "${cargo_env[@]}" "$LMI_CAMERA_CARGO" build \
      --manifest-path "$LMI_KERNEL_REPO/lmi/camera-rs/Cargo.toml" \
      --release \
      --target "$LMI_CAMERA_RUST_TARGET"
  fi
  install -m 0755 "$LMI_CAMERA_RUNTIME_RESOLVED" "$ROOT/bin/lmi-camera"
  if [ -n "$LMI_CAMERA_ISP" ]; then
    install -m 0755 "$LMI_CAMERA_ISP" "$ROOT/bin/lmi-isp"
  else
    "$LMI_CAMERA_CC" -O2 -static -s -o "$ROOT/bin/lmi-isp" "$LMI_KERNEL_REPO/lmi/scripts/lmi-isp.c" -lm
  fi
  if [ -n "$LMI_CAMERA_UVC_GADGET" ]; then
    install -m 0755 "$LMI_CAMERA_UVC_GADGET" "$ROOT/bin/lmi-uvc-gadget"
  else
    "$LMI_CAMERA_CC" -O2 -static -s -o "$ROOT/bin/lmi-uvc-gadget" "$LMI_KERNEL_REPO/lmi/scripts/lmi-uvc-gadget.c"
  fi
  if [ -n "$LMI_CAMERA_VENUS_ENC" ]; then
    install -m 0755 "$LMI_CAMERA_VENUS_ENC" "$ROOT/bin/lmi-venus-enc"
  else
    "$LMI_CAMERA_CC" -O2 -static -s -o "$ROOT/bin/lmi-venus-enc" "$LMI_KERNEL_REPO/lmi/scripts/lmi-venus-enc.c"
  fi
fi

if [ -d "$FIRMWARE_SRC_DIR" ]; then
  (
    cd "$FIRMWARE_SRC_DIR"
    find . -type f | LC_ALL=C sort
  ) | while IFS= read -r REL; do
    REL=${REL#./}
    install -D -m 0644 "$FIRMWARE_SRC_DIR/$REL" "$ROOT/lib/firmware/$REL"
  done

  ATH11K_DIR="$ROOT/lib/firmware/ath11k/QCA6390/hw2.0"
  if [ -e "$ATH11K_DIR/amss20.bin" ] && [ ! -e "$ATH11K_DIR/amss.bin" ]; then
    install -m 0644 "$ATH11K_DIR/amss20.bin" "$ATH11K_DIR/amss.bin"
  fi
  if [ -e "$ATH11K_DIR/bdwlan.elf" ] && [ ! -e "$ATH11K_DIR/board.bin" ]; then
    install -m 0644 "$ATH11K_DIR/bdwlan.elf" "$ATH11K_DIR/board.bin"
  fi
fi

if [ "$EUID" -eq 0 ]; then
  mknod -m 600 "$ROOT/dev/console" c 5 1 2>/dev/null || true
  mknod -m 666 "$ROOT/dev/null" c 1 3 2>/dev/null || true

  (
    cd "$ROOT"
    find . -print0 | LC_ALL=C sort -z | "$CPIO" --null -o --format=newc --owner=0:0 2>"$OUT_DIR/cpio.log" | gzip -9 >"$ARCHIVE"
  )
else
  need fakeroot
  fakeroot -- sh -c '
    set -e
    mknod -m 600 "$1/dev/console" c 5 1 2>/dev/null || true
    mknod -m 666 "$1/dev/null" c 1 3 2>/dev/null || true
    cd "$1"
    find . -print0 | LC_ALL=C sort -z | "$2" --null -o --format=newc --owner=0:0 2>"$3" | gzip -9 >"$4"
  ' sh "$ROOT" "$CPIO" "$OUT_DIR/cpio.log" "$ARCHIVE"
fi

{
  printf 'artifact=%s\n' "$ARCHIVE"
  printf 'busybox=%s\n' "$BUSYBOX"
  printf 'busybox_file=%s\n' "$busybox_info"
  printf 'cpio=%s\n' "$CPIO"
  printf 'archive_sha256='
  sha256sum "$ARCHIVE" | cut -d' ' -f1
  printf 'archive_size='
  wc -c <"$ARCHIVE"
  printf 'firmware_source=%s\n' "$FIRMWARE_SRC_DIR"
  printf 'lmi_camera_uvc=%s\n' "$LMI_CAMERA_UVC"
  if [ "$LMI_CAMERA_UVC" != 0 ]; then
    for REL in bin/lmi-camera bin/lmi-isp bin/lmi-uvc-gadget bin/lmi-venus-enc; do
      printf 'camera_helper=%s %s ' "$REL" "$(wc -c <"$ROOT/$REL")"
      sha256sum "$ROOT/$REL" | cut -d' ' -f1
    done
  fi
  if [ -d "$ROOT/lib/firmware" ]; then
    (
      cd "$ROOT/lib/firmware"
      find . -type f | LC_ALL=C sort
    ) | while IFS= read -r REL; do
      REL=${REL#./}
      printf 'firmware=%s %s ' "$REL" "$(wc -c <"$ROOT/lib/firmware/$REL")"
      sha256sum "$ROOT/lib/firmware/$REL" | cut -d' ' -f1
    done
  fi
} >"$MANIFEST"

printf 'built %s\n' "$ARCHIVE"
cat "$MANIFEST"
