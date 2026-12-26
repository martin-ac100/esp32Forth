/* ITC Forth kernel — indirect-threaded starter (see threading-comparison.md §12).
   Registers: a8=IP, a9=data SP (points at TOS), a10=return SP,
              a11=STATE, a12=LATEST, a13=HERE; a2-a7 scratch.
   Body cells hold CFA addresses; CFA cells hold code addresses.
   NEXT: l32i a2,a8,0 / addi a8,a8,4 / l32i a4,a2,0 / jx a4
   Primitives tail-jump `j next`. Native helpers use call0/ret.
   No callx4, ENTRY, RETW. Literal pool at end (l32r is forward-only). */
    .section .iram1.text
    .align 4
    .global next
    .global forth_run
    .global forth_task_entry
    .global forth_set_bootstrap

/* ---------- dispatch ---------- */
next:
    /* DIAG: IP (a8) must be in DRAM (top nibble 0x3) or IRAM (0x4).
       Anything else (e.g. a native return address 0x8xxxxxxx) means the
       persistent window was clobbered -> save state and halt. */
    srli a7, a8, 28
    beqi a7, 3, 1f
    beqi a7, 4, 1f
    j .Ldiag_bad_ip
1:
    /* DIAG: HERE (a13) must be in [dict_start, tib). */
    l32r a7, .L_dict_start
    blt a13, a7, .Ldiag_bad_ip
    l32r a3, .L_tib
    bgeu a13, a3, .Ldiag_bad_ip
    /* DIAG: data SP (a9) must be in the global stack [ds_stack, ds_top]
       (ds_top = empty stack) or in the current task's private DS buffer
       [TCB+24, TCB+152] (TCB+152 = empty). */
    l32r a7, .L_ds_top
    addi a7, a7, 4
    l32r a3, .L_ds_stack
    blt a9, a3, .Lds_tcb
    bgeu a9, a7, .Lds_tcb
    j .Lds_ok
.Lds_tcb:
    l32r a3, .L_cur_task
    l32i a3, a3, 0
    beqz a3, .Ldiag_bad_ip
    addi a7, a3, 24
    addi a4, a3, 156
    blt a9, a7, .Ldiag_bad_ip
    bgeu a9, a4, .Ldiag_bad_ip
.Lds_ok:
    /* DIAG: return SP (a10) must be in the global stack [rs_stack, rs_top]
       (rs_top = empty) or in the current task's private RS buffer
       [TCB+152, TCB+216] (TCB+216 = empty). */
    l32r a7, .L_rs_top
    addi a7, a7, 4
    l32r a3, .L_rs_stack
    blt a10, a3, .Lrs_tcb
    bgeu a10, a7, .Lrs_tcb
    j .Lrs_ok
.Lrs_tcb:
    l32r a3, .L_cur_task
    l32i a3, a3, 0
    beqz a3, .Ldiag_bad_ip
    addi a7, a3, 152
    addi a4, a3, 220
    blt a10, a7, .Ldiag_bad_ip
    bgeu a10, a4, .Ldiag_bad_ip
.Lrs_ok:
    l32i a2, a8, 0
    addi a8, a8, 4
    l32i a4, a2, 0
    jx a4

.Ldiag_bad_ip:
    /* Save a0-a15 + PS into the diagnostic block, set flag, halt. */
    l32r a2, .L_diag_base
    s32i a0, a2, 0
    s32i a1, a2, 4
    s32i a2, a2, 8
    s32i a3, a2, 12
    s32i a4, a2, 16
    s32i a5, a2, 20
    s32i a6, a2, 24
    s32i a7, a2, 28
    s32i a8, a2, 32
    s32i a9, a2, 36
    s32i a10, a2, 40
    s32i a11, a2, 44
    s32i a12, a2, 48
    s32i a13, a2, 52
    s32i a14, a2, 56
    s32i a15, a2, 60
    rsr a3, PS
    s32i a3, a2, 64
    movi a3, 1
    s32i a3, a2, 68
    j .Ldiag_bad_ip

/* Entry via NEXT: a8 already advanced past the dispatch entry,
   a2 = CFA address. Push return IP, IP = CFA + 4. */
    .align 4
docol:
    addi a10, a10, -4
    s32i a8, a10, 0
    addi a8, a2, 4
    j next

    .align 4
w_exit_cfa: .word exit
exit:
    l32i a8, a10, 0
    addi a10, a10, 4
    j next

    .align 4
call:                       /* next cell = code address */
    l32i a2, a8, 0
    addi a8, a8, 4
    addi a10, a10, -4
    s32i a8, a10, 0
    jx a2

    .align 4
w_branch_cfa: .word branch
branch:                     /* next cell = signed offset from IP after fetch */
    l32i a2, a8, 0
    addi a8, a8, 4
    add a8, a8, a2
    j next

    .align 4
w_zbranch_cfa: .word zbranch
zbranch:                    /* ( flag -- ) */
    l32i a2, a9, 0
    addi a9, a9, 4
    l32i a4, a8, 0
    addi a8, a8, 4
    bnez a2, .Lnum_1_0
    add a8, a8, a4

.Lnum_1_0:    j next

    .align 4
w_literal_cfa: .word literal
literal:                    /* next cell = value */
    l32i a2, a8, 0
    addi a8, a8, 4
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

/* ---------- stack ops ---------- */
    .align 4
w_dup_cfa: .word w_dup
w_dup:
    l32i a2, a9, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_drop_cfa: .word w_drop
w_drop:
    addi a9, a9, 4
    j next

    .align 4
w_swap_cfa: .word w_swap
w_swap:
    l32i a2, a9, 0
    l32i a4, a9, 4
    s32i a2, a9, 4
    s32i a4, a9, 0
    j next

    .align 4
w_over_cfa: .word w_over
w_over:
    l32i a2, a9, 4
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_rot_cfa: .word w_rot
w_rot:
    l32i a2, a9, 0          /* TOS */
    l32i a4, a9, 4          /* 2nd */
    l32i a5, a9, 8          /* 3rd */
    s32i a4, a9, 8
    s32i a2, a9, 4
    s32i a5, a9, 0
    j next

    .align 4
w_tor_cfa: .word w_tor
w_tor:                      /* >R ( x -- ) */
    l32i a2, a9, 0
    addi a9, a9, 4
    addi a10, a10, -4
    s32i a2, a10, 0
    j next

    .align 4
w_rfrom_cfa: .word w_rfrom
w_rfrom:                    /* R> ( -- x ) */
    l32i a2, a10, 0
    addi a10, a10, 4
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

/* ---------- arithmetic / logic ---------- */
    .align 4
w_plus_cfa: .word w_plus
w_plus:                     /* ( a b -- a+b ) */
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    add a2, a4, a2
    s32i a2, a9, 0
    j next

    .align 4
w_minus_cfa: .word w_minus
w_minus:                    /* ( a b -- a-b ) */
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    sub a2, a4, a2
    s32i a2, a9, 0
    j next

    .align 4
w_mul_cfa: .word w_mul
w_mul:                      /* ( a b -- a*b ) */
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    mull a2, a4, a2
    s32i a2, a9, 0
    j next

    .align 4
w_and_cfa: .word w_and
w_and:
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    and a2, a4, a2
    s32i a2, a9, 0
    j next

    .align 4
w_or_cfa: .word w_or
w_or:
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    or a2, a4, a2
    s32i a2, a9, 0
    j next

    .align 4
w_xor_cfa: .word w_xor
w_xor:
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    xor a2, a4, a2
    s32i a2, a9, 0
    j next

    .align 4
w_invert_cfa: .word w_invert
w_invert:
    l32i a2, a9, 0
    movi a4, -1
    xor a2, a2, a4
    s32i a2, a9, 0
    j next

    .align 4
w_eq_cfa: .word w_eq
w_eq:                       /* ( a b -- flag ) -1 if equal else 0 */
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    sub a2, a4, a2
    movi a4, -1
    beqz a2, .Lnum_1_1
    movi a4, 0

.Lnum_1_1:    s32i a4, a9, 0
    j next

    .align 4
w_lt_cfa: .word w_lt
w_lt:                       /* ( a b -- flag ) -1 if a<b (signed) */
    l32i a2, a9, 0          /* b (TOS) */
    l32i a4, a9, 4          /* a */
    addi a9, a9, 4
    blt a4, a2, .Lnum_1_2
    movi a5, 0
    j .Lnum_2_0

.Lnum_1_2:    movi a5, -1

.Lnum_2_0:    s32i a5, a9, 0
    j next

    .align 4
w_oneplus_cfa: .word w_oneplus
w_oneplus:                      /* 1+ ( x -- x+1 ) */
    l32i a2, a9, 0
    addi a2, a2, 1
    s32i a2, a9, 0
    j next

    .align 4
