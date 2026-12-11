#!/usr/bin/env python3
"""Offline parser/verifier for the Carlinkit 16 MiB flash layout, following
cp2a-re/Kernel/tools/update_flash_dump.sh (read-only: never writes the device)."""
import hashlib, struct, subprocess, sys, zlib
import lzo

FLASH_SIZE = 0x1000000
KERNEL_START = 0x40000
KERNEL_SIZE = 0x3039C0
KERNEL_PREFIX = 0x30000
KERNEL_REM_START = KERNEL_START + KERNEL_PREFIX
STAGING_START = 0x3439C0
BLOCK = 0x10000
ROOTFS_START = 0x380000
ROOTFS_SIZE = 0xC80000
ENV_START = 0x30000
CAT_OFF, CAT_SCAN, CAT_ENTRY, CAT_OFF_FIELD, CAT_SIZE_FIELD = 0x800, 0x19A, 0x29, 0x21, 0x25
KEY = b"https://apple.co"
IV = b"m/kb/HT208050   "


def aes(data, decrypt):
    cmd = ["openssl", "enc", "-d" if decrypt else "-e", "-aes-128-cbc",
           "-K", KEY.hex(), "-iv", IV.hex(), "-nopad"]
    return subprocess.run(cmd, input=data, stdout=subprocess.PIPE, check=True).stdout


def find_entry(img):
    for rel in range(0, CAT_SCAN, CAT_ENTRY):
        if img[CAT_OFF + rel] == ord("?"):
            return CAT_OFF + rel
    raise SystemExit("no active catalogue entry ('?')")


def read_env(img):
    entry = find_entry(img)
    off, size = struct.unpack_from("<II", img, entry + CAT_OFF_FIELD)
    enc = img[off:off + size]
    assert size % 16 == 0 and off + size <= FLASH_SIZE
    dec = aes(enc, True)
    clen = struct.unpack_from("<I", dec)[0]
    env = lzo.decompress(dec[4:4 + clen], False, 0x10000)
    return entry, off, size, enc, env


def parse_env(env):
    assert len(env) == 0x10000, len(env)
    crc_ok = int.from_bytes(env[:4], "little") == (zlib.crc32(env[4:0x800]) & 0xFFFFFFFF)
    dtb_ok = env[0x800:0x804] == bytes.fromhex("d00dfeed")
    dtb_size = int.from_bytes(env[0x804:0x808], "big") if dtb_ok else 0
    entries = [e for e in env[4:0x800].split(b"\0") if e]
    return crc_ok, dtb_ok, dtb_size, entries


def main(path):
    img = open(path, "rb").read()
    print(f"image {path}: {len(img):#x} bytes (expect {FLASH_SIZE:#x})")
    entry, off, size, enc, env = read_env(img)
    print(f"catalogue entry at {entry:#x}: update {off:#x}+{size:#x}")
    stored_md5 = img[entry + 1:entry + 33].decode("ascii", "replace")
    actual_md5 = hashlib.md5(enc).hexdigest()
    print(f"  catalogue md5 {stored_md5} actual {actual_md5} -> {'OK' if stored_md5 == actual_md5 else 'MISMATCH'}")
    crc_ok, dtb_ok, dtb_size, entries = parse_env(env)
    print(f"  environment crc {'OK' if crc_ok else 'BAD'}, dtb magic {'OK' if dtb_ok else 'BAD'}, dtb {dtb_size:#x} bytes")
    for e in entries:
        print("   env:", e.decode("latin1"))
    open("/dev/null", "wb")
    return img, env, dtb_size


if __name__ == "__main__":
    main(sys.argv[1])


def reconstruct_kernel(img):
    """Staging blocks (portable key) + plain remainder -> the zImage bytes."""
    prefix = b"".join(aes(img[STAGING_START + i * BLOCK:STAGING_START + (i + 1) * BLOCK], True)
                      for i in range(3))
    rem = img[KERNEL_REM_START:KERNEL_START + KERNEL_SIZE]
    return prefix + rem


def check_layout(img):
    env_region = img[ENV_START:ENV_START + BLOCK]
    print(f"  environment region {ENV_START:#x}: {'all 0xFF (first boot takes the update path)' if env_region == b'\xff' * BLOCK else 'NOT blank'}")
    k = reconstruct_kernel(img)
    magic = k[0x24:0x28].hex()
    print(f"  kernel rebuilt from staging+remainder: {len(k):#x} bytes, zImage magic @0x24 = {magic} ({'OK' if magic == '18286f01' else 'BAD'})")
    start, end = int.from_bytes(k[0x28:0x2c], 'little'), int.from_bytes(k[0x2c:0x30], 'little')
    print(f"  zImage start/end fields: {start:#x}/{end:#x}")
    print(f"  rootfs magic @{ROOTFS_START:#x}: {img[ROOTFS_START:ROOTFS_START+2].hex()} (expect 8519)")
    print(f"  U-Boot region sha256 {hashlib.sha256(img[:ENV_START]).hexdigest()[:16]}...")
    return k


if __name__ == "__main__":
    pass
