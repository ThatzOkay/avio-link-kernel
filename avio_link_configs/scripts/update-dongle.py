#!/usr/bin/env python3
"""Flash an update package to the dongle over SSH on the USB-C NCM link.

    update-dongle.py                       send the newest package in images/, run the device-side check, stop
    update-dongle.py --flash               same, then ask for confirmation, flash, reboot, wait for the dongle
    update-dongle.py --flash --yes         no confirmation prompt (still aborts on any mismatch)
    update-dongle.py --flash --only rootfs write only the rootfs even if the package has a kernel
    update-dongle.py PACKAGE.tar --host 10.10.10.1

The package is built by Buildroot (board/cp2a/post-image.sh): rootfs.jffs2 always, and with a kernel
uboot.bin + kernel.bin, which are always written together. U-Boot code is checked against the running
one and never changes. Without --flash nothing is written to the dongle's flash (the package is only
unpacked into its RAM).

Safety rules kept from kernel-work/update.py: hashes checked on the host and again on the device, the
device-side check first, explicit confirmation, the write runs detached on the dongle (a dropped link
cannot kill dd), no reboot after a failed or unverified write. While a partition is being written this
script keeps ONE ssh session open and starts no new logins: a new login would run programs from the
rootfs that is being replaced.

The user state lives on the rootfs, which a flash replaces: the pairing key, the paired phones and the CarPlay
pairing (/etc/avio-link), the ssh login keys (/root/.ssh/authorized_keys) and the ssh host key. With --flash it is
copied to images/state/ before the write and put back after the reboot, so the dongle stays paired with the head
unit and the phones and ssh keeps working without a host key warning. --no-keep-state skips both. The copy holds
secrets: keep it private (mode 0600).

The dongle is root@10.10.10.1. The ssh key is --key, $AVIO_SSH_KEY, or carlinkit_ssh in $CARLINKIT_DIR.
Host key checking is off on purpose: point-to-point USB link, and the host key changes with every
reflash. Recovery if a flash breaks the dongle: SPI clip + flashrom with the backups of the partitions.
"""
import argparse, hashlib, io, os, queue, subprocess, sys, tarfile, threading, time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CARLINKIT_DIR = Path(os.environ.get("CARLINKIT_DIR", Path.home() / "Projects/ReverseEngineering/Carlinkit"))
HOST = "10.10.10.1"
CONFIRM = "FLASH-UPDATE"
DEV_DIR = "/tmp/cp2a-update"
# Paths relative to /: the pairing key, the paired phones, the CarPlay pairing, the ssh host key, the ssh login keys.
STATE_ITEMS = ("etc/avio-link/key", "etc/avio-link/bluetooth", "etc/avio-link/pair",
               "etc/avio-link/dropbear_ed25519_host_key", "etc/avio-link/dropbear_ed25519_host_key.pub",
               "root/.ssh/authorized_keys")
KEY_FILE = "etc/avio-link/key"
PRODUCTS = {"Avio Link", "Avio Link NCM", "CP2A Lab serial"}  # USB product strings of the dongle


def say(*a):
    print("[update]", *a, flush=True)


def die(*a):
    say("ABORT:", *a)
    sys.exit(1)


def read_package(path):
    """manifest (dict) and a hash check of every file in SHA256SUMS, all on the host."""
    with tarfile.open(path) as t:
        names = t.getnames()
        manifest = {}
        for line in t.extractfile("manifest").read().decode().splitlines():
            k, _, v = line.partition("=")
            manifest[k] = v.strip('"')
        sums = t.extractfile("SHA256SUMS").read().decode().splitlines()
        for line in sums:
            want, name = line.split(None, 1)
            have = hashlib.sha256(t.extractfile(name.strip()).read()).hexdigest()
            if have != want:
                die(f"{name} in the package does not match SHA256SUMS")
    for need in ("flash/flash.sh", "flash/bin/busybox"):
        if need not in names:
            die(f"package has no {need}")
    return manifest, len(sums)


