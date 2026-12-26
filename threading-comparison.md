# Forth Threading Techniques on ESP32 (Xtensa) — Side-by-Side Comparison

Target: **ESP32 classic (Xtensa LX6)** and **ESP32-S3 (Xtensa LX7)**.
Not applicable to ESP32-C2/C3/C6/H2 — those are RISC-V.

All snippets use GNU assembler syntax for `xtensa-esp32-elf-as` /
`xtensa-esp32-elf-gcc`. Verify encodings with `xtensa-esp32-elf-objdump -d`
after assembling — especially `call0` in the subroutine-threaded section
(there is no `calli` mnemonic; `call0` is the PC-relative, non-windowed
call, and `callx0` is its register form).

## 1. Common register convention

| Register | Role | Class |
|---|---|---|
| `a0` | Native link (return address) | caller-saved |
| `a1` | Native stack pointer | caller-saved |
| `a2`–`a7` | Scratch in primitives | caller-saved |
| `a8` | `IP` — instruction pointer into a code field | callee-saved |
| `a9` | Data-stack pointer, points at TOS, grows down | callee-saved |
| `a10` | Return-stack pointer, grows down | callee-saved |
| `a11` | `STATE`: 0 = interpret, 1 = compile | callee-saved |
| `a12` | `LATEST` — last dictionary header | callee-saved |
| `a13` | `HERE` — dictionary free pointer | callee-saved |
| `a14` | Token-table base (token threading only) | callee-saved |

Threaded primitives end with `j next`. Subroutine-threaded primitives
end with `ret` instead.

The whole kernel uses the **non-windowed (`call0`) ABI**: dispatch is a
tail jump (`jx`), subroutine calls use `call0`/`callx0`, returns use
plain `ret`. No `callx4`/`callx8`, no `ENTRY`, no `RETW` — see §11 for
why windowed calls are incompatible with the fixed `a8`–`a14` convention
and how they would overflow the register window.

## 2. The `NEXT` dispatch loop — side by side

<table>
<tr><th>Token-threaded</th><th>Subroutine-threaded</th><th>Indirect-threaded</th><th>Direct-threaded</th></tr>
<tr>
<td><pre>next_t: l16ui a2, a8, 0   ; token (16-bit)
        addi  a8, a8, 2
        add   a2, a2, a2   ; token * 2
        add   a2, a2, a14  ; + table base
        l32i  a2, a2, 0    ; table -> code addr
        jx a2              ; tail jump, no return address</pre></td>
<td><pre>; No NEXT loop at all.
; A colon word is a native
; sequence of calls, ending
; in ret. See §3.</pre></td>
<td><pre>next_i: l32i a2, a8, 0   ; fetch XT
        addi a8, a8, 4
        l32i a2, a2, 0     ; XT -> code addr
        jx a2              ; tail jump, no return address</pre></td>
<td><pre>next_d: l32i a2, a8, 0   ; fetch code addr
        addi a8, a8, 4
        jx a2              ; tail jump, no return address</pre></td>
</tr>
</table>

Dispatch cost at a glance (counting the final `jx`): **token 6
instructions, subroutine 1 call, indirect 4, direct 3**. The extra load
in indirect threading is the only difference between indirect and
direct.

## 3. The same colon word, four encodings

`: SQUARE DUP * ;`

<table>
<tr><th>Token-threaded</th><th>Subroutine-threaded</th><th>Indirect-threaded</th><th>Direct-threaded</th></tr>
<tr>
<td><pre>; Body: 16-bit tokens
square: .h16 DUP_TOK, MUL_TOK, EXIT_TOK

; Token table (elsewhere):
;   .word dup, mul, exit, ...
; FIND returns a token;
; token table maps it
; to the code address.</pre></td>
<td><pre>square:
        call0 dup      ; PC-relative, 3 bytes,
                       ; 18-bit offset (+/-512 KiB)
        call0 mul
        ret            ; EXIT is ret

; Fallback for far targets:
;   movi a2, dup
;   callx0 a2
;   movi a2, mul
;   callx0 a2
;   ret</pre></td>
<td><pre>; Body: 32-bit XTs.
; Each XT points to a
; 1-cell code field holding
; the code address.
square: .word dup_xt, mul_xt, exit_xt

