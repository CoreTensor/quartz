# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.JALR test
# C.JALR rs1 — ra = pc+2, jump to address in rs1
.global _start
.option rvc
_start:
    li a0, 0
    la t0, target1
    c.jalr t0                  # ra = return address
    # Return here
    mv a1, ra                  # a1 = link address (PC after c.jalr)
    li a2, 0
    la t1, target2
    c.jalr t1
    # Return here
    mv a3, ra                  # a3 = second link address
    li a4, 99                  # marker: end reached
    csrw 0x7C0, zero
    j .

target1:
    li a0, 1                   # marker: target1 reached
    c.jr ra                    # return via ra

target2:
    li a2, 2                   # marker: target2 reached
    c.jr ra                    # return via ra
