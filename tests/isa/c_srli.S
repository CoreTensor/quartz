# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.SRLI test
# C.SRLI rd', shamt — rd' = rd' >> shamt (logical)
.global _start
.option rvc
_start:
    li s0, 0xFF000000
    c.srli s0, 8               # s0 = 0x00FF0000

    li s1, 0x80000000
    c.srli s1, 1               # s1 = 0x40000000 (logical: MSB becomes 0)

    li a0, 0xDEADBEEF
    c.srli a0, 16              # a0 = 0x0000DEAD

    li a1, 0x12345678
    c.srli a1, 4               # a1 = 0x01234567

    li a2, 0xFFFFFFFF
    c.srli a2, 31              # a2 = 0x00000001

    li a3, 0xABCD0000
    c.srli a3, 24              # a3 = 0x000000AB

    csrw 0x7C0, zero
    j .
