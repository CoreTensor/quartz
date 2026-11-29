# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.ADDI test
# C.ADDI rd, nzimm — rd = rd + sign-extended 6-bit immediate
.global _start
.option rvc
_start:
    li a0, 10
    c.addi a0, 5              # a0 = 15

    li a1, 100
    c.addi a1, -3             # a1 = 97

    li a2, 0
    c.addi a2, 31             # a2 = 31

    li a3, 50
    c.addi a3, -32            # a3 = 18

    li a4, 1
    c.addi a4, 1              # a4 = 2

    li a5, 0
    c.addi a5, -1             # a5 = 0xFFFFFFFF (-1)

    # Chain of addi
    li a6, 0
    c.addi a6, 10
    c.addi a6, 10
    c.addi a6, 10             # a6 = 30

    csrw 0x7C0, zero
    j .
