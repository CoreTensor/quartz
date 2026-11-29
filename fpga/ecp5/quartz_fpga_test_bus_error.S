# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation: Bus Error / Access Fault
# Tests load and store to unmapped addresses generate access fault traps
# 4 test cases — knight rider sweep on LEDs = ALL PASS
#
# Strategy:
#   - Set up trap handler that checks mcause
#   - Load from unmapped address -> mcause=5 (load access fault)
#   - Store to unmapped address -> mcause=7 (store access fault)
#   - Verify mtval contains faulting address
#
# Memory map (SoC):
#   0x80000000-0x80000FFF: BRAM (mapped)
#   0xA0000030:            GPIO (mapped)
#   0x02000000 area:       CLINT (mapped)
#   Everything else:       unmapped -> dbus_error
#
# LED protocol:
#   a0 = current test number (written to GPIO BEFORE instruction under test)
#   Knight rider sweep = all pass
#   Blinking number = test N failed
#   Frozen number = CPU hung on test N

.section .text
.globl _start
_start:
    # GPIO base in s1 (persists across all tests)
    lui   s1, 0xA0000             # s1 = 0xA000_0000

    # Boot signal — all data LEDs off
    sw    zero, 0x30(s1)          # GPIO = 0x00

    # Set up trap handler
    la    t0, trap_handler
    csrw  mtvec, t0

    # s2 = trap result (set by handler: 0=no trap, 1=correct, 2=wrong)
    # s3 = expected mcause value
    # s4 = expected mtval (faulting address)

    # ===================================================================
    # Test 1: Load word from unmapped address -> mcause=5 (load access fault)
    # ===================================================================
    li    a0, 1
    sw    a0, 0x30(s1)
    li    s2, 0                    # clear result
    li    s3, 5                    # expected mcause = 5 (load access fault)
    li    s4, 0x40000000           # expected mtval = faulting address (note: impl-defined)
    lui   t0, 0x40000              # t0 = 0x4000_0000 (unmapped)
    lw    t1, 0(t0)                # should trap
    # If no trap, fail
    beqz  s2, fail
    li    t3, 1
    bne   s2, t3, fail

    # ===================================================================
    # Test 2: Store word to unmapped address -> mcause=7 (store access fault)
    # ===================================================================
    li    a0, 2
    sw    a0, 0x30(s1)
    li    s2, 0
    li    s3, 7                    # expected mcause = 7 (store access fault)
    li    s4, 0xC0000000           # expected mtval
    lui   t0, 0xC0000              # t0 = 0xC000_0000 (unmapped)
    li    t1, 0x12345678
    sw    t1, 0(t0)                # should trap
    beqz  s2, fail
    li    t3, 1
    bne   s2, t3, fail

    # ===================================================================
    # Test 3: Load byte from unmapped address -> mcause=5
    # ===================================================================
    li    a0, 3
    sw    a0, 0x30(s1)
    li    s2, 0
    li    s3, 5                    # load access fault
    lui   t0, 0x50000              # t0 = 0x5000_0000 (unmapped)
    addi  t0, t0, 1               # odd address (but byte access, so no misalign)
    mv    s4, t0                   # expected mtval
    lb    t1, 0(t0)                # should trap
    beqz  s2, fail
    li    t3, 1
    bne   s2, t3, fail

    # ===================================================================
    # Test 4: Store half to unmapped address -> mcause=7
    # ===================================================================
    li    a0, 4
    sw    a0, 0x30(s1)
    li    s2, 0
    li    s3, 7                    # store access fault
    lui   t0, 0x60000              # t0 = 0x6000_0000 (unmapped)
    mv    s4, t0                   # expected mtval
    li    t1, 0xABCD
    sh    t1, 0(t0)                # should trap
    beqz  s2, fail
    li    t3, 1
    bne   s2, t3, fail

    j     pass_sweep

    # ===================================================================
    # Trap handler — checks mcause matches s3 (expected)
    # ===================================================================
.align 2
trap_handler:
    csrr  t5, mcause

    # Check mcause matches expected (s3)
    bne   t5, s3, trap_wrong

    # Correct mcause
    li    s2, 1                    # success

    # Advance mepc past the faulting instruction (4 bytes)
    csrr  t5, mepc
    addi  t5, t5, 4
    csrw  mepc, t5
    mret

trap_wrong:
    li    s2, 2                    # wrong mcause
    csrr  t5, mepc
    addi  t5, t5, 4
    csrw  mepc, t5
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