w_oneminus_cfa: .word w_oneminus
w_oneminus:                     /* 1- ( x -- x-1 ) */
    l32i a2, a9, 0
    addi a2, a2, -1
    s32i a2, a9, 0
    j next

    .align 4
w_rshift_cfa: .word w_rshift
w_rshift:                      /* >> ( x n -- x>>n ) logical; SAR is implicit */
    l32i a2, a9, 0          /* n */
    l32i a4, a9, 4          /* x */
    addi a9, a9, 4
    ssr a2                  /* SAR = n (low 5 bits) */
    srl a4, a4             /* a4 = a4 >> SAR */
    s32i a4, a9, 0
    j next

    .align 4
w_lshift_cfa: .word w_lshift
w_lshift:                      /* << ( x n -- x<<n ); SAR is implicit, ssl pre-complements */
    l32i a2, a9, 0          /* n */
    l32i a4, a9, 4          /* x */
    addi a9, a9, 4
    ssl a2                  /* SAR = 32 - n (low 5 bits) */
    sll a4, a4             /* a4 = a4 << (32 - SAR) = a4 << n */
    s32i a4, a9, 0
    j next

    .align 4
w_gt_cfa: .word w_gt
w_gt:                         /* > ( a b -- flag ) -1 if a>b (signed) */
    l32i a2, a9, 0          /* b */
    l32i a4, a9, 4          /* a */
    addi a9, a9, 4
    blt a2, a4, .Lgt_true
    movi a5, 0
    j .Lgt_done
.Lgt_true:   movi a5, -1
.Lgt_done:   s32i a5, a9, 0
    j next

    .align 4
w_ge_cfa: .word w_ge
w_ge:                         /* >= ( a b -- flag ) -1 if a>=b (signed) */
    l32i a2, a9, 0          /* b */
    l32i a4, a9, 4          /* a */
    addi a9, a9, 4
    blt a4, a2, .Lge_false
    movi a5, -1
    j .Lge_done
.Lge_false:  movi a5, 0
.Lge_done:   s32i a5, a9, 0
    j next

    .align 4
w_le_cfa: .word w_le
w_le:                         /* <= ( a b -- flag ) -1 if a<=b (signed) */
    l32i a2, a9, 0          /* b */
    l32i a4, a9, 4          /* a */
    addi a9, a9, 4
    blt a2, a4, .Lle_false
    movi a5, -1
    j .Lle_done
.Lle_false:  movi a5, 0
.Lle_done:   s32i a5, a9, 0
    j next

    .align 4
w_neq_cfa: .word w_neq
w_neq:                       /* <> ( a b -- flag ) -1 if a<>b */
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 4
    sub a2, a4, a2
    movi a5, -1
    beqz a2, .Lneq_zero
    j .Lneq_done
.Lneq_zero:  movi a5, 0
.Lneq_done:  s32i a5, a9, 0
    j next

    .align 4
w_zero_gt_cfa: .word w_zero_gt
w_zero_gt:                   /* 0> ( x -- flag ) -1 if x>0 */
    l32i a2, a9, 0
    bltz a2, .Lzgt_false
    beqz a2, .Lzgt_false
    movi a5, -1
    j .Lzgt_done
.Lzgt_false: movi a5, 0
.Lzgt_done:  s32i a5, a9, 0
    j next

    .align 4
w_cellplus_cfa: .word w_cellplus
w_cellplus:                  /* CELL+ ( x -- x+4 ) */
    l32i a2, a9, 0
    addi a2, a2, 4
    s32i a2, a9, 0
    j next

    .align 4
w_cell_cfa: .word w_cell
w_cell:                      /* CELL ( -- 4 ) */
    movi a2, 4
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

/* ---------- memory ---------- */
    .align 4
w_fetch_cfa: .word w_fetch
w_fetch:                    /* @ ( addr -- x ) */
    l32i a2, a9, 0
    addi a9, a9, 4
    l32i a2, a2, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_store_cfa: .word w_store
w_store:                    /* ! ( x addr -- ) */
    l32i a2, a9, 4
    l32i a4, a9, 0
    addi a9, a9, 8
    s32i a2, a4, 0
    j next

    .align 4
w_cfetch_cfa: .word w_cfetch
w_cfetch:                   /* C@ ( addr -- c ) */
    l32i a2, a9, 0
    addi a9, a9, 4
    l8ui a2, a2, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_cstore_cfa: .word w_cstore
w_cstore:                   /* C! ( c addr -- ) */
    l32i a2, a9, 4
    l32i a4, a9, 0
    addi a9, a9, 8
    s8i a2, a4, 0
    j next

    .align 4
w_2fetch_cfa: .word w_2fetch
w_2fetch:                   /* 2@ ( addr -- x1 x2 ) x1=@addr, x2=@(addr+4) */
    l32i a2, a9, 0
    l32i a4, a2, 0
    l32i a5, a2, 4
    addi a9, a9, 4          /* pop addr */
    addi a9, a9, -4
    s32i a4, a9, 0          /* x1 */
    addi a9, a9, -4
    s32i a5, a9, 0          /* x2 (TOS) */
    j next

    .align 4
w_2store_cfa: .word w_2store
w_2store:                   /* 2! ( x1 x2 addr -- ) */
    l32i a2, a9, 0          /* addr */
    l32i a4, a9, 4          /* x2 */
    l32i a5, a9, 8          /* x1 */
    addi a9, a9, 12
    s32i a5, a2, 0          /* x1 @ addr */
    s32i a4, a2, 4          /* x2 @ addr+4 */
    j next

    .align 4
w_2drop_cfa: .word w_2drop
w_2drop:                   /* 2DROP ( x y -- ) */
    addi a9, a9, 8
    j next

    .align 4
w_2swap_cfa: .word w_2swap
w_2swap:                   /* 2SWAP ( a b c d -- c d a b ) */
    l32i a2, a9, 0
    l32i a4, a9, 4
    l32i a5, a9, 8
    l32i a6, a9, 12
    s32i a5, a9, 0          /* b -> TOS */
    s32i a6, a9, 4          /* a -> next */
    s32i a2, a9, 8          /* d -> third */
    s32i a4, a9, 12         /* c -> fourth */
    j next

    .align 4
w_2over_cfa: .word w_2over
w_2over:                   /* 2OVER ( a b c d -- a b c d a b ) */
    l32i a2, a9, 8
    l32i a4, a9, 12
    addi a9, a9, -8
    s32i a4, a9, 4          /* a -> second */
    s32i a2, a9, 0          /* b -> TOS */
    j next

    .align 4
w_2rot_cfa: .word w_2rot
w_2rot:                    /* 2ROT ( a b c d e f -- c d e f a b ) */
    l32i a2, a9, 0          /* f */
    l32i a4, a9, 4          /* e */
    l32i a5, a9, 8          /* d */
    l32i a6, a9, 12         /* c */
    l32i a7, a9, 16         /* b */
    l32i a3, a9, 20         /* a */
    s32i a6, a9, 20         /* c -> a slot */
    s32i a5, a9, 16         /* d -> b slot */
    s32i a4, a9, 12         /* e -> c slot */
    s32i a2, a9, 8          /* f -> d slot */
    s32i a3, a9, 4          /* a -> e slot */
    s32i a7, a9, 0          /* b -> f slot */
    j next

    .align 4
w_depth_cfa: .word w_depth
w_depth:                   /* DEPTH ( -- n ) (ds_top - a9)/4 */
    l32r a2, .L_ds_top
    sub a2, a2, a9
    srli a2, a2, 2
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_pick_cfa: .word w_pick
w_pick:                    /* PICK ( n -- x ) nth item, 0=TOS */
    l32i a2, a9, 0
    addi a9, a9, 4
    slli a2, a2, 2
    add a2, a9, a2
    l32i a2, a2, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_cycles_cfa: .word w_cycles
w_cycles:                    /* CYCLES ( -- n ) hardware cycle counter (ccount) */
    rsr a2, ccount
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

/* ---------- cooperative multitasking (see ../forth_cooperative_multitasking_specification.md) ----------
   TCB (54 cells, 216 bytes): +0 wake_at, +4 *semaphore, +8 *next_task,
   +12 priority (lower = higher), +16 DSP, +20 RSP, +24..+151 DS buffer,
   +152..+215 RS buffer. Stacks grow down; empty DS = TCB+152, empty RS = TCB+216.
   Only IP/DSP/RSP switch; STATE/LATEST/HERE stay shared. Switches happen
   only at dispatch boundaries (in MS), never inside a call8 C call. */

/* MS? ( -- ms ) monotonic milliseconds via C forth_ms(). */
    .align 4
w_msq_cfa: .word w_msq
w_msq:
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    call8 forth_ms
    addi a2, a10, 0          /* return value is in kernel a10 after call8 */
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

