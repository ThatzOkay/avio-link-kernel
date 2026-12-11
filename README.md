# avio-link-kernel

Kernel and board pieces for **avio-link** on the Carlinkit CP2A (U2AW, i.MX6ULL, BCM4358):
Linux 6.18.39 with the `cp2a-re` patch series, our board DTS and config, and our own patches.
The Rust side lives in `avio-bridge`.

- `avio_link_configs/board/cp2a/linux-patches/`: our patches on top of the third-party `cp2a-re/Kernel` series
  (`0027` BCM4358 SDIO support for brcmfmac, including the `sr_capable` fix). The series itself is
  not copied here. Patches `0001`, `0004` and `0010` of that series need hand-rebasing on 6.18.39
  (details in the project wiki, `kernel-upgrade`).
- `avio_link_configs/board/cp2a/imx6ull-avio-link-u2aw.dts`: board device tree.
- `avio_link_configs/board/cp2a/kernel.config`: kernel config (ConfigFS ACM, NCM; brcmfmac).

Versioning: `<kernel version>-avio.<n>` for builds (for example `6.18.39-avio.1`), with the repo
itself following Semantic Versioning and Conventional Commits. Nothing released yet.

## Build and flash

```sh
git clone --depth 1 --branch 2026.02.3 https://github.com/buildroot/buildroot.git buildroot
avio_link_configs/scripts/fetch-vendor.sh          # Broadcom firmware into board/cp2a/vendor (not in git)
docker compose run --rm cp2a                       # Buildroot image + update package in images/
avio_link_configs/scripts/build-kernel-parts.sh    # kernel.bin + uboot.bin (re-run `docker compose run --rm cp2a` after to repack)
avio_link_configs/scripts/update-dongle.py         # send the package, run the device-side check, write nothing
avio_link_configs/scripts/update-dongle.py --flash # then ask, flash, reboot, wait for the dongle
```

Rebuilding the zImage (or the rescue initramfs, which is inside it) needs `build-kernel-parts.sh` again, or the
package ships the old kernel. Kernel and U-Boot parts are always written together; `--only rootfs` writes
just the rootfs. `update-dongle.py` talks to `root@10.10.10.1` over the NCM link and keeps one ssh session
open while writing.

The dongle reboots by itself during the final readback, so the connection often drops before
`FLASH-VERIFIED` arrives. The updater accepts that as success only if every written partition printed
`[flash] <name> verified`, there is no ABORT/FAIL/DIFFERS line, and the dongle's uptime is shorter than the
time since the flash started (it really rebooted). Anything else is reported as a failed flash.

`fetch-vendor.sh` takes the BCM4358 Bluetooth patch, Wi-Fi firmware and nvram from the public Carlinkit driver
pack in ludwig-v's repository (pinned commit, sha256 checked). `BCM4358A3.hcd` and `fw_bcm4358_ag_apsta.bin`
match the stock dongle byte for byte; the pack's nvram files differ from the stock dongle's own, so Wi-Fi with
them is untested. If you already have your own files in `board/cp2a/vendor/` do not run it, it overwrites them.

### ssh

Without `board/cp2a/vendor/root/.ssh/authorized_keys` the image allows `root` without a password, but only on
`10.10.10.1` (the USB NCM link), never on the Wi-Fi AP. With a key installed, dropbear runs key-only on every
interface. The host key is generated on the first boot.

### Releases

`release-please` keeps a release PR open from the Conventional Commits on `main`; merging it tags `vX.Y.Z`
and `.github/workflows/release.yml` builds the image and attaches `cp2a-full-16M-vX.Y.Z.bin` (the whole 16 MiB
flash, for an SPI programmer), the update tar and `SHA256SUMS`. The full image contains the vendor's signed
U-Boot from the public base image. `workflow_dispatch` with a tag rebuilds the assets of an existing release.

## Rescue initramfs

The kernel has a built-in initramfs (`avio_link_configs/package/rescue-initramfs`) that hands over to the
jffs2 rootfs, unless the previous boot never finished: init creates `/etc/avio-link/boot-pending` before
`switch_root` and `rcS` removes it once `ncm0` and ssh are up. A marker left behind keeps the next boot in
rescue (`touch /etc/avio-link/boot-pending; reboot` does that on purpose). In rescue:

- `10.10.10.1` over USB NCM, `telnet 10.10.10.1` (port 23 and 2323; `retry` on either clears the marker and
  reboots into the rootfs),
- a shell on the ACM port (`/dev/ttyACM0` on the host) and on the UART,
- USB-A is powered (GPIO1 pin 7, found by label as in the rootfs) and a FAT stick with `cp2a-recover.sh` at
  its root is run as root. `scripts/cp2a-recover-clear-marker.sh` is such a script: it removes the marker
  and reboots. The USB stick path with the port powered on its own, without a hub, still needs a hardware test.

telnetd has no authentication: dev builds only. Last resort is the SPI clip with flashrom.

## USB ports and network

- USB-A (`ci_hdrc.0`) is host-only for the phone; see the `usbotg1` comment in the DTS for why it
  is not `otg`.
- USB-C (`ci_hdrc.1`) is the gadget port: `avio_link_configs/board/common/rootfs_overlay/etc/init.d/avio-usb.sh` builds one configfs
  gadget with a CDC-ACM serial console (first, always present) and CDC-NCM. The kernel's built-in
  `android_usb` gadget is released first, otherwise it holds the only UDC.
- The dongle is `10.10.10.1` on `ncm0` (`avio_link_configs/board/common/rootfs_overlay/etc/udhcpd-ncm.conf` hands the host an address in
  `10.10.10.100-200`; the Wi-Fi AP side is `192.168.50.2`). `avio-bridge` starts once `ncm0` has its
  address and listens on that address only.
- `/etc/avio-link/key` (the pairing key) is on the jffs2 rootfs, so a rootfs flash erases it and
  the dongle must be paired again.

## USB id

`avio_link_configs/board/common/rootfs_overlay/etc/avio-link/usb-id` holds `<vid> <pid>`. It is `1209:0001`, the shared pid.codes test
id, for development only. Request a PID at https://pid.codes (pull request, open-source hardware
only) before sharing builds, then change that one file. Avio should match the device on
vendor id, product id and the product string `Avio Link`.

## License

GPL-2.0-only (see `LICENSE`), because everything here is a patch, configuration or device tree for
the Linux kernel, which is GPL-2.0-only. Distributed modified versions must stay open.
