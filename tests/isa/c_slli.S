# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.SLLI test
# C.SLLI rd, shamt — rd = rd << shamt
.global _start
.option rvc
_start:
    li a0, 1
    c.slli a0, 1               # a0 = 2

    li a1, 1
    c.slli a1, 8               # a1 = 0x100

    li a2, 0xFF
    c.slli a2, 16              # a2 = 0x00FF0000

    li a3, 1
    c.slli a3, 31              # a3 = 0x80000000

    li a4, 0xDEADBEEF
    c.slli a4, 4               # a4 = 0xEADBEEF0

    li a5, 0x12345678
    c.slli a5, 8               # a5 = 0x34567800

    # Chain of shifts
    li a6, 1
    c.slli a6, 4
    c.slli a6, 4
    c.slli a6, 4               # a6 = 0x00001000

    csrw 0x7C0, zero
    j .
