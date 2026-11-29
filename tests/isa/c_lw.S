# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.LW test
# C.LW rd', offset(rs1') — load word from memory
.global _start
.option rvc
_start:
    # Set up base pointer to data area
    la s0, testdata

    # Store known values using full instructions
    li t0, 0xDEADBEEF
    sw t0, 0(s0)
    li t0, 0x12345678
    sw t0, 4(s0)
    li t0, 0xCAFEBABE
    sw t0, 8(s0)
    li t0, 0xA5A5A5A5
    sw t0, 12(s0)

    # Load back with c.lw (offsets are multiples of 4, range 0..124)
    c.lw a0, 0(s0)             # a0 = 0xDEADBEEF
    c.lw a1, 4(s0)             # a1 = 0x12345678
    c.lw a2, 8(s0)             # a2 = 0xCAFEBABE
    c.lw a3, 12(s0)            # a3 = 0xA5A5A5A5

    csrw 0x7C0, zero
    j .

.align 2
testdata:
    .word 0, 0, 0, 0
