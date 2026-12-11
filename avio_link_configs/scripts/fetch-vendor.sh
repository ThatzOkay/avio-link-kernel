#!/bin/bash
# Downloads the Broadcom BCM4358 firmware (Bluetooth patch, Wi-Fi firmware, nvram) into board/cp2a/vendor/
# from the public Carlinkit driver pack in ludwig-v's reverse-engineering repository, pinned to one commit
# and checked against sha256 sums. These are the vendor's own files (Broadcom/Carlinkit); they are only
# fetched at build time, they are not in this repository. Needs curl, tar and sha256sum.
#
# BCM4358A3.hcd and fw_bcm4358_ag_apsta.bin are byte-identical to the ones on a stock dongle (compared
# 2026-12-12). The pack's nvram files differ from the stock dongle's own, so Wi-Fi with them is untested.
set -euo pipefail

REPO_COMMIT=b437135316275a5d3c375bdd1ceac2a6bcf1315b
PACK_URL="https://raw.githubusercontent.com/ludwig-v/wireless-carplay-dongle-reverse-engineering/$REPO_COMMIT/Custom_Firmware/Scripts/Wifi_Drivers_Broadcom_4358_LGX4358/bcm4358_rootfs.tar.gz"
PACK_SHA256=2d0a023850006636545c00f56480a3605ae2b53f2a1b131fb7c0eaa760cf6a1a

DEST="${VENDOR_DIR:-$(cd "$(dirname "$0")/.." && pwd)/board/cp2a/vendor}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

curl -fsSL -o "$WORK/pack.tar.gz" "$PACK_URL"
echo "$PACK_SHA256  $WORK/pack.tar.gz" | sha256sum -c - >/dev/null || { echo "fetch-vendor: driver pack sha256 mismatch" >&2; exit 1; }
tar -xzf "$WORK/pack.tar.gz" -C "$WORK" \
    lib/firmware/bcm/BCM4358A3.hcd lib/firmware/bcm/fw_bcm4358_ag_apsta.bin \
    lib/firmware/bcm/nvram_4358.txt lib/firmware/bcm/nvram_4358_1_ant.txt
install -d "$DEST/lib/firmware/bcm"
for f in BCM4358A3.hcd fw_bcm4358_ag_apsta.bin nvram_4358.txt nvram_4358_1_ant.txt; do
    install -m 0644 "$WORK/lib/firmware/bcm/$f" "$DEST/lib/firmware/bcm/$f"
done
echo "fetch-vendor: firmware installed in $DEST/lib/firmware/bcm"