def find_ncm():
    """Host-side network interface of the dongle's NCM function (driver cdc_ncm, our USB product)."""
    for iface in sorted(Path("/sys/class/net").iterdir()):
        device = iface / "device"
        if not device.exists():
            continue
        try:
            usb = device.resolve().parent
            if usb.joinpath("product").read_text().strip() in PRODUCTS \
                    and device.joinpath("driver").resolve().name == "cdc_ncm":
                return iface.name
        except OSError:
            pass
    return None


class Dongle:
    """Commands on the dongle over ssh (root, key auth, no host key checking)."""

    def __init__(self, host, key):
        self.ssh = ["ssh", "-i", str(key), "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
                    "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
                    "-o", "LogLevel=ERROR", f"root@{host}"]

    def run(self, command, timeout=60, check=True):
        """stdout and stderr of the command. A failed ssh connection (255) always raises."""
        r = subprocess.run(self.ssh + [command], capture_output=True, text=True, timeout=timeout)
        if r.returncode == 255 or (check and r.returncode != 0):
            raise RuntimeError(f"ssh {command!r} failed ({r.returncode}): {r.stderr.strip()}")
        return (r.stdout + r.stderr).strip()

    def reachable(self):
        try:
            self.run("true", timeout=10)
            return True
        except (RuntimeError, subprocess.TimeoutExpired):
            return False

    def wait_reachable(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            if self.reachable():
                return True
            time.sleep(3)
        return False

    def state_hash(self, base="/"):
        """sha256 of everything in the state (pairing key, ssh keys), or '' when the dongle has none."""
        return self.run(f"cd {base} && find {' '.join(STATE_ITEMS)} -type f 2>/dev/null | sort | xargs sha256sum 2>/dev/null "
                        "| sha256sum | cut -d' ' -f1; true", check=False)

    def key_hash(self, base="/"):
        return self.run(f"sha256sum {base.rstrip('/')}/{KEY_FILE} 2>/dev/null | cut -d' ' -f1", check=False)

    def backup_state(self, path):
        """Copy the state (pairing, phones, ssh keys) from the dongle into a tar on the host.
        Returns the number of bytes; 0 means the dongle had none of it."""
        remote = (f"cd / && set -- $(ls -d {' '.join(STATE_ITEMS)} 2>/dev/null) && "
                  '[ $# -gt 0 ] && tar c "$@"; true')
        path.parent.mkdir(parents=True, exist_ok=True)
        old = os.umask(0o077)
        try:
            with open(path, "wb") as f:
                r = subprocess.run(self.ssh + [remote], stdout=f, stderr=subprocess.PIPE, timeout=60)
        finally:
            os.umask(old)
        if r.returncode != 0:
            path.unlink(missing_ok=True)
            raise RuntimeError(f"state backup failed ({r.returncode}): {r.stderr.decode().strip()}")
        size = path.stat().st_size
        if size == 0:
            path.unlink()
        return size

    def restore_state(self, path, base="/"):
        """Put a state tar from backup_state back and sync it to flash."""
        with open(path, "rb") as f:
            r = subprocess.run(self.ssh + [f"mkdir -p {base} && tar x -C {base} && chmod 700 {base.rstrip('/')}/root/.ssh 2>/dev/null; sync"], stdin=f,
                               capture_output=True, text=True, timeout=60)
        if r.returncode != 0:
            raise RuntimeError(f"state restore failed ({r.returncode}): {r.stderr.strip()}")

    def send_package(self, path):
        """Unpack the package tar straight into the dongle's RAM (no second copy)."""
        with open(path, "rb") as f:
            r = subprocess.run(self.ssh + [f"rm -rf {DEV_DIR}; mkdir -p {DEV_DIR} && tar x -C {DEV_DIR}"],
                               stdin=f, capture_output=True, text=True, timeout=600)
        if r.returncode != 0:
            raise RuntimeError(f"upload failed ({r.returncode}): {r.stderr.strip()}")

    def flash_and_reboot(self, only, timeout=600):
        """Start the detached flash, follow its log in this one session, reboot once it says
        FLASH-VERIFIED. After the start only shell builtins and a `tail` that is already running
        execute, so nothing is loaded from the rootfs while it is being written. Returns (verified, lines)."""
        env = f"CONFIRM={CONFIRM} NOREBOOT=1" + (f" ONLY={only}" if only else "")
        remote = (
            f"cd /tmp && {env} sh {DEV_DIR}/flash/flash.sh flash >/dev/null 2>&1; "
            # The detached writer creates flash.log itself: tail fails at once if it runs first.
            f"n=0; while [ ! -e {DEV_DIR}/flash.log ] && [ $n -lt 100 ]; do n=$((n+1)); sleep 0.1; done; "
            f"tail -f -n +1 {DEV_DIR}/flash.log | while read -r l; do echo \"$l\"; "
            "case \"$l\" in *FLASH-VERIFIED*) echo '[remote] verified, rebooting'; echo b > /proc/sysrq-trigger;; "
            "*ABORT*|*FAIL*) exit 1;; esac; done"
        )
        p = subprocess.Popen(self.ssh + [remote], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        q = queue.Queue()

        def pump():
            for l in p.stdout:
                q.put(l)
            q.put(None)

        threading.Thread(target=pump, daemon=True).start()
        lines, verified, end = [], False, time.time() + timeout
        while time.time() < end:
            try:
                line = q.get(timeout=5)
            except queue.Empty:
                continue
            if line is None:  # ssh closed: the dongle rebooted, or the connection dropped
                break
            line = line.rstrip()
            lines.append(line)
            print("   ", line, flush=True)
            if "FLASH-VERIFIED" in line:
                verified = True
                end = min(end, time.time() + 15)  # the reboot drops the connection within seconds
            if "ABORT" in line or "FAIL" in line:
                break  # the remote tail never ends by itself, so stop following here
        else:
            if not verified:
                say("timeout while following the flash log; the write may still be running on the dongle")
        if verified:  # the dongle reboots now and drops the connection
            try:
                p.wait(timeout=20)
            except subprocess.TimeoutExpired:
                pass
        p.terminate()
        return verified, lines


def newest_package():
    found = sorted((REPO / "images").glob("avio-link-*-update-*.tar"), key=lambda p: p.stat().st_mtime)
    return found[-1] if found else None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("package", nargs="?", type=Path, help="update package (default: the newest in images/)")
    ap.add_argument("--host", default=HOST, help=f"dongle address (default {HOST})")
    ap.add_argument("--key", type=Path, help="ssh key (default $AVIO_SSH_KEY or carlinkit_ssh in $CARLINKIT_DIR)")
    ap.add_argument("--flash", action="store_true", help="write to the flash after the check (default: check only)")
    ap.add_argument("--only", choices=["rootfs"], help="write only the rootfs even if the package has a kernel")
    ap.add_argument("--yes", action="store_true", help="do not ask before flashing")
    ap.add_argument("--no-keep-state", action="store_true",
                    help="do not carry the pairing state (key, phones) over the flash")
    args = ap.parse_args()

    key = args.key or Path(os.environ.get("AVIO_SSH_KEY", CARLINKIT_DIR / "carlinkit_ssh"))
    if not key.is_file():
        die(f"ssh key {key} missing (--key or $AVIO_SSH_KEY)")
    package = args.package or newest_package()
    if not package or not package.is_file():
        die("no update package found (build one, or pass the path)")
    manifest, nfiles = read_package(package)
    kernel = "kernel" in manifest.get("COMPONENTS", "").split() and args.only != "rootfs"
    say(f"package {package.name}: version {manifest.get('VERSION')}, components {manifest.get('COMPONENTS')}, "
        f"{nfiles} files verified on the host" + (", only the rootfs will be written" if args.only else ""))

    nic = find_ncm()
    say("NCM interface:", nic or "not found (looking for driver cdc_ncm and an 'Avio Link' product); trying anyway")
    dongle = Dongle(args.host, key)
    if not dongle.reachable():
        die(f"dongle not reachable as root@{args.host} over ssh (key {key.name}); check the NCM link and the "
            "host address of the NCM interface (the dongle hands out 10.10.10.100-200 by DHCP)")
    say("dongle:", dongle.run("uname -r; cat /etc/avio-link/version 2>/dev/null; true").replace("\n", " "))

    say("sending the package into the dongle's RAM")
    dongle.send_package(package)
    only = f"ONLY={args.only} " if args.only else ""
    out = dongle.run(f"{only}sh {DEV_DIR}/flash/flash.sh check 2>&1 | tail -15", timeout=180, check=False)
    print(out)
    if "CHECK-OK" not in out:
        dongle.run(f"rm -rf {DEV_DIR}", check=False)
        die("device-side check failed, nothing was written")
    if not args.flash:
        dongle.run(f"rm -rf {DEV_DIR}", check=False)
        say("check only: it passed, nothing was written (add --flash to write)")
        return

    what = "kernel (mtd1 + the mtd0 environment) and rootfs (mtd2)" if kernel else "the rootfs (mtd2)"
    if not args.yes:
        word = "FLASH KERNEL" if kernel else "FLASH"
        if input(f"Write {what} now? Do not power off. Type {word} to continue: ") != word:
            dongle.run(f"rm -rf {DEV_DIR}", check=False)
            die("not confirmed, nothing was written")
    state = None
    if not args.no_keep_state:
        stamp = time.strftime("%Y%m%d-%H%M%S")
        state = REPO / "images" / "state" / f"avio-link-state-{stamp}.tar"
        size = dongle.backup_state(state)
        before = dongle.state_hash()
        if size:
            with tarfile.open(state) as t:
                names = [m.name for m in t.getmembers() if m.isfile()]
            say(f"state saved to {state} ({size} bytes, {len(names)} files: " + ", ".join(Path(n).name for n in names) + ")")
        else:
            say("the dongle has no state (unpaired, no ssh keys), nothing to carry over")
            state = None
    say("flashing (a few minutes), do not unplug")
    started = time.time()
    verified, lines = dongle.flash_and_reboot(args.only)
    if not verified:
        # The connection can drop during the final readback, before FLASH-VERIFIED is printed: the dongle
        # reboots by itself once the rootfs under its running shell has been replaced. Every partition
        # was read back identical when it was written, so accept that, but only if all of them said so,
        # nothing reported a problem, and the dongle really rebooted (checked below).
        want = {"rootfs"} | ({"kernel", "uboot"} if kernel else set())
        done = {l.split()[1] for l in lines if l.startswith("[flash] ") and l.endswith(" verified") and len(l.split()) == 3}
        bad = [l for l in lines if any(w in l for w in ("ABORT", "FAIL", "DIFFERS"))]
        if bad or not want <= done:
            die("flash not verified: the dongle was NOT rebooted by this script. See the log above; the old rootfs may be "
                "damaged, recovery is the SPI clip with the backups")
        say("connection dropped after " + ", ".join(sorted(done)) + " verified, before the final line: "
            "waiting for the dongle to reboot to confirm")

    say("verified, dongle is rebooting" + (" (first boot after a kernel update takes longer; keep power on)" if kernel else ""))
    time.sleep(10)
    if not dongle.wait_reachable(420 if kernel else 240):
        die("dongle did not come back over ssh in time (check the NCM interface and its DHCP lease)")
    up = dongle.run("cut -d. -f1 /proc/uptime", timeout=20, check=False).strip()
    if not verified and not (up.isdigit() and int(up) < time.time() - started):
        die(f"the dongle did not reboot after the flash (uptime {up or '?'} s): the partitions are written and verified, "
            "reboot it by hand (echo b > /proc/sysrq-trigger)")
    if state:
        try:
            dongle.restore_state(state)
            after = dongle.state_hash()
            if after != before:
                say(f"WARNING: the restored state on the dongle differs from what was saved; the saved copy is {state}")
            else:
                # the bridge reads the key and the stored phones when it starts: restart it, supervise brings it back
                dongle.run("killall avio-bridge 2>/dev/null; true", check=False)
                say("state restored (pairing, phones, ssh keys), bridge restarted")
        except (RuntimeError, subprocess.TimeoutExpired) as e:
            say(f"WARNING: could not restore the pairing state: {e}; the saved copy is {state}")
    say("back:", dongle.run("uname -r; cat /etc/avio-link/version; pgrep -l avio; tail -4 /tmp/boot.log",
                            timeout=20, check=False).replace("\n", " | "))
    say("done")


if __name__ == "__main__":
    main()
