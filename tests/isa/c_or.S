# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.OR test
# C.OR rd', rs2' — rd' = rd' | rs2'
.global _start
.option rvc
_start:
    li s0, 0xFF000000
    li s1, 0x00FF0000
    c.or s0, s1                # s0 = 0xFFFF0000

    li a0, 0x00000000
    li a1, 0xDEADBEEF
    c.or a0, a1                # a0 = 0xDEADBEEF

    li a2, 0xFFFFFFFF
    li a3, 0x12345678
    c.or a2, a3                # a2 = 0xFFFFFFFF

    li a4, 0xAAAA0000
    li a5, 0x00005555
    c.or a4, a5                # a4 = 0xAAAA5555

    li s0, 0x11111111
    li s1, 0x22222222
    c.or s0, s1                # s0 = 0x33333333
    mv a5, s0                  # a5 = 0x33333333

    csrw 0x7C0, zero
    j .
