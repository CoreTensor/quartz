# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Bus timeout megatest diagnostic firmware
# Proves bus timeout works on real ECP5 hardware.
#
# Phase 1: DECERR path — read unmapped address → instant bus_decode DECERR
# Phase 2: Timeout path — read hang slave at 0xF0000000 → 1024-cycle timeout
# Phase 3: Store timeout — write hang slave → 1024-cycle timeout
#
# LED pattern codes (GPIO at 0xA0000030):
#   0x01: boot reached
#   0x03: mtvec installed
#
#   Phase 1 (DECERR):
#   0x05: about to read unmapped (DECERR test)
#   0x07: DECERR trap fired, mcause=5
#   0x09: DECERR mtval correct
#
#   Phase 2 (Read timeout):
#   0x0B: about to read hang slave (timeout test)
#   0x0D: timeout trap fired, mcause=5
#   0x0F: timeout mtval correct (0xF0000000)
#
#   Phase 3 (Write timeout):
#   0x11: about to write hang slave (store timeout test)
#   0x13: store timeout trap fired, mcause=7
#   0x15: store timeout mtval correct (0xF0000004)
#
#   0x7F: ALL PASS
#
# Failure codes (frozen):
#   0x40: Phase 1 trap never taken
#   0x41: Phase 1 wrong mcause
#   0x42: Phase 1 wrong mtval
#   0x50: Phase 2 trap never taken (CPU hung on hang slave — timeout broken!)
#   0x51: Phase 2 wrong mcause
#   0x52: Phase 2 wrong mtval
#   0x60: Phase 3 trap never taken
#   0x61: Phase 3 wrong mcause
#   0x62: Phase 3 wrong mtval

.section .text
.globl _start

.macro SIM_HALT
    csrw    0x7C0, zero
    j       .
.endm

.macro LED code
    li      t0, \code
    sw      t0, 0x30(s1)
.endm

_start:
    lui     s1, 0xA0000         # GPIO base

    # Milestone: boot
    LED     0x01

    # Install trap handler
    la      t0, trap_handler
    csrw    mtvec, t0
    LED     0x03

    #===================================================================
    # Phase 1: DECERR path (unmapped address → immediate error)
    #===================================================================
    LED     0x05

    li      s2, 0xDEAD0000     # expected faulting address
    li      s3, 0              # trap-taken flag
    li      s4, 5              # expected mcause (load access fault)

    lw      t3, 0(s2)          # should trap immediately via DECERR

    beqz    s3, .p1_no_trap

    # Verify mcause was correct
    bne     s5, s4, .p1_bad_mcause
    LED     0x07

    # Verify mtval
    bne     s6, s2, .p1_bad_mtval
    LED     0x09

    j       .phase2

.p1_no_trap:
    LED     0x40
    SIM_HALT
.p1_bad_mcause:
    LED     0x41
    SIM_HALT
.p1_bad_mtval:
    LED     0x42
    SIM_HALT

    #===================================================================
    # Phase 2: Read timeout (hang slave at 0xF0000000)
    # Slave accepts AR but never sends rvalid.
    # G_BUS_TIMEOUT=1024 → timeout after ~1024 cycles → load access fault
    #===================================================================
.phase2:
    LED     0x0B

    li      s2, 0xF0000000     # hang slave address
    li      s3, 0              # reset trap flag
    li      s4, 5              # expected mcause (load access fault)

    lw      t3, 0(s2)          # should hang for 1024 cycles, then timeout → trap

    beqz    s3, .p2_no_trap

    bne     s5, s4, .p2_bad_mcause
    LED     0x0D

    bne     s6, s2, .p2_bad_mtval
    LED     0x0F

    j       .phase3

.p2_no_trap:
    LED     0x50               # THIS IS THE CRITICAL FAILURE: timeout didn't work
    SIM_HALT
.p2_bad_mcause:
    LED     0x51
    SIM_HALT
.p2_bad_mtval:
    LED     0x52
    SIM_HALT

    #===================================================================
    # Phase 3: Write timeout (hang slave at 0xF0000004)
    # Slave accepts AW+W but never sends bvalid.
    # G_BUS_TIMEOUT=1024 → timeout → store access fault (mcause=7)
    #===================================================================
.phase3:
    LED     0x11

    li      s2, 0xF0000004     # hang slave address (offset 4)
    li      s3, 0              # reset trap flag
    li      s4, 7              # expected mcause (store access fault)

    li      t3, 0xDEADCAFE
    sw      t3, 0(s2)          # should hang, then timeout → trap

    beqz    s3, .p3_no_trap

    bne     s5, s4, .p3_bad_mcause
    LED     0x13

    bne     s6, s2, .p3_bad_mtval
    LED     0x15

    j       .all_pass

.p3_no_trap:
    LED     0x60
    SIM_HALT
.p3_bad_mcause:
    LED     0x61
    SIM_HALT
.p3_bad_mtval:
    LED     0x62
    SIM_HALT

    #===================================================================
    # ALL PASS
    #===================================================================
.all_pass:
    LED     0x7F
    SIM_HALT

    #===================================================================
    # Generic trap handler
    # Saves mcause→s5, mtval→s6, skips faulting instruction, sets s3=1
    #===================================================================
.balign 4
trap_handler:
    csrr    s5, mcause
    csrr    s6, mtval
    csrr    t0, mepc
    addi    t0, t0, 4
    csrw    mepc, t0
    li      s3, 1
    mret
