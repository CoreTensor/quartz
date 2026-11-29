# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.SRAI test
# C.SRAI rd', shamt — rd' = rd' >> shamt (arithmetic, sign-extending)
.global _start
.option rvc
_start:
    li s0, 0xFF000000          # negative number
    c.srai s0, 8               # s0 = 0xFFFF0000 (sign-extended)

    li s1, 0x80000000          # most negative
    c.srai s1, 1               # s1 = 0xC0000000 (sign bit preserved)

    li a0, 0x7FFFFFFF          # positive
    c.srai a0, 16              # a0 = 0x00007FFF (zero-extended)

    li a1, 0x80000000
    c.srai a1, 31              # a1 = 0xFFFFFFFF (all 1s)

    li a2, 0x12345678          # positive
    c.srai a2, 4               # a2 = 0x01234567

    li a3, 0xF0000000          # negative
    c.srai a3, 4               # a3 = 0xFF000000

    csrw 0x7C0, zero
    j .
