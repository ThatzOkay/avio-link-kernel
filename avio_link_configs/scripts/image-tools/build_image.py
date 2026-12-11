#!/usr/bin/env python3
"""Build a 16 MiB Carlinkit flash image file (offline, never touches a device).
Layout and logic follow cp2a-re/Kernel/tools/update_flash_dump.sh."""
import argparse, hashlib, struct, zlib
from pathlib import Path
import lzo
import carlinkit_image as c


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True, help="carlinkit-base-pre-rootfs.bin (0x380000 bytes)")
    ap.add_argument("--zimage", required=True)
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--rootfs", required=True, help="JFFS2 image, exactly 0xC80000 bytes")
    ap.add_argument("--mtdparts-device", default="21e0000.spi")
    ap.add_argument("--console", choices=["vendor", "dual", "debug"], default="vendor")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    base = Path(a.base).read_bytes()
    assert len(base) == c.ROOTFS_START, f"base must be {c.ROOTFS_START:#x} bytes"
    zimage = Path(a.zimage).read_bytes()
    assert len(zimage) <= c.KERNEL_SIZE, f"zImage {len(zimage):#x} > {c.KERNEL_SIZE:#x}"
    assert zimage[0x24:0x28].hex() == "18286f01", "not an ARM zImage"
    rootfs = Path(a.rootfs).read_bytes()
    assert len(rootfs) == c.ROOTFS_SIZE, f"rootfs must be {c.ROOTFS_SIZE:#x} bytes, is {len(rootfs):#x}"
    assert rootfs[:2].hex() == "8519", "rootfs is not JFFS2 (little endian)"
    dtb = Path(a.dtb).read_bytes()
    assert dtb[:4].hex() == "d00dfeed"
    dtb = dtb[:int.from_bytes(dtb[4:8], "big")]

    # image skeleton: base + blank space up to the end
    img = bytearray(base + b"\xff" * (c.FLASH_SIZE - len(base)))

    # [1] environment update: replace DTB, console, mtdparts
    entry, off, size, enc, env = c.read_env(bytes(img))
    crc_ok, dtb_ok, old_dtb, entries = c.parse_env(env)
    assert crc_ok and dtb_ok, "base environment is invalid"
    env = bytearray(env)
    assert len(dtb) <= len(env) - 0x800, "DTB too large for the environment slot"
    env[0x800:] = b"\0" * (len(env) - 0x800)
    env[0x800:0x800 + len(dtb)] = dtb
    old = b"console=ttyLogFile0"
    new = {"vendor": old, "dual": b"console=ttymxc0,115200 earlyprintk console=ttyLogFile0",
           "debug": b"console=ttymxc0,115200 earlyprintk loglevel=8 ignore_loglevel console=ttyLogFile0"}[a.console]
    data = bytes(env[4:0x800])
    assert data.count(old) == 1, "expected exactly one vendor console setting"
    out, mtd_hits = [], 0
    for e in data.split(b"\0"):
        if not e:
            break
        e = e.replace(old, new)
        if a.console != "vendor":
            e = e.replace(b" rootwait quiet rw", b" rootwait rw")
        om, nm = b"mtdparts=21e0000.qspi:", b"mtdparts=" + a.mtdparts_device.encode() + b":"
        if om in e:
            e = e.replace(om, nm); mtd_hits += 1
        elif nm in e:
            mtd_hits += 1
        out.append(e)
    assert mtd_hits == 1, f"expected one MTD master in the environment, found {mtd_hits}"
    data = b"\0".join(out) + b"\0\0"
    assert len(data) <= 0x7FC, "environment too large"
    env[4:0x800] = data.ljust(0x7FC, b"\0")
    env[:4] = (zlib.crc32(bytes(env[4:0x800])) & 0xFFFFFFFF).to_bytes(4, "little")
    comp = min((lzo.compress(bytes(env), lvl, False) for lvl in (1, 9)), key=len)
    payload = len(comp).to_bytes(4, "little") + comp
    assert len(payload) <= size, f"environment payload {len(payload):#x} > allocation {size:#x}"
    enc_new = c.aes(payload.ljust(size, b"\0"), False)
    img[off:off + size] = enc_new
    img[entry + 1:entry + 33] = hashlib.md5(enc_new).hexdigest().encode()
    print(f"[1] environment: dtb {old_dtb:#x} -> {len(dtb):#x} bytes, payload {len(payload):#x}/{size:#x}, md5 updated")

    # [2/3] kernel
    padded = zimage.ljust(c.KERNEL_SIZE, b"\0")
    for i in range(3):
        blk = padded[i * c.BLOCK:(i + 1) * c.BLOCK]
        e = c.aes(blk, False)
        assert c.aes(e, True) == blk
        img[c.STAGING_START + i * c.BLOCK:c.STAGING_START + (i + 1) * c.BLOCK] = e
    img[c.KERNEL_REM_START:c.KERNEL_START + c.KERNEL_SIZE] = padded[c.KERNEL_PREFIX:]
    print(f"[2] kernel: zImage {len(zimage):#x} of {c.KERNEL_SIZE:#x}, 3 staging blocks, remainder at {c.KERNEL_REM_START:#x}")

    # first boot must take the catalogue update path
    img[c.ENV_START:c.ENV_START + c.BLOCK] = b"\xff" * c.BLOCK

    # [6] rootfs
    img[c.ROOTFS_START:c.ROOTFS_START + c.ROOTFS_SIZE] = rootfs
    assert len(img) == c.FLASH_SIZE
    Path(a.out).write_bytes(bytes(img))
    print(f"[3] wrote {a.out} ({len(img):#x} bytes)")


if __name__ == "__main__":
    main()
