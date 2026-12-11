#!/bin/bash
# Builds the update package from the images Buildroot just made.
#
# COMPONENTS in the manifest:
#   rootfs  rootfs.jffs2 -> mtd2 (0xC80000). Always present; the normal update.
#   kernel  uboot.bin -> mtd0 (0x40000) AND kernel.bin -> mtd1 (0x340000), always together:
#           the DTB and mtdparts live in the 2021 U-Boot's environment, and the first boot converts
#           the kernel staging blocks (needs the wiped environment block and the catalogue in mtd0).
#           kernel.bin alone has blank first blocks and would not boot. Only added when
#           images/kernel-<board>/ holds both (scripts/build-kernel-parts.sh makes them with the
#           kernel-work image tools), so a rootfs-only package is the default. The signed U-Boot code
#           itself does not change: UBOOT_CODE_SHA256 in the manifest lets the flasher check that.
#
# Package layout (plain tar, manifest first): manifest, SHA256SUMS, rootfs.jffs2, [uboot.bin, kernel.bin],
# flash/ (flash.sh and its own busybox + libs, see build_flash_runtime)
set -euo pipefail

IMAGES_DIR="$1"
BOARD=cp2a
VERSION="${AVIO_VERSION:-dev}"
OUT_DIR="${BR2_EXTERNAL_AVIO_LINK_PATH}/../images"
KERNEL_DIR="$OUT_DIR/kernel-${BOARD}"

check_size() { # file expected
    local actual
    actual=$(stat -c %s "$1")
    if [ "$actual" -ne "$2" ]; then
        echo "$1 is $actual bytes, expected $2 (partition size): too big or not padded" >&2
        exit 1
    fi
}

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

check_size "$IMAGES_DIR/rootfs.jffs2" $((0xC80000))
cp "$IMAGES_DIR/rootfs.jffs2" "$STAGE/"
CONTENT=(rootfs.jffs2)
COMPONENTS=rootfs

if [ -f "$KERNEL_DIR/uboot.bin" ] || [ -f "$KERNEL_DIR/kernel.bin" ]; then
    if [ ! -f "$KERNEL_DIR/uboot.bin" ] || [ ! -f "$KERNEL_DIR/kernel.bin" ]; then
        echo "$KERNEL_DIR needs both uboot.bin and kernel.bin (they are flashed together)" >&2
        exit 1
    fi
    check_size "$KERNEL_DIR/uboot.bin" $((0x40000))
    check_size "$KERNEL_DIR/kernel.bin" $((0x340000))
    cp "$KERNEL_DIR/uboot.bin" "$KERNEL_DIR/kernel.bin" "$STAGE/"
    CONTENT+=(uboot.bin kernel.bin)
    COMPONENTS="kernel rootfs"
    # Code region of the signed U-Boot, without the two spots U-Boot itself rewrites (compared on
    # 2026-12-01: 29 bytes of catalogue at 0x8f8..0x916 and the ~10 KB environment payload at
    # 0x2d000..0x2f7ff): 0..0x2d000 minus 0x8f8..0x916.
    UBOOT_CODE_SHA256=$( { dd if="$KERNEL_DIR/uboot.bin" bs=1M iflag=count_bytes count=$((0x8f8)) status=none
        dd if="$KERNEL_DIR/uboot.bin" bs=1M iflag=skip_bytes,count_bytes skip=$((0x917)) count=$((0x2d000 - 0x917)) status=none
        } | sha256sum | cut -d' ' -f1)
fi

printf 'VERSION=%s\nBOARD=%s\nCOMPONENTS="%s"\n' "$VERSION" "$BOARD" "$COMPONENTS" > "$STAGE/manifest"
[ -z "${UBOOT_CODE_SHA256:-}" ] || echo "UBOOT_CODE_SHA256=$UBOOT_CODE_SHA256" >> "$STAGE/manifest"
(cd "$STAGE" && sha256sum "${CONTENT[@]}" > SHA256SUMS)

# Runtime of the device-side flasher: it runs from RAM while / is being replaced, so it carries its
# own busybox and the libraries that busybox needs, taken from this very image.
build_flash_runtime() {
    local bb="$TARGET_DIR/bin/busybox" readelf interp lib d src
    set -- "$HOST_DIR"/bin/*-readelf
    readelf="$1"
    [ -x "$readelf" ] || { echo "no readelf in $HOST_DIR/bin" >&2; exit 1; }
    mkdir -p "$STAGE/flash/bin" "$STAGE/flash/lib"
    install -m 0755 "$bb" "$STAGE/flash/bin/busybox"
    interp=$("$readelf" -l "$bb" | sed -n 's/.*Requesting program interpreter: \(.*\)\]/\1/p')
    [ -n "$interp" ] || { echo "busybox has no interpreter; the flasher expects a dynamic busybox" >&2; exit 1; }
    cp -L "$TARGET_DIR$interp" "$STAGE/flash/lib/$(basename "$interp")"
    for lib in $("$readelf" -d "$bb" | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p'); do
        src=
        for d in "$TARGET_DIR/lib" "$TARGET_DIR/usr/lib"; do
            [ -e "$d/$lib" ] && { src="$d/$lib"; break; }
        done
        [ -n "$src" ] || { echo "busybox needs $lib, not found in the target" >&2; exit 1; }
        cp -L "$src" "$STAGE/flash/lib/$lib"
    done
    install -m 0755 "$(dirname "$0")/flash.sh" "$STAGE/flash/flash.sh"
}
build_flash_runtime

mkdir -p "$OUT_DIR"
PKG="$OUT_DIR/avio-link-${BOARD}-update-${VERSION}.tar"
tar -cf "$PKG" -C "$STAGE" manifest SHA256SUMS "${CONTENT[@]}" flash
echo "Update package: $PKG ($COMPONENTS)"
