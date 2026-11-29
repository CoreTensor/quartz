# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation Batch 4: CSR Instructions
# Tests CSRRW, CSRRS, CSRRC, CSRRWI, CSRRSI, CSRRCI
# 12 test cases — knight rider sweep on LEDs = ALL PASS
#
# Uses mscratch (0x340) as test CSR — it's a read/write scratch register.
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
    # CSRRW tests (1-2)
    # ===================================================================

    # --- Test 1: CSRRW write + read back ---
    li    a0, 1
    sw    a0, 0x30(s1)
    li    t1, 0x12345
    csrrw zero, mscratch, t1      # mscratch = 0x12345
    csrrw t2, mscratch, zero      # t2 = old mscratch (0x12345), mscratch = 0
    li    t3, 0x12345
    bne   t2, t3, fail

    # --- Test 2: CSRRW returns old value ---
    li    a0, 2
    sw    a0, 0x30(s1)
    li    t1, 0xAAAA
    csrrw zero, mscratch, t1      # mscratch = 0xAAAA
    li    t1, 0x5555
    csrrw t2, mscratch, t1        # t2 = 0xAAAA, mscratch = 0x5555
    li    t3, 0xAAAA
    bne   t2, t3, fail

    # ===================================================================
    # CSRRS tests (3-4)
    # ===================================================================

    # --- Test 3: CSRRS set bits ---
    li    a0, 3
    sw    a0, 0x30(s1)
    li    t1, 0xF0
    csrrw zero, mscratch, t1      # mscratch = 0xF0
    li    t1, 0x0F
    csrrs t2, mscratch, t1        # t2 = old (0xF0), mscratch |= 0x0F
    li    t3, 0xF0
    bne   t2, t3, fail
    # Verify new value
    csrrs t2, mscratch, zero      # read without modifying (rs1=zero)
    li    t3, 0xFF
    bne   t2, t3, fail

    # --- Test 4: CSRRS read-only when rs1=zero ---
    li    a0, 4
    sw    a0, 0x30(s1)
    li    t1, 0x42
    csrrw zero, mscratch, t1      # mscratch = 0x42
    csrrs t2, mscratch, zero      # read-only (no bits set)
    li    t3, 0x42
    bne   t2, t3, fail

    # ===================================================================
    # CSRRC tests (5-6)
    # ===================================================================

    # --- Test 5: CSRRC clear bits ---
    li    a0, 5
    sw    a0, 0x30(s1)
    li    t1, 0xFF
    csrrw zero, mscratch, t1      # mscratch = 0xFF
    li    t1, 0x0F
    csrrc t2, mscratch, t1        # t2 = old (0xFF), mscratch &= ~0x0F
    li    t3, 0xFF
    bne   t2, t3, fail
    # Verify new value
    csrrs t2, mscratch, zero      # read
    li    t3, 0xF0
    bne   t2, t3, fail

    # --- Test 6: CSRRC read-only when rs1=zero ---
    li    a0, 6
    sw    a0, 0x30(s1)
    li    t1, 0x77
    csrrw zero, mscratch, t1      # mscratch = 0x77
    csrrc t2, mscratch, zero      # read-only
    li    t3, 0x77
    bne   t2, t3, fail

    # ===================================================================
    # CSRRWI tests (7-8)
    # ===================================================================

    # --- Test 7: CSRRWI write immediate ---
    li    a0, 7
    sw    a0, 0x30(s1)
    csrrwi zero, mscratch, 0x1F   # mscratch = 0x1F (5-bit imm)
    csrrs  t2, mscratch, zero     # read back
    li    t3, 0x1F
    bne   t2, t3, fail

    # --- Test 8: CSRRWI returns old value ---
    li    a0, 8
    sw    a0, 0x30(s1)
    li    t1, 0xAB
    csrrw zero, mscratch, t1      # mscratch = 0xAB
    csrrwi t2, mscratch, 0x05     # t2 = 0xAB, mscratch = 0x05
    li    t3, 0xAB
    bne   t2, t3, fail

    # ===================================================================
    # CSRRSI tests (9-10)
    # ===================================================================

    # --- Test 9: CSRRSI set bits with immediate ---
    li    a0, 9
    sw    a0, 0x30(s1)
    li    t1, 0xF0
    csrrw zero, mscratch, t1      # mscratch = 0xF0
    csrrsi t2, mscratch, 0x0F     # t2 = 0xF0, mscratch |= 0x0F = 0xFF
    li    t3, 0xF0
    bne   t2, t3, fail
    # Verify new value
    csrrs t2, mscratch, zero
    li    t3, 0xFF
    bne   t2, t3, fail

    # --- Test 10: CSRRSI read-only when imm=0 ---
    li    a0, 10
    sw    a0, 0x30(s1)
    li    t1, 0x33
    csrrw zero, mscratch, t1      # mscratch = 0x33
    csrrsi t2, mscratch, 0        # read-only
    li    t3, 0x33
    bne   t2, t3, fail

    # ===================================================================
    # CSRRCI tests (11-12)
    # ===================================================================

    # --- Test 11: CSRRCI clear bits with immediate ---
    li    a0, 11
    sw    a0, 0x30(s1)
    li    t1, 0xFF
    csrrw zero, mscratch, t1      # mscratch = 0xFF
    csrrci t2, mscratch, 0x0F     # t2 = 0xFF, mscratch &= ~0x0F = 0xF0
    li    t3, 0xFF
    bne   t2, t3, fail
    # Verify new value
    csrrs t2, mscratch, zero
    li    t3, 0xF0
    bne   t2, t3, fail

    # --- Test 12: CSRRCI read-only when imm=0 ---
    li    a0, 12
    sw    a0, 0x30(s1)
    li    t1, 0x55
    csrrw zero, mscratch, t1      # mscratch = 0x55
    csrrci t2, mscratch, 0        # read-only
    li    t3, 0x55
    bne   t2, t3, fail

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
