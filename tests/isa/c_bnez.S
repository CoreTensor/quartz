# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.BNEZ test
# C.BNEZ rs1', offset — branch if rs1' != 0
.global _start
.option rvc
_start:
    # Test 1: branch taken (s0 != 0)
    li s0, 1
    li a0, 0
    c.bnez s0, taken1
    li a0, 0xBAD               # should be skipped
taken1:
    li a0, 1                   # marker: branch taken

    # Test 2: branch not taken (s1 == 0)
    li s1, 0
    li a1, 10
    c.bnez s1, not_taken1
    li a1, 2                   # should execute (fall through)
not_taken1:
    # a1 = 2

    # Test 3: branch taken with negative value
    li a2, -1
    c.bnez a2, taken2
    li a3, 0xBAD               # should be skipped
taken2:
    li a3, 3                   # marker: taken2 reached

    # Test 4: branch taken with large value
    li s0, 0x7FFFFFFF
    li a4, 0
    c.bnez s0, taken3
    li a4, 0xBAD               # should be skipped
taken3:
    li a4, 4                   # marker: taken3 reached

    csrw 0x7C0, zero
    j .
