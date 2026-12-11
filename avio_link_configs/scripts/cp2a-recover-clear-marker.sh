#!/bin/sh
# Copy to the root of a FAT USB stick as cp2a-recover.sh and (re)insert it into the dongle's USB-A port
# while it is stuck in the rescue initramfs. usb-recover runs it as root: it removes the boot marker so
# the next boot switches into the jffs2 rootfs again, then reboots.
# The rescue init has mounted the rootfs at /mnt/root (it stays mounted when the marker was the reason).
D=$(dirname "$0")
M=/mnt/root/etc/avio-link/boot-pending
{
    echo "cp2a-recover: marker before: $(ls "$M" 2>&1)"
    if ! [ -d /mnt/root/etc ]; then
        for n in /sys/class/mtd/mtd[0-9]*; do
            [ "$(cat $n/name 2>/dev/null)" = rootfs ] && mount -t jffs2 /dev/mtdblock${n##*mtd} /mnt/root
        done
    fi
    rm -f "$M"
    sync
    echo "cp2a-recover: marker after: $(ls "$M" 2>&1)"
} > "$D/cp2a-recover-clear.log" 2>&1
sync
# Builtins only after this point matter little (the rootfs is not being written); reboot, sysrq as fallback.
reboot -f 2>/dev/null || { echo s > /proc/sysrq-trigger; echo u > /proc/sysrq-trigger; echo b > /proc/sysrq-trigger; }