/* MS ( n -- ) suspend current task for n ms, then schedule the highest-
   priority ready task. a9 points at TOS, so discarding n is addi a9,a9,4
   and the saved DSP already points at the next TOS (no POP(TOS) on resume). */
    .align 4
w_ms_cfa: .word w_ms
w_ms:
    l32i a2, a9, 0          /* n */
    addi a9, a9, 4          /* discard n */
    l32r a3, .L_ms_tmp
    s32i a2, a3, 0          /* save n across the call8 */
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    call8 forth_ms
    addi a2, a10, 0          /* now (ms) */
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    l32r a3, .L_ms_tmp
    l32i a4, a3, 0
    add a2, a2, a4          /* wake_at = now + n */
    l32r a3, .L_cur_task
    l32i a3, a3, 0
    s32i a2, a3, 0          /* cur_task->wake_at */
    addi a10, a10, -4       /* push IP onto return stack */
    s32i a8, a10, 0
    s32i a10, a3, 20        /* cur_task->RSP */
    s32i a9, a3, 16         /* cur_task->DSP */
    j ms_sched_start

/* Scheduler: a3 = now, a4 = scan task, a5 = earliest wake_at seen. */
    .align 4
ms_sched_start:
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    call8 forth_ms
    addi a3, a10, 0          /* now */
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    l32r a4, .L_first_task
    l32i a4, a4, 0
    beqz a4, .Ldiag_bad_ip
    l32i a5, a4, 0          /* first_wake = first_task->wake_at */
ms_sched_loop:
    l32i a2, a4, 0          /* task->wake_at */
    sub a6, a3, a2          /* signed diff: handles 32-bit ms wrap */
    bltz a6, .Lms_next      /* not time-ready */
    l32i a6, a4, 4          /* *semaphore */
    beqz a6, .Lms_load
    l32i a6, a6, 0          /* *semaphore value */
    bnez a6, .Lms_load
    j .Lms_next
.Lms_load:
    l32r a6, .L_cur_task
    s32i a4, a6, 0          /* cur_task = selected */
    l32i a9, a4, 16         /* DSP = task->DSP */
    l32i a10, a4, 20        /* RSP = task->RSP */
    l32i a8, a10, 0         /* pop IP */
    addi a10, a10, 4
    j next
.Lms_next:
    l32i a2, a4, 0          /* task->wake_at */
    blt a2, a5, .Lms_next_update
    j .Lms_next_check
.Lms_next_update:
    addi a5, a2, 0          /* earliest wake_at */
.Lms_next_check:
    l32i a4, a4, 8          /* task = task->next_task */
    beqz a4, .Lms_sleep
    j ms_sched_loop
.Lms_sleep:
    /* No ready task: sleep until earliest wake_at, or 10 ms if that is
       already in the past (all tasks semaphore-blocked). */
    bgeu a3, a5, .Lms_sleep_10
    sub a2, a5, a3          /* delay = first_wake - now */
    j .Lms_sleep_call
.Lms_sleep_10:
    movi a2, 10
.Lms_sleep_call:
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    addi a10, a2, 0          /* callee a2 (delay) == kernel a10 */
    call8 forth_sleep_ms
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    j ms_sched_start

/* CREATE-TASK ( xt -- task_addr ) allocate a 54-cell TCB from the pool.
   xt must be a colon word CFA; initial IP = xt+4 pre-pushed onto RS. */
    .align 4
w_create_task_cfa: .word w_create_task
w_create_task:
    l32i a2, a9, 0          /* xt */
    addi a9, a9, 4
    l32i a4, a2, 0          /* code */
    l32r a5, .L_docol
    bne a4, a5, .Ldiag_bad_ip
    l32r a3, .L_task_pool_next
    l32i a3, a3, 0          /* base = pool_next */
    l32r a5, .L_task_pool
    addi a5, a5, 1728       /* pool_end */
    bgeu a3, a5, .Ldiag_bad_ip
    addi a5, a3, 216
    l32r a6, .L_task_pool_next
    s32i a5, a6, 0          /* pool_next += 216 */
    movi a5, 0
    s32i a5, a3, 0          /* wake_at */
    s32i a5, a3, 4          /* *semaphore */
    s32i a5, a3, 8          /* *next_task */
    movi a5, 10
    s32i a5, a3, 12         /* priority (default) */
    addi a5, a3, 152
    s32i a5, a3, 16         /* DSP = empty (base+152) */
    /* RS (grows down): sentinel (task_done_body) at base+212, then
       initial IP at base+208. load_context pops the initial IP (a10
       becomes base+212); the top-level word's EXIT then pops the
       sentinel, idling the finished task instead of halting. */
    addi a5, a3, 212
    l32r a6, .L_task_done_body
    s32i a6, a5, 0
    addi a5, a3, 208
    addi a2, a2, 4          /* initial IP = xt+4 */
    s32i a2, a5, 0          /* push IP onto RS */
    s32i a5, a3, 20         /* RSP = base+208 */
    addi a9, a9, -4
    s32i a3, a9, 0          /* push task_addr */
    j next

/* ADD-TASK ( task_addr -- ) insert into first_task list, ascending priority. */
    .align 4
w_add_task_cfa: .word w_add_task
w_add_task:
    l32i a2, a9, 0          /* new task */
    addi a9, a9, 4
    l32r a3, .L_first_task
    l32i a3, a3, 0          /* first_task */
    beqz a3, .Ladd_head
    l32i a4, a2, 12         /* new->priority */
    l32i a5, a3, 12         /* first->priority */
    bge a5, a4, .Ladd_head  /* first->priority >= new->priority */
    addi a4, a3, 0          /* t = first_task */
.Ladd_loop:
    l32i a5, a4, 8          /* t->next_task */
    beqz a5, .Ladd_insert
    l32i a6, a5, 12         /* next->priority */
    l32i a7, a2, 12         /* new->priority */
    bge a6, a7, .Ladd_insert /* next->priority >= new->priority */
    addi a4, a5, 0
    j .Ladd_loop
.Ladd_insert:
    s32i a5, a2, 8          /* new->next_task = next */
    s32i a2, a4, 8          /* t->next_task = new */
    j next
.Ladd_head:
    s32i a3, a2, 8          /* new->next_task = first_task */
    l32r a5, .L_first_task
    s32i a2, a5, 0
    j next

/* ---------- DO/LOOP: return stack top=index, +4=limit, +8=outer index ---------- */
    .align 4
w_do_rt_cfa: .word do_rt
do_rt:                          /* (DO) ( limit index -- ) */
    l32i a2, a9, 0
    l32i a4, a9, 4
    addi a9, a9, 8
    addi a10, a10, -4
    s32i a4, a10, 0
    addi a10, a10, -4
    s32i a2, a10, 0
    j next

    .align 4
w_loop_rt_cfa: .word loop_rt
loop_rt:                        /* (LOOP) next cell = offset back to first body entry */
    l32i a2, a8, 0
    addi a8, a8, 4
    l32i a4, a10, 4
    l32i a5, a10, 0
    addi a5, a5, 1
    s32i a5, a10, 0
    bne a5, a4, .Lloop_branch
    addi a10, a10, 8
    j next
.Lloop_branch:
    add a8, a8, a2
    j next

    .align 4
w_plusloop_rt_cfa: .word plusloop_rt
plusloop_rt:                    /* (+LOOP) ( delta -- ) next cell = offset */
    l32i a2, a8, 0
    addi a8, a8, 4
    l32i a4, a9, 0
    addi a9, a9, 4
    l32i a5, a10, 0
    l32i a6, a10, 4
    add a5, a5, a4
    s32i a5, a10, 0
    bltz a4, .Lplusloop_neg
    bge a5, a6, .Lplusloop_done
    j .Lplusloop_branch
.Lplusloop_neg:
    blt a5, a6, .Lplusloop_done
.Lplusloop_branch:
    add a8, a8, a2
    j next
.Lplusloop_done:
    addi a10, a10, 8
    j next

    .align 4
w_i_cfa: .word w_i
w_i:                            /* I ( -- index ) */
    l32i a2, a10, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_j_cfa: .word w_j
w_j:                            /* J ( -- outer index ) */
    l32i a2, a10, 8
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_unloop_cfa: .word w_unloop
w_unloop:                       /* UNLOOP ( -- ) drop limit+index */
    addi a10, a10, 8
    j next

    .align 4
w_leave_rt_cfa: .word w_leave
w_leave:                        /* LEAVE ( -- ) index = limit - 1 (LOOP only) */
    l32i a2, a10, 4
    addi a2, a2, -1
    s32i a2, a10, 0
    j next

    .align 4
w_do_cfa_acc: .word w_do_cfa_acc_code
w_do_cfa_acc_code:              /* DO-CFA ( -- CFA of (DO) ) */
    l32r a2, .L_w_do_rt_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_loop_cfa_acc: .word w_loop_cfa_acc_code
