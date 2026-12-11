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
# Needs python3 with lzo (python3-lzo) and openssl. The image tools are in scripts/image-tools; the base image
# (carlinkit-base-pre-rootfs.bin, the vendor U-Boot and catalogue) is downloaded from ludwig-v's public
# repository at a pinned commit and sha256-checked, unless BASE points at a copy.
# Also writes the whole flash image, images/kernel-cp2a/cp2a-full-16M.bin (for an SPI programmer or a release).
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TOOLS="$(cd "$(dirname "$0")" && pwd)/image-tools"
OUT="$REPO/images/kernel-cp2a"
CONSOLE="${CONSOLE:-vendor}"
BASE_COMMIT=b437135316275a5d3c375bdd1ceac2a6bcf1315b
BASE_SHA256=0e5e39d0e8eb385015770accf4390e9e5636dfe72084b82491ad5df42190f277
BASE="${BASE:-$REPO/images/cache/carlinkit-base-pre-rootfs.bin}"

if [ ! -f "$BASE" ]; then
    mkdir -p "$(dirname "$BASE")"
    curl -fsSL -o "$BASE" "https://raw.githubusercontent.com/ludwig-v/wireless-carplay-dongle-reverse-engineering/$BASE_COMMIT/Kernel/tools/carlinkit-base-pre-rootfs.bin"
fi
echo "$BASE_SHA256  $BASE" | sha256sum -c - >/dev/null || { echo "base image $BASE has the wrong sha256" >&2; exit 1; }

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
cp "$WORK/image.bin" "$OUT/cp2a-full-16M.bin"
head -c $((0x40000)) "$WORK/image.bin" > "$OUT/uboot.bin"
dd if="$WORK/image.bin" of="$OUT/kernel.bin" bs=$((0x10000)) skip=4 count=$((0x340000 / 0x10000)) status=none
ls -l "$OUT"
sha256sum "$OUT"/*.bin
