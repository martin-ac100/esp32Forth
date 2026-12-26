#!/usr/bin/env python3
"""Headless QEMU test: drip-feed forth/tests.fs to UART, check pass chars.

Direct qemu-system-xtensa invocation (idf.py is broken on this host).
Prereqs: cmake --build build-qemu, then merge flash with esptool:
  python3 -m esptool --chip esp32 merge-bin --output build-qemu/qemu_flash.bin \
      --pad-to-size 2MB 0x1000 build-qemu/bootloader/bootloader.bin \
      0x8000 build-qemu/partition_table/partition-table.bin 0x10000 build-qemu/forth.bin

Each check in tests.fs emits '1' (or '0') followed by CR/LF.
Needles: 42, -7, 123, 32, hello.
"""
import os, signal, subprocess, sys, time

QEMU = "/home/martin/.espressif/tools/qemu-xtensa/esp_develop_9.2.2_20260417/qemu/bin/qemu-system-xtensa"
args = [QEMU, "-M", "esp32", "-m", "4M", "-nographic",
        "-drive", "file=build-qemu/qemu_flash.bin,if=mtd,format=raw",
        "-drive", "file=build-qemu/qemu_efuse.bin,if=none,format=raw,id=efuse",
        "-global", "driver=nvram.esp32.efuse,property=drive,value=efuse",
        "-global", "driver=timer.esp32.timg,property=wdt_disable,value=true",
        "-nic", "user,model=open_eth", "-serial", "mon:stdio"]
lines = open("forth/tests.fs", "rb").read().splitlines(keepends=True)
p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=subprocess.STDOUT, start_new_session=True)
time.sleep(4)  # boot + bootstrap.fs
for ln in lines:
    try:
        p.stdin.write(ln if ln.endswith(b"\n") else ln + b"\n")
        p.stdin.flush()
    except BrokenPipeError:
        break
    time.sleep(0.4)
time.sleep(3)
os.killpg(os.getpgid(p.pid), signal.SIGKILL)
out = p.stdout.read()
open("/tmp/opencode/qemu_out.txt", "wb").write(out)
text = out.decode(errors="replace")
body = text[text.index("Returned from app_main()"):]
print("ones:", body.count("1\r\n"), "expected: 46")
for needle in ("42\r\n", "-7\r\n", "123\r\n", "32\r\n", "hello"):
    print(needle.strip(), "->", needle in body)
print("--- tail ---")
print(body[-1500:])
sys.exit(0 if body.count("1\r\n") == 46 and "42\r\n" in body
         and "-7\r\n" in body and "123\r\n" in body and "32\r\n" in body
         and "hello" in body else 1)