w_loop_cfa_acc_code:            /* LOOP-CFA ( -- CFA of (LOOP) ) */
    l32r a2, .L_w_loop_rt_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_plusloop_cfa_acc: .word w_plusloop_cfa_acc_code
w_plusloop_cfa_acc_code:        /* +LOOP-CFA ( -- CFA of (+LOOP) ) */
    l32r a2, .L_w_plusloop_rt_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

/* ---------- dictionary / compile ---------- */
    .align 4
w_comma_cfa: .word w_comma
w_comma:                    /* , ( x -- ) */
    l32i a2, a9, 0
    addi a9, a9, 4
    s32i a2, a13, 0
    addi a13, a13, 4
    j next

    .align 4
w_here_cfa: .word w_here
w_here:
    addi a2, a13, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_latest_cfa: .word w_latest
w_latest:
    addi a2, a12, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_state_cfa: .word w_state
w_state:
    addi a2, a11, 0
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_state_store_cfa: .word w_state_store
w_state_store:              /* STATE! ( x -- ) */
    l32i a11, a9, 0
    addi a9, a9, 4
    j next

    .align 4
w_here_store_cfa: .word w_here_store
w_here_store:                /* HERE! ( x -- ) */
    l32i a13, a9, 0
    addi a9, a9, 4
    j next

    .align 4
w_latest_store_cfa: .word w_latest_store
w_latest_store:              /* LATEST! ( x -- ) */
    l32i a12, a9, 0
    addi a9, a9, 4
    j next

    .align 4
w_allot_cfa: .word w_allot
w_allot:                    /* ( n -- ) HERE += n */
    l32i a2, a9, 0
    addi a9, a9, 4
    add a13, a13, a2
    j next

/* ---------- signed division (software; no div/mod on LX6) ---------- */
/* do_divmod helper: ( num den -- quot rem ), rem on TOS.
   Restoring shift-and-subtract on magnitudes; sign bits kept as stack temps. */
    .align 4
do_divmod:
    l32i a2, a9, 4          /* num */
    l32i a3, a9, 0          /* den */
    addi a9, a9, 8
    extui a4, a2, 31, 1     /* num sign */
    addi a9, a9, -4
    s32i a4, a9, 0          /* temp: num_sign */
    extui a4, a3, 31, 1     /* den sign */
    addi a9, a9, -4
    s32i a4, a9, 0          /* temp: den_sign (TOS) */
    bltz a2, .Lnum_1_3
    j .Lnum_2_1

.Lnum_1_3:  neg a2, a2
.Lnum_2_1:  bltz a3, .Lnum_3_0
    j .Lnum_4_0

.Lnum_3_0:  neg a3, a3
.Lnum_4_0:  beqz a3, divmod_zero
    movi a4, 0              /* q */
    movi a5, 0              /* r */
    movi a6, 32
divmod_loop:
    /* MSB-first restoring division: bring top bit of num into r, shift num left. */
    srli a7, a2, 31
    slli a2, a2, 1
    slli a5, a5, 1
    or a5, a5, a7
    slli a4, a4, 1
    bgeu a5, a3, divmod_sub
    j divmod_next
divmod_sub:
    sub a5, a5, a3
    movi a7, 1
    or a4, a4, a7
divmod_next:
    addi a6, a6, -1
    bnez a6, divmod_loop
    /* fix signs: rem sign = num_sign, quot sign = num_sign ^ den_sign */
    l32i a7, a9, 0          /* den_sign */
    addi a9, a9, 4
    l32i a6, a9, 0          /* num_sign */
    addi a9, a9, 4
    beqz a6, divmod_qsign
    neg a5, a5
divmod_qsign:
    xor a7, a6, a7
    beqz a7, divmod_push
    neg a4, a4
divmod_push:
    addi a9, a9, -8
    s32i a4, a9, 4          /* quot (below) */
    s32i a5, a9, 0          /* rem (TOS) */
    ret
divmod_zero:
    addi a9, a9, 4          /* drop den_sign temp */
    l32i a6, a9, 0          /* num_sign */
    addi a9, a9, 4
    beqz a6, divmod_zpush
    neg a2, a2              /* restore signed num as rem */
divmod_zpush:
    addi a9, a9, -8
    movi a4, 0
    s32i a4, a9, 4          /* quot (below) */
    s32i a2, a9, 0          /* rem (TOS) */
    ret

    .align 4
w_divmod_cfa: .word w_divmod
w_divmod:                      /* /MOD ( num den -- quot rem ) */
    call0 do_divmod
    j next

/* ---------- input / output ---------- */
/* KEY ( -- c ) fast path: ring buffer directly (word load + byte extract,
   since LX6 loads are immediate-offset only). Slow path: C semaphore wait. */
    .align 4
w_key_cfa: .word w_key
w_key:                        /* KEY ( -- c ) via key_sub */
    call0 key_sub
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
key_sub:                      /* ( -- ) c in a2; flat call0 ABI (no window
                                   rotation: a4-a7 are Forth scratch) */
    l32r a3, .L_g_ringbuf
    l32i a4, a3, 0          /* head */
    l32i a5, a3, 4          /* tail */
    beq a4, a5, .Lkey_slow
    l32i a6, a3, 12         /* buf */
    l32i a7, a3, 8          /* mask */
    and a7, a5, a7          /* idx = tail & mask */
    srli a4, a7, 2
    slli a4, a4, 2
    add a4, a6, a4          /* &buf[word] */
    extui a6, a7, 0, 2      /* byte idx 0..3 */
    l32i a2, a4, 0          /* word (little-endian) */
    beqz a6, .Lkey_b0
    addi a6, a6, -1
    beqz a6, .Lkey_b1
    addi a6, a6, -1
    beqz a6, .Lkey_b2
    srli a2, a2, 24         /* byte 3 */
    j .Lkey_done

.Lkey_b0:  extui a2, a2, 0, 8       /* byte 0 */
    j .Lkey_done
.Lkey_b1:  extui a2, a2, 8, 8       /* byte 1 */
    j .Lkey_done
.Lkey_b2:  extui a2, a2, 16, 8      /* byte 2 */
.Lkey_done:
    addi a5, a5, 1
    s32i a5, a3, 4          /* publish tail */
    ret
.Lkey_slow:
    /* call8 shifts window: callee clobbers kernel a8-a15 (state).
       Save/restore them around the C call. */
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    call8 uart_rx_get_key
    addi a2, a10, 0          /* return char is in kernel a10 after call8; move to a2 before restoring a10 */
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    ret

    .align 4
w_emit_cfa: .word w_emit
w_emit:                        /* EMIT ( c -- ) */
    l32i a2, a9, 0
    addi a9, a9, 4
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    addi a10, a2, 0          /* callee a2 (char) == kernel a10 after call8 */
    call8 forth_emit_c
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    j next

    .align 4
w_cr_cfa: .word w_cr
w_cr:                          /* CR ( -- ) */
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    movi a10, 13
    call8 forth_emit_c
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    movi a10, 10
    call8 forth_emit_c
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    j next

/* TYPE helper: ( addr len -- ) pointer walk, emits each byte.
   a8-a15 (incl. a14/a15) are saved/restored around each call8. */
    .align 4
type_helper:                  /* flat call0 ABI: a9/a14/a15 are Forth-window */
    l32i a14, a9, 0         /* len */
    l32i a15, a9, 4         /* addr */
    addi a9, a9, 8
    beqz a14, .Lnum_1_5
type_loop:
    l8ui a2, a15, 0
    l32r a7, .L_c_save
    s32i a8, a7, 0
    s32i a9, a7, 4
    s32i a10, a7, 8
    s32i a11, a7, 12
    s32i a12, a7, 16
    s32i a13, a7, 20
    s32i a14, a7, 24
    s32i a15, a7, 28
    addi a10, a2, 0          /* callee a2 (char) == kernel a10 after call8 */
    call8 forth_emit_c
    l32r a7, .L_c_save
    l32i a8, a7, 0
    l32i a9, a7, 4
    l32i a10, a7, 8
    l32i a11, a7, 12
    l32i a12, a7, 16
    l32i a13, a7, 20
    l32i a14, a7, 24
    l32i a15, a7, 28
    addi a15, a15, 1
    addi a14, a14, -1
    bnez a14, type_loop

.Lnum_1_5:  ret
    .align 4
w_type_cfa: .word w_type
w_type:                        /* TYPE ( addr len -- ) */
    call0 type_helper
    j next

/* CFA accessors for back-patching (push address of CFA cell) */
    .align 4
w_exit_cfa_acc: .word w_exit_cfa_acc_code
w_exit_cfa_acc_code:
    l32r a2, .L_w_exit_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_branch_cfa_acc: .word w_branch_cfa_acc_code
