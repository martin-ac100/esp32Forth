# ITC Forth — ESP32 Classic (Xtensa LX6)

An indirect-threaded Forth implementation for the **ESP32 classic** (Xtensa
LX6), built with **ESP-IDF v6.1**. The threaded interpreter lives entirely in
Xtensa assembly in IRAM; Forth itself is written in Forth (bootstrap), and C
is used only for FreeRTOS/UART plumbing.

Status: the headless QEMU test battery passes **46/46 checks** plus five
needles (`42`, `-7`, `123`, `32`, `hello`). Cooperative Forth multitasking
(`MS`/`MS?`/`CREATE-TASK`/`ADD-TASK`) is implemented and covered by
`firmware/run_qemu_multitask.py` (**8/8 checks**, needles `5`, `7`, `2`,
`3`, `45`): counter, priority, `50 MS` sequence, and semaphore tasks,
plus a `DO`/`LOOP` task with `PAUSE` per iteration.

## Layout

| Path | Purpose |
|---|---|
| `firmware/main/kernel.S` | The whole Forth kernel (2218 lines): dispatch, primitives, interpreter, dictionary search, DIAG guards, cooperative multitasking scheduler. |
| `firmware/main/app_main.c` | FreeRTOS task creation; embeds `bootstrap.fs`, calls `forth_set_bootstrap`. |
| `firmware/main/uart_rx.c` / `uart_rx.h` / `ringbuf.h` | UART RX task feeding a 256-byte power-of-two ring buffer; binary semaphore wake-up for `KEY`. Echoes each accepted byte back on TX so REPL input is visible. Also `forth_ms()`/`forth_sleep_ms()` for the Forth scheduler. |
| `firmware/forth/bootstrap.fs` | Boot-compiled Forth definitions (1171 bytes): `CREATE`, `VARIABLE`, `CONSTANT`, `IF`/`ELSE`/`THEN`, `DO`/`LOOP`/`+LOOP`, `NEGATE`, `U.`/`.`, `MIN`/`MAX`, `PAUSE`, `SET-PRIORITY`, `SET-SEM`, … |
| `firmware/forth/tests.fs` | 65-line UART test battery: 46 checks that each emit `1`/`0`, plus needle prints. |
| `firmware/forth/multitask_tests.fs` | 38-line multitasking battery: 8 checks (counters, priority order, `MS` sequence, semaphore gating, `DO`/`LOOP`+`PAUSE`) plus 5 numeric needles, run by `firmware/run_qemu_multitask.py`. |
| `firmware/forth/bench.fs` | §7 benchmark: `BENCH` loop timed with `CYCLES`. |
| `firmware/run_qemu_test.py` | Direct `qemu-system-xtensa` driver (bypasses `idf.py`, which is broken on this host). |
| `threading-comparison.md` | Design study: token / subroutine / indirect / direct threading, with the locked indirect-threaded decision (§12). |

## Threading model

**Indirect threading.** Body cells hold *CFA* (code-field address) values;
CFA cells hold code addresses. The dispatch loop is four instructions:

```asm
next:
    l32i a2, a8, 0      /* W = *IP */
    addi a8, a8, 4      /* IP += 4 */
    l32i a4, a2, 0      /* XT = *W */
    jx a4               /* jump to code */
```

Primitives tail-jump back to `next` (`j next`). There is **no** `callx4`,
`ENTRY`, or `RETW` anywhere in the threaded path — the persistent register
map is never windowed away. Native helpers use flat `call0`/`ret`.

### Register convention

| Register | Role |
|---|---|
| `a8` | IP — instruction pointer (body-cell address) |
| `a9` | Data-stack pointer, points **at TOS** (stack grows down) |
| `a10` | Return-stack pointer |
| `a11` | STATE (0 = interpret, -1 = compile) |
| `a12` | LATEST (head of the user dictionary chain) |
| `a13` | HERE (dictionary write pointer) |
| `a2`–`a7` | Scratch |

TOS is *not* cached in a register; every primitive loads/stores through `a9`.

## Critical code

### `NEXT` — dispatch with DIAG guards

`next` first sanity-checks IP, `HERE`, and both stack pointers against
fixed bounds (DRAM/IRAM top nibble, `[dict_start, tib)`, `[ds_stack, ds_top]`,
`[rs_stack, rs_top]`). A violation saves `a0`–`a15` + `PS` into a diagnostic
block and halts instead of corrupting state:

