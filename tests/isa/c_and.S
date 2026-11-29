# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.AND test
# C.AND rd', rs2' — rd' = rd' & rs2'
.global _start
.option rvc
_start:
    li s0, 0xFF00FF00
    li s1, 0xFFFF0000
    c.and s0, s1               # s0 = 0xFF000000

    li a0, 0xDEADBEEF
    li a1, 0xFFFFFFFF
    c.and a0, a1               # a0 = 0xDEADBEEF

    li a2, 0x12345678
    li a3, 0x00000000
    c.and a2, a3               # a2 = 0x00000000

    li a4, 0xAAAAAAAA
    li a5, 0x55555555
    c.and a4, a5               # a4 = 0x00000000

    li s0, 0xFFFF0000
    li s1, 0x0FFFFFFF
    c.and s0, s1               # s0 = 0x0FFF0000
    mv a5, s0                  # a5 = 0x0FFF0000

    csrw 0x7C0, zero
    j .
