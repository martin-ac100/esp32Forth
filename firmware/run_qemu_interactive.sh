#!/usr/bin/env bash
# Interactive QEMU session for ITC Forth (ESP32 classic, Xtensa LX6).
# The serial console is attached to this terminal: type Forth lines and
# press Enter. The Forth task loops on QUIT/INTERPRET, so input is read
# indefinitely until you stop the session (Ctrl-C / Ctrl-D).
#
# Usage:
#   ./run_qemu_interactive.sh            # use existing build-qemu/qemu_flash.bin
#   ./run_qemu_interactive.sh --build   # rebuild + re-merge flash first, then run
#   ./run_qemu_interactive.sh --help
set -euo pipefail
cd "$(dirname "$0")"

QEMU="/home/martin/.espressif/tools/qemu-xtensa/esp_develop_9.2.2_20260417/qemu/bin/qemu-system-xtensa"

case "${1:-}" in
    --help|-h)
        sed -n '2,12p' "$0"
        exit 0
        ;;
    --build)
        source /home/martin/esp/esp-idf/export.sh >/dev/null 2>&1
        cmake --build build-qemu -j10
        python3 -m esptool --chip esp32 merge-bin --output build-qemu/qemu_flash.bin \
            --pad-to-size 2MB 0x1000 build-qemu/bootloader/bootloader.bin \
            0x8000 build-qemu/partition_table/partition-table.bin 0x10000 build-qemu/forth.bin
        ;;
    "")
        ;;
    *)
        echo "usage: $0 [--build]" >&2
        exit 1
        ;;
esac

if [ ! -f build-qemu/qemu_flash.bin ] || [ ! -f build-qemu/qemu_efuse.bin ]; then
    echo "build-qemu/qemu_flash.bin missing. Run: $0 --build" >&2
    exit 1
fi

# Kill orphan QEMU processes from previous sessions. The ^ anchor matches
# only processes whose command line starts with the QEMU binary path, so
# this script (and any parent shell) is never matched.
for pid in $(pgrep -f '^/home/martin/.espressif/tools/qemu-xtensa.*qemu-system-xtensa' || true); do
    kill "$pid" 2>/dev/null || true
done
sleep 1

echo "Starting interactive QEMU session (UART 0 @ 115200). Type Forth; Ctrl-C to exit."
exec "$QEMU" -M esp32 -m 4M -nographic \
    -drive file=build-qemu/qemu_flash.bin,if=mtd,format=raw \
    -drive file=build-qemu/qemu_efuse.bin,if=none,format=raw,id=efuse \
    -global driver=nvram.esp32.efuse,property=drive,value=efuse \
    -global driver=timer.esp32.timg,property=wdt_disable,value=true \
    -nic user,model=open_eth -serial mon:stdio
