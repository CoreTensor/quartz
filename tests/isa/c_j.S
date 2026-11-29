# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.J test
# C.J offset — unconditional jump (no link)
.global _start
.option rvc
_start:
    li a0, 0
    c.j step1
    li a0, 0xBAD               # should be skipped

step1:
    li a0, 1                   # marker: step1 reached
    c.j step2
    li a1, 0xBAD               # should be skipped

step2:
    li a1, 2                   # marker: step2 reached
    c.j step3
    li a2, 0xBAD               # should be skipped

step3:
    li a2, 3                   # marker: step3 reached
    # Forward jump over a gap
    c.j done

    # Filler that should be skipped
    li a3, 0xBAD
    li a4, 0xBAD

done:
    li a3, 42                  # marker: done reached
    csrw 0x7C0, zero
    j .
