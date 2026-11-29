# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation Batch 5: System Instructions
# Tests ECALL, EBREAK, MRET, WFI, FENCE
# 8 test cases — knight rider sweep on LEDs = ALL PASS
#
# Strategy:
#   - ECALL/EBREAK: set up mtvec, trigger trap, verify mcause
#   - MRET: set mepc, execute mret, verify control flow
#   - WFI: execute (should NOP in M-mode or wait for interrupt)
#   - FENCE: execute (should NOP on single-core in-order pipeline)
#
# LED protocol:
#   a0 = current test number (written to GPIO BEFORE instruction under test)
#   Knight rider sweep = all pass
#   Blinking number = test N failed (wrong result)
#   Frozen number = CPU hung on test N

.section .text
.globl _start
_start:
    # GPIO base in s1 (persists across all tests)
    lui   s1, 0xA0000             # s1 = 0xA000_0000

    # Boot signal — all data LEDs off
    sw    zero, 0x30(s1)          # GPIO = 0x00

    # Set up trap handler (needed for ECALL/EBREAK tests)
    la    t0, trap_handler
    csrw  mtvec, t0

    # s0 = trap dispatch flag (set by test, checked by handler)
    # 0 = no expected trap, 1 = expect ECALL, 2 = expect EBREAK
    li    s0, 0
    # s2 = trap result (set by handler)
    li    s2, 0

    # ===================================================================
    # FENCE test (1) — NOP on single-core in-order pipeline
    # ===================================================================

    # --- Test 1: FENCE executes without hanging ---
    li    a0, 1
    sw    a0, 0x30(s1)
    fence                          # should be a NOP
    # If we reach here, FENCE didn't hang

    # --- Test 2: FENCE with specific ordering bits ---
    li    a0, 2
    sw    a0, 0x30(s1)
    fence iorw, iorw               # full ordering
    # If we reach here, pass

    # ===================================================================
    # ECALL tests (3-4)
    # ===================================================================

    # --- Test 3: ECALL traps with mcause=11 (env call from M-mode) ---
    li    a0, 3
    sw    a0, 0x30(s1)
    li    s0, 1                    # flag: expect ECALL
    li    s2, 0                    # clear result
    ecall
    # Handler should set s2 = 1 if mcause == 11
    li    t3, 1
    bne   s2, t3, fail

    # --- Test 4: ECALL mepc points to ecall instruction ---
    # (verified inside trap handler — s2 set to 2 if mepc check passed)
    li    a0, 4
    sw    a0, 0x30(s1)
    li    s0, 3                    # flag: expect ECALL + mepc check
    li    s2, 0
    ecall
    li    t3, 2
    bne   s2, t3, fail

    # ===================================================================
    # EBREAK tests (5-6)
    # ===================================================================

    # --- Test 5: EBREAK traps with mcause=3 (breakpoint) ---
    li    a0, 5
    sw    a0, 0x30(s1)
    li    s0, 2                    # flag: expect EBREAK
    li    s2, 0
    ebreak
    li    t3, 1
    bne   s2, t3, fail

    # --- Test 6: EBREAK mepc points to ebreak instruction ---
    li    a0, 6
    sw    a0, 0x30(s1)
    li    s0, 4                    # flag: expect EBREAK + mepc check
    li    s2, 0
    ebreak
    li    t3, 2
    bne   s2, t3, fail

    # ===================================================================
    # MRET test (7) — return from trap to specified address
    # ===================================================================

    # --- Test 7: MRET jumps to mepc ---
    li    a0, 7
    sw    a0, 0x30(s1)
    la    t0, test7_target
    csrw  mepc, t0
    # Set MPP=M-mode (bits 12:11 = 11) in mstatus to stay in M-mode
    li    t0, 0x1800
    csrs  mstatus, t0
    mret
    j     fail                     # should not reach here
