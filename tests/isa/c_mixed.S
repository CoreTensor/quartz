# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC mixed 16-bit/32-bit instruction alignment test
# Interleaves compressed and non-compressed instructions to stress fetch alignment
.global _start
.option rvc
_start:
    # 32-bit: li (lui+addi)
    li a0, 0x12345678          # 32-bit (or 2x32-bit via lui+addi)

    # 16-bit: c.li
    c.li a1, 7                 # 16-bit

    # 32-bit: full add
    .option norvc
    add a2, a0, a1             # force 32-bit ADD
    .option rvc

    # 16-bit: c.addi
    c.addi a2, 1               # 16-bit; a2 = 0x12345680

    # 32-bit: store word (non-compressed)
    la t0, scratch
    sw a2, 0(t0)               # 32-bit SW

    # 16-bit: c.lw (must use compressed-accessible register s0-s1,a0-a5)
    mv s0, t0
    c.lw a3, 0(s0)             # a3 = value stored at scratch

    # Mix: 16-bit branch over 32-bit instruction
    c.li s1, 0
    c.bnez s1, skip1           # not taken (s1 == 0 is false... wait, s1=0)
    # Actually s1=0 so c.bnez NOT taken, fall through:
    .option norvc
    addi a4, zero, 42          # 32-bit; a4 = 42
    .option rvc
skip1:

    # Mix: 32-bit branch over 16-bit instructions
    li t1, 1
    li t2, 1
    .option norvc
    beq t1, t2, skip2          # 32-bit branch, taken
    .option rvc
    c.li a5, -1                # should be skipped
    c.li a6, -1                # should be skipped
skip2:
    c.li a5, 22                # a5 = 22
    c.li a6, 31                # a6 = 31

    # Chain: 16, 32, 16, 32, 16
    c.li t3, 10                # 16-bit
    .option norvc
    addi t3, t3, 5             # 32-bit; t3 = 15
    .option rvc
    c.addi t3, 5               # 16-bit; t3 = 20
    .option norvc
    addi t3, t3, 5             # 32-bit; t3 = 25
    .option rvc
    c.addi t3, 5               # 16-bit; t3 = 30
    mv a7, t3                  # a7 = 30

    csrw 0x7C0, zero
    j .

.align 2
scratch:
    .word 0