```asm
next:
    srli a7, a8, 28
    beqi a7, 3, 1f
    beqi a7, 4, 1f
    j .Ldiag_bad_ip
1:
    l32r a7, .L_dict_start
    blt a13, a7, .Ldiag_bad_ip
    l32r a3, .L_tib
    bgeu a13, a3, .Ldiag_bad_ip
    l32r a7, .L_ds_top
    addi a7, a7, 4
    l32r a3, .L_ds_stack
    blt a9, a3, .Ldiag_bad_ip
    bgeu a9, a7, .Ldiag_bad_ip
    ...
    l32i a2, a8, 0
    addi a8, a8, 4
    l32i a4, a2, 0
    jx a4
```

### `DOCOL` — colon-word entry

`NEXT` arrives with `a2` = CFA address and `a8` already advanced past the
dispatch entry. `DOCOL` pushes the return IP and sets `IP = CFA + 4`:

```asm
docol:
    addi a10, a10, -4
    s32i a8, a10, 0      /* push return IP */
    addi a8, a2, 4       /* IP = CFA + 4 (skip CFA cell) */
    j next
```

### `EXIT` and `CALL`

```asm
w_exit_cfa: .word exit
exit:                        /* pop return IP */
    l32i a8, a10, 0
    addi a10, a10, 4
    j next

call:                       /* next cell = code address */
    l32i a2, a8, 0
    addi a8, a8, 4
    addi a10, a10, -4
    s32i a8, a10, 0
    jx a2
```

### Control flow: `BRANCH`, `0BRANCH`, `LITERAL`

```asm
branch:                     /* next cell = signed offset from IP after fetch */
    l32i a2, a8, 0
    addi a8, a8, 4
    add a8, a8, a2
    j next

zbranch:                    /* ( flag -- ) */
    l32i a2, a9, 0
    addi a9, a9, 4
    l32i a4, a8, 0
    addi a8, a8, 4
    bnez a2, .Lnum_1_0
    add a8, a8, a4
.Lnum_1_0:    j next

literal:                    /* next cell = value */
    l32i a2, a8, 0
    addi a8, a8, 4
    addi a9, a9, -4
    s32i a2, a9, 0
    j next
```

### Cold entry: `forth_run` and `QUIT`

`forth_task_entry` loops `call0 forth_run`. `forth_run` initializes the
register map, pushes a sentinel return, and enters `QUIT` directly (not via
`DOCOL`). `QUIT` is a hand-assembled colon loop — `INTERPRET` followed by a
`BRANCH` back to `INTERPRET` — avoiding self-reference back-patching:

```asm
w_quit_cfa: .word docol
w_quit:
    .word w_interpret_cfa
    .word w_branch_cfa
    .word -12              /* back to w_interpret_cfa cell */

forth_run:
    rsr a2, PS
    l32r a9, .L_ds_top
    l32r a10, .L_rs_top
    movi a11, 0
    movi a12, 0             /* LATEST=0: builtins via builtin_table */
    l32r a13, .L_dict_start
    addi a10, a10, -4
    l32r a2, .L_sentinel_body
    s32i a2, a10, 0
    l32r a8, .L_w_quit_body /* first body cell, NOT via docol */
    j next
```

### Builtin table and `FIND`

Builtins live in a static `builtin_table` of 16-byte entries
(name pointer, length, CFA, immediate flag), searched by `find_table`
(86 entries). The user dictionary chain hangs off `LATEST`; `FIND`
reports flag `1` (normal) or `-1` (immediate). Because unknown words in
compile mode are silently skipped, **bootstrap definitions must be ordered
so dependencies exist before they are used** — e.g. `MIN`/`MAX` use `2DUP`,
so `2DUP` is defined first.

### Interpreter

`INTERPRET` is a `call0` into `interpret_one`: `WORD` (boot source first,
then UART via the ring buffer), then `FIND`; on success `EXECUTE` the
CFA, otherwise `NUMBER` and push the literal in interpret mode, or compile
`LITERAL` in compile mode. `WORD` copies into the 128-byte `tib`; each
iteration clobbers it, so top-level `WORD … FIND` probes across iterations
are probe artifacts only — threaded bodies are unaffected.

### Bootstrap (Forth, not assembly)

```forth
: CREATE WORD CREATE-HEADER CREATE-RT@ , 0 , ;
: VARIABLE CREATE HERE 4 ALLOT 0 SWAP ! DOES> ;
: IF 0BRANCH-CFA , HERE DUP 4 + HERE! ; IMMEDIATE
: DO DO-CFA , HERE ; IMMEDIATE
: LOOP LOOP-CFA , HERE DUP , HERE ROT - 0 SWAP - SWAP ! ; IMMEDIATE
: U. ( u -- ) DUP 10 /MOD >R DUP 0= IF DROP ELSE RECURSE THEN R> SWAP DROP 48 + EMIT ;
: . DUP 0< IF 45 EMIT NEGATE THEN U. ;
```

### `CYCLES` — hardware cycle counter