w_branch_cfa_acc_code:
    l32r a2, .L_w_branch_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_zbranch_cfa_acc: .word w_zbranch_cfa_acc_code
w_zbranch_cfa_acc_code:
    l32r a2, .L_w_zbranch_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_literal_cfa_acc: .word w_literal_cfa_acc_code
w_literal_cfa_acc_code:
    l32r a2, .L_w_literal_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_type_cfa_acc: .word w_type_cfa_acc_code
w_type_cfa_acc_code:
    l32r a2, .L_w_type_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_docol_at: .word w_docol_at_code
w_docol_at_code:            /* DOCOL@ : push docol code address (for CFA cell) */
    l32r a2, .L_docol
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
create_rt:                  /* runtime for CREATE'd words: push CFA+8
                                   (CFA+4 is the reserved DOES> entry cell) */
    addi a9, a9, -4
    addi a2, a2, 8
    s32i a2, a9, 0
    j next

/* header_cfa: a12 = header -> a2 = CFA address. Clobbers a3,a4 only. */
    .align 4
header_cfa:
    l8ui a3, a12, 4
    movi a4, 127
    and a3, a3, a4
    addi a3, a3, 5
    add a3, a3, a12
    addi a3, a3, 3
    movi a4, -4
    and a3, a3, a4
    addi a2, a3, 0
    ret

    .align 4
w_latest_cfa_acc: .word w_latest_cfa_acc_code
w_latest_cfa_acc_code:      /* LATEST-CFA ( -- CFA ) */
    call0 header_cfa
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    .align 4
w_does_cfa: .word w_does
w_does:                      /* DOES> ( -- ) patch LATEST CFA to does_rt,
                                   store runtime entry (current IP) at CFA+4,
                                   then EXIT the defining word. */
    call0 header_cfa
    s32i a8, a2, 4
    l32r a3, .L_does_rt
    s32i a3, a2, 0
    l32i a8, a10, 0
    addi a10, a10, 4
    j next

    .align 4
does_rt:                     /* trampoline for DOES>-created words:
                                   entry via NEXT, a2 = CFA. Push the
                                   current IP as a return so the runtime's
                                   EXIT returns to the caller (interpret's
                                   primitive path pushes no return). */
    l32i a4, a2, 4           /* runtime entry */
    addi a10, a10, -4
    s32i a8, a10, 0
    addi a9, a9, -4
    addi a2, a2, 8           /* data address */
    s32i a2, a9, 0
    addi a8, a4, 0
    j next

    .align 4
w_creatert_at: .word w_creatert_at_code
w_creatert_at_code:         /* CREATE-RT@ : push create_rt code address */
    l32r a2, .L_create_rt
    addi a9, a9, -4
    s32i a2, a9, 0
    j next

    /* ---------- CREATE-HEADER / : / ; (Phase 3 bootstrap) ---------- */
    /* create_header_helper: ( addr len -- ) header at HERE, link=old LATEST,
       flags/len at +4, name padded to 4; HERE=CFA, LATEST=header. */
    .align 4
create_header_helper:
    l32i a2, a9, 0          /* len */
    l32i a3, a9, 4          /* addr */
    addi a9, a9, 8
    addi a4, a13, 0         /* header addr */
    s32i a12, a4, 0         /* link = old LATEST */
    s8i a2, a4, 4           /* flags/len (immediate bit clear) */
    addi a14, a4, 5         /* name ptr */
    addi a15, a2, 0         /* remaining */
ch_copy_loop:
    beqz a15, ch_pad_calc
    l8ui a5, a3, 0
    s8i a5, a14, 0
    addi a3, a3, 1
    addi a14, a14, 1
    addi a15, a15, -1
    j ch_copy_loop
ch_pad_calc:
    addi a5, a14, 3
    movi a6, -4
    and a5, a5, a6          /* CFA addr */
ch_pad_loop:
    blt a14, a5, ch_pad_do
    j ch_pad_done
ch_pad_do:
    movi a6, 0
    s8i a6, a14, 0
    addi a14, a14, 1
    j ch_pad_loop
ch_pad_done:
    addi a13, a5, 0
    addi a12, a4, 0
    ret

    .align 4
w_create_header_cfa: .word w_create_header
w_create_header:
    call0 create_header_helper
    j next

    .align 4
w_colon_cfa: .word w_colon
w_colon:                     /* : ( -- ) WORD CREATE-HEADER DOCOL@ , 1 STATE! */
    call0 word_helper
    call0 create_header_helper
    l32r a2, .L_docol
    s32i a2, a13, 0
    addi a13, a13, 4
    movi a11, 1
    j next

    .align 4
w_semicolon_cfa: .word w_semicolon
w_semicolon:                 /* ; ( immediate ) EXIT-CFA , 0 STATE! */
    l32r a2, .L_w_exit_cfa
    s32i a2, a13, 0
    addi a13, a13, 4
    movi a11, 0
    j next

    .align 4
w_immediate_cfa: .word w_immediate
w_immediate:                /* IMMEDIATE : set high bit in LATEST header */
    l8ui a2, a12, 4
    movi a4, 128
    or a2, a2, a4
    s8i a2, a12, 4
    j next

/* EXECUTE ( xt -- ) */
    .align 4
w_execute_cfa: .word w_execute
w_execute:
    l32i a2, a9, 0          /* xt (CFA address) */
    addi a9, a9, 4
    l32i a4, a2, 0          /* code address */
    l32r a5, .L_docol
    bne a4, a5, .Lnum_1_6
    /* Colon word: inline DOCOL (a8 already past EXECUTE entry). */
    addi a10, a10, -4
    s32i a8, a10, 0
    addi a8, a2, 4
    j next

.Lnum_1_6:    jx a4

/* ---------- WORD / FIND / NUMBER / INTERPRET (slice 3) ---------- */
    .align 4
w_word_cfa: .word w_word
w_word:
    call0 word_helper
    j next

    .align 4
w_find_cfa: .word w_find
w_find:
    call0 find_helper
    j next

    .align 4
w_number_cfa: .word w_number
w_number:
    call0 number_helper
    j next

    .align 4
w_interpret_cfa: .word w_interpret
w_interpret:
    call0 interpret_one
    j next

/* word_helper: ( -- addr len ) into tib. Boot source first, then UART. */
    .align 4
word_helper:
    l32r a4, .L_boot_active
    l32i a4, a4, 0
    beqz a4, word_uart
    l32r a2, .L_boot_src
    l32r a3, .L_boot_end
    l32i a2, a2, 0
    l32i a3, a3, 0
    bgeu a2, a3, .Lword_boot_exhaust
word_boot_skip:
    l8ui a4, a2, 0
    movi a5, 32
    beq a4, a5, .Lword_boot_skip_inc
    movi a5, 10
    beq a4, a5, .Lword_boot_skip_inc
    movi a5, 13
    beq a4, a5, .Lword_boot_skip_inc
    movi a5, 9
    beq a4, a5, .Lword_boot_skip_inc
    j word_boot_copy
.Lword_boot_skip_inc:
    addi a2, a2, 1
    bgeu a2, a3, .Lword_boot_exhaust
    j word_boot_skip
word_boot_copy:
    l32r a4, .L_tib
    movi a5, 0
word_boot_copy_loop:
    bgeu a2, a3, word_boot_done
    l8ui a6, a2, 0
    movi a7, 32
    beq a6, a7, word_boot_done
    movi a7, 10
    beq a6, a7, word_boot_done
    movi a7, 13
    beq a6, a7, word_boot_done
    movi a7, 9
    beq a6, a7, word_boot_done
    s8i a6, a4, 0
    addi a4, a4, 1
    addi a2, a2, 1
    addi a5, a5, 1
    movi a6, 127
    blt a5, a6, word_boot_copy_loop
word_boot_done:
    l32r a6, .L_boot_src
    s32i a2, a6, 0
    addi a9, a9, -4
    l32r a5, .L_tib
    s32i a5, a9, 0
    addi a9, a9, -4
    /* length = current tib pointer - tib base */
    l32r a6, .L_tib
    sub a5, a4, a6
    s32i a5, a9, 0
    ret
.Lword_boot_exhaust:
    l32r a4, .L_boot_active
    movi a5, 0
    s32i a5, a4, 0
    j word_uart
word_uart:
    /* call0 key_sub clobbers a0; save this helper's return address. */
    l32r a6, .L_word_ret
    s32i a0, a6, 0
    l32r a14, .L_tib        /* a14: write ptr, a15: len (callee-saved) */
    movi a15, 0
word_uart_skip:
    call0 key_sub
    movi a6, 32
    beq a2, a6, word_uart_skip
    movi a6, 10
    beq a2, a6, word_uart_skip
    movi a6, 13
    beq a2, a6, word_uart_skip
    movi a6, 9
    beq a2, a6, word_uart_skip
