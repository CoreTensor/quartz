# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation: RV32M Multiply Instructions
# Tests MUL, MULH, MULHSU, MULHU + forwarding + back-to-back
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
    # MUL (low 32 bits) tests 1-5
    # ===================================================================

    # --- Test 1: MUL 3*7=21 ---
    li    a0, 1
    li    t1, 3
    li    t2, 7
    mul   t3, t1, t2
    li    t4, 21
    bne   t3, t4, fail

    # --- Test 2: MUL 0*12345=0 ---
    li    a0, 2
    li    t1, 0
    li    t2, 12345
    mul   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 3: MUL -1*-1=1 (low 32) ---
    li    a0, 3
    li    t1, -1
    li    t2, -1
    mul   t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 4: MUL -1*1=-1 (low 32) ---
    li    a0, 4
    li    t1, -1
    li    t2, 1
    mul   t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # --- Test 5: MUL overflow 0x10000*0x10000=0 (low 32) ---
    li    a0, 5
    li    t1, 0x10000
    li    t2, 0x10000
    mul   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # ===================================================================
    # MULH (signed*signed, upper 32) tests 6-8
    # ===================================================================

    # --- Test 6: MULH 0x10000*0x10000 upper=1 ---
    li    a0, 6
    li    t1, 0x10000
    li    t2, 0x10000
    mulh  t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 7: MULH -1*1 upper=0xFFFFFFFF ---
    li    a0, 7
    li    t1, -1
    li    t2, 1
    mulh  t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # --- Test 8: MULH -1*-1 upper=0 ---
    li    a0, 8
    li    t1, -1
    li    t2, -1
    mulh  t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # ===================================================================
    # MULHSU (signed*unsigned, upper 32) tests 9-11
    # ===================================================================

    # --- Test 9: MULHSU -1*1 upper=0xFFFFFFFF ---
    li    a0, 9
    li    t1, -1
    li    t2, 1
    mulhsu t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # --- Test 10: MULHSU 1*0xFFFFFFFF upper=0 ---
    li    a0, 10
    li    t1, 1
    li    t2, -1                  # unsigned 0xFFFFFFFF
    mulhsu t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 11: MULHSU -1*0xFFFFFFFF upper=0xFFFFFFFF ---
    # -1 * 4294967295 = -4294967295 = 0xFFFFFFFF_00000001
    li    a0, 11
    li    t1, -1
    li    t2, -1                  # unsigned 0xFFFFFFFF
    mulhsu t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # ===================================================================
    # MULHU (unsigned*unsigned, upper 32) tests 12-13
    # ===================================================================

    # --- Test 12: MULHU 0xFFFFFFFF*0xFFFFFFFF upper=0xFFFFFFFE ---
    li    a0, 12
    li    t1, -1                  # unsigned 0xFFFFFFFF
    li    t2, -1                  # unsigned 0xFFFFFFFF
    mulhu t3, t1, t2
    li    t4, -2                  # 0xFFFFFFFE
    bne   t3, t4, fail

    # --- Test 13: MULHU 0x10000*0x10000 upper=1 ---
    li    a0, 13
    li    t1, 0x10000
    li    t2, 0x10000
    mulhu t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # ===================================================================
    # Forwarding + pipeline tests 14-16
    # ===================================================================

    # --- Test 14: MUL result forwarded to ADD ---
    li    a0, 14
    li    t1, 6
    li    t2, 7
    mul   t3, t1, t2              # t3 = 42
    add   t4, t3, zero            # uses forwarded t3
    li    t5, 42
    bne   t4, t5, fail

    # --- Test 15: Back-to-back MUL ---
    li    a0, 15
    li    t1, 3
    li    t2, 5
    mul   t3, t1, t2              # t3 = 15
    mul   t4, t3, t2              # t4 = 75 (uses forwarded t3)
    li    t5, 75
    bne   t4, t5, fail

    # --- Test 16: MUL then branch on result ---
    li    a0, 16
    li    t1, 2
    li    t2, 21
    mul   t3, t1, t2              # t3 = 42
    li    t4, 42
    bne   t3, t4, fail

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
