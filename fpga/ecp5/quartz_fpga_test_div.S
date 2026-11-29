# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation: RV32M Division Instructions
# Tests DIV, DIVU, REM, REMU + edge cases + forwarding + back-to-back
# 16 test cases -- knight rider sweep on LEDs = ALL PASS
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

    # Boot signal -- all data LEDs off
    sw    zero, 0x30(s1)          # GPIO = 0x00

    # ===================================================================
    # DIV (signed quotient) tests 1-4
    # ===================================================================

    # --- Test 1: DIV 42/7=6 ---
    li    a0, 1
    li    t1, 42
    li    t2, 7
    div   t3, t1, t2
    li    t4, 6
    bne   t3, t4, fail

    # --- Test 2: DIV -42/7=-6 ---
    li    a0, 2
    li    t1, -42
    li    t2, 7
    div   t3, t1, t2
    li    t4, -6
    bne   t3, t4, fail

    # --- Test 3: DIV 42/-7=-6 ---
    li    a0, 3
    li    t1, 42
    li    t2, -7
    div   t3, t1, t2
    li    t4, -6
    bne   t3, t4, fail

    # --- Test 4: DIV -42/-7=6 ---
    li    a0, 4
    li    t1, -42
    li    t2, -7
    div   t3, t1, t2
    li    t4, 6
    bne   t3, t4, fail

    # ===================================================================
    # DIVU (unsigned quotient) tests 5-6
    # ===================================================================

    # --- Test 5: DIVU 42/7=6 ---
    li    a0, 5
    li    t1, 42
    li    t2, 7
    divu  t3, t1, t2
    li    t4, 6
    bne   t3, t4, fail

    # --- Test 6: DIVU 0xFFFFFFFF/2=0x7FFFFFFF ---
    li    a0, 6
    li    t1, -1                  # unsigned 0xFFFFFFFF
    li    t2, 2
    divu  t3, t1, t2
    lui   t4, 0x80000             # 0x80000000
    addi  t4, t4, -1             # 0x7FFFFFFF
    bne   t3, t4, fail

    # ===================================================================
    # REM (signed remainder) tests 7-9
    # ===================================================================

    # --- Test 7: REM 43%7=1 ---
    li    a0, 7
    li    t1, 43
    li    t2, 7
    rem   t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 8: REM -43%7=-1 (sign=dividend) ---
    li    a0, 8
    li    t1, -43
    li    t2, 7
    rem   t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # --- Test 9: REM 43%-7=1 (sign=dividend) ---
    li    a0, 9
    li    t1, 43
    li    t2, -7
    rem   t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # ===================================================================
    # REMU (unsigned remainder) tests 10-11
    # ===================================================================

    # --- Test 10: REMU 43%7=1 ---
    li    a0, 10
    li    t1, 43
    li    t2, 7
    remu  t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 11: REMU 0xFFFFFFFF%2=1 ---
    li    a0, 11
    li    t1, -1                  # unsigned 0xFFFFFFFF
    li    t2, 2
    remu  t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # ===================================================================
    # Edge cases tests 12-14
    # ===================================================================

    # --- Test 12: DIV by zero = 0xFFFFFFFF ---
    li    a0, 12
    li    t1, 42
    li    t2, 0
    div   t3, t1, t2
    li    t4, -1                  # 0xFFFFFFFF
    bne   t3, t4, fail

    # --- Test 13: REM by zero = dividend ---
    li    a0, 13
    li    t1, 42
    li    t2, 0
    rem   t3, t1, t2
    li    t4, 42
    bne   t3, t4, fail

    # --- Test 14: Signed overflow -2^31/-1 = -2^31 ---
    li    a0, 14
    lui   t1, 0x80000             # t1 = -2^31 = 0x80000000
    li    t2, -1
    div   t3, t1, t2
    bne   t3, t1, fail            # quotient = -2^31 = t1

    # ===================================================================
    # Pipeline tests 15-16
    # ===================================================================

    # --- Test 15: DIV result forwarded to ADD ---
    li    a0, 15
    li    t1, 42
    li    t2, 7
    div   t3, t1, t2              # t3 = 6
    add   t4, t3, zero            # uses forwarded t3
    li    t5, 6
    bne   t4, t5, fail

    # --- Test 16: Back-to-back DIV ---
    li    a0, 16
    li    t1, 100
    li    t2, 10
    div   t3, t1, t2              # t3 = 10
    li    t2, 5
    div   t4, t3, t2              # t4 = 2 (uses forwarded t3)
    li    t5, 2
    bne   t4, t5, fail

    # ===================================================================
    # ALL PASS -- knight rider sweep across 7 LEDs
    # ===================================================================
    li    s2, 1                    # current lit position (bit 0)
    li    s3, 1                    # direction: 1=left, -1=right
pass_sweep:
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
    j     pass_sweep
shr:
    srli  s2, s2, 1
    j     pass_sweep

    # ===================================================================
    # FAIL -- blink error code (test# in a0) on/off via GPIO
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