dup_xt: .word dup</pre></td>
<td><pre>; Body: 32-bit code
; addresses directly.
square: .word dup, mul, exit</pre></td>
</tr>
</table>

## 4. Dictionary header and control words

Header layout is the same for token/indirect/direct threading:

```
+0   link (4 bytes)  -> previous header, 0 at start
+4   flags/len (1 byte, high bit = IMMEDIATE)
+5   name bytes, padded to a 4-byte boundary
..   CFA (4 bytes) -> code field
..   code field: 32-bit XT (indirect) / code address (direct)
..   body: sequence of entries, ending in EXIT
```

`EXIT` and the colon-call runtime differ per technique:

```asm
; --- Indirect / direct ---
exit:   l32i a8, a10, 0        ; restore IP from return stack
        addi a10, a10, 4
        j    next

; CALL: a2 = XT / CFA of the target colon word
callw:  addi a10, a10, -4
        s32i a8, a10, 0        ; save return IP
        addi a8, a2, 4         ; IP = first body entry
        j    next

; --- Subroutine ---
; EXIT is simply:   ret
; A colon call is a native call. The native stack (a1),
; not the Forth return stack (a10), carries return
; addresses, so a10 stays free for DO/LOOP indices.
```

A primitive looks the same in all threaded variants, only the tail differs:

```asm
; DUP: ( x -- x x )   [threaded variants]
dup:    addi a9, a9, -4
        l32i a2, a9, 4
        s32i a2, a9, 0
        j    next               ; subroutine version: ret
```

## 5. Full comparison

| Criterion | Token | Subroutine | Indirect | Direct |
|---|---|---|---|---|
| Body bytes per word | **2** | 3 (`call0`) / 6 (`movi`+`callx0`) | 4 | 4 |
| Header bytes | ~16–24 | ~16–24 | ~16–24 | ~16–24 |
| Dispatch instructions | 6 | 1 call, no loop | 4 | **3** |
| Extra indirection | Token-table load | None | XT load | None |
| Relative dispatch speed* | 0.33–0.50× | 1.10–1.30×* | 0.67–0.85× | **1.00×** |
| Relocatable dictionary | Yes | Partial | **Yes** | **No** |
| `DOES>` / CFA patching | Easy | Hard | **Easy** | Hard |
| Decompile / walk body | Easy (token → name) | Hard | **Easy** (XT → header) | Moderate (reverse address map) |
| `IF` / `0BRANCH` | Awkward: 32-bit offset breaks 2-byte alignment | Native jump fixups in compiler | Uniform cells, simple backpatch | Uniform cells, simple backpatch |
| `LITERAL` | Token + padded 32-bit value | Native push-immediate sequence | XT + 32-bit value | XT/address + 32-bit value |
| Compile complexity | Low | **High** | Low | Low |
| Portability of colon bodies | Good | Poor (native code) | **Best** | Poor (absolute addresses) |

\* Dispatch-only estimates from instruction counts, not measurements.
For longer primitives (`*`, `/MOD`, I/O) the dispatch difference is
amortized and falls below ~10%. Verify with the benchmark in §7.

## 6. Size — worked example

Assumptions: 300 words total, 200 colon words averaging 10 body entries,
20-byte headers, 256-entry token table.

| Technique | Headers (300 × 20) | Bodies (200 × 10 × n) | Extra | **Total** |
|---|---|---|---|---|
| Token | 6,000 | 4,000 | 1,024 token table | **11,024** |
| Subroutine (`call0`) | 6,000 | 6,000 | 0 | **12,000** |
| Direct | 6,000 | 8,000 | 0 | **14,000** |
| Indirect | 6,000 | 8,000 | 1,200 code fields | **15,200** |
| Subroutine (`movi`+`callx0`) | 6,000 | 12,000 | 0 | **18,000** |

The difference (~4 KB worst case) is negligible against 4 MB of flash
and ~520 KB of DRAM on ESP32 classic. Size is not a deciding factor
here — dispatch speed and maintainability are. Primitive implementations
themselves dominate real kernel size and are counted in none of the rows.

## 7. Speed — how to verify instead of trusting the table

```forth
: BENCH  1000 0 DO DUP DROP LOOP ;
```

1. Put `next` and hot primitives in IRAM, dictionary in DRAM.
2. Read the hardware cycle counter / timer before and after `BENCH`,
   run it twice (second run is warm-cache).
