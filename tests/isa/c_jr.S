# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.JR test
# C.JR rs1 — jump to address in rs1 (no link)
.global _start
.option rvc
_start:
    li a0, 0
    la t0, target1
    c.jr t0
    li a0, 0xBAD               # should be skipped

target1:
    li a0, 1                   # marker: target1 reached

    la t1, target2
    c.jr t1
    li a1, 0xBAD               # should be skipped

target2:
    li a1, 2                   # marker: target2 reached

    # Test with different register
    la t2, target3
    c.jr t2
    li a2, 0xBAD               # should be skipped

target3:
    li a2, 3                   # marker: target3 reached

    # Use ra for a non-linking jump (just testing c.jr with x1)
    la ra, done
    c.jr ra
    li a3, 0xBAD               # should be skipped

done:
    li a3, 4                   # marker: done reached
    csrw 0x7C0, zero
    j .
