#!/bin/sh
# Device-side flasher, shipped inside the update package and run from RAM (/ is on the partition
# that gets replaced, so everything it needs lives in $D, with its own busybox and libc).
#
#   sh flash.sh check                              read-only: verify the files and the device
#   sh flash.sh verify                             read back the partitions of the package, compare
#   CONFIRM=FLASH-UPDATE sh flash.sh flash        write, verify each partition, reboot
#   CONFIRM=FLASH-UPDATE NOREBOOT=1 sh flash.sh flash
#   ONLY=rootfs ...                                write only the rootfs even if the package has a kernel
#
# manifest (shell syntax): VERSION, BOARD, COMPONENTS ("rootfs" or "kernel rootfs") and, with a
# kernel, UBOOT_CODE_SHA256. The kernel component is uboot.bin (mtd0) AND kernel.bin (mtd1):
# the first boot converts the staged kernel blocks, which needs the wiped environment block and
# the catalogue in mtd0. They are never flashed separately. Write order: rootfs, kernel, U-Boot last.
# The signed U-Boot code must be the one that is already running: check compares them.
#
# Power must stay on until FLASH-VERIFIED, and for the whole first boot after a kernel update.
# Recovery if the dongle does not boot: SPI clip + flashrom with the backups of the three partitions.
D=${D:-/tmp/cp2a-update}
LD=
for f in "$D"/flash/lib/ld-linux*; do LD=$f; done
bb() { "$LD" --library-path "$D/flash/lib" "$D/flash/bin/busybox" "$@"; }
say() { echo "[flash] $*"; }
die() { say "ABORT: $*"; exit 1; }

[ -n "$LD" ] || die "no dynamic loader in $D/flash/lib"
[ -r "$D/manifest" ] || die "missing manifest"
. "$D/manifest"
[ "$BOARD" = cp2a ] || die "package is for board '$BOARD'"

# name:mtd:size-hex:file
case "$COMPONENTS" in
    rootfs) PARTS="rootfs:2:00c80000:rootfs.jffs2" ;;
    "kernel rootfs") PARTS="rootfs:2:00c80000:rootfs.jffs2 kernel:1:00340000:kernel.bin uboot:0:00040000:uboot.bin" ;;
    *) die "unknown COMPONENTS '$COMPONENTS'" ;;
esac
case "$ONLY" in
    '') ;;
    rootfs) PARTS="rootfs:2:00c80000:rootfs.jffs2" ;;
    *) die "ONLY must be empty or rootfs" ;;
esac

want_sum() { bb grep " $1\$" "$D/SHA256SUMS" | bb cut -d' ' -f1; }
sum_of() { s=$(bb sha256sum "$1"); echo "${s%% *}"; }

# Hash of the signed U-Boot code: 0..0x2d000 without 0x8f8..0x916 (the catalogue entry U-Boot
# rewrites itself); the same ranges as post-image.sh. $1 = file or device.
uboot_code_sum() {
    bb dd if="$1" of="$D/code.tmp" bs=4096 count=45 2>/dev/null || return 1
    s=$( { bb dd if="$D/code.tmp" bs=2296 count=1 2>/dev/null; bb tail -c +2328 "$D/code.tmp"; } | bb sha256sum )
    bb rm -f "$D/code.tmp"
    echo "${s%% *}"
}

