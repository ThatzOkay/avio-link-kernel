# Sourced by rcS and supervise. Never exits the caller: every step logs and
# returns a status, so one failed radio/USB step cannot take SSH down.
BOOTLOG=/tmp/boot.log
KVER=6.18.39
FWDIR=/lib/firmware/bcm
WLAN_IP=192.168.50.2

log() {
    read -r _up _ < /proc/uptime
    echo "$_up $*" >> "$BOOTLOG"
    echo "cp2a: $*" > /dev/console 2>/dev/null
}
alive() {
    [ -r "$1" ] || return 1
    read -r _pid < "$1" 2>/dev/null
    case "$_pid" in ''|*[!0-9]*) return 1 ;; esac
    [ -d "/proc/$_pid" ]
}
# GPIO1 pin -> sysfs number. 3.14 had base 0; 6.18 allocates the chip base dynamically.
gpio1_num() {
    for _c in /sys/class/gpio/gpiochip*; do
        read -r _l < "$_c/label" 2>/dev/null
        case $_l in 209c000*) read -r _b < "$_c/base"; echo $((_b + $1)); return ;; esac
    done
    echo "$1"
}
has_ip() { ifconfig "$1" 2>/dev/null | grep -q "inet addr:$2 "; }

start_ssh() {
    alive /tmp/dropbear/dropbear.pid && return 0
    mkdir -p /tmp/dropbear
    chown 0:0 /root /root/.ssh /root/.ssh/authorized_keys 2>/dev/null
    chmod 700 /root/.ssh 2>/dev/null
    chmod 600 /root/.ssh/authorized_keys 2>/dev/null
    # /etc/dropbear is a dangling symlink to /var/run/dropbear, so dropbear -R cannot
    # create its keys there and drops the connection during key exchange. Keep one
    # ed25519 host key on the jffs2 instead and hand it over explicitly.
    key=/etc/avio-link/dropbear_ed25519_host_key
    if [ ! -s "$key" ]; then
        rm -f "$key"
        dropbearkey -t ed25519 -f "$key" >/dev/null 2>&1 || key=/tmp/dropbear/host_key
        [ -s "$key" ] || dropbearkey -t ed25519 -f "$key" >/dev/null 2>&1
    fi
    if grep -q '^ssh-' /root/.ssh/authorized_keys 2>/dev/null; then
        # A key is installed: key-only login on every interface.
        dropbear -s -j -k -p 22 -p 2222 -P /tmp/dropbear/dropbear.pid -r "$key" \
            && log 'ssh: dropbear listening on 22 and 2222 (key only)' || log 'ssh: dropbear FAILED to start'
    else
        # No key yet (a fresh release image): root without a password, but only on the point-to-point
        # USB NCM link, never on the Wi-Fi AP. Waits for ncm0 (the next supervise cycle retries).
        has_ip ncm0 10.10.10.1 || return 1
        dropbear -B -j -k -p 10.10.10.1:22 -p 10.10.10.1:2222 -P /tmp/dropbear/dropbear.pid -r "$key" \
            && log 'ssh: no authorized_keys, dropbear passwordless on 10.10.10.1 only' || log 'ssh: dropbear FAILED to start'
    fi
}

start_udhcpd() { # conf pidfile
    alive "$2" && return 0
    # BusyBox udhcpd ignores the pidfile key of its config, so run it in the foreground
    # and write the pid file ourselves (same wrapper as avio_bridge); without it every
    # supervise cycle starts another copy.
    setsid sh -c 'echo $$ > "$1"; exec udhcpd -f "$2"' sh "$2" "$1" \
        < /dev/null > /dev/null 2>&1 &
}

. /etc/init.d/avio-usb.sh