word_uart_collect:
    s8i a2, a14, 0
    addi a14, a14, 1
    addi a15, a15, 1
    movi a6, 127
    blt a15, a6, .Lword_uart_next
    j word_uart_push
.Lword_uart_next:
    call0 key_sub
    movi a6, 32
    beq a2, a6, word_uart_push
    movi a6, 10
    beq a2, a6, word_uart_push
    movi a6, 13
    beq a2, a6, word_uart_push
    movi a6, 9
    beq a2, a6, word_uart_push
    j word_uart_collect
word_uart_push:
    l32r a6, .L_word_ret
    l32i a0, a6, 0          /* restore saved return address */
    addi a9, a9, -4
    l32r a2, .L_tib
    s32i a2, a9, 0
    addi a9, a9, -4
    addi a2, a15, 0
    s32i a2, a9, 0
    ret

/* find_helper: ( addr len -- xt flag | 0 ), flag 1 normal, -1 immediate.
    Walks LATEST header chain, then builtin table. a14=header/entry, a15=input addr. */
    .align 4
find_helper:
    l32i a2, a9, 0          /* len */
    l32i a15, a9, 4         /* addr */
    addi a9, a9, 8
    addi a14, a12, 0        /* LATEST */
find_hdr_loop:
    beqz a14, find_table
    l8ui a3, a14, 4         /* flags/len */
    movi a4, 127
    and a3, a3, a4
    bne a3, a2, find_hdr_next
    addi a3, a14, 5         /* name ptr */
    addi a6, a15, 0         /* input ptr copy; a15 stays base */
    addi a4, a2, 0          /* remaining */
find_cmp_loop:
    beqz a4, find_hdr_match
    l8ui a5, a3, 0
    l8ui a7, a6, 0
    bne a5, a7, find_hdr_next
    addi a3, a3, 1
    addi a6, a6, 1
    addi a4, a4, -1
    j find_cmp_loop
find_hdr_next:
    l32i a14, a14, 0
    j find_hdr_loop
find_hdr_match:
    addi a3, a3, 3          /* align name end up to 4 */
    movi a4, -4
    and a3, a3, a4
    addi a5, a3, 0          /* CFA address (cell holds code addr) */
    l8ui a4, a14, 4
    movi a6, 128
    and a4, a4, a6
    beqz a4, .Lfind_normal
    movi a4, -1
    j .Lfind_push_flag
.Lfind_normal:
    movi a4, 1
.Lfind_push_flag:
    addi a9, a9, -4
    s32i a5, a9, 0
    addi a9, a9, -4
    s32i a4, a9, 0
    ret
find_table:
    l32r a14, .L_builtin_table
    movi a4, 90
find_table_loop:
    beqz a4, find_notfound
    l32i a5, a14, 4         /* entry len */
    bne a5, a2, find_table_next
    l32i a3, a14, 0         /* name ptr */
    addi a6, a15, 0         /* input ptr copy; a15 stays base */
    addi a5, a2, 0
find_table_cmp:
    beqz a5, find_table_match
    l8ui a2, a3, 0
    l8ui a7, a6, 0
    bne a2, a7, find_table_next_cmp
    addi a3, a3, 1
    addi a6, a6, 1
    addi a5, a5, -1
    j find_table_cmp
find_table_next_cmp:
    l32i a2, a14, 4         /* restore len (cmp clobbered a2; entry len == orig len) */
    j find_table_next       /* len-mismatch path falls through, preserving a2 */
find_table_next:
    addi a14, a14, 16
    addi a4, a4, -1
    j find_table_loop
find_table_match:
    l32i a5, a14, 8         /* CFA */
    l32i a4, a14, 12        /* flag */
    addi a9, a9, -4
    s32i a5, a9, 0
    addi a9, a9, -4
    s32i a4, a9, 0
    ret
find_notfound:
    addi a9, a9, -4
    movi a2, 0
    s32i a2, a9, 0
    ret

/* number_helper: ( addr len -- val 1 | 0 ), decimal, optional + / -. */
    .align 4
number_helper:
    l32i a2, a9, 0          /* len */
    l32i a3, a9, 4          /* addr */
    addi a9, a9, 8
    beqz a2, number_fail
    movi a4, 0              /* sign flag */
    l8ui a5, a3, 0
    movi a6, 45
    beq a5, a6, number_neg
    movi a6, 43
    beq a5, a6, number_sign_skip
    j number_digits
number_neg:
    movi a4, 1
number_sign_skip:
    addi a3, a3, 1
    addi a2, a2, -1
    beqz a2, number_fail
number_digits:
    movi a5, 0              /* val */
number_digit_loop:
    beqz a2, number_done
    l8ui a6, a3, 0
    movi a7, 48
    blt a6, a7, number_fail
    movi a7, 57
    blt a7, a6, number_fail
    addi a6, a6, -48
    slli a7, a5, 3
    slli a5, a5, 1
    add a5, a7, a5          /* val*10 */
    add a5, a5, a6
    addi a3, a3, 1
    addi a2, a2, -1
    j number_digit_loop
number_done:
    beqz a4, number_push
    neg a5, a5
number_push:
    addi a9, a9, -4
    s32i a5, a9, 0
    addi a9, a9, -4
    movi a5, 1
    s32i a5, a9, 0
    ret
number_fail:
    addi a9, a9, -4
    movi a5, 0
    s32i a5, a9, 0
    ret

/* interpret_one: one word per call. Executes, compiles (STATE), or tries NUMBER.
    Execute path jumps to NEXT directly (a8 is past w_interpret). */
    .align 4
interpret_one:
    /* call0 clobbers a0 (return address) on every nested call, so save
       the w_interpret return address on the return stack first and
       restore it before every ret. */
    addi a10, a10, -4
    s32i a0, a10, 0
    call0 word_helper       /* -- addr len */
    l32i a2, a9, 0
    beqz a2, interpret_empty
    l32i a2, a9, 0          /* save len, then addr, on return stack */
    addi a10, a10, -4
    s32i a2, a10, 0
    l32i a2, a9, 4
    addi a10, a10, -4
    s32i a2, a10, 0
    call0 find_helper       /* -- xt flag | 0 */
    l32i a2, a9, 0
    beqz a2, interpret_number
    addi a10, a10, 4        /* found: drop saved addr/len */
    addi a10, a10, 4
    l32i a2, a9, 0
    movi a3, -1
    beq a2, a3, interpret_execute
    bnez a11, interpret_compile
    j interpret_execute
interpret_number:
    addi a9, a9, 4          /* drop find's 0 */
    l32i a2, a10, 0         /* restore addr, then len */
    addi a10, a10, 4
    addi a9, a9, -4
    s32i a2, a9, 0
    l32i a2, a10, 0
    addi a10, a10, 4
    addi a9, a9, -4
    s32i a2, a9, 0
    call0 number_helper     /* -- val flag | 0 */
    l32i a2, a9, 0
    beqz a2, interpret_number_fail
    addi a9, a9, 4          /* drop flag; val remains */
    bnez a11, interpret_number_compile
    l32i a0, a10, 0          /* restore saved return address */
    addi a10, a10, 4
    ret
interpret_number_fail:
    addi a9, a9, 4          /* drop number_helper's 0 */
    l32i a0, a10, 0          /* restore saved return address */
    addi a10, a10, 4
    ret
interpret_number_compile:
    l32r a2, .L_w_literal_cfa
    s32i a2, a13, 0
    addi a13, a13, 4
    l32i a2, a9, 0
    addi a9, a9, 4
    s32i a2, a13, 0
    addi a13, a13, 4
    l32i a0, a10, 0          /* restore saved return address */
    addi a10, a10, 4
    ret
interpret_empty:
    addi a9, a9, 8          /* drop addr len */
    l32i a0, a10, 0          /* restore saved return address */
    addi a10, a10, 4
    ret
interpret_execute:
    addi a10, a10, 4        /* drop saved return address (no ret here) */
    l32i a2, a9, 4          /* xt (flag on TOS) */
    addi a9, a9, 8
    l32i a4, a2, 0          /* code */
    l32r a5, .L_docol
    bne a4, a5, .Linterp_prim
    addi a10, a10, -4
    s32i a8, a10, 0
    addi a8, a2, 4
    j next
.Linterp_prim:
    jx a4
interpret_compile:
    addi a9, a9, 4          /* drop flag */
    l32i a2, a9, 0
    addi a9, a9, 4
    s32i a2, a13, 0
    addi a13, a13, 4
    l32i a0, a10, 0          /* restore saved return address */
    addi a10, a10, 4
    ret
interpret_ret:
    ret

/* forth_set_bootstrap: C ABI (src, end) -> boot_src/boot_end, boot_active=1. */
    .align 4