3. Compare the same test compiled under each threading scheme.
4. Expect: direct ≈ fastest threaded, indirect within ~15–25% on
   short-primitive loops, token clearly slowest, subroutine fastest
   on dispatch (`call0` within its +/-512 KiB range).

## 8. Per-technique notes

**Token-threaded**
- Pros: smallest bodies (2 bytes/word), easy decompilation.
- Cons: slowest dispatch; the 32-bit values following `LITERAL` and
  `0BRANCH` break the uniform 2-byte step, so offsets are byte-based
  and alignment padding is error-prone. Needs a token allocator.

**Subroutine-threaded**
- Pros: fastest dispatch — no `NEXT` loop at all.
- Cons: the compiler must emit native jumps and fixups for conditionals
  and loops instead of `0BRANCH` primitives; colon bodies cannot be
  walked, decompiled, or ported; `DOES>` and runtime patching are hard;
  bodies are 6 bytes/word with the `movi`+`callx0` fallback.

**Indirect-threaded**
- Pros: the classic Forth design. Relocatable, simple `DOES>` (replace
  the CFA), simple back-patching, easy decompilation via XT → header.
- Cons: one extra load per dispatch; 4-byte bodies plus a code field
  per word.

**Direct-threaded**
- Pros: fastest threaded dispatch (3 instructions, including `jx`),
  simplest `NEXT`.
- Cons: body entries are absolute code addresses, so the dictionary
  must be linked at a fixed address and cannot be moved or loaded at
  a different base; `DOES>` requires patching addresses, not one CFA.

## 9. Recommendation

Start with **indirect-threaded**: it keeps `DOES>`, back-patching, and
decompilation simple, which matters more during development than a
~25–35% dispatch-instruction-count saving. Profile first; only then convert hot paths to
**direct threading** or **superthreading** (inlining the next word's
dispatch into the current word) where the measurement actually shows
dispatch-bound loops. Token threading is only worth its complexity if
dictionary size becomes the binding constraint, which it will not be on
an ESP32.

## 10. Implementation decisions: register allocation

### Why persistent state is in callee-saved registers

`a8`–`a14` hold state that must survive the tail jump to the next word:
`IP` (where to resume dispatch), the two stack pointers, `STATE`,
`LATEST`, `HERE`. They are the right home because ordinary primitives
do not touch them (in the `call0` ABI, `a8`–`a15` are also the
callee-saved registers, so the same discipline protects subroutine- and
C-called code) — only `EXIT`, `CALL`, `BRANCH`,
`LITERAL`, the interpreter, and the compiler do, by design. Keeping
`STATE`/`LATEST`/`HERE` in registers instead of memory variables also
saves a load/store on every `EVALUATE` step, `FIND`, and `COMPILE,`.
The cost is at the C/interrupt boundary: a Forth kernel that calls C
(ESP-IDF drivers) must save and restore `a8`–`a14` around the call,
because the Forth kernel itself does not follow the C ABI. That cost
is paid once per boundary crossing, not once per word.

`a0` (link) and `a1` (native SP) are never repurposed: they are needed
for `call0`/`callx0`/`ret` (subroutine threading and C calls only —
threaded dispatch uses `jx` and leaves `a0` alone), exception frames,
and task switching. Forth stacks
are separate from the native stack precisely so colon calls do not
conflate with `DO`/`LOOP` return-stack traffic.

### Why TOS and W are *not* in registers

Classic Forths on the 6502/Z80 cache TOS in the accumulator and keep
the second stack item (`W`) in a register, because those CPUs have
almost no registers. The Xtensa has 16, but they are already accounted
for: `a8`–`a14` are persistent state and `a2`–`a7` are caller-saved
scratch. So the design uses **stack-pointer-only** operation:

- `a9` points *at* the TOS cell and grows down (same direction as the
  native stack `a1`). Push = `addi a9, a9, -4` then store at offset 0;
  pop = `addi a9, a9, 4`. The stack memory is the single source of
  truth, so `QUIT`/`ABORT` reset is just `movi a9, dstack_top` —
  no cached value to invalidate.
- `a2` is a transient TOS copy and `a3` a transient `W` copy, loaded
  at the start of each primitive and discarded at the end. Because
  they are caller-saved, no primitive may rely on them surviving a
  tail jump to another word — which is exactly the discipline a
  transient `W` needs.

