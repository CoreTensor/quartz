# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation Batch 2: Branch & Jump Instructions
# Tests BEQ, BNE, BLT, BGE, BLTU, BGEU, JAL, JALR
# 24 test cases — knight rider sweep on LEDs = ALL PASS
#
# LED protocol:
#   a0 = current test number (written to GPIO BEFORE instruction under test)
#   Knight rider sweep = all pass
#   Blinking number = test N failed (wrong result)
#   Frozen number = CPU hung on test N
#
# Note: Since branches are the mechanism we use for fail-checking,
# we must test them indirectly — verify taken/not-taken behavior
# by checking what code executes after the branch.

.section .text
.globl _start
_start:
    # GPIO base in s1 (persists across all tests)
    lui   s1, 0xA0000             # s1 = 0xA000_0000

    # Boot signal — all data LEDs off
    sw    zero, 0x30(s1)          # GPIO = 0x00

    # ===================================================================
    # BEQ tests (1-3)
    # ===================================================================

    # --- Test 1: BEQ taken (equal values) ---
    li    a0, 1
    sw    a0, 0x30(s1)
    li    t1, 42
    li    t2, 42
    beq   t1, t2, test1_pass
    j     fail                    # should not reach here
test1_pass:

    # --- Test 2: BEQ not taken (unequal values) ---
    li    a0, 2
    sw    a0, 0x30(s1)
    li    t1, 42
    li    t2, 99
    beq   t1, t2, fail           # should NOT be taken
    # fall through = pass

    # --- Test 3: BEQ with zero ---
    li    a0, 3
    sw    a0, 0x30(s1)
    li    t1, 0
    li    t2, 0
    beq   t1, t2, test3_pass
    j     fail
test3_pass:

    # ===================================================================
    # BNE tests (4-6)
    # ===================================================================

    # --- Test 4: BNE taken (unequal) ---
    li    a0, 4
    sw    a0, 0x30(s1)
    li    t1, 10
    li    t2, 20
    bne   t1, t2, test4_pass
    j     fail
test4_pass:

    # --- Test 5: BNE not taken (equal) ---
    li    a0, 5
    sw    a0, 0x30(s1)
    li    t1, 55
    li    t2, 55
    bne   t1, t2, fail           # should NOT be taken
    # fall through = pass

    # --- Test 6: BNE with negative ---
    li    a0, 6
    sw    a0, 0x30(s1)
    li    t1, -1
    li    t2, 1
    bne   t1, t2, test6_pass
    j     fail
test6_pass:

    # ===================================================================
    # BLT tests (7-9) — signed less-than
    # ===================================================================

    # --- Test 7: BLT taken (5 < 10) ---
    li    a0, 7
    sw    a0, 0x30(s1)
    li    t1, 5
    li    t2, 10
    blt   t1, t2, test7_pass
    j     fail
test7_pass:

    # --- Test 8: BLT not taken (10 >= 5) ---
    li    a0, 8
    sw    a0, 0x30(s1)
    li    t1, 10
    li    t2, 5
    blt   t1, t2, fail
    # fall through = pass

    # --- Test 9: BLT signed: -1 < 1 ---
    li    a0, 9
    sw    a0, 0x30(s1)
    li    t1, -1
    li    t2, 1
    blt   t1, t2, test9_pass
    j     fail
test9_pass:

    # ===================================================================
    # BGE tests (10-12) — signed greater-or-equal
    # ===================================================================

    # --- Test 10: BGE taken (10 >= 5) ---
    li    a0, 10
    sw    a0, 0x30(s1)
    li    t1, 10
    li    t2, 5
    bge   t1, t2, test10_pass
    j     fail
test10_pass:

    # --- Test 11: BGE taken (equal) ---
    li    a0, 11
    sw    a0, 0x30(s1)
    li    t1, 7
    li    t2, 7
    bge   t1, t2, test11_pass
    j     fail
test11_pass:

    # --- Test 12: BGE not taken (-1 < 1) ---
    li    a0, 12
    sw    a0, 0x30(s1)
    li    t1, -1
    li    t2, 1
    bge   t1, t2, fail
    # fall through = pass

    # ===================================================================
    # BLTU tests (13-15) — unsigned less-than
    # ===================================================================

    # --- Test 13: BLTU taken (5 < 10) ---
    li    a0, 13
    sw    a0, 0x30(s1)
    li    t1, 5
    li    t2, 10
    bltu  t1, t2, test13_pass
    j     fail