# USB-A (ci_hdrc.0) is a host port. A FAT stick gets the boot log and dmesg
# copied onto it, and cp2a-recover.sh from the stick is run as root, like the
# stock U2W.sh-from-USB mechanism. Once per insertion.
usb_recovery() {
    for _m in /tmp/usb-seen-*; do
        [ -e "$_m" ] || continue
        [ -b "/dev/${_m##*/usb-seen-}" ] || rm -f "$_m"
    done
    for _dev in /dev/sd?1 /dev/sd?; do
        [ -b "$_dev" ] || continue
        _name=${_dev##*/}
        [ -e "/tmp/usb-seen-$_name" ] && continue
        touch "/tmp/usb-seen-$_name"
        mkdir -p /mnt/usb
        mount -t vfat "$_dev" /mnt/usb 2>/dev/null || { log "usb: cannot mount $_dev"; continue; }
        log "usb: stick $_dev mounted"
        cp /tmp/boot.log /mnt/usb/cp2a-boot.log 2>/dev/null
        dmesg > /mnt/usb/cp2a-dmesg.log 2>/dev/null
        if [ -f /mnt/usb/cp2a-recover.sh ]; then
            log 'usb: running cp2a-recover.sh'
            sh /mnt/usb/cp2a-recover.sh > /tmp/usb-recover.log 2>&1
            cp /tmp/usb-recover.log /mnt/usb/cp2a-recover.log 2>/dev/null
        fi
        sync
        umount /mnt/usb
        return 0
    done
}

wifi_services() {
    has_ip wlan0 "$WLAN_IP" || ifconfig wlan0 "$WLAN_IP" netmask 255.255.255.0 up || return 1
    alive /tmp/hostapd.pid || hostapd -B -P /tmp/hostapd.pid /etc/hostapd.conf || { log 'wifi: hostapd failed'; return 1; }
    start_udhcpd /etc/udhcpd.conf /tmp/udhcpd-wlan0.pid
}

wifi_up() {
    [ "$(uname -r)" = "$KVER" ] || { log 'wifi: wrong kernel for these modules'; return 1; }
    if [ -d /sys/module/brcmfmac ]; then
        killall hostapd udhcpd 2>/dev/null
        ifconfig wlan0 down 2>/dev/null
        rmmod brcmfmac_wcc brcmfmac brcmutil 2>/dev/null
    fi
    nvram=$FWDIR/nvram_4358.txt
    if [ -r "$FWDIR/4358_ant_num" ] && grep -q 1 "$FWDIR/4358_ant_num"; then
        nvram=$FWDIR/nvram_4358_1_ant.txt
    fi
    # brcmfmac asks for brcm/brcmfmac4358-sdio.{bin,txt}: expose the vendor files under
    # those names from RAM and point the firmware loader at them first.
    mkdir -p /tmp/fw/brcm
    ln -sf "$FWDIR/fw_bcm4358_ag_apsta.bin" /tmp/fw/brcm/brcmfmac4358-sdio.bin
    ln -sf "$nvram" /tmp/fw/brcm/brcmfmac4358-sdio.txt
    echo /tmp/fw > /sys/module/firmware_class/parameters/path 2>/dev/null
    timeout 30 modprobe brcmfmac-wcc || { log 'wifi: modprobe brcmfmac-wcc failed'; return 1; }
    for _n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        [ -e /sys/class/net/wlan0 ] && break
        sleep 1
    done
    [ -e /sys/class/net/wlan0 ] || { log 'wifi: wlan0 missing'; return 1; }
    ifconfig wlan0 up || { log 'wifi: ifconfig up failed'; return 1; }
    wifi_services && log 'wifi: AP up'
}

# RGB status LED (ledd reads /tmp/led.cmd: "RRGGBB on_ms off_ms", off_ms 0 = steady).
led() { echo "$1 $2 $3" > /tmp/led.cmd; }
# Bluetooth (BCM4358 over ttymxc2): stock sequence from attach_bluetooth.sh.
bt_present() { hciconfig hci0 >/dev/null 2>&1; }
bt_up() {
    bt_present && { hciconfig hci0 up 2>/dev/null; return 0; }
    [ -e /sys/class/net/wlan0/address ] || return 1
    _g=$(gpio1_num 1)
    [ -d /sys/class/gpio/gpio$_g ] || echo $_g > /sys/class/gpio/export 2>/dev/null
    echo out > /sys/class/gpio/gpio$_g/direction
    echo 1 > /sys/class/gpio/gpio$_g/value; sleep 0.1; echo 0 > /sys/class/gpio/gpio$_g/value
    killall brcm_patchram_plus 2>/dev/null
    read -r _mac < /sys/class/net/wlan0/address
    _bt="38:BA:B0:${_mac#*:*:*:}"
    setsid brcm_patchram_plus --patchram $FWDIR/BCM4358A3.hcd --baudrate 3000000 --use_baudrate_for_download \
        --no2bytes --tosleep 200000 --bd_addr "$_bt" /dev/ttymxc2 --enable_hci </dev/null >/tmp/btpatch.log 2>&1 &
    for _n in 1 2 3 4 5 6 7 8 9 10 11 12; do
        sleep 1
        bt_present && break
    done
    bt_present || { log 'bt: hci0 missing'; return 1; }
    hciconfig hci0 up && log "bt: hci0 up as $_bt" || log 'bt: hci0 up failed'
}
# The Bluetooth stack (dbus-daemon, bluetoothd, pairing agent, HFP and the scan mode) is brought
# up and kept up by avio-bridge over BlueZ 5. Needs hci0 attached; nothing to do here.
bt_ready() { hciconfig hci0 2>/dev/null | grep -q 'UP RUNNING'; }
bt_connected() { hcitool con 2>/dev/null | grep -q 'ACL'; }

# One RGB LED, two radios. Steady = something is connected (colour = what:
# green Wi-Fi client, blue Bluetooth device, cyan both). Blinking = waiting
# (colour = which radios are up). Pink = nothing up yet (boot).
status_led() {
    _g=00; _b=00; _gw=00; _bw=00
    wifi_ok=0; bt_ok=0
    if [ -e /sys/class/net/wlan0 ] && alive /tmp/hostapd.pid; then
        _gw=A0
        grep -q ' 0x2 .* wlan0\$' /proc/net/arp 2>/dev/null && _g=A0
    fi
    if bt_ready; then
        _bw=A0
        bt_connected && _b=A0
    fi
    if [ "$_g$_b" != 0000 ]; then
        led "00$_g$_b" 0 0
    elif [ "$_gw$_bw" != 0000 ]; then
        led "00$_gw$_bw" 500 500
    else
        led 800A49 0 0
    fi
}