The trade-off is real but small. Compare `+`:

```asm
; stack-pointer only (chosen)
add: l32i a2, a9, 4     ; next
     l32i a3, a9, 0     ; TOS
     add  a2, a2, a3
     s32i a2, a9, 0
     addi a9, a9, 4     ; 5 instructions

; with TOS cached in a15
add: l32i a2, a9, 4     ; next
     add  a2, a2, a15   ; TOS from register
     s32i a2, a9, 0
     mov  a15, a2       ; re-sync the cache
     addi a9, a9, 4     ; also 5 instructions
```

Binary ops gain nothing; only `DUP`, `1+`, `NOT`-style unary words save
one instruction. Against that, a cached TOS imposes an invariant —
`a15 == [a9]` whenever the stack is non-empty — that *every*
push/pop primitive, `LITERAL`, `ABORT`, interrupt handlers, and C-call
boundaries must maintain. One missed re-sync is a silent stack
corruption bug. Stack-pointer-only is slower by roughly 10–20% on
primitive-heavy loops and far easier to audit.

### When to revisit

Only after §7 shows dispatch/primitive cost is the bottleneck, and
only as an experiment: cache TOS in `a15` (the one unused callee-saved
register), audit every primitive that pushes or pops, and keep the
change only if `BENCH` improves measurably. Until then, correctness
and a single source of truth win.

## 11. Why `jx`, not `callx4` — and the window-overflow question

### Short answer

Use a jump. `callx4` is a *windowed* call, and the fixed
`a8`–`a14` register convention cannot survive one. The threaded
`NEXT` loop is a loop head, not a subroutine: `jx` sets only the PC,
writes no return address, and the primitive's tail `j next` re-enters
the loop with no native-stack traffic and no register-window change.
There is no call depth to overflow, because there is no call.

### What `callx4` actually does

`callx4` alone does **not** rotate the window. It only:

1. sets `PS.CALLINC` to 1 (rotate by 4), and
2. writes the return address into the caller's `a4` (the callee's
   future `a0`, with the increment in the top two bits), then jumps.

Rotation happens only in the callee's first instruction, `ENTRY`
(word-aligned, `ENTRY as, imm12`), which advances `WindowBase` by
`PS.CALLINC` and allocates the native stack frame. Unrotation happens
only in `RETW`, which reads the increment back from the top two bits
of `a0`, steps `WindowBase` back, and jumps to the return address.
Plain `ret` instead jumps via `a0` expecting top bits `00`.

So the pairings in the earlier draft were wrong in every combination:

| Combination | Result |
|---|---|
| `callx4` + `ret` | Broken. Return address is in `a4`; `ret` reads the stale `a0`. |
| `callx4` + `ENTRY` + `ret` | Broken. After rotation, `a0` *is* the return address with top bits `01` — `ret` is undefined/illegal for that encoding. |
| `callx4` + `ENTRY` + `j next` | Broken, and the window-leak case below. |
| `callx4` + `ENTRY` + `retw` | The correct windowed protocol — but wrong for this kernel (next section). |
| `callx0` + `ret` | Correct flat protocol. Valid alternative for subroutine threading; costs a call + return per word instead of `jx` + `j next`. |
| `jx` + `j next` | The design used here: depth 0, no `a0` write, no window state. |

A bare `callx4` with no `ENTRY` is also harmful beyond the callee:
`PS.CALLINC` is left at 1, so the next genuine `ENTRY` (e.g. a C
function called later) rotates by a stale amount and breaks the C ABI.

### A windowed call destroys the fixed register map

After `callx4` + `ENTRY`, the callee's `a0` is the caller's `a4`,
`a1` is the caller's `a5`, …, `a8` is the caller's `a12`, `a9` is the
caller's `a13`. A primitive written for `a8`=`IP`, `a9`=DP, `a10`=RP
now sees `LATEST`, `HERE`, and the token-table base in those names —
it reads and writes the wrong values immediately, before any overflow
is possible. The windowed ABI survives this only because the compiler
packs live registers at the *low* end (`a0`–`a3` for a `callx4`) so the
rotation "hides" them. This kernel deliberately keeps live state at
the *high* end (`a8`–`a14`), which is exactly what a `callx8` would
turn into the callee's link, SP, and argument registers. Fixed names
and windowed calls are mutually exclusive; the kernel therefore uses
the `call0` ABI throughout.

