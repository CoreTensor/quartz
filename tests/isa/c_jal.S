# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.JAL test (RV32 only)
# C.JAL offset — ra = pc+2, pc = pc + sign-extended offset
.global _start
.option rvc
_start:
    li a0, 0                   # will be set to 1 at target
    li a1, 0                   # will hold ra after first jal
    c.jal target1
    # Return here after target1
    mv a1, ra                  # save link address (should be PC of this instr)
    li a2, 0
    c.jal target2
    mv a3, ra                  # save second link address
    li a4, 99                  # marker: reached end
    csrw 0x7C0, zero
    j .

target1:
    li a0, 1                   # marker: target1 reached
    c.jr ra                    # return

target2:
    li a2, 2                   # marker: target2 reached
    c.jr ra                    # return