forth_set_bootstrap:
    entry a1, 0
    l32r a4, .L_boot_src
    s32i a2, a4, 0
    l32r a4, .L_boot_end
    s32i a3, a4, 0
    l32r a4, .L_boot_active
    movi a2, 1
    s32i a2, a4, 0
    retw

/* ---------- builtin table: +0 name, +4 len, +8 CFA, +12 flag ---------- */
    .align 4
builtin_table:
    .word .Lbn_0, 3, w_dup_cfa, 1
    .word .Lbn_1, 4, w_drop_cfa, 1
    .word .Lbn_2, 4, w_swap_cfa, 1
    .word .Lbn_3, 4, w_over_cfa, 1
    .word .Lbn_4, 3, w_rot_cfa, 1
    .word .Lbn_5, 2, w_tor_cfa, 1
    .word .Lbn_6, 2, w_rfrom_cfa, 1
    .word .Lbn_7, 1, w_plus_cfa, 1
    .word .Lbn_8, 1, w_minus_cfa, 1
    .word .Lbn_9, 1, w_mul_cfa, 1
    .word .Lbn_10, 3, w_and_cfa, 1
    .word .Lbn_11, 2, w_or_cfa, 1
    .word .Lbn_12, 3, w_xor_cfa, 1
    .word .Lbn_13, 6, w_invert_cfa, 1
    .word .Lbn_14, 1, w_eq_cfa, 1
    .word .Lbn_15, 1, w_lt_cfa, 1
    .word .Lbn_16, 1, w_fetch_cfa, 1
    .word .Lbn_17, 1, w_store_cfa, 1
    .word .Lbn_18, 2, w_cfetch_cfa, 1
    .word .Lbn_19, 2, w_cstore_cfa, 1
    .word .Lbn_20, 1, w_comma_cfa, 1
    .word .Lbn_21, 4, w_here_cfa, 1
    .word .Lbn_22, 6, w_latest_cfa, 1
    .word .Lbn_23, 5, w_state_cfa, 1
    .word .Lbn_24, 6, w_state_store_cfa, 1
    .word .Lbn_25, 5, w_here_store_cfa, 1
    .word .Lbn_26, 7, w_latest_store_cfa, 1
    .word .Lbn_27, 5, w_allot_cfa, 1
    .word .Lbn_28, 4, w_divmod_cfa, 1
    .word .Lbn_29, 3, w_key_cfa, 1
    .word .Lbn_30, 4, w_emit_cfa, 1
    .word .Lbn_31, 2, w_cr_cfa, 1
    .word .Lbn_32, 4, w_type_cfa, 1
    .word .Lbn_33, 4, w_exit_cfa, 1
    .word .Lbn_34, 6, w_branch_cfa, 1
    .word .Lbn_35, 7, w_zbranch_cfa, 1
    .word .Lbn_36, 7, w_literal_cfa, 1
    .word .Lbn_37, 8, w_exit_cfa_acc, 1
    .word .Lbn_38, 10, w_branch_cfa_acc, 1
    .word .Lbn_39, 11, w_zbranch_cfa_acc, 1
    .word .Lbn_40, 11, w_literal_cfa_acc, 1
    .word .Lbn_41, 8, w_type_cfa_acc, 1
    .word .Lbn_42, 6, w_docol_at, 1
    .word .Lbn_43, 10, w_creatert_at, 1
    .word .Lbn_44, 9, w_immediate_cfa, 1
    .word .Lbn_45, 4, w_word_cfa, 1
    .word .Lbn_46, 4, w_find_cfa, 1
    .word .Lbn_47, 6, w_number_cfa, 1
    .word .Lbn_48, 7, w_execute_cfa, 1
    .word .Lbn_49, 9, w_interpret_cfa, 1
    .word .Lbn_50, 4, w_quit_cfa, 1
    .word .Lbn_51, 13, w_create_header_cfa, 1
    .word .Lbn_52, 1, w_colon_cfa, 1
    .word .Lbn_53, 1, w_semicolon_cfa, -1
    .word .Lbn_54, 4, w_do_rt_cfa, 1
    .word .Lbn_55, 6, w_loop_rt_cfa, 1
    .word .Lbn_56, 7, w_plusloop_rt_cfa, 1
    .word .Lbn_57, 1, w_i_cfa, 1
    .word .Lbn_58, 1, w_j_cfa, 1
    .word .Lbn_59, 6, w_unloop_cfa, 1
    .word .Lbn_60, 5, w_leave_rt_cfa, 1
    .word .Lbn_61, 6, w_do_cfa_acc, 1
    .word .Lbn_62, 8, w_loop_cfa_acc, 1
    .word .Lbn_63, 9, w_plusloop_cfa_acc, 1
    .word .Lbn_64, 10, w_latest_cfa_acc, 1
    .word .Lbn_65, 5, w_does_cfa, 1
    .word .Lbn_66, 2, w_oneplus_cfa, 1
    .word .Lbn_67, 2, w_oneminus_cfa, 1
    .word .Lbn_68, 2, w_rshift_cfa, 1
    .word .Lbn_69, 2, w_lshift_cfa, 1
    .word .Lbn_70, 1, w_gt_cfa, 1
    .word .Lbn_71, 2, w_ge_cfa, 1
    .word .Lbn_72, 2, w_le_cfa, 1
    .word .Lbn_73, 2, w_neq_cfa, 1
    .word .Lbn_74, 2, w_zero_gt_cfa, 1
    .word .Lbn_75, 5, w_cellplus_cfa, 1
    .word .Lbn_76, 4, w_cell_cfa, 1
    .word .Lbn_77, 2, w_2fetch_cfa, 1
    .word .Lbn_78, 2, w_2store_cfa, 1
    .word .Lbn_79, 5, w_2drop_cfa, 1
    .word .Lbn_80, 5, w_2swap_cfa, 1
    .word .Lbn_81, 5, w_2over_cfa, 1
    .word .Lbn_82, 4, w_2rot_cfa, 1
    .word .Lbn_83, 5, w_depth_cfa, 1
    .word .Lbn_84, 4, w_pick_cfa, 1
    .word .Lbn_85, 6, w_cycles_cfa, 1
    .word .Lbn_86, 3, w_msq_cfa, 1
    .word .Lbn_87, 2, w_ms_cfa, 1
    .word .Lbn_88, 11, w_create_task_cfa, 1
    .word .Lbn_89, 8, w_add_task_cfa, 1
    .align 4
    .align 4
.Lbn_0: .ascii "DUP"
    .align 4
.Lbn_1: .ascii "DROP"
    .align 4
.Lbn_2: .ascii "SWAP"
    .align 4
.Lbn_3: .ascii "OVER"
    .align 4
.Lbn_4: .ascii "ROT"
    .align 4
.Lbn_5: .ascii ">R"
    .align 4
.Lbn_6: .ascii "R>"
    .align 4
.Lbn_7: .ascii "+"
    .align 4
.Lbn_8: .ascii "-"
    .align 4
.Lbn_9: .ascii "*"
    .align 4
.Lbn_10: .ascii "AND"
    .align 4
.Lbn_11: .ascii "OR"
    .align 4
.Lbn_12: .ascii "XOR"
    .align 4
.Lbn_13: .ascii "INVERT"
    .align 4
.Lbn_14: .ascii "="
    .align 4
.Lbn_15: .ascii "<"
    .align 4
.Lbn_16: .ascii "@"
    .align 4
.Lbn_17: .ascii "!"
    .align 4
.Lbn_18: .ascii "C@"
    .align 4
.Lbn_19: .ascii "C!"
    .align 4
.Lbn_20: .ascii ","
    .align 4
.Lbn_21: .ascii "HERE"
    .align 4
.Lbn_22: .ascii "LATEST"
    .align 4
.Lbn_23: .ascii "STATE"
    .align 4
.Lbn_24: .ascii "STATE!"
    .align 4
.Lbn_25: .ascii "HERE!"
    .align 4
.Lbn_26: .ascii "LATEST!"
    .align 4
.Lbn_27: .ascii "ALLOT"
    .align 4
.Lbn_28: .ascii "/MOD"
    .align 4
.Lbn_29: .ascii "KEY"
    .align 4
.Lbn_30: .ascii "EMIT"
    .align 4
.Lbn_31: .ascii "CR"
    .align 4
.Lbn_32: .ascii "TYPE"
    .align 4
.Lbn_33: .ascii "EXIT"
    .align 4
.Lbn_34: .ascii "BRANCH"
    .align 4
.Lbn_35: .ascii "0BRANCH"
    .align 4
.Lbn_36: .ascii "LITERAL"
    .align 4
.Lbn_37: .ascii "EXIT-CFA"
    .align 4
.Lbn_38: .ascii "BRANCH-CFA"
    .align 4
.Lbn_39: .ascii "0BRANCH-CFA"
    .align 4
