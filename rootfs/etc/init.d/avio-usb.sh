# Sourced by net-lib.sh (needs log and alive). USB-C (ci_hdrc.1) is the device port.
#
# One composite ConfigFS gadget, "Avio Link":
#   acm.usb0   serial console (always first, always present, even if everything else fails)
#   hid.usb0   control channel (identity, presence, firmware version, settings), avio-linkd
#   ffs.avio   bulk pair for the Android Auto relay, avio-bridge (FunctionFS)
# FunctionFS only lets the gadget bind once its owner has written the descriptors, so the
# bridge is started first and the function is linked only when it reports ready; on timeout
# the gadget binds without it and the console still works.

AVIO_DIR=/tmp/avio-link
AVIO_FFS=/dev/avio-ffs
AVIO_BRIDGE=${AVIO_BRIDGE:-/usr/sbin/avio-bridge}
AVIO_LINKD=${AVIO_LINKD:-/usr/sbin/avio-linkd}
AVIO_HOOKS=${AVIO_HOOKS:-/etc/avio-link/hooks}

avio_start() { # name pidfile logfile command...
    _n=$1; _p=$2; _l=$3; shift 3
    alive "$_p" && return 0
    mkdir -p "$AVIO_DIR"
    setsid sh -c 'echo $$ > "$0"; _o=$1; shift; exec "$@" >> "$_o" 2>&1' "$_p" "$_l" "$@" < /dev/null > /dev/null 2>&1 &
    log "avio: started $_n"
}

avio_ffs_prepare() {
    G=$1
    [ -x $AVIO_BRIDGE ] || return 1
    [ -d "$G/functions/ffs.avio" ] || mkdir "$G/functions/ffs.avio" || return 1
    grep -q " $AVIO_FFS " /proc/mounts || {
        mkdir -p $AVIO_FFS
        mount -t functionfs avio $AVIO_FFS || { log 'avio: functionfs mount failed'; return 1; }
    }
    alive $AVIO_DIR/bridge.pid || rm -f $AVIO_DIR/ffs-ready
    avio_start bridge $AVIO_DIR/bridge.pid /tmp/avio-bridge.log $AVIO_BRIDGE android
    _i=0
    while [ ! -e $AVIO_DIR/ffs-ready ] && [ $_i -lt 80 ]; do
        sleep 0.1 2>/dev/null || sleep 1
        _i=$((_i + 1))
    done
    [ -e $AVIO_DIR/ffs-ready ]
}

usb_serial() {
    CFG=/sys/kernel/config
    G=$CFG/usb_gadget/g1
    [ -d $CFG/usb_gadget ] || mount -t configfs none $CFG 2>/dev/null
    [ -d $CFG/usb_gadget ] || { log 'usb: no configfs gadget support'; return 1; }
    if [ ! -d "$G" ]; then
        mkdir "$G" || return 1
        # USB id from /etc/avio-link/usb-id ("<vid> <pid>", hex). Default is the pid.codes
        # test id 1209:0001 (shared, development only); replace it with the assigned PID.
        _vid=0x1209; _pid=0x0001
        [ -r /etc/avio-link/usb-id ] && read -r _vid _pid < /etc/avio-link/usb-id
        echo "$_vid" > "$G/idVendor"
        echo "$_pid" > "$G/idProduct"
        mkdir "$G/strings/0x409"
        echo Avio > "$G/strings/0x409/manufacturer"
        echo 'Avio Link' > "$G/strings/0x409/product"
        echo cp2a-lab > "$G/strings/0x409/serialnumber"
        mkdir "$G/configs/c.1" "$G/configs/c.1/strings/0x409"
        echo 'Avio Link' > "$G/configs/c.1/strings/0x409/configuration"
        mkdir "$G/functions/acm.usb0" || return 1
        ln -s "$G/functions/acm.usb0" "$G/configs/c.1/acm.usb0"
        if mkdir "$G/functions/hid.usb0"; then
            echo 0 > "$G/functions/hid.usb0/protocol"
            echo 0 > "$G/functions/hid.usb0/subclass"
            echo 64 > "$G/functions/hid.usb0/report_length"
            # vendor usage page 0xFF00, one 64-byte input and one 64-byte output report
            printf '\006\000\377\011\001\241\001\025\000\046\377\000\165\010\225\100\011\002\201\002\011\003\221\002\300' \
                > "$G/functions/hid.usb0/report_desc"
            ln -s "$G/functions/hid.usb0" "$G/configs/c.1/hid.usb0"
        fi
    fi
    read -r _bound < "$G/UDC" 2>/dev/null
    if [ -n "$_bound" ]; then
        avio_services
        return 0
    fi
    # unbound (first boot, or FunctionFS was closed): bring the bulk function back first
    if avio_ffs_prepare "$G"; then
        [ -e "$G/configs/c.1/ffs.avio" ] || ln -s "$G/functions/ffs.avio" "$G/configs/c.1/ffs.avio"
    else
        [ -x $AVIO_BRIDGE ] && log 'usb: FunctionFS not ready, binding without it'
        rm -f "$G/configs/c.1/ffs.avio"
    fi
    # The kernel's built-in android_usb gadget takes the only UDC (ci_hdrc.0 is host-only)
    # unless it is released first; without this the bind below fails as "busy".
    [ -e /sys/bus/gadget/devices/gadget.0/driver ] && \
        echo gadget.0 > /sys/bus/gadget/drivers/android_usb/unbind 2>/dev/null
    echo ci_hdrc.1 > "$G/UDC" && log 'usb: Avio Link gadget bound to ci_hdrc.1' || log 'usb: gadget bind failed'
    avio_services
}

# Keeps the two daemons alive once the gadget is bound.
avio_services() {
    [ -x $AVIO_BRIDGE ] && [ -e $AVIO_FFS/ep0 ] && avio_start bridge $AVIO_DIR/bridge.pid /tmp/avio-bridge.log $AVIO_BRIDGE android
    [ -x $AVIO_LINKD ] && [ -e /dev/hidg0 ] && \
        avio_start linkd $AVIO_DIR/linkd.pid /tmp/avio-linkd.log $AVIO_LINKD --hooks $AVIO_HOOKS
}
