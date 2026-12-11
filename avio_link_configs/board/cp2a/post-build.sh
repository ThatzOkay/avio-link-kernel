#!/bin/bash
# Installs the local-only files (not in git, board/cp2a/vendor/) and checks that the image can boot.
# A dongle that does not boot has to be reflashed with the SPI clip, so everything that would only show
# up as "nothing happens" at boot fails the build here instead.
#
# vendor/ holds, copied from a working dongle or the Carlinkit firmware:
#   lib/firmware/bcm/{BCM4358A3.hcd,fw_bcm4358_ag_apsta.bin,nvram_4358.txt,nvram_4358_1_ant.txt}
#   root/.ssh/authorized_keys     the public key(s) that may log in (dropbear runs key-only)
set -euo pipefail

TARGET_DIR="$1"
VENDOR="$(dirname "$0")/vendor"
fail() { echo "post-build: $*" >&2; exit 1; }

required=(
    lib/firmware/bcm/BCM4358A3.hcd
    lib/firmware/bcm/fw_bcm4358_ag_apsta.bin
    lib/firmware/bcm/nvram_4358.txt
    lib/firmware/bcm/nvram_4358_1_ant.txt
    root/.ssh/authorized_keys
)
for f in "${required[@]}"; do
    [ -f "$VENDOR/$f" ] || fail "missing $VENDOR/$f (the dongle would not work without it)"
done
grep -q '^ssh-' "$VENDOR/root/.ssh/authorized_keys" || fail "$VENDOR/root/.ssh/authorized_keys has no public key"

install -d "$TARGET_DIR/lib/firmware/bcm"
install -m 0644 "$VENDOR"/lib/firmware/bcm/* "$TARGET_DIR/lib/firmware/bcm/"
install -d -m 0700 "$TARGET_DIR/root/.ssh"
install -m 0600 "$VENDOR/root/.ssh/authorized_keys" "$TARGET_DIR/root/.ssh/authorized_keys"

# Scripts that init runs or sources must be executable and start with a shebang (the overlay once
# lost its exec bits and the dongle booted into nothing).
for f in rcS supervise ledstatus avio-usb.sh net-lib.sh; do
    [ -f "$TARGET_DIR/etc/init.d/$f" ] || fail "etc/init.d/$f missing"
    chmod 0755 "$TARGET_DIR/etc/init.d/$f"
done
for f in rcS supervise ledstatus; do
    head -1 "$TARGET_DIR/etc/init.d/$f" | grep -q '^#!/bin/sh' || fail "etc/init.d/$f has no #!/bin/sh"
done

# Every command the boot scripts and inittab call must exist in the image.
for c in sh init getty ifconfig ip hostname mount umount mkdir chmod chown touch rm cp ln cat grep \
         killall setsid sleep timeout udhcpd dmesg sync uname modprobe rmmod reboot dropbear hostapd \
         hciconfig hcitool brcm_patchram_plus ledd avio-bridge dbus-uuidgen dbus-daemon; do
    found=
    for d in bin sbin usr/bin usr/sbin usr/libexec; do
        [ -e "$TARGET_DIR/$d/$c" ] && { found=1; break; }
    done
    [ -n "$found" ] || fail "command '$c' used at boot is missing from the image"
done
[ -e "$TARGET_DIR/etc/shells" ] && grep -q '^/bin/sh$' "$TARGET_DIR/etc/shells" || fail "/bin/sh is not in /etc/shells (dropbear would reject root)"
