# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.MV test
# C.MV rd, rs2 — rd = rs2
.global _start
.option rvc
_start:
    li t0, 0xDEADBEEF
    c.mv a0, t0               # a0 = 0xDEADBEEF

    li t1, 0x12345678
    c.mv a1, t1               # a1 = 0x12345678

    li t2, 42
    c.mv a2, t2               # a2 = 42

    li t3, -1
    c.mv a3, t3               # a3 = 0xFFFFFFFF

    # Chain of moves
    li t4, 0xCAFEBABE
    c.mv t5, t4               # t5 = 0xCAFEBABE
    c.mv t6, t5               # t6 = 0xCAFEBABE
    c.mv a4, t6               # a4 = 0xCAFEBABE

    li t0, 0
    c.mv a5, t0               # a5 = 0

    li t1, 0x80000000
    c.mv a6, t1               # a6 = 0x80000000

    csrw 0x7C0, zero
    j .
