#!/usr/bin/env python3
"""Cut only our QEMU child, then boot again with the same disposable disk."""
import argparse
import os
from pathlib import Path
import selectors
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("kernel")
parser.add_argument("initramfs")
parser.add_argument("--qemu", default="qemu-system-x86_64")
parser.add_argument("--bios")
parser.add_argument("--data-dir")
args = parser.parse_args()
qemu = [
    args.qemu, "-nic", "none", "-accel", "tcg", "-m", "768",
    "-no-reboot", "-nographic", "-vga", "none", "-monitor", "none",
    "-kernel", args.kernel, "-initrd", args.initramfs,
]
if args.bios:
    qemu += ["-bios", args.bios]
if args.data_dir:
    qemu += ["-L", args.data_dir]


def boot(disk, mode, point, phase):
    command = qemu + [
        "-drive", f"file={disk},format=raw,if=virtio,cache=none",
        "-append", f"console=ttyS0 rdinit=/init disk={mode} point={point} phase={phase}",
    ]
    expected = f"READY_FOR_POWER_CUT={point}".encode()
    log = bytearray()
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as vm:
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(vm.stdout, selectors.EVENT_READ)
                deadline = time.monotonic() + 90
                while selector.select(max(0, deadline - time.monotonic())):
                    chunk = os.read(vm.stdout.fileno(), 65536)
                    if not chunk:
                        break
                    log.extend(chunk)
                    if phase == "write" and expected in log:
                        vm.kill()
                        assert vm.wait(timeout=10) == -9
                        print(f"HOST: killed QEMU with {mode} after {point} rename")
                        return
                    if time.monotonic() >= deadline:
                        break
            if phase == "recover" and b"GUEST_EXIT=0" in log:
                assert vm.wait(timeout=10) == 0
                return
            raise RuntimeError(f"No success marker for {mode}/{point}/{phase}")
        finally:
            if vm.poll() is None:
                vm.kill()
                vm.wait()
            print(log.decode(errors="replace"))


with tempfile.TemporaryDirectory(prefix="hast-power-vm-") as work:
    for mode in ("ordered", "dirsync"):
        for point in ("old", "new"):
            disk = Path(work) / f"{mode}-{point}.raw"
            with disk.open("xb") as file:
                file.truncate(128 * 1024 * 1024)
            subprocess.run(["mkfs.ext4", "-q", "-F", str(disk)], check=True)
            boot(disk, mode, point, "write")
            boot(disk, mode, point, "recover")
