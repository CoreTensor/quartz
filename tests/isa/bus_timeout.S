# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Bus timeout / DECERR test
# Read from unmapped address → bus_decode DECERR → load access fault → trap handler
# Validates the error→exception→trap recovery path end-to-end.
.global _start
_start:
    # Install trap handler
    la t0, trap_handler
    csrw mtvec, t0

    li t1, 0           # flag: trap not taken
    li t2, 0xDEAD0000  # unmapped address (no bus_decode region)
    lw t3, 0(t2)       # should trigger load access fault (mcause=5)

    # If we get here without trap, check flag
    bnez t1, pass

    # Trap was not taken — fail
    li t0, 0
    csrw 0x7C0, t0     # SIM_HALT fail
    j .

.balign 4
trap_handler:
    csrr t0, mcause
    li t4, 5           # EXC_LOAD_ACCESS_FAULT
    bne t0, t4, fail
    csrr t0, mtval
    bne t0, t2, fail

    # Skip faulting instruction (4 bytes)
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    li t1, 1           # flag: trap taken
    mret

fail:
    li t0, 0
    csrw 0x7C0, t0     # SIM_HALT fail
    j .

pass:
    li t0, 1
    csrw 0x7C0, t0     # SIM_HALT pass
    j .
