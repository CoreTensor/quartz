# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.NOP test
# C.NOP — no operation, verify registers unchanged
.global _start
.option rvc
_start:
    # Set registers to known values
    li a0, 0x12345678
    li a1, 0xABCDEF01
    li a2, 42
    li a3, 99

    # Execute several NOPs — nothing should change
    c.nop
    c.nop
    c.nop
    c.nop
    c.nop
    c.nop
    c.nop
    c.nop

    # a0..a3 should still hold original values
    csrw 0x7C0, zero
    j .
