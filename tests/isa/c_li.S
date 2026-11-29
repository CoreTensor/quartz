# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.LI test
# C.LI rd, imm — rd = sign-extended 6-bit immediate
.global _start
.option rvc
_start:
    c.li a0, 0                 # a0 = 0
    c.li a1, 1                 # a1 = 1
    c.li a2, 31                # a2 = 31
    c.li a3, -1                # a3 = 0xFFFFFFFF
    c.li a4, -32               # a4 = 0xFFFFFFE0
    c.li a5, 15                # a5 = 15
    c.li a6, -16               # a6 = 0xFFFFFFF0
    c.li a7, 7                 # a7 = 7
    c.li t0, 10                # t0 = 10
    c.li t1, -5                # t1 = 0xFFFFFFFB

    csrw 0x7C0, zero
    j .