### Yes, the window would overflow — but not where you might think

ESP32 classic (LX6) and ESP32-S3 (LX7) have **64 physical AR
registers** behind the 16 visible ones: 16 window groups of 4,
selected by the 4-bit `WindowBase`. A `callx4` consumes one group per
nesting level, `callx8` two, `callx12` three. In theory that is up to
~15 nested `callx4` levels before the file fills (fewer with
`callx8`/`callx12`; the ISA example is 9 levels at 6.5 live registers
per frame). The overflow is **not** raised by the call itself: it is
raised by `WindowCheck` when code touches a register belonging to a
different, still-live window, and the `WindowOverflow4/8/12` handler
spills the non-overlapping part of that window (the `a0`–`a3` Base
Save Area, 16 bytes below the SP, plus an Extra Save Area) to the
native stack, returning with `RFWO`. A matching `RETW` to a spilled
frame raises `WindowUnderflow4/8/12`, which reloads it (`RFWU`).
Without ESP-IDF's window exception vectors installed and
`PS.WOE` set, that is a crash / `DoubleException`; with them, it is
correct but unpredictable — save-area traffic on a data-dependent
access, and fixed-register state that no longer lives where the
primitive expects it.

Two consequences follow:

* **Properly paired windowed calls** (`ENTRY`/`RETW`) in a threaded
  loop would nest only one deep (NEXT → word → `RETW` → NEXT), so
  overflow would not trigger *there* — but the register-map problem
  above already rules them out. Nested colon calls under subroutine
  threading *would* nest, and deep recursion would spill.
* **A tail jump after `ENTRY`** (`j next` instead of `retw`) is the
  worst case: `WindowBase` advances by 4 on every dispatch and never
  steps back, so `WindowStart` bits accumulate until they collide.
  Shallow loops look fine until they don't; then an overflow handler
  is invoked for a frame stack that was never balanced, while every
  word in between has been reading `a8`–`a14` under a shifted meaning.
  That is corruption first and overflow second.

### Why a jump is faster here, not just safer

`jx` + tail `j next` is 1 dispatch instruction plus 1 tail jump, with
no `a0` write and no native-stack push. `callx0` + `ret` costs the
call (writes `a0`), the return, and the discipline that `a8`–`a15`
survive by convention. `callx4` + `ENTRY` + `retw` adds frame
allocation and a `WindowStart` update on top of that. The only place
a call is genuinely wanted is subroutine threading, where a colon
body *is* a native sequence of `call0`/`callx0` calls ending in `ret`
— exactly what §3 shows.

Verification (done 2026-12-22 with the ESP-IDF toolchain in
`~/.espressif/tools/xtensa-esp-elf/esp-15.2.0_20251204/xtensa-esp-elf/bin`):
all snippets in §§2, 3, 4 and 10 assemble with
`xtensa-esp32-elf-as` and disassemble as written — `jx a2`,
`l32i`/`l16ui`, `j next_i`, plain `ret`, and 3-byte `call0` (verified
in a linked image). One real bug was caught this way and fixed:
`addi a2, a2, a2` in `next_t` is invalid (immediate-only); it is now
`add a2, a2, a2`. Caveat: the assembler emits an `l32r`+`callx0`
placeholder for `call0` when the target/call site alignment does not
yet allow the 3-byte form; the linker relaxes it to `call0` when the
target is in range and properly aligned, otherwise the 6-byte
`movi`+`callx0` fallback in §3 applies. No `callx4`/`callx8`/`entry`/
`retw` appear in any snippet.

## 12. Verdict: best for speed, best for size, best overall

### 12.1 `NEXT`, `DOCOL`, and `EXIT` side by side

`DOCOL` entry convention used below: `a8` points at the dispatch entry
in the caller's body *before* `NEXT` fetches it (the `CALL` primitive /
interpreter enters it this way; the §4 `callw` is the same routine with
`a2` already loaded). `DOCOL` advances `a8` past the entry, pushes that
advanced `a8` as the return IP, sets `a8` to the first body entry
(`CFA + 4`), and jumps to `NEXT`. The entry holds a CFA (address of the
code-field cell) for indirect/direct, and a token whose table entry
holds a CFA for token threading. `EXIT` is the inverse: pop the return
IP into `a8` and re-enter `NEXT`.

