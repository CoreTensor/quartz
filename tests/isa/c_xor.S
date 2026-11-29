# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.XOR test
# C.XOR rd', rs2' — rd' = rd' ^ rs2'
.global _start
.option rvc
_start:
    li s0, 0xFF00FF00
    li s1, 0x0FF00FF0
    c.xor s0, s1               # s0 = 0xF0F0F0F0

    li a0, 0xAAAAAAAA
    li a1, 0x55555555
    c.xor a0, a1               # a0 = 0xFFFFFFFF

    li a2, 0x12345678
    li a3, 0x12345678
    c.xor a2, a3               # a2 = 0x00000000 (same value)

    li a4, 0xFFFFFFFF
    li a5, 0x00000000
    c.xor a4, a5               # a4 = 0xFFFFFFFF

    li s0, 0xDEAD0000
    li s1, 0x0000BEEF
    c.xor s0, s1               # s0 = 0xDEADBEEF
    mv a5, s0                  # a5 = 0xDEADBEEF

    csrw 0x7C0, zero
    j .