check() {
    [ -r "$D/SHA256SUMS" ] || die 'missing SHA256SUMS'
    for p in $PARTS; do
        IFS=: read -r name n size file <<EOF
$p
EOF
        have=$(sum_of "$D/$file"); want=$(want_sum "$file")
        [ -n "$want" ] && [ "$have" = "$want" ] || die "$file sha256 mismatch ($have)"
        bytes=$(bb wc -c < "$D/$file")
        [ "$bytes" = "$((0x$size))" ] || die "$file is $bytes bytes, partition is 0x$size"
        line=$(bb grep "^mtd$n:" /proc/mtd) || die "no mtd$n"
        [ "${line#mtd$n: $size 00010000}" != "$line" ] || die "unexpected mtd$n geometry: $line"
        [ -b /dev/mtdblock$n ] && [ -c /dev/mtd$n ] || die "missing /dev/mtd$n or /dev/mtdblock$n"
    done
    bb grep -q 'root=/dev/mtdblock2 rootfstype=jffs2' /proc/cmdline || die 'unexpected kernel cmdline'
    [ "$(bb cat /proc/sys/kernel/sysrq)" != 0 ] || die 'sysrq disabled, cannot reboot from RAM'
    free=$(bb grep '^MemAvailable:' /proc/meminfo | bb tr -s ' ' | bb cut -d' ' -f2)
    [ -z "$free" ] || [ "$free" -gt 20000 ] || die "only ${free} kB RAM available"
    case "$PARTS" in
        *uboot*)
            [ -n "$UBOOT_CODE_SHA256" ] || die 'kernel package without UBOOT_CODE_SHA256'
            running=$(uboot_code_sum /dev/mtd0) || die 'cannot read mtd0'
            [ "$running" = "$UBOOT_CODE_SHA256" ] || die "running U-Boot code differs from the package ($running)"
            say 'U-Boot code of the package equals the running one'
            ;;
    esac
    say "CHECK-OK: $VERSION ($COMPONENTS${ONLY:+, only $ONLY}), files and mtd geometry match"
}

readback() { # n file -> 0 when the partition equals the file
    got=$(bb dd if=/dev/mtd$1 bs=64k 2>/dev/null | bb sha256sum); got=${got%% *}
    [ "$got" = "$(want_sum "$2")" ]
}

verify() {
    ok=1
    for p in $PARTS; do
        IFS=: read -r name n size file <<EOF
$p
EOF
        if readback "$n" "$file"; then say "$name: readback matches"; else say "$name: readback DIFFERS"; ok=0; fi
    done
    [ $ok = 1 ]
}

reboot_ram() {
    # Shell builtins only: / may already be replaced.
    echo s > /proc/sysrq-trigger
    echo u > /proc/sysrq-trigger
    echo b > /proc/sysrq-trigger
}

write_part() { # name n file
    say "writing $1 (mtdblock$2); do not power off"
    bb dd if="$D/$3" of=/dev/mtdblock$2 bs=64k || die "WRITE of $1 FAILED: do NOT reboot; retry flash"
    bb sync
    readback "$2" "$3" || die "VERIFY of $1 FAILED: do NOT reboot; retry flash"
    say "$1 verified"
}

flash() {
    [ "$CONFIRM" = FLASH-UPDATE ] || die 'set CONFIRM=FLASH-UPDATE'
    check
    bb mount -o remount,ro / || die 'cannot remount / read-only; nothing written'
    bb sync
    for p in $PARTS; do
        IFS=: read -r name n size file <<EOF
$p
EOF
        write_part "$name" "$n" "$file"
    done
    verify || die 'final readback differs: do NOT reboot, retry flash'
    say "FLASH-VERIFIED: $VERSION ($COMPONENTS${ONLY:+, only $ONLY}) read back identical to the package"
    [ -n "$NOREBOOT" ] && { say 'NOREBOOT set; reboot with sysrq b'; exit 0; }
    say 'rebooting in 3s; keep power on for the whole first boot'
    bb sleep 3
    reboot_ram
}

case "$1" in
    check) check ;;
    verify) verify ;;
    flash)
        if [ -z "$DETACHED" ]; then
            # Survive SSH drops: a killed dd mid-write would corrupt a partition.
            DETACHED=1 CONFIRM=$CONFIRM NOREBOOT=$NOREBOOT ONLY=$ONLY bb setsid sh "$0" flash > "$D/flash.log" 2>&1 < /dev/null &
            say "started detached; follow with: cat $D/flash.log"
            exit 0
        fi
        flash ;;
    *) say 'usage: check | verify | CONFIRM=FLASH-UPDATE flash'; exit 2 ;;
esac
