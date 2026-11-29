# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.SUB test
# C.SUB rd', rs2' — rd' = rd' - rs2'
.global _start
.option rvc
_start:
    li s0, 100
    li s1, 30
    c.sub s0, s1               # s0 = 70

    li a0, 0
    li a1, 1
    c.sub a0, a1               # a0 = 0xFFFFFFFF (-1)

    li a2, 50
    li a3, 50
    c.sub a2, a3               # a2 = 0

    li a4, 0x80000000
    li a5, 1
    c.sub a4, a5               # a4 = 0x7FFFFFFF (overflow)

    li s0, 1000
    li s1, 999
    c.sub s0, s1               # s0 = 1
    mv a5, s0                  # a5 = 1

    csrw 0x7C0, zero
    j .
