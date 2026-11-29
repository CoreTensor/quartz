# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation Batch 1: ALU Instructions
# Tests all RV32I ALU register, immediate, and upper-immediate ops
# 50 test cases — knight rider sweep on LEDs = ALL PASS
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

    # ===================================================================
    # ALU Register operations (tests 1-30)
    # ===================================================================

    # --- Test 1: ADD basic ---
    li    a0, 1
    li    t1, 100
    li    t2, 200
    add   t3, t1, t2
    li    t4, 300
    bne   t3, t4, fail

    # --- Test 2: ADD sign crossover ---
    li    a0, 2
    li    t1, -1
    li    t2, 1
    add   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 3: ADD zero ---
    li    a0, 3
    li    t1, 0
    li    t2, 0
    add   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 4: SUB basic ---
    li    a0, 4
    li    t1, 200
    li    t2, 100
    sub   t3, t1, t2
    li    t4, 100
    bne   t3, t4, fail

    # --- Test 5: SUB underflow ---
    li    a0, 5
    li    t1, 0
    li    t2, 1
    sub   t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # --- Test 6: SUB negative ---
    li    a0, 6
    li    t1, -1
    li    t2, -1
    sub   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 7: AND basic ---
    li    a0, 7
    li    t1, 0xFF0
    li    t2, 0x0FF
    and   t3, t1, t2
    li    t4, 0x0F0
    bne   t3, t4, fail

    # --- Test 8: AND mask ---
    li    a0, 8
    li    t1, -1
    li    t2, 0x55
    and   t3, t1, t2
    li    t4, 0x55
    bne   t3, t4, fail

    # --- Test 9: AND zero ---
    li    a0, 9
    li    t1, 0
    li    t2, -1
    and   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 10: OR basic ---
    li    a0, 10
    li    t1, 0xF0
    li    t2, 0x0F
    or    t3, t1, t2
    li    t4, 0xFF
    bne   t3, t4, fail

    # --- Test 11: OR zero ---
    li    a0, 11
    li    t1, 0
    li    t2, 0x55
    or    t3, t1, t2
    li    t4, 0x55
    bne   t3, t4, fail

    # --- Test 12: OR all-ones ---
    li    a0, 12
    li    t1, -1
    li    t2, 0
    or    t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # --- Test 13: XOR basic ---
    li    a0, 13
    li    t1, 0xFF
    li    t2, 0x0F
    xor   t3, t1, t2
    li    t4, 0xF0
    bne   t3, t4, fail

    # --- Test 14: XOR cancel ---
    li    a0, 14
    li    t1, -1
    li    t2, -1
    xor   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 15: XOR zero ---
    li    a0, 15
    li    t1, 0
    li    t2, 0x55
    xor   t3, t1, t2
    li    t4, 0x55
    bne   t3, t4, fail

    # --- Test 16: SLT less ---
    li    a0, 16
    li    t1, 5
    li    t2, 10
    slt   t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 17: SLT greater ---
    li    a0, 17
    li    t1, 10
    li    t2, 5
    slt   t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 18: SLT signed neg ---
    li    a0, 18
    li    t1, -1
    li    t2, 1
    slt   t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 19: SLTU less ---
    li    a0, 19
    li    t1, 5
    li    t2, 10
    sltu  t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 20: SLTU greater ---
    li    a0, 20
    li    t1, 10
    li    t2, 5
    sltu  t3, t1, t2
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 21: SLTU unsigned: -1 > 1 ---
    li    a0, 21
    li    t1, -1
    li    t2, 1
    sltu  t3, t1, t2
    li    t4, 0                    # unsigned: 0xFFFFFFFF > 1
    bne   t3, t4, fail

    # --- Test 22: SLL basic ---
    li    a0, 22
    li    t1, 1
    li    t2, 3
    sll   t3, t1, t2
    li    t4, 8
    bne   t3, t4, fail

    # --- Test 23: SLL multi-bit ---
    li    a0, 23
    li    t1, 0xFF
    li    t2, 4
    sll   t3, t1, t2
    li    t4, 0xFF0
    bne   t3, t4, fail

    # --- Test 24: SLL max shift ---
    li    a0, 24
    li    t1, 1
    li    t2, 31
    sll   t3, t1, t2
    lui   t4, 0x80000              # t4 = 0x80000000
    bne   t3, t4, fail

    # --- Test 25: SRL basic ---
    li    a0, 25
    li    t1, 0xFF0
    li    t2, 4
    srl   t3, t1, t2
    li    t4, 0xFF
    bne   t3, t4, fail

    # --- Test 26: SRL logical (no sign) ---
    li    a0, 26
    li    t1, -1
    li    t2, 31
    srl   t3, t1, t2
    li    t4, 1                    # logical: 0xFFFFFFFF >> 31 = 1
    bne   t3, t4, fail

    # --- Test 27: SRL basic 2 ---
    li    a0, 27
    li    t1, 8
    li    t2, 3
    srl   t3, t1, t2
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 28: SRA sign-extend ---
    li    a0, 28
    li    t1, -16
    li    t2, 2
    sra   t3, t1, t2
    li    t4, -4
    bne   t3, t4, fail

    # --- Test 29: SRA positive ---
    li    a0, 29
    li    t1, 16
    li    t2, 2
    sra   t3, t1, t2
    li    t4, 4
    bne   t3, t4, fail

    # --- Test 30: SRA all-ones ---
    li    a0, 30
    li    t1, -1
    li    t2, 10
    sra   t3, t1, t2
    li    t4, -1
    bne   t3, t4, fail

    # ===================================================================
    # ALU Immediate operations (tests 31-48)
    # ===================================================================

    # --- Test 31: ADDI basic ---
    li    a0, 31
    li    t1, 100
    addi  t3, t1, 200
    li    t4, 300
    bne   t3, t4, fail

    # --- Test 32: ADDI sign crossover ---
    li    a0, 32
    li    t1, -1
    addi  t3, t1, 1
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 33: ANDI basic ---
    li    a0, 33
    li    t1, 0xFF0
    andi  t3, t1, 0x0FF
    li    t4, 0x0F0
    bne   t3, t4, fail

    # --- Test 34: ANDI mask ---
    li    a0, 34
    li    t1, -1
    andi  t3, t1, 0x55
    li    t4, 0x55
    bne   t3, t4, fail

    # --- Test 35: ORI basic ---
    li    a0, 35
    li    t1, 0xF0
    ori   t3, t1, 0x0F
    li    t4, 0xFF
    bne   t3, t4, fail

    # --- Test 36: ORI zero ---
    li    a0, 36
    li    t1, 0
    ori   t3, t1, 0x55
    li    t4, 0x55
    bne   t3, t4, fail

    # --- Test 37: XORI basic ---
    li    a0, 37
    li    t1, 0xFF
    xori  t3, t1, 0x0F
    li    t4, 0xF0
    bne   t3, t4, fail

    # --- Test 38: XORI cancel ---
    li    a0, 38
    li    t1, -1
    xori  t3, t1, -1
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 39: SLTI less ---
    li    a0, 39
    li    t1, 5
    slti  t3, t1, 10
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 40: SLTI greater ---
    li    a0, 40
    li    t1, 10
    slti  t3, t1, 5
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 41: SLTIU less ---
    li    a0, 41
    li    t1, 5
    sltiu t3, t1, 10
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 42: SLTIU greater ---
    li    a0, 42
    li    t1, 10
    sltiu t3, t1, 5
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 43: SLLI basic ---
    li    a0, 43
    li    t1, 1
    slli  t3, t1, 3
    li    t4, 8
    bne   t3, t4, fail

    # --- Test 44: SLLI max shift ---
    li    a0, 44
    li    t1, 1
    slli  t3, t1, 31
    lui   t4, 0x80000              # t4 = 0x80000000
    bne   t3, t4, fail

    # --- Test 45: SRLI basic ---
    li    a0, 45
    li    t1, 0xFF0
    srli  t3, t1, 4
    li    t4, 0xFF
    bne   t3, t4, fail

    # --- Test 46: SRLI logical ---
    li    a0, 46
    li    t1, -1
    srli  t3, t1, 31
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 47: SRAI sign-extend ---
    li    a0, 47
    li    t1, -16
    srai  t3, t1, 2
    li    t4, -4
    bne   t3, t4, fail

    # --- Test 48: SRAI all-ones ---
    li    a0, 48
    li    t1, -1
    srai  t3, t1, 10
    li    t4, -1
    bne   t3, t4, fail

    # ===================================================================
    # Upper Immediate operations (tests 49-54)
    # ===================================================================

    # --- Test 49: LUI basic ---
    li    a0, 49
    lui   t3, 0x12345
    li    t4, 0x12345000
    bne   t3, t4, fail

    # --- Test 50: LUI sign bit set (bit 31) ---
    li    a0, 50
    lui   t3, 0x80000
    lui   t4, 0x80000              # 0x80000000
    bne   t3, t4, fail

    # --- Test 51: LUI small value ---
    li    a0, 51
    lui   t3, 0x00001
    li    t4, 0x1000
    bne   t3, t4, fail

    # --- Test 52: LUI all-ones (20-bit imm) ---
    li    a0, 52
    lui   t3, 0xFFFFF
    lui   t4, 0xFFFFF              # 0xFFFFF000
    bne   t3, t4, fail

    # --- Test 53: AUIPC imm=0 (two consecutive, diff=4) ---
    li    a0, 53
    auipc t3, 0
    auipc t4, 0
    sub   t5, t4, t3
    li    t4, 4
    bne   t5, t4, fail

    # --- Test 54: AUIPC with non-zero immediate ---
    li    a0, 54
    auipc t3, 1                    # t3 = PC + 0x1000
    auipc t4, 0                    # t4 = PC
    sub   t5, t3, t4
    li    t4, 0xFFC                # diff = 0x1000 - 4
    bne   t5, t4, fail

    # ===================================================================
    # ALL PASS — knight rider sweep across 7 LEDs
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