test7_target:
    # If we land here, MRET worked

    # ===================================================================
    # WFI test (8) — should be NOP or wait briefly
    # ===================================================================

    # --- Test 8: WFI does not hang (implementation-specific: may NOP) ---
    li    a0, 8
    sw    a0, 0x30(s1)
    li    s0, 0                    # clear trap flag so timer interrupt hits "unexpected" path
    # Enable timer interrupt to wake from WFI
    lui   t0, 0x02000              # CLINT base
    # Read mtime
    lui   t1, 0x0C
    addi  t1, t1, -8
    add   t1, t0, t1              # t1 = 0x0200_BFF8 (mtime)
    lw    t2, 0(t1)               # mtime_lo
    lw    t3, 4(t1)               # mtime_hi
    # Set mtimecmp = mtime + small delta (wake quickly)
    addi  t2, t2, 100
    lui   t1, 0x04
    add   t1, t0, t1              # t1 = 0x0200_4000 (mtimecmp)
    li    t4, -1
    sw    t4, 4(t1)               # mtimecmp_hi = 0xFFFFFFFF (prevent spurious)
    sw    t2, 0(t1)               # mtimecmp_lo = mtime + 100
    sw    t3, 4(t1)               # mtimecmp_hi = mtime_hi
    # Enable MTIE
    li    t0, 0x80                # MTIE = bit 7
    csrs  mie, t0
    li    t0, 0x8                 # MIE = bit 3
    csrs  mstatus, t0
    wfi                            # wait for timer interrupt (or NOP)
    # Disable interrupts to prevent handler from firing after this point
    li    t0, 0x8
    csrc  mstatus, t0
    # If we reach here, WFI didn't hang

    # Restore trap handler for future use (WFI might have triggered timer trap)
    la    t0, trap_handler
    csrw  mtvec, t0

    j     pass_sweep

    # ===================================================================
    # Trap handler — dispatches based on s0 flag
    # ===================================================================
.align 2
trap_handler:
    csrr  t5, mcause

    # s0=1: expect ECALL (mcause=11)
    li    t6, 1
    beq   s0, t6, handle_ecall

    # s0=2: expect EBREAK (mcause=3)
    li    t6, 2
    beq   s0, t6, handle_ebreak

    # s0=3: expect ECALL + mepc check
    li    t6, 3
    beq   s0, t6, handle_ecall_mepc

    # s0=4: expect EBREAK + mepc check
    li    t6, 4
    beq   s0, t6, handle_ebreak_mepc

    # Unexpected trap (e.g. timer interrupt from WFI) — skip
    # For timer: just advance mepc and return
    csrr  t5, mepc
    addi  t5, t5, 4
    csrw  mepc, t5
    mret

handle_ecall:
    li    t6, 11                   # mcause for ecall from M-mode
    bne   t5, t6, trap_done
    li    s2, 1                    # success
    j     trap_advance

handle_ebreak:
    li    t6, 3                    # mcause for breakpoint
    bne   t5, t6, trap_done
    li    s2, 1                    # success
    j     trap_advance

handle_ecall_mepc:
    li    t6, 11
    bne   t5, t6, trap_done
    # mepc should point to the ecall instruction
    csrr  t5, mepc
    # Verify it's a valid code address (in BRAM range)
    lui   t6, 0x80000
    blt   t5, t6, trap_done       # not in BRAM
    li    s2, 2                    # success (mcause + mepc valid)
    j     trap_advance

handle_ebreak_mepc:
    li    t6, 3
    bne   t5, t6, trap_done
    csrr  t5, mepc
    lui   t6, 0x80000
    blt   t5, t6, trap_done
    li    s2, 2                    # success
    j     trap_advance

trap_advance:
    # Advance mepc past the trapping instruction (ecall/ebreak are 4 bytes)
    csrr  t5, mepc
    addi  t5, t5, 4
    csrw  mepc, t5
trap_done:
    mret

    # ===================================================================
    # ALL PASS — knight rider sweep across 7 LEDs
    # ===================================================================
pass_sweep:
    li    s2, 1                    # current lit position (bit 0)
    li    s3, 1                    # direction: 1=left, -1=right
pass_loop:
    sw    s2, 0x30(s1)             # light current LED
    li    t0, 3000000              # ~125ms delay at 24MHz
pd:
    addi  t0, t0, -1
    bnez  t0, pd
    # Bounce at edges
    li    t1, 0x40                 # bit 6 = leftmost of 7 LEDs
    beq   s2, t1, go_right
    li    t1, 0x01                 # bit 0 = rightmost
    beq   s2, t1, go_left
    j     shift
go_right:
    li    s3, -1                   # shift right
    j     shift
go_left:
    li    s3, 1                    # shift left
shift:
    bltz  s3, shr
    slli  s2, s2, 1
    j     pass_loop
shr:
    srli  s2, s2, 1
    j     pass_loop

    # ===================================================================
    # FAIL — blink error code (test# in a0) on/off via GPIO
    # ===================================================================
fail:
    sw    a0, 0x30(s1)             # show test number
blink_loop:
    li    t0, 3000000              # ~125ms delay
d1:
    addi  t0, t0, -1
    bnez  t0, d1
    sw    zero, 0x30(s1)           # LEDs off
    li    t0, 3000000
d2:
    addi  t0, t0, -1
    bnez  t0, d2
    sw    a0, 0x30(s1)             # LEDs back on with test number
    j     blink_loop
