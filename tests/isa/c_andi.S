# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.ANDI test
# C.ANDI rd', imm — rd' = rd' & sign-extended 6-bit immediate
.global _start
.option rvc
_start:
    li s0, 0xFF
    c.andi s0, 0x0F            # s0 = 0x0F

    li s1, 0xDEADBEEF
    c.andi s1, -1              # s1 = 0xDEADBEEF (AND with 0xFFFFFFFF)

    li a0, 0x12345678
    c.andi a0, 0               # a0 = 0x00000000

    li a1, 0xFFFFFFFF
    c.andi a1, 0x1F            # a1 = 0x0000001F

    li a2, 0xABCDEF01
    c.andi a2, 7               # a2 = 0x00000001

    li a3, 0xFFFF0000
    c.andi a3, -16             # a3 = 0xFFFF0000 (AND with 0xFFFFFFF0)

    csrw 0x7C0, zero
    j .