test13_pass:

    # --- Test 14: BLTU not taken (10 >= 5) ---
    li    a0, 14
    sw    a0, 0x30(s1)
    li    t1, 10
    li    t2, 5
    bltu  t1, t2, fail
    # fall through = pass

    # --- Test 15: BLTU unsigned: -1 is 0xFFFFFFFF > 1 ---
    li    a0, 15
    sw    a0, 0x30(s1)
    li    t1, -1
    li    t2, 1
    bltu  t1, t2, fail           # unsigned: -1 > 1, so NOT taken
    # fall through = pass

    # ===================================================================
    # BGEU tests (16-18) — unsigned greater-or-equal
    # ===================================================================

    # --- Test 16: BGEU taken (10 >= 5) ---
    li    a0, 16
    sw    a0, 0x30(s1)
    li    t1, 10
    li    t2, 5
    bgeu  t1, t2, test16_pass
    j     fail
test16_pass:

    # --- Test 17: BGEU taken (equal) ---
    li    a0, 17
    sw    a0, 0x30(s1)
    li    t1, 99
    li    t2, 99
    bgeu  t1, t2, test17_pass
    j     fail
test17_pass:

    # --- Test 18: BGEU unsigned: -1 >= 1 (0xFFFFFFFF >= 1) ---
    li    a0, 18
    sw    a0, 0x30(s1)
    li    t1, -1
    li    t2, 1
    bgeu  t1, t2, test18_pass    # unsigned: -1 > 1, so taken
    j     fail
test18_pass:

    # ===================================================================
    # JAL tests (19-21)
    # ===================================================================

    # --- Test 19: JAL forward jump + link ---
    li    a0, 19
    sw    a0, 0x30(s1)
    jal   t3, test19_target       # t3 = PC+4 (return address)
    j     fail                    # should skip over this
test19_target:
    # Verify t3 points to the "j fail" instruction (4 bytes before test19_target)
    auipc t4, 0                   # t4 = address of this auipc = test19_target
    addi  t4, t4, -4              # t4 = address of "j fail" = expected link addr
    bne   t3, t4, fail

    # --- Test 20: JAL backward jump ---
    li    a0, 20
    sw    a0, 0x30(s1)
    j     test20_skip
test20_back:
    j     test20_done
test20_skip:
    jal   zero, test20_back       # backward jump, discard link
    j     fail
test20_done:

    # --- Test 21: JAL link register is PC+4 ---
    li    a0, 21
    sw    a0, 0x30(s1)
    auipc t5, 0                   # t5 = PC of this auipc
    jal   t3, test21_target       # t3 should = t5 + 8 (skip auipc + jal = 4+4)
    j     fail
test21_target:
    addi  t5, t5, 8               # expected: auipc addr + 8
    bne   t3, t5, fail

    # ===================================================================
    # JALR tests (22-24)
    # ===================================================================

    # --- Test 22: JALR basic indirect jump ---
    li    a0, 22
    sw    a0, 0x30(s1)
    la    t1, test22_target
    jalr  t3, t1, 0
    j     fail
test22_target:
    # Verify link: t3 should point to the "j fail" above
    auipc t4, 0                   # t4 = this auipc = test22_target
    addi  t4, t4, -4              # t4 = "j fail" = expected link addr
    bne   t3, t4, fail

    # --- Test 23: JALR with offset ---
    li    a0, 23
    sw    a0, 0x30(s1)
    la    t1, test23_base
    jalr  zero, t1, 8             # jump to test23_base + 8, discard link
    j     fail
test23_base:
    j     fail                    # +0: should skip
    j     fail                    # +4: should skip
    nop                           # +8: land here
    # fall through = pass

    # --- Test 24: JALR link + return pattern ---
    li    a0, 24
    sw    a0, 0x30(s1)
    la    t1, test24_func
    jalr  ra, t1, 0               # call function, link in ra
    # After return, verify s2 was set by the function
    li    t4, 0xBEEF
    bne   s2, t4, fail
    j     pass_sweep

    # Function called by test 24 — sets s2 and returns via ra
test24_func:
    li    s2, 0xBEEF
    jalr  zero, ra, 0             # return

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
