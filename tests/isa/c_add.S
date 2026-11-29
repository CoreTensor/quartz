# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.ADD test
# C.ADD rd, rs2 — rd = rd + rs2
.global _start
.option rvc
_start:
    li a0, 10
    li t0, 20
    c.add a0, t0               # a0 = 30

    li a1, -5
    li t1, 10
    c.add a1, t1               # a1 = 5

    li a2, 0x7FFFFFFF
    li t2, 1
    c.add a2, t2               # a2 = 0x80000000 (overflow)

    li a3, 0xFFFFFFFF
    li t3, 1
    c.add a3, t3               # a3 = 0x00000000 (wrap)

    # Chain of adds
    li a4, 0
    li t4, 100
    c.add a4, t4
    c.add a4, t4
    c.add a4, t4               # a4 = 300

    li a5, 0x12340000
    li t5, 0x00005678
    c.add a5, t5               # a5 = 0x12345678

    csrw 0x7C0, zero
    j .
