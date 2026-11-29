# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.ADDI4SPN test
# C.ADDI4SPN rd', sp, nzuimm — rd' = sp + zero-extended imm (multiples of 4)
.global _start
.option rvc
_start:
    # Save original SP
    mv t0, sp

    # Set SP to a known value
    li sp, 0x80001000

    # c.addi4spn with various immediates (multiples of 4, range 4..1020)
    c.addi4spn s0, sp, 4       # s0 = 0x80001004
    c.addi4spn s1, sp, 8       # s1 = 0x80001008
    c.addi4spn a0, sp, 16      # a0 = 0x80001010
    c.addi4spn a1, sp, 32      # a1 = 0x80001020
    c.addi4spn a2, sp, 64      # a2 = 0x80001040
    c.addi4spn a3, sp, 128     # a3 = 0x80001080
    c.addi4spn a4, sp, 252     # a4 = 0x800010FC
    c.addi4spn a5, sp, 1020    # a5 = 0x800013FC

    # Restore SP
    mv sp, t0

    csrw 0x7C0, zero
    j .