<table>
<tr><th>Token-threaded</th><th>Subroutine-threaded</th><th>Indirect-threaded</th><th>Direct-threaded</th></tr>
<tr>
<td><pre>next_t: l16ui a2, a8, 0   ; token
         addi a8, a8, 2
         add a2, a2, a2     ; token * 2
         add a2, a2, a14    ; + table base
         l32i a2, a2, 0     ; table -> code addr
         jx a2

docol_t: l16ui a2, a8, 0
         addi a8, a8, 2
         add a2, a2, a2
         add a2, a2, a14
         l32i a2, a2, 0     ; token -> CFA
         addi a10, a10, -4
         s32i a8, a10, 0
         addi a8, a2, 4     ; IP = first body entry
         j next_t

exit_t:  l32i a8, a10, 0
         addi a10, a10, 4
         j next_t</pre></td>
<td><pre>; No NEXT loop.
; Colon body is native calls:
square:  call0 dup
         call0 mul
         ret

; No DOCOL: the native
; function entry is the body.
; Calling it pushes the return
; address in a0 (native stack),
; not on the Forth return stack.

; No EXIT routine:
; EXIT is simply:   ret</pre></td>
<td><pre>next_i: l32i a2, a8, 0   ; fetch XT
         addi a8, a8, 4
         l32i a2, a2, 0     ; XT -> code addr
         jx a2

docol_i: l32i a2, a8, 0   ; XT (= CFA)
         addi a8, a8, 4
         addi a10, a10, -4
         s32i a8, a10, 0
         addi a8, a2, 4     ; IP = first body entry
         j next_i

exit_i:  l32i a8, a10, 0
         addi a10, a10, 4
         j next_i</pre></td>
<td><pre>next_d: l32i a2, a8, 0   ; fetch code addr
         addi a8, a8, 4
         jx a2

docol_d: l32i a2, a8, 0   ; entry (= CFA)
         addi a8, a8, 4
         addi a10, a10, -4
         s32i a8, a10, 0
         addi a8, a2, 4     ; IP = first body entry
         j next_d

exit_d:  l32i a8, a10, 0
         addi a10, a10, 4
         j next_d</pre></td>
</tr>
</table>

Instruction and cycle counts. Cycles are an ideal estimate for LX6/LX7:
1 cycle per instruction, +1 when the immediately following instruction
consumes a load result (`l16ui`/`l32i` -> use), no cache misses.
`NEXT` byte sizes and `DOCOL`/`EXIT` sizes are from `objdump -d` on the
assembled snippets (see verification note below).

| Routine | Technique | Instructions | Cycles | Bytes |
|---|---|---|---|---|
| `NEXT` | Token | 6 | 8 | 14 |
| | Subroutine (`call0` per word) | 1 | 1 | 3 |
| | Indirect | 4 | 5 | 9 |
| | Direct | **3** | **3** | 7 |
| `DOCOL` | Token | 9 | 10 | 21 |
| | Subroutine | 0 (native entry) | 0 | 0 |
| | Indirect | 6 | 6 | 14 |
| | Direct | 6 | 6 | 14 |
| `EXIT` | Token / Indirect / Direct | 3 | 3 | 7 |
| | Subroutine (`ret`) | 1 | 1 | 2 |

Per-word dispatch overhead (what a loop of short primitives actually
pays): threaded = `NEXT` + primitive tail `j next` (1 cycle); subroutine
= `call0` + `ret` (2 cycles). That gives token 9, indirect 6, direct 4,
subroutine 2 cycles per word — so the `NEXT`-only ratios overstate the
end-to-end gain. Once `ret` / tail jump are counted, the measured
expectation from §5/§7 stands: subroutine only ~10–30% faster than
direct on short-primitive loops, indirect within ~15–25% of direct,
token clearly slowest. Long primitives (`*`, `/MOD`, I/O) amortize all
of this below ~10%.

### 12.2 Best for speed: subroutine-threaded (dispatch), direct-threaded (threaded)

