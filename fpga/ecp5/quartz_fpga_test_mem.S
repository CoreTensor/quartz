# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Memory Diagnostic
# Isolate: do data-side BRAM reads work at all?
#
# Strategy:
#   1. Read first word of program via data bus (should be LUI encoding)
#   2. If that works, test write + read
#   3. GPIO shows diagnostic at each step
#
# Expected: 0x80000000 contains 0xA00004B7 (lui s1, 0xA0000)

.section .text
.globl _start
_start:
    # --- Step 0: GPIO base ---
    lui   s1, 0xA0000             # s1 = 0xA000_0000
    sw    zero, 0x30(s1)          # boot signal: all LEDs off

    # === DIAG 1: Read program word 0 from BRAM via data bus ===
    li    a0, 1
    sw    a0, 0x30(s1)            # show test 1

    lui   t0, 0x80000             # t0 = 0x80000000
    lw    t1, 0(t0)               # read first instruction via data port
    # Expected: 0xA00004B7 (lui s1, 0xA0000)
    # Just check low byte = 0xB7
    andi  t2, t1, 0xFF
    li    t3, 0xB7
    bne   t2, t3, fail

    # === DIAG 2: Read program word 1 (sw zero, 0x30(s1)) ===
    li    a0, 2
    sw    a0, 0x30(s1)

    lw    t1, 4(t0)               # read second instruction
    # Expected: 0x0204A823 (sw zero, 0x30(s1))
    # Low byte = 0x23
    andi  t2, t1, 0xFF
    li    t3, 0x23
    bne   t2, t3, fail

    # === DIAG 3: Write to scratchpad area, read back ===
    li    a0, 3
    sw    a0, 0x30(s1)

    lui   s0, 0x80001
    addi  s0, s0, -0x800          # s0 = 0x80000800

    li    t1, 0x42
    sw    t1, 0(s0)               # store
    nop
    nop
    nop
    nop
    lw    t2, 0(s0)               # load back
    li    t3, 0x42
    bne   t2, t3, fail

    # === DIAG 4: Write different value, read back ===
    li    a0, 4
    sw    a0, 0x30(s1)

    li    t1, 0xDEAD
    sw    t1, 4(s0)
    nop
    nop
    nop
    nop
    lw    t2, 4(s0)
    li    t3, 0xDEAD
    bne   t2, t3, fail

    # === DIAG 5: SB + LBU with NOPs ===
    li    a0, 5
    sw    a0, 0x30(s1)

    li    t1, 0xA5
    sb    t1, 8(s0)
    nop
    nop
    nop
    nop
    lbu   t2, 8(s0)
    li    t3, 0xA5
    bne   t2, t3, fail

    # === DIAG 6: LB sign extension ===
    li    a0, 6
    sw    a0, 0x30(s1)

    lb    t2, 8(s0)               # reread as signed
    li    t3, -91
    bne   t2, t3, fail

    # === DIAG 7: SH + LHU ===
    li    a0, 7
    sw    a0, 0x30(s1)

    li    t1, 0x1234
    sh    t1, 16(s0)
    nop
    nop
    nop
    nop
    lhu   t2, 16(s0)
    li    t3, 0x1234
    bne   t2, t3, fail

    # === DIAG 8: LH sign extension ===
    li    a0, 8
    sw    a0, 0x30(s1)

    li    t1, 0x8000
    sh    t1, 18(s0)
    nop
    nop
    nop
    nop
    lh    t2, 18(s0)
    lui   t3, 0xFFFF8
    bne   t2, t3, fail

    # === DIAG 9: SW + LW back-to-back (no NOPs) ===
    li    a0, 9
    sw    a0, 0x30(s1)

    li    t1, 0x77
    sw    t1, 24(s0)
    lw    t2, 24(s0)
    li    t3, 0x77
    bne   t2, t3, fail

    # === DIAG 10: Mixed — store word, read bytes ===
    li    a0, 10
    sw    a0, 0x30(s1)

    li    t1, 0x04030201
    sw    t1, 32(s0)
    nop
    nop
    nop
    nop
    lbu   t2, 32(s0)
    li    t3, 0x01
    bne   t2, t3, fail

    # === DIAG 11: Read byte 1 ===
    li    a0, 11
    sw    a0, 0x30(s1)

    lbu   t2, 33(s0)
    li    t3, 0x02
    bne   t2, t3, fail

    # === DIAG 12: Read halfword ===
    li    a0, 12
    sw    a0, 0x30(s1)

    lhu   t2, 32(s0)
    li    t3, 0x0201
    bne   t2, t3, fail

    # === DIAG 13: Clear + store byte + load word ===
    li    a0, 13
    sw    a0, 0x30(s1)

    sw    zero, 48(s0)
    nop
    nop
    li    t1, 0xAB
    sb    t1, 48(s0)
    nop
    nop
    nop
    nop
    lw    t2, 48(s0)
    li    t3, 0xAB
    bne   t2, t3, fail

    # === DIAG 14: Multiple SB then LW ===
    li    a0, 14
    sw    a0, 0x30(s1)

    sw    zero, 56(s0)
    nop
    nop
    li    t1, 0x11
    sb    t1, 56(s0)
    li    t1, 0x22
    sb    t1, 57(s0)
    li    t1, 0x33
    sb    t1, 58(s0)
    li    t1, 0x44
    sb    t1, 59(s0)
    nop
    nop
    nop
    nop
    lw    t2, 56(s0)
    li    t3, 0x44332211
    bne   t2, t3, fail

    # === DIAG 15: Store word, overwrite byte ===
    li    a0, 15
    sw    a0, 0x30(s1)

    li    t1, 0xDEADBEEF
    sw    t1, 64(s0)
    nop
    nop
    li    t1, 0x42
    sb    t1, 64(s0)
    nop
    nop
    nop
    nop
    lw    t2, 64(s0)
    li    t3, 0xDEADBE42
    bne   t2, t3, fail

    # ===================================================================
    # ALL PASS — knight rider sweep
    # ===================================================================
    li    s2, 1
    li    s3, 1
pass_sweep:
    sw    s2, 0x30(s1)
    li    t0, 3000000
pd:
    addi  t0, t0, -1
    bnez  t0, pd
    li    t1, 0x40
    beq   s2, t1, go_right
    li    t1, 0x01
    beq   s2, t1, go_left
    j     shift
go_right:
    li    s3, -1
    j     shift
go_left:
    li    s3, 1
shift:
    bltz  s3, shr
    slli  s2, s2, 1
    j     pass_sweep
shr:
    srli  s2, s2, 1
    j     pass_sweep

    # ===================================================================
    # FAIL — blink error code
    # ===================================================================
fail:
    sw    a0, 0x30(s1)
blink_loop:
    li    t0, 3000000
d1:
    addi  t0, t0, -1
    bnez  t0, d1
    sw    zero, 0x30(s1)
    li    t0, 3000000
d2:
    addi  t0, t0, -1
    bnez  t0, d2
    sw    a0, 0x30(s1)
    j     blink_loop
