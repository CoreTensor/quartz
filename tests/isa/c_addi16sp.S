# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.ADDI16SP test
# C.ADDI16SP nzimm — sp = sp + sign-extended imm (multiples of 16)
.global _start
.option rvc
_start:
    # Save original SP
    mv t0, sp

    # Set SP to known value
    li sp, 0x80002000

    c.addi16sp sp, 16          # sp = 0x80002010
    mv a0, sp                  # a0 = 0x80002010

    c.addi16sp sp, 32          # sp = 0x80002030
    mv a1, sp                  # a1 = 0x80002030

    c.addi16sp sp, -16         # sp = 0x80002020
    mv a2, sp                  # a2 = 0x80002020

    c.addi16sp sp, -32         # sp = 0x80002000
    mv a3, sp                  # a3 = 0x80002000

    c.addi16sp sp, 496         # sp = 0x800021F0
    mv a4, sp                  # a4 = 0x800021F0

    c.addi16sp sp, -512        # sp = 0x80001FF0
    mv a5, sp                  # a5 = 0x80001FF0

    # Restore original SP
    mv sp, t0

    csrw 0x7C0, zero
    j .