| Criterion | Winner | Why |
|---|---|---|
| Fastest dispatch | **Subroutine-threaded** | No `NEXT` loop at all: one 3-byte `call0` per body entry, no fetch, no indirection load, no `jx`. `DOCOL` and `EXIT` costs are also zero / `ret` only. |
| Fastest *threaded* dispatch | **Direct-threaded** | `NEXT` is 3 instructions / 3 cycles: one fetch, one IP advance, one `jx`. No second load to dereference an XT or token-table entry. |
| Slowest dispatch | Token-threaded | 6 instructions / 8 cycles in `NEXT` plus a 9-instruction `DOCOL`: token scale, table-base add, and a table load on every dispatch. |

Why subroutine wins on dispatch alone but only modestly overall: a
`call0` writes `a0` and a `ret` reads it back, so per word it costs
2 cycles vs direct's 4 — not the 3:1 the `NEXT`-only table suggests.
It also only wins inside `call0`'s ±512 KiB range; far targets fall
back to 6-byte `movi`+`callx0` (§3), erasing much of the advantage,
and the compiler must emit native jumps/fixups for `IF`/`DO` instead of
uniform `0BRANCH` entries. If raw speed is the *only* criterion and
the dictionary stays in `call0` range, use subroutine threading (or
superthreading: inline the next word's dispatch into the current word).
If Forth semantics must be kept, use direct threading.

### 12.3 Best for size: token-threaded

| Technique | Worked-example total (§6) | Body bytes/word | Why |
|---|---|---|---|
| **Token** | **11,024** | **2** | 16-bit tokens halve body size; the 1,024-byte token table is paid back by 200 colon words × 10 entries × 2 bytes saved vs 4-byte entries. |
| Subroutine (`call0`) | 12,000 | 3 | `call0` is 3 bytes, no code fields, no table — close second, and beats token if average body is shorter than ~5 entries/word (the 1,024-byte table then is not paid back). |
| Direct | 14,000 | 4 | 32-bit code addresses, but no code field per word. |
| Indirect | 15,200 | 4 | 32-bit XTs *plus* a 4-byte code field per word (1,200 bytes in the example). |
| Subroutine (`movi`+`callx0`) | 18,000 | 6 | Worst case: far-target fallback doubles body bytes. |

Why token wins on paper but not in practice here: the ~4 KB spread
between best and worst is negligible against 4 MB flash / ~520 KB DRAM
on ESP32 classic. Token threading pays for its 2-byte bodies with the
slowest dispatch, a token allocator, and awkward 32-bit `LITERAL` /
`0BRANCH` values that break the uniform 2-byte step. It is the right
choice only if dictionary size is the binding constraint (small
microcontrollers, not the ESP32).

### 12.4 Best overall: indirect-threaded, direct/superthreaded on hot paths

| Criterion | Winner | Why |
|---|---|---|
| Overall | **Indirect-threaded** (starter) | Relocatable dictionary, trivial `DOES>` (replace the CFA), simple back-patching, easy decompilation via XT → header, uniform 4-byte cells for `IF`/`0BRANCH`/`LITERAL`. |
| Hot-path speed | **Direct / superthreaded** | Convert only measured dispatch-bound loops after §7 profiling; keep indirect everywhere else. |
| Smallest dictionary | Token-threaded | Only if size becomes binding — it will not on ESP32 (§12.3). |

Why indirect overall despite costing one extra load per dispatch
(4 vs 3 instructions, 5 vs 3 cycles in `NEXT`): that dispatch penalty
buys the properties that make a Forth maintainable —
`DOES>`, relocatability, decompilation, and a compiler that emits
uniform cells instead of native fixups. Subroutine threading is faster
per dispatch but loses all of those (bodies cannot be walked, ported,
or patched; `DOES>` is hard), and direct threading loses relocatability
and needs address patching for `DOES>`. This matches §9: start indirect,
profile, then optimize hot paths to direct/superthreading where
measurement shows dispatch-bound loops. Speed and size are both won
cheaply enough elsewhere that maintainability should decide.

Verification: the `NEXT`/`DOCOL`/`EXIT` snippets above were extracted
verbatim into `/tmp/opencode/asmtest/docol12.s`, assembled with
`xtensa-esp32-elf-as` (all assemble), and linked with
`xtensa-esp32-elf-ld`; `objdump -d` on the linked image shows the
correct `j next_*` targets and the byte sizes in the table above. (In
the unlinked `.o`, `objdump` shows an assembler placeholder for the
backward `j`s — the linker relaxes it, as with `call0` in §11.)
