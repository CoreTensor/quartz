# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.BEQZ test
# C.BEQZ rs1', offset — branch if rs1' == 0
.global _start
.option rvc
_start:
    # Test 1: branch taken (s0 == 0)
    li s0, 0
    li a0, 0
    c.beqz s0, taken1
    li a0, 0xBAD               # should be skipped
taken1:
    li a0, 1                   # marker: branch taken

    # Test 2: branch not taken (s1 != 0)
    li s1, 5
    li a1, 10
    c.beqz s1, not_taken1
    li a1, 2                   # should execute
not_taken1:
    # a1 = 2 (not taken path executed)

    # Test 3: branch taken with different register
    li a2, 0
    c.beqz a2, taken2
    li a3, 0xBAD               # should be skipped
taken2:
    li a3, 3                   # marker: taken2 reached

    # Test 4: branch not taken (negative value)
    li s0, -1
    li a4, 0
    c.beqz s0, skip4
    li a4, 4                   # should execute
skip4:
    # a4 = 4

    csrw 0x7C0, zero
    j .
