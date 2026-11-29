# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation: RV32F Floating-Point Unit
# Tests FP arithmetic, comparisons, conversions, FCLASS (incl. subnormals)
# 30 test cases — knight rider sweep on LEDs = ALL PASS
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

    # Boot signal
    sw    zero, 0x30(s1)

    # Enable FPU: set mstatus.FS = Initial (bits 14:13 = 01)
    li    t0, 0x00002000
    csrs  mstatus, t0

    # ===================================================================
    # FADD / FSUB (tests 1-4)
    # ===================================================================

    # --- Test 1: FADD 1.0 + 2.0 = 3.0 ---
    li    a0, 1
    sw    a0, 0x30(s1)
    li    t1, 0x3F800000          # 1.0
    li    t2, 0x40000000          # 2.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fadd.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x40400000          # 3.0
    bne   t3, t4, fail

    # --- Test 2: FSUB 3.0 - 1.0 = 2.0 ---
    li    a0, 2
    sw    a0, 0x30(s1)
    li    t1, 0x40400000          # 3.0
    li    t2, 0x3F800000          # 1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fsub.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x40000000          # 2.0
    bne   t3, t4, fail

    # --- Test 3: FADD -1.0 + 1.0 = +0.0 ---
    li    a0, 3
    sw    a0, 0x30(s1)
    li    t1, 0xBF800000          # -1.0
    li    t2, 0x3F800000          #  1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fadd.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x00000000          # +0.0
    bne   t3, t4, fail

    # --- Test 4: FSUB 0.0 - 1.0 = -1.0 ---
    li    a0, 4
    sw    a0, 0x30(s1)
    li    t1, 0x00000000          # 0.0
    li    t2, 0x3F800000          # 1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fsub.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0xBF800000          # -1.0
    bne   t3, t4, fail

    # ===================================================================
    # FMUL / FDIV (tests 5-8)
    # ===================================================================

    # --- Test 5: FMUL 3.0 * 4.0 = 12.0 ---
    li    a0, 5
    sw    a0, 0x30(s1)
    li    t1, 0x40400000          # 3.0
    li    t2, 0x40800000          # 4.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fmul.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x41400000          # 12.0
    bne   t3, t4, fail

    # --- Test 6: FMUL -2.0 * 3.0 = -6.0 ---
    li    a0, 6
    sw    a0, 0x30(s1)
    li    t1, 0xC0000000          # -2.0
    li    t2, 0x40400000          #  3.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fmul.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0xC0C00000          # -6.0
    bne   t3, t4, fail

    # --- Test 7: FDIV 6.0 / 2.0 = 3.0 ---
    li    a0, 7
    sw    a0, 0x30(s1)
    li    t1, 0x40C00000          # 6.0
    li    t2, 0x40000000          # 2.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fdiv.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x40400000          # 3.0
    bne   t3, t4, fail

    # --- Test 8: FDIV 1.0 / 0.0 = +inf ---
    li    a0, 8
    sw    a0, 0x30(s1)
    li    t1, 0x3F800000          # 1.0
    li    t2, 0x00000000          # 0.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fdiv.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x7F800000          # +inf
    bne   t3, t4, fail

    # ===================================================================
    # FSQRT (tests 9-10)
    # ===================================================================

    # --- Test 9: FSQRT 4.0 = 2.0 ---
    li    a0, 9
    sw    a0, 0x30(s1)
    li    t1, 0x40800000          # 4.0
    fmv.w.x fa0, t1
    fsqrt.s fa2, fa0
    fmv.x.w t3, fa2
    li    t4, 0x40000000          # 2.0
    bne   t3, t4, fail

    # --- Test 10: FSQRT 9.0 = 3.0 ---
    li    a0, 10
    sw    a0, 0x30(s1)
    li    t1, 0x41100000          # 9.0
    fmv.w.x fa0, t1
    fsqrt.s fa2, fa0
    fmv.x.w t3, fa2
    li    t4, 0x40400000          # 3.0
    bne   t3, t4, fail

    # ===================================================================
    # FMADD / FMSUB (tests 11-12)
    # ===================================================================

    # --- Test 11: FMADD 2.0 * 3.0 + 1.0 = 7.0 ---
    li    a0, 11
    sw    a0, 0x30(s1)
    li    t1, 0x40000000          # 2.0
    li    t2, 0x40400000          # 3.0
    li    t3, 0x3F800000          # 1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fmv.w.x fa2, t3
    fmadd.s fa3, fa0, fa1, fa2
    fmv.x.w t3, fa3
    li    t4, 0x40E00000          # 7.0
    bne   t3, t4, fail

    # --- Test 12: FMSUB 2.0 * 3.0 - 1.0 = 5.0 ---
    li    a0, 12
    sw    a0, 0x30(s1)
    li    t1, 0x40000000          # 2.0
    li    t2, 0x40400000          # 3.0
    li    t3, 0x3F800000          # 1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fmv.w.x fa2, t3
    fmsub.s fa3, fa0, fa1, fa2
    fmv.x.w t3, fa3
    li    t4, 0x40A00000          # 5.0
    bne   t3, t4, fail

    # ===================================================================
    # FSGNJ / FSGNJN / FSGNJX (tests 13-15)
    # ===================================================================

    # --- Test 13: FSGNJ(1.0, -2.0) = -1.0 ---
    li    a0, 13
    sw    a0, 0x30(s1)
    li    t1, 0x3F800000          # 1.0
    li    t2, 0xC0000000          # -2.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fsgnj.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0xBF800000          # -1.0
    bne   t3, t4, fail

    # --- Test 14: FSGNJN(-1.0, -2.0) = 1.0 ---
    li    a0, 14
    sw    a0, 0x30(s1)
    li    t1, 0xBF800000          # -1.0
    li    t2, 0xC0000000          # -2.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fsgnjn.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x3F800000          # 1.0
    bne   t3, t4, fail

    # --- Test 15: FSGNJX(-1.0, -2.0) = 1.0 (xor signs) ---
    li    a0, 15
    sw    a0, 0x30(s1)
    li    t1, 0xBF800000          # -1.0
    li    t2, 0xC0000000          # -2.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fsgnjx.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x3F800000          # 1.0 (neg xor neg = pos)
    bne   t3, t4, fail

    # ===================================================================
    # FMIN / FMAX (tests 16-17)
    # ===================================================================

    # --- Test 16: FMIN(3.0, 1.0) = 1.0 ---
    li    a0, 16
    sw    a0, 0x30(s1)
    li    t1, 0x40400000          # 3.0
    li    t2, 0x3F800000          # 1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fmin.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x3F800000          # 1.0
    bne   t3, t4, fail

    # --- Test 17: FMAX(-0.0, +0.0) = +0.0 ---
    li    a0, 17
    sw    a0, 0x30(s1)
    li    t1, 0x80000000          # -0.0
    li    t2, 0x00000000          # +0.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fmax.s fa2, fa0, fa1
    fmv.x.w t3, fa2
    li    t4, 0x00000000          # +0.0
    bne   t3, t4, fail

    # ===================================================================
    # FEQ / FLT / FLE (tests 18-21)
    # ===================================================================

    # --- Test 18: FEQ 1.0 == 1.0 -> 1 ---
    li    a0, 18
    sw    a0, 0x30(s1)
    li    t1, 0x3F800000          # 1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t1
    feq.s t3, fa0, fa1
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 19: FLT 1.0 < 2.0 -> 1 ---
    li    a0, 19
    sw    a0, 0x30(s1)
    li    t1, 0x3F800000          # 1.0
    li    t2, 0x40000000          # 2.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    flt.s t3, fa0, fa1
    li    t4, 1
    bne   t3, t4, fail

    # --- Test 20: FLE 2.0 <= 1.0 -> 0 ---
    li    a0, 20
    sw    a0, 0x30(s1)
    li    t1, 0x40000000          # 2.0
    li    t2, 0x3F800000          # 1.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    fle.s t3, fa0, fa1
    li    t4, 0
    bne   t3, t4, fail

    # --- Test 21: FEQ +0 == -0 -> 1 ---
    li    a0, 21
    sw    a0, 0x30(s1)
    li    t1, 0x00000000          # +0.0
    li    t2, 0x80000000          # -0.0
    fmv.w.x fa0, t1
    fmv.w.x fa1, t2
    feq.s t3, fa0, fa1
    li    t4, 1
    bne   t3, t4, fail

    # ===================================================================
    # FCLASS (tests 22-27) — the critical bug-fix validation
    # ===================================================================

    # --- Test 22: FCLASS(+1.0) = 0x040 (+normal, bit 6) ---
    li    a0, 22
    sw    a0, 0x30(s1)
    li    t1, 0x3F800000          # +1.0
    fmv.w.x fa0, t1
    fclass.s t3, fa0
    li    t4, 0x040
    bne   t3, t4, fail

    # --- Test 23: FCLASS(+0.0) = 0x010 (+zero, bit 4) ---
    li    a0, 23
    sw    a0, 0x30(s1)
    li    t1, 0x00000000          # +0.0
    fmv.w.x fa0, t1
    fclass.s t3, fa0
    li    t4, 0x010
    bne   t3, t4, fail

    # --- Test 24: FCLASS(+subnormal) = 0x020 (+subnormal, bit 5) ---
    # THIS is the bug fix test — was misclassified as +zero before fix
    li    a0, 24
    sw    a0, 0x30(s1)
    li    t1, 0x00000001          # smallest +subnormal
    fmv.w.x fa0, t1
    fclass.s t3, fa0
    li    t4, 0x020
    bne   t3, t4, fail

    # --- Test 25: FCLASS(-subnormal) = 0x004 (-subnormal, bit 2) ---
    li    a0, 25
    sw    a0, 0x30(s1)
    li    t1, 0x80000001          # smallest -subnormal
    fmv.w.x fa0, t1
    fclass.s t3, fa0
    li    t4, 0x004
    bne   t3, t4, fail

    # --- Test 26: FCLASS(+inf) = 0x080 (+inf, bit 7) ---
    li    a0, 26
    sw    a0, 0x30(s1)
    li    t1, 0x7F800000          # +inf
    fmv.w.x fa0, t1
    fclass.s t3, fa0
    li    t4, 0x080
    bne   t3, t4, fail

    # --- Test 27: FCLASS(qNaN) = 0x200 (qNaN, bit 9) ---
    li    a0, 27
    sw    a0, 0x30(s1)
    li    t1, 0x7FC00000          # qNaN
    fmv.w.x fa0, t1
    fclass.s t3, fa0
    li    t4, 0x200
    bne   t3, t4, fail

    # ===================================================================
    # FCVT (tests 28-30)
    # ===================================================================

    # --- Test 28: FCVT.W.S 3.5 (RTZ) = 3 ---
    li    a0, 28
    sw    a0, 0x30(s1)
    li    t1, 0x40600000          # 3.5
    fmv.w.x fa0, t1
    fcvt.w.s t3, fa0, rtz
    li    t4, 3
    bne   t3, t4, fail

    # --- Test 29: FCVT.S.W 42 = 42.0 (0x42280000) ---
    li    a0, 29
    sw    a0, 0x30(s1)
    li    t1, 42
    fcvt.s.w fa0, t1
    fmv.x.w t3, fa0
    li    t4, 0x42280000          # 42.0
    bne   t3, t4, fail

    # --- Test 30: FCVT.W.S -2.7 (RTZ) = -2 ---
    li    a0, 30
    sw    a0, 0x30(s1)
    li    t1, 0xC02CCCCD          # -2.7 (approximately)
    fmv.w.x fa0, t1
    fcvt.w.s t3, fa0, rtz
    li    t4, -2
    bne   t3, t4, fail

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
