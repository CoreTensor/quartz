# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.SW test
# C.SW rs2', offset(rs1') — store word to memory
.global _start
.option rvc
_start:
    la s0, testdata

    # Load values into compressed-accessible registers
    li s1, 0x11111111
    li a0, 0x22222222
    li a1, 0x33333333
    li a2, 0x44444444

    # Store with c.sw
    c.sw s1, 0(s0)
    c.sw a0, 4(s0)
    c.sw a1, 8(s0)
    c.sw a2, 12(s0)

    # Load back with regular lw to verify
    lw a0, 0(s0)               # a0 = 0x11111111
    lw a1, 4(s0)               # a1 = 0x22222222
    lw a2, 8(s0)               # a2 = 0x33333333
    lw a3, 12(s0)              # a3 = 0x44444444

    csrw 0x7C0, zero
    j .

.align 2
testdata:
    .word 0, 0, 0, 0
