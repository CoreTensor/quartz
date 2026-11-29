# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.EBREAK test
# C.EBREAK — should trap with mcause=3 (breakpoint)
.global _start
.option rvc
_start:
    # Install trap handler
    la t0, trap_handler
    csrw mtvec, t0

    li a0, 0                   # will be set by trap handler
    li a1, 0                   # will hold marker from trap handler
    c.ebreak
    # After mret, execution resumes here
    li a2, 0x42                # marker: returned from trap
    csrw 0x7C0, zero
    j .

.align 2
trap_handler:
    csrr a0, mcause            # a0 = 3 (breakpoint)
    li a1, 1                   # a1 = marker (set early, away from mret)
    csrr t1, mepc              # use t1 for mepc manipulation
    addi t1, t1, 2             # skip past c.ebreak (2 bytes compressed)
    csrw mepc, t1
    nop                        # padding: mret flush kills MEM/WB stage
    mret