Added for the §7 benchmark; reads the Xtensa `ccount` register:

```asm
w_cycles:                    /* CYCLES ( -- n ) hardware cycle counter (ccount) */
    rsr a2, ccount
    addi a9, a9, -4
    s32i a2, a9, 0
    j next
```

## Cooperative multitasking

Implemented from `../forth_cooperative_multitasking_specification.md`,
adapted to this kernel's register/stack conventions. Tasks are colon-word
execution contexts sharing one dictionary (`STATE`/`LATEST`/`HERE` stay
shared); only IP, DSP, and RSP switch, and switches happen only at
dispatch boundaries inside `MS` — never inside a `call8` C call.

| Word | Stack effect | Description |
|---|---|---|
| `MS?` | `( -- ms )` | Monotonic milliseconds (FreeRTOS tick counter, 10 ms resolution at `CONFIG_FREERTOS_HZ=100`). |
| `MS` | `( n -- )` | Suspend the current task for `n` ms, save its context, and run the scheduler: scan the priority-sorted task list (lower value = higher priority), pick the first time- and semaphore-ready task, or sleep until the earliest `wake_at`. |
| `CREATE-TASK` | `( xt -- task_addr )` | Allocate a 54-cell TCB from an 8-slot pool (216 bytes each); `xt` must be a colon word CFA — its first body cell (`xt+4`) is pre-pushed onto the private RS, with a `task_done` sentinel beneath it so a finished task idles instead of halting. |
| `ADD-TASK` | `( task_addr -- )` | Insert into the `first_task` list, maintaining ascending `priority` order. |
| `PAUSE` | `( -- )` | `0 MS`. |
| `SET-PRIORITY` | `( task prio -- )` | Set TCB field `+3` (bytes `+12`). |
| `SET-SEM` | `( task sem_addr -- )` | Set TCB field `+1` (bytes `+4`); a task runs only if `*sem_addr != 0`. |

TCB layout (cells): `+0 wake_at`, `+1 *semaphore`, `+2 *next_task`,
`+3 priority`, `+4 DSP`, `+5 RSP`, `+6..+37` private data stack (32 cells),
`+38..+53` private return stack (16 cells). Stacks grow down; empty DS =
`TCB+152`, empty RS = `TCB+216`. The `NEXT` DIAG guards accept either the
global stacks or the current task's private buffers. The main task uses the
global stacks so the existing 46 checks are unaffected. `CREATE-TASK`
defaults to `priority 10`; obtain a CFA without executing via a colon
helper, e.g. `: GET-CFA WORD FIND DROP ;`, then
`GET-CFA INC-A CREATE-TASK DUP 1 SET-PRIORITY ADD-TASK`.

```forth
VARIABLE CNT-A
: INC-A 100 0 DO CNT-A @ 1+ CNT-A ! 10 MS LOOP ;
: GET-CFA WORD FIND DROP ;
GET-CFA INC-A CREATE-TASK DUP 1 SET-PRIORITY ADD-TASK
200 MS
CNT-A @ . CR
```

## Build and test

```bash
source /home/martin/esp/esp-idf/export.sh
cmake --build build-qemu -j10            # in firmware/
python3 -m esptool --chip esp32 merge-bin --output build-qemu/qemu_flash.bin \
    --pad-to-size 2MB 0x1000 build-qemu/bootloader/bootloader.bin \
    0x8000 build-qemu/partition_table/partition-table.bin 0x10000 build-qemu/forth.bin
python3 run_qemu_test.py                 # expects 46 ones + needles; exit 0
```

Notes:

- `idf.py` is broken on this host (Python 3.14 `asyncio/streams.py` corruption,
  no sudo); the build/flash/test pipeline above bypasses it entirely.
- QEMU runs `-M esp32 -m 4M -nographic` with flash/efuse drives and
  `wdt_disable`; kill orphan `qemu-system-xtensa` processes before rerunning.
- `forth.bin` is ~0x25c60 bytes (85% of the partition free).
- All correctness was verified by execution (`make`/`qemu`/`objdump`), never
  by mental assembly/stack simulation — the DIAG guards in `next` exist
  precisely to catch IP/stack corruption early.

## Benchmark (§7)

```forth
: BENCH 1000 0 DO DUP DROP LOOP ;
CYCLES 1 BENCH CYCLES SWAP DROP SWAP - . CR
```

Run twice (second run is warm-cache): first run 154675 cycles, second
108162 (~108 cycles/iteration for a `DUP`/`DROP`/`LOOP` iteration through
indirect dispatch). The `SWAP DROP SWAP -` ordering drops the seed `1`
and computes `c2 - c1` (top-minus-second is `c1 - c2`); getting this wrong
produces huge negative deltas.
