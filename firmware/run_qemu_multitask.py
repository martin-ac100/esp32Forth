#!/usr/bin/env python3
"""Headless QEMU multitasking test: drip-feed forth/multitask_tests.fs, check passes.

Mirrors run_qemu_test.py (same QEMU invocation and pass/needle checks) but waits
for the boot marker instead of a fixed sleep, since QEMU boot time varies with
host load (observed 1.4s..8.6s to 'Returned from app_main()').

Prereqs: cmake --build build-qemu, then merge flash with esptool:
  python3 -m esptool --chip esp32 merge-bin --output build-qemu/qemu_flash.bin \
      --pad-to-size 2MB 0x1000 build-qemu/bootloader/bootloader.bin \
      0x8000 build-qemu/partition_table/partition-table.bin 0x10000 build-qemu/forth.bin

multitask_tests.fs creates 7 cooperative tasks (counter/priority/sequence/
semaphore/DO-loop) that run during a 500 MS window, then the interpreter task
emits 8 check lines ('1' per pass, via `... = 1 AND 48 + EMIT CR`) followed by 5
numeric needles. Tasks finish (or idle in task_done_body) well before the window
ends, so the checks are deterministic; QEMU is killed after a spin because the
REPL loops forever.

Needles: 5 (CA1), 7 (CA2), 2 (ORD), 3 (SEQV), 45 (SUMV). Expected ones: 8.
"""
import os, signal, subprocess, sys, threading, time

QEMU = "/home/martin/.espressif/tools/qemu-xtensa/esp_develop_9.2.2_20260417/qemu/bin/qemu-system-xtensa"
args = [QEMU, "-M", "esp32", "-m", "4M", "-nographic",
        "-drive", "file=build-qemu/qemu_flash.bin,if=mtd,format=raw",
        "-drive", "file=build-qemu/qemu_efuse.bin,if=none,format=raw,id=efuse",
        "-global", "driver=nvram.esp32.efuse,property=drive,value=efuse",
        "-global", "driver=timer.esp32.timg,property=wdt_disable,value=true",
        "-nic", "user,model=open_eth", "-serial", "mon:stdio"]
EXPECTED_ONES = 8
NEEDLES = ("5\r\n", "7\r\n", "2\r\n", "3\r\n", "45\r\n")
lines = open("forth/multitask_tests.fs", "rb").read().splitlines(keepends=True)

buf = bytearray()
done = threading.Event()
p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=subprocess.STDOUT, start_new_session=True)

def reader():
    while not done.is_set():
        try:
            b = p.stdout.read(1)
        except Exception:
            break
        if not b:
            break
        buf.extend(b)

threading.Thread(target=reader, daemon=True).start()

deadline = time.time() + 20.0
booted = False
while time.time() < deadline:
    if b"Returned from app_main()" in bytes(buf):
        booted = True
        break
    time.sleep(0.05)
if not booted:
    print("BOOT TIMEOUT - 'Returned from app_main()' not seen")

for ln in lines:
    try:
        p.stdin.write(ln if ln.endswith(b"\n") else ln + b"\n")
        p.stdin.flush()
    except BrokenPipeError:
        break
    time.sleep(0.4)
time.sleep(3)
done.set()
os.killpg(os.getpgid(p.pid), signal.SIGKILL)
try:
    p.wait(timeout=5)
except Exception:
    pass
out = bytes(buf)
open("/tmp/opencode/qemu_multitask_out.txt", "wb").write(out)
text = out.decode(errors="replace")
body = text[text.index("Returned from app_main()"):] if "Returned from app_main()" in text else text
ones = body.count("1\r\n")
print("ones:", ones, "expected:", EXPECTED_ONES)
ok = ones == EXPECTED_ONES
for needle in NEEDLES:
    present = needle in body
    ok = ok and present
    print(repr(needle), "->", present)
print("--- tail ---")
print(body[-1500:])
sys.exit(0 if ok else 1)