.Lbn_40: .ascii "LITERAL-CFA"
    .align 4
.Lbn_41: .ascii "TYPE-CFA"
    .align 4
.Lbn_42: .ascii "DOCOL@"
    .align 4
.Lbn_43: .ascii "CREATE-RT@"
    .align 4
.Lbn_44: .ascii "IMMEDIATE"
    .align 4
.Lbn_45: .ascii "WORD"
    .align 4
.Lbn_46: .ascii "FIND"
    .align 4
.Lbn_47: .ascii "NUMBER"
    .align 4
.Lbn_48: .ascii "EXECUTE"
    .align 4
.Lbn_49: .ascii "INTERPRET"
    .align 4
.Lbn_50: .ascii "QUIT"
    .align 4
.Lbn_51: .ascii "CREATE-HEADER"
    .align 4
.Lbn_52: .ascii ":"
    .align 4
.Lbn_53: .ascii ";" 
    .align 4
.Lbn_54: .ascii "(DO)"
    .align 4
.Lbn_55: .ascii "(LOOP)"
    .align 4
.Lbn_56: .ascii "(+LOOP)"
    .align 4
.Lbn_57: .ascii "I"
    .align 4
.Lbn_58: .ascii "J"
    .align 4
.Lbn_59: .ascii "UNLOOP"
    .align 4
.Lbn_60: .ascii "LEAVE"
    .align 4
.Lbn_61: .ascii "DO-CFA"
    .align 4
.Lbn_62: .ascii "LOOP-CFA"
    .align 4
.Lbn_63: .ascii "+LOOP-CFA"
    .align 4
.Lbn_64: .ascii "LATEST-CFA"
    .align 4
.Lbn_65: .ascii "DOES>"
    .align 4
.Lbn_66: .ascii "1+"
    .align 4
.Lbn_67: .ascii "1-"
    .align 4
.Lbn_68: .ascii ">>"
    .align 4
.Lbn_69: .ascii "<<"
    .align 4
.Lbn_70: .ascii ">"
    .align 4
.Lbn_71: .ascii ">="
    .align 4
.Lbn_72: .ascii "<="
    .align 4
.Lbn_73: .ascii "<>"
    .align 4
.Lbn_74: .ascii "0>"
    .align 4
.Lbn_75: .ascii "CELL+"
    .align 4
.Lbn_76: .ascii "CELL"
    .align 4
.Lbn_77: .ascii "2@"
    .align 4
.Lbn_78: .ascii "2!"
    .align 4
.Lbn_79: .ascii "2DROP"
    .align 4
.Lbn_80: .ascii "2SWAP"
    .align 4
.Lbn_81: .ascii "2OVER"
    .align 4
.Lbn_82: .ascii "2ROT"
    .align 4
.Lbn_83: .ascii "DEPTH"
    .align 4
.Lbn_84: .ascii "PICK"
    .align 4
.Lbn_85: .ascii "CYCLES"
    .align 4
.Lbn_86: .ascii "MS?"
    .align 4
.Lbn_87: .ascii "MS"
    .align 4
.Lbn_88: .ascii "CREATE-TASK"
    .align 4
.Lbn_89: .ascii "ADD-TASK"


/* ---------- QUIT: assembly colon loop (avoids self-reference) ---------- */
    .align 4
w_quit_cfa: .word docol
w_quit:
    .word w_interpret_cfa
    .word w_branch_cfa
    .word -12              /* back to w_interpret_cfa cell: branch fetches
                               the offset at w_quit+12, so a8 becomes
                               w_quit+16; -12 lands on w_quit+4 (INTERPRET).
                               branch never touches the return stack. */

/* task_done_body: idle loop for a finished task (literal 1000; MS; branch
   back to the literal cell), entered via the CREATE-TASK sentinel. */
    .align 4
task_done_body: .word w_literal_cfa
    .word 1000
    .word w_ms_cfa
    .word w_branch_cfa
    .word -20              /* a8 becomes +20 after fetching offset; -20 lands on +0 (literal CFA entry) */

/* ---------- cold entry: flat call0 ABI, base window (no entry/retw) ---------- */
    .align 4
forth_task_entry:                /* C-task entry: loop forever via call0 */
    call0 forth_run
    j forth_task_entry

    .align 4
forth_run:
    rsr a2, PS
    l32r a3, .L_diag_base
    s32i a2, a3, 76            /* DIAG: record entry PS (window base) */
    l32r a9, .L_ds_top
    l32r a10, .L_rs_top
    movi a11, 0
    movi a12, 0             /* LATEST=0: user chain empty; builtins via builtin_table */
    l32r a13, .L_dict_start
    /* Main task TCB: first pool slot, DSP/RSP = global stacks (preserves
       the existing 46 checks), priority 10 (tasks added later run first). */
    l32r a3, .L_task_pool
    l32r a4, .L_task_pool_next
    s32i a3, a4, 0          /* pool_next = task_pool */
    addi a3, a3, 216
    s32i a3, a4, 0          /* pool_next += 216 */
    addi a3, a3, -216       /* base = task_pool */
    movi a5, 0
    s32i a5, a3, 0          /* wake_at */
    s32i a5, a3, 4          /* *semaphore */
    s32i a5, a3, 8          /* *next_task */
    movi a5, 10
    s32i a5, a3, 12         /* priority */
    l32r a5, .L_ds_top
    s32i a5, a3, 16         /* DSP = global ds_top */
    l32r a5, .L_rs_top
    s32i a5, a3, 20         /* RSP = global rs_top */
    l32r a4, .L_first_task
    s32i a3, a4, 0
    l32r a4, .L_cur_task
    s32i a3, a4, 0
    /* Sentinel return: if QUIT ever EXITs, EXIT pops sentinel_body into IP;
       NEXT fetches w_return_cfa (CFA) then forth_run_return, which re-enters
       forth_run (a0 is clobbered by call0, so ret is not safe here). */
    addi a10, a10, -4
    l32r a2, .L_sentinel_body
    s32i a2, a10, 0
    l32r a8, .L_w_quit_body /* first body cell, NOT via docol */
    j next

    .align 4
sentinel_body: .word w_return_cfa
w_return_cfa: .word forth_run_return
forth_run_return:
    j forth_run

/* ---------- literal pool (l32r needs a .literal section for relocs) ---------- */
    .section .iram1.literal
    .align 4
.L_g_ringbuf:   .word g_ringbuf
.L_w_exit_cfa:   .word w_exit_cfa
.L_w_branch_cfa: .word w_branch_cfa
.L_w_zbranch_cfa:.word w_zbranch_cfa
.L_w_literal_cfa:.word w_literal_cfa
.L_docol:        .word docol
.L_create_rt:    .word create_rt
.L_ds_top:       .word ds_top
.L_rs_top:       .word rs_top
.L_ds_stack:     .word ds_stack
.L_rs_stack:     .word rs_stack
.L_dict_start:   .word dict_start
.L_w_type_cfa:   .word w_type_cfa
.L_tib:          .word tib
.L_boot_src:     .word boot_src
.L_boot_end:     .word boot_end
.L_boot_active:  .word boot_active
.L_builtin_table:.word builtin_table
.L_w_quit_cfa:   .word w_quit_cfa
.L_w_quit_body:  .word w_quit_cfa + 4
.L_sentinel_body: .word sentinel_body
.L_w_return_cfa:  .word w_return_cfa
.L_does_rt:       .word does_rt
.L_w_do_rt_cfa:   .word w_do_rt_cfa
.L_w_loop_rt_cfa: .word w_loop_rt_cfa
.L_w_plusloop_rt_cfa: .word w_plusloop_rt_cfa
.L_diag_base:     .word diag_base
.L_word_ret:      .word word_ret
.L_c_save:       .word c_save
.L_first_task:   .word first_task
.L_cur_task:     .word cur_task
.L_task_pool:    .word task_pool
.L_task_pool_next: .word task_pool_next
.L_ms_tmp:       .word ms_tmp
.L_task_done_body: .word task_done_body

    .section .bss
    .align 4
ds_stack: .space 4096
ds_top:   .space 4
rs_stack: .space 2048
rs_top:   .space 4
dict_start: .space 16384
tib: .space 128
boot_src: .space 4
boot_end: .space 4
boot_active: .space 4
diag_base: .space 80             /* a0..a15 (64) + PS (64) + flag (68) + entry_PS (76) */
word_ret:  .space 4             /* saved a0 for word_uart's nested key_sub calls */
c_save:    .space 32            /* a8-a15 save area around call8 */
first_task: .space 4           /* head of priority-sorted TCB list */
cur_task:   .space 4           /* currently executing TCB */
task_pool:  .space 1728        /* 8 TCBs x 54 cells (216 bytes) */
task_pool_next: .space 4       /* bump allocator */
ms_tmp:     .space 4           /* saved n across MS's call8 */
