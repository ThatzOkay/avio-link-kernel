#!/bin/bash
# Builds just the kernel for BOARD_NAME (via ${BOARD_NAME}-kernel_defconfig) and packages what an
# image needs as a tarball: zImage, the device trees and the modules under lib/modules.
# The image's post-build/post-image scripts install it, so the image build doesn't compile a kernel.
set -euo pipefail

: "${BOARD_NAME:?BOARD_NAME must be set}"
BR_DIR=/app/buildroot

make -C "$BR_DIR" BR2_EXTERNAL=../avio_link_configs/ O="output/${BOARD_NAME}-kernel" "${BOARD_NAME}-kernel_defconfig"
make -C "$BR_DIR" BR2_EXTERNAL=../avio_link_configs/ O="output/${BOARD_NAME}-kernel"

PKG=$(mktemp -d)
cp "$OUT_DIR"/images/zImage "$PKG/"
cp "$OUT_DIR"/images/*.dtb "$PKG/"
# Modules were installed into the rootfs target dir by the kernel package
cp -a "$OUT_DIR/target/lib/modules" "$PKG/modules"
find "$PKG/modules" -type l -name build -delete -o -type l -name source -delete

mkdir -p /app/images
tar czf "/app/images/kernel-${BOARD_NAME}.tar.gz" -C "$PKG" .
rm -rf "$PKG"
