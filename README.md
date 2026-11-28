# avio-link-kernel

Kernel and board pieces for **avio-link** on the Carlinkit CP2A (U2AW, i.MX6ULL, BCM4358):
Linux 6.18.39 with the `cp2a-re` patch series, our board DTS and config, and our own patches.
The Rust side lives in `avio-bridge`.

- `kernel/patches/`: our patches on top of the third-party `cp2a-re/Kernel` series
  (`0027` BCM4358 SDIO support for brcmfmac, including the `sr_capable` fix). The series itself is
  not copied here. Patches `0001`, `0004` and `0010` of that series need hand-rebasing on 6.18.39
  (details in the project wiki, `kernel-upgrade`).
- `kernel/dts/imx6ull-avio-link-u2aw.dts`: board device tree.
- `kernel/config/avio-link.config`: kernel config (ConfigFS ACM, HID, FunctionFS, NCM; brcmfmac).

Versioning: `<kernel version>-avio.<n>` for builds (for example `6.18.39-avio.1`), with the repo
itself following Semantic Versioning and Conventional Commits. Nothing released yet.
Flashing is not automated here yet (see the wiki todo, one-command updater).

## USB id

`rootfs/etc/avio-link/usb-id` holds `<vid> <pid>`. It is `1209:0001`, the shared pid.codes test
id, for development only. Request a PID at https://pid.codes (pull request, open-source hardware
only) before sharing builds, then change that one file. Avio should match the device on
vendor id, product id and the product string `Avio Link`.

## License

GPL-2.0-only (see `LICENSE`), because everything here is a patch, configuration or device tree for
the Linux kernel, which is GPL-2.0-only. Distributed modified versions must stay open.
