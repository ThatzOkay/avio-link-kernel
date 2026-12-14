# Changelog

## [1.1.0](https://github.com/ThatzOkay/avio-link-kernel/compare/avio-link-kernel-v1.0.1...avio-link-kernel-v1.1.0) (2026-12-14)


### Features

* **rootfs:** give the dongle a lockdown SystemBUID for wired CarPlay ([6ecb4f8](https://github.com/ThatzOkay/avio-link-kernel/commit/6ecb4f8c27edc5c9f815df7e22ce1f842d5ec98b))
* **rootfs:** give the dongle a lockdown SystemBUID for wired CarPlay ([1c248f5](https://github.com/ThatzOkay/avio-link-kernel/commit/1c248f59d912aef6704dbcaa65c71cdb77164743))


### Bug Fixes

* **bridge:** update avio-bridge to v0.9.0 ([183a12d](https://github.com/ThatzOkay/avio-link-kernel/commit/183a12d7be858e002670f787e4f056a1b3dffeec))
* **bridge:** update avio-bridge to v0.9.0 ([2615326](https://github.com/ThatzOkay/avio-link-kernel/commit/26153268fcec8bba01822a573888968a3fda2312))

## [1.0.1](https://github.com/ThatzOkay/avio-link-kernel/compare/avio-link-kernel-v1.0.0...avio-link-kernel-v1.0.1) (2026-12-12)


### Bug Fixes

* **updater:** keep the pairing state over a rootfs flash ([9a0bf39](https://github.com/ThatzOkay/avio-link-kernel/commit/9a0bf39ff76ab1960d0bd7257873f97b1b244d51))
* **updater:** keep the pairing state over a rootfs flash ([b737e22](https://github.com/ThatzOkay/avio-link-kernel/commit/b737e225a46cd45b637c59b40c384ff8e3d38eff))

## 1.0.0 (2026-12-11)


### ⚠ BREAKING CHANGES

* **rootfs:** heads that talked to the dongle over the HID interface (1209:0001 with FunctionFS bulk endpoints) must use the TCP control channel over NCM instead. This is the image that runs on the dongle today.

### Features

* **bluetooth:** build brcm_patchram_plus from the AOSP source ([41bc7b3](https://github.com/ThatzOkay/avio-link-kernel/commit/41bc7b31aee313a490f6d6f1e3cea1bfc01ac91b))
* **board:** Buildroot external tree for the CP2A with docker build and kernel parts ([cf54c24](https://github.com/ThatzOkay/avio-link-kernel/commit/cf54c24e60ce0a7dceb9df1ddd80acb0dca2141d))
* configurable usb id, default to the pid.codes test id ([df26109](https://github.com/ThatzOkay/avio-link-kernel/commit/df26109e20fd907af69e4f86547d5e64098a1cf5))
* kernel config, board dts and brcmfmac 4358 patch for the CP2A ([5c3d76a](https://github.com/ThatzOkay/avio-link-kernel/commit/5c3d76a21c66506c900958121e94381ba5a63d4d))
* **rescue:** built-in rescue initramfs with a boot marker on the jffs2 ([df44b36](https://github.com/ThatzOkay/avio-link-kernel/commit/df44b368bd2e8d48f377482235f0dcdeea9a7517))
* **rescue:** rescue initramfs, Buildroot external tree and Bluetooth bring-up ([e559735](https://github.com/ThatzOkay/avio-link-kernel/commit/e55973559d8ebc22e7ac02eca18a7f80196fa125))
* **rescue:** usb-recover, telnet ptys, USB-A power and a marker-clearing stick script ([6e3e507](https://github.com/ThatzOkay/avio-link-kernel/commit/6e3e507a3902e3b0407920158d039ead67f57089))
* rootfs overlay for the Avio Link composite gadget and session hooks ([f5ecd65](https://github.com/ThatzOkay/avio-link-kernel/commit/f5ecd6539ff600d3140f6d7e8bab68830dc51cf2))
* **rootfs:** CDC-NCM uplink instead of the HID and FunctionFS gadget ([4e74ba9](https://github.com/ThatzOkay/avio-link-kernel/commit/4e74ba9031f478db11f6f1deacf6e4ddb3e87808))
* **ssh:** passwordless root on the NCM link only while no authorized_keys is installed ([b054c08](https://github.com/ThatzOkay/avio-link-kernel/commit/b054c0838588d55fb26a4b9a9e1e86c35495d380))


### Bug Fixes

* **dts:** run usbotg1 as host so the USB-A port stops flapping ([c1c196c](https://github.com/ThatzOkay/avio-link-kernel/commit/c1c196cc17f783bd3af38317f7caca6f9ca72605))
* **dts:** run usbotg1 as host so the USB-A port stops flapping ([02d300f](https://github.com/ThatzOkay/avio-link-kernel/commit/02d300f16c0e7f7fe8445bacee3f3768db5c5737))
* overlay start helper, overridable paths and shorter session-start wait ([1bc8f63](https://github.com/ThatzOkay/avio-link-kernel/commit/1bc8f639bbc31822a5a9fbbdb65e0a2d347c719a))
* **rescue:** create /usr/bin and /usr/sbin and enable ash arithmetic ([a59d3b7](https://github.com/ThatzOkay/avio-link-kernel/commit/a59d3b7a4e4cd4e091ad6ecc78c23d90ac1c8923))
* **rescue:** start the ttyGS0 shell without cttyhack ([601b3e3](https://github.com/ThatzOkay/avio-link-kernel/commit/601b3e34c1966f12c3490a5b93d63ef33d2a094e))
* **rootfs:** drop the session hooks that waited for the old avio-linkd handshake ([ea008e6](https://github.com/ThatzOkay/avio-link-kernel/commit/ea008e63e5bc514e6a6a28cd0de29c28eadfe41f))
* **rootfs:** drop the session hooks that waited for the old avio-linkd handshake ([3982cc3](https://github.com/ThatzOkay/avio-link-kernel/commit/3982cc321f36bd41becff8bbf8960df0e6154e8c))
* **rootfs:** release the android_usb gadget before binding the UDC ([ac81735](https://github.com/ThatzOkay/avio-link-kernel/commit/ac81735c3d21f754fbad1c5fefca00823d2f73bd))
* **rootfs:** start dropbear with an explicit host key and use /sbin/getty ([87c970c](https://github.com/ThatzOkay/avio-link-kernel/commit/87c970c2c3c9ce59065de8dc2d6bdf08c96b483a))
* **scripts:** accept a connection drop after every partition verified ([10f921e](https://github.com/ThatzOkay/avio-link-kernel/commit/10f921e5ef9e685b349608d6697a7a7b1ea8b05d))
* **scripts:** do not abort the updater when /etc/avio-link/version is missing ([6ecf4f4](https://github.com/ThatzOkay/avio-link-kernel/commit/6ecf4f462a9f7eabb38068766d070d919af543da))
