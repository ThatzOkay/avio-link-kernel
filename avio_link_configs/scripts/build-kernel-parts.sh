#!/bin/bash
# Host-side: builds the kernel component of an update package with the known-working Carlinkit
# image tools (kernel-work/image/build_image.py, not reimplemented here). Takes zImage, the DTB and
# the rootfs from the last Buildroot build (docker volume), and writes
#   images/kernel-cp2a/uboot.bin   (mtd0: signed 2021 U-Boot + catalogue + environment with our DTB)
#   images/kernel-cp2a/kernel.bin  (mtd1: kernel staging blocks + remainder)
# They must be flashed TOGETHER (never one of them alone): the first boot after a flash converts the
# staged kernel blocks, which needs the wiped environment block and the catalogue in mtd0.
# Run docker compose run cp2a first, then this, then re-run it to repack (post-image picks the parts up).
#
# Needs python3 with lzo, and openssl. CARLINKIT_DIR points at the checkout with cp2a-re and kernel-work.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
CARLINKIT_DIR="${CARLINKIT_DIR:-$HOME/Projects/ReverseEngineering/Carlinkit}"
BASE="${BASE:-$CARLINKIT_DIR/cp2a-re/Kernel/tools/carlinkit-base-pre-rootfs.bin}"
TOOLS="$CARLINKIT_DIR/kernel-work/image"
OUT="$REPO/images/kernel-cp2a"
CONSOLE="${CONSOLE:-vendor}"

for f in "$BASE" "$TOOLS/build_image.py"; do
    [ -f "$f" ] || { echo "missing $f (set CARLINKIT_DIR)" >&2; exit 1; }
done

WORK="$(mktemp -d -p "$REPO/images" .kernel-parts.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

cd "$REPO"
for f in zImage imx6ull-avio-link-u2aw.dtb rootfs.jffs2; do
    docker compose run --rm -T bash bash -c "cat output/cp2a/images/$f" 2>/dev/null > "$WORK/$f"
    [ -s "$WORK/$f" ] || { echo "could not read $f from the build output" >&2; exit 1; }
done

(cd "$TOOLS" && python3 build_image.py --base "$BASE" --zimage "$WORK/zImage" --dtb "$WORK/imx6ull-avio-link-u2aw.dtb" \
    --rootfs "$WORK/rootfs.jffs2" --console "$CONSOLE" --out "$WORK/image.bin")
(cd "$TOOLS" && python3 - "$WORK/image.bin" <<'PY'
import sys, carlinkit_image as c
img = open(sys.argv[1], "rb").read()
c.main(sys.argv[1])
c.check_layout(img)
PY
)

mkdir -p "$OUT"
head -c $((0x40000)) "$WORK/image.bin" > "$OUT/uboot.bin"
dd if="$WORK/image.bin" of="$OUT/kernel.bin" bs=$((0x10000)) skip=4 count=$((0x340000 / 0x10000)) status=none
ls -l "$OUT"
sha256sum "$OUT"/*.bin
