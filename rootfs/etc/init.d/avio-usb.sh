
# Sourced by net-lib.sh (needs log and alive).
# USB-C (ci_hdrc.1): native CDC-NCM uplink plus a CDC-ACM serial console.

AVIO_USB_IP=${AVIO_USB_IP:-10.10.10.1/24}
AVIO_DHCP_CONF=/tmp/udhcpd-ncm.conf
AVIO_DHCP_PID=/tmp/udhcpd-ncm0.pid
AVIO_DHCP_LEASES=/tmp/udhcpd-ncm0.leases

# The avio-link bridge: Android Auto relay, control channel and web server in one binary.
# It binds to the NCM address, so it starts only once ncm0 has its IP. The key it is paired
# with lives in /etc/avio-link/key (jffs2): pairing survives reboots, but a rootfs flash
# erases it and the dongle has to be paired again.
AVIO_BRIDGE=${AVIO_BRIDGE:-/usr/sbin/avio-bridge}
AVIO_BRIDGE_PID=/tmp/avio-bridge.pid
AVIO_BRIDGE_LOG=/tmp/avio-bridge.log

usb_serial() {
    CFG=/sys/kernel/config
    G=$CFG/usb_gadget/g1

    [ -d "$CFG/usb_gadget" ] || \
        mount -t configfs none "$CFG" 2>/dev/null

    [ -d "$CFG/usb_gadget" ] || {
        log 'usb: no configfs gadget support'
        return 1
    }

    if [ ! -d "$G" ]; then
        mkdir "$G" || return 1

        _vid=0x1209
        _pid=0x0001

        [ -r /etc/avio-link/usb-id ] && \
            read -r _vid _pid < /etc/avio-link/usb-id

        echo "$_vid" > "$G/idVendor"
        echo "$_pid" > "$G/idProduct"

        echo 0x0200 > "$G/bcdUSB"
        echo 0xEF > "$G/bDeviceClass"
        echo 0x02 > "$G/bDeviceSubClass"
        echo 0x01 > "$G/bDeviceProtocol"

        mkdir "$G/strings/0x409"
        echo Avio > "$G/strings/0x409/manufacturer"
        echo 'Avio Link' > "$G/strings/0x409/product"
        echo cp2a-lab > "$G/strings/0x409/serialnumber"

        mkdir "$G/configs/c.1"
        mkdir "$G/configs/c.1/strings/0x409"

        echo 'Avio Link NCM' \
            > "$G/configs/c.1/strings/0x409/configuration"

        # Serial console first and always present: the way in if NCM or SSH breaks.
        # getty on ttyGS0 is respawned by init.
        mkdir "$G/functions/acm.usb0" || return 1

        ln -s "$G/functions/acm.usb0" \
            "$G/configs/c.1/acm.usb0" || return 1

        mkdir "$G/functions/ncm.usb0" || return 1

        echo '02:00:00:00:00:01' \
            > "$G/functions/ncm.usb0/dev_addr"

        echo '02:00:00:00:00:02' \
            > "$G/functions/ncm.usb0/host_addr"

        ln -s "$G/functions/ncm.usb0" \
            "$G/configs/c.1/ncm.usb0" || return 1
    fi

    read -r _bound < "$G/UDC"

    if [ -z "$_bound" ]; then
        # The kernel's built-in android_usb gadget takes the only UDC (ci_hdrc.0 is host-only)
        # unless it is released first; without this the bind below fails as "busy".
        [ -e /sys/bus/gadget/devices/gadget.0/driver ] && \
            echo gadget.0 > /sys/bus/gadget/drivers/android_usb/unbind 2>/dev/null

        echo ci_hdrc.1 > "$G/UDC" || {
            log 'usb: NCM gadget bind failed'
            return 1
        }

        log 'usb: NCM gadget bound to ci_hdrc.1'
    fi

    avio_services
}

avio_bridge() {
    [ -x "$AVIO_BRIDGE" ] || return 0
    alive "$AVIO_BRIDGE_PID" && return 0

    setsid sh -c 'echo $$ > "$1"; exec "$2" >> "$3" 2>&1' \
        sh "$AVIO_BRIDGE_PID" "$AVIO_BRIDGE" "$AVIO_BRIDGE_LOG" \
        < /dev/null > /dev/null 2>&1 &

    log 'avio: bridge started'
}

avio_services() {
    [ -d /sys/class/net/ncm0 ] || return 1

    ip link set ncm0 up || return 1
    ip addr replace 10.10.10.1/24 dev ncm0 || return 1

    alive /tmp/udhcpd-ncm0.pid && { avio_bridge; return 0; }

    touch /tmp/udhcpd-ncm0.leases

    udhcpd /etc/udhcpd-ncm.conf || {
        log 'usb: NCM DHCP failed'
        return 1
    }

    log 'usb: NCM DHCP started'
    avio_bridge
}
