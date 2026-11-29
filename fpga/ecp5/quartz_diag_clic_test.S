# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# CLIC diagnostic firmware
# Tests each stage of the interrupt delivery path.
# LED pattern codes (GPIO at 0xA0000030):
#   0x01: boot reached
#   0x02: legacy vectored timer interrupt fired
#   0x03: testing CLIC write-readback
#   0x10: CLIC ie[7] readback OK
#   0x11: CLIC ctl[7] readback OK
#   0x12: CLIC attr[7] readback OK (trig=level-positive)
#   0x13: CLIC intip[7] = 1 via legacy timer (before CLIC mode)
#   0x20: mtvec set to CLIC mode (readback verified)
#   0x21: mtimecmp armed + MIE enabled
#   0x22: CLIC intip[7] = 1 (polled in CLIC mode)
#   0x30: CLIC interrupt fired (SUCCESS)
#   0x7F: ALL PASS
# Failure codes (frozen on FPGA, halts in sim):
#   0x40: legacy interrupt did NOT fire
#   0x41: CLIC ie[7] readback WRONG
#   0x42: CLIC ctl[7] readback WRONG
#   0x43: CLIC attr[7] readback WRONG
#   0x44: CLIC intip[7] never set (legacy timer visible test)
#   0x45: mtvec readback wrong (mode bits not 11)
#   0x47: CLIC intip[7] never set (CLIC mode)
#   0x48: CLIC interrupt never fired (intip was set)

.section .text
.globl _start

.macro SIM_HALT
    csrw    0x7C0, zero
    j       .
.endm

_start:
    lui     s1, 0xA0000         # GPIO base
    lui     s0, 0x02000         # CLINT base

    # Milestone 1: boot
    li      t0, 0x01
    sw      t0, 0x30(s1)

    #=== Phase 1: Legacy vectored interrupt test ===
    la      t0, legacy_vec_table
    ori     t0, t0, 1           # mode = 01 (vectored)
    csrw    mtvec, t0

    # Enable MTIE in mie register
    li      t0, 0x80            # MTIE = bit 7
    csrs    mie, t0

    # Read mtime
    lui     t1, 0x0C
    addi    t1, t1, -8
    add     t1, s0, t1          # 0x0200BFF8
    lw      t0, 0(t1)
    lw      t3, 4(t1)

    # Write mtimecmp = mtime + 200
    addi    t0, t0, 200
    lui     t1, 0x04
    add     t1, s0, t1          # 0x02004000
    li      t2, -1
    sw      t2, 4(t1)
    sw      t0, 0(t1)
    sw      t3, 4(t1)

    # Enable mstatus.MIE
    li      t0, 8
    csrs    mstatus, t0

    li      s2, 0               # legacy interrupt flag

    li      t1, 100000
.legacy_wait:
    addi    t1, t1, -1
    beqz    t1, .legacy_fail
    bnez    s2, .legacy_pass
    j       .legacy_wait

.legacy_fail:
    li      a0, 0x40
    sw      a0, 0x30(s1)
    SIM_HALT

.legacy_pass:
    li      t0, 0x02
    sw      t0, 0x30(s1)

    # Disable interrupts for phase 2
    li      t0, 8
    csrc    mstatus, t0

    #=== Phase 2: CLIC register readback test ===
    li      t0, 0x03
    sw      t0, 0x30(s1)

    lui     s3, 0x02011         # CLIC per-interrupt base 0x02011000

    # Write clicintie[7] = 1
    li      t0, 0x01
    sb      t0, 0x1D(s3)

    # Read back clicintie[7]
    lbu     t0, 0x1D(s3)
    andi    t0, t0, 1
    li      t1, 1
    bne     t0, t1, .ie_fail
    li      t0, 0x10
    sw      t0, 0x30(s1)
    j       .ie_ok
.ie_fail:
    li      a0, 0x41
    sw      a0, 0x30(s1)
    SIM_HALT

.ie_ok:
    # Write clicintctl[7] = 0xFF
    li      t0, 0xFF
    sb      t0, 0x1F(s3)

    # Read back clicintctl[7]
    lbu     t0, 0x1F(s3)
    li      t1, 0xFF
    bne     t0, t1, .ctl_fail
    li      t0, 0x11
    sw      t0, 0x30(s1)
    j       .ctl_ok
.ctl_fail:
    mv      a0, t0
    li      t0, 0x42
    sw      t0, 0x30(s1)
    SIM_HALT

.ctl_ok:
    # Read back clicintattr[7] — should be 0xC0 (mode=11, trig=00, shv=0)
    lbu     t0, 0x1E(s3)
    li      t1, 0xC0
    bne     t0, t1, .attr_fail
    li      t0, 0x12
    sw      t0, 0x30(s1)
    j       .attr_ok
.attr_fail:
    mv      a0, t0
    li      t0, 0x43
    sw      t0, 0x30(s1)
    SIM_HALT

.attr_ok:
    #=== Phase 2b: Verify CLIC sees mtip BEFORE entering CLIC mode ===
    # Re-enable MTIE for polling
    li      t0, 0x80
    csrs    mie, t0

    # Read mtime
    lui     t1, 0x0C
    addi    t1, t1, -8
    add     t1, s0, t1
    lw      t0, 0(t1)
    lw      t3, 4(t1)

    # Write mtimecmp = mtime + 200
    addi    t0, t0, 200
    lui     t1, 0x04
    add     t1, s0, t1
    li      t2, -1
    sw      t2, 4(t1)
    sw      t0, 0(t1)
    sw      t3, 4(t1)

    # Poll CLIC intip[7] (mstatus.MIE still disabled — just polling, no interrupt)
    li      t1, 100000
.intip_poll:
    addi    t1, t1, -1
    beqz    t1, .intip_fail
    lbu     t0, 0x1C(s3)
    andi    t0, t0, 1
    bnez    t0, .intip_ok
    j       .intip_poll

.intip_fail:
    li      a0, 0x44
    sw      a0, 0x30(s1)
    SIM_HALT

.intip_ok:
    li      t0, 0x13
    sw      t0, 0x30(s1)

    # Clear timer before CLIC mode test
    lui     t1, 0x04
    add     t1, s0, t1
    li      t0, -1
    sw      t0, 0(t1)
    sw      t0, 4(t1)

    #=== Phase 3: CLIC mode interrupt test ===

    # Set mtvec to CLIC mode
    la      t0, clic_handler
    ori     t0, t0, 3           # mode = 11 (CLIC non-SHV: mtvec_base entry)
    csrw    mtvec, t0

    # Verify mtvec readback — check bits[1:0] = 11
    csrr    t0, mtvec
    andi    t0, t0, 3
    li      t1, 3
    bne     t0, t1, .mtvec_fail
    li      t0, 0x20
    sw      t0, 0x30(s1)
    j       .mtvec_ok

.mtvec_fail:
    li      a0, 0x45
    sw      a0, 0x30(s1)
    SIM_HALT

.mtvec_ok:
    # CLIC mode: mie CSR ignored — clear it for cleanliness
    csrw    mie, zero

    # Initialize flags BEFORE enabling MIE (prevent race condition:
    # if interrupt fires between MIE enable and flag init, handler sets
    # s4=1 but mret resumes at 'li s4,0' which overwrites it)
    li      s4, 0               # CLIC interrupt flag
    li      s5, 0               # intip_seen flag

    # Re-arm timer (mtime + 500)
    lui     t1, 0x0C
    addi    t1, t1, -8
    add     t1, s0, t1
    lw      t0, 0(t1)
    lw      t3, 4(t1)

    addi    t0, t0, 500
    lui     t1, 0x04
    add     t1, s0, t1
    li      t2, -1
    sw      t2, 4(t1)
    sw      t0, 0(t1)
    sw      t3, 4(t1)

    li      t0, 0x21
    sw      t0, 0x30(s1)

    # Enable mstatus.MIE — interrupt may fire immediately after this
    li      t0, 8
    csrs    mstatus, t0

    # === Poll loop (s4/s5 already initialized above) ===
    li      t1, 200000
.clic_wait:
    addi    t1, t1, -1
    beqz    t1, .clic_timeout
    bnez    s4, .clic_pass

    # Poll intip[7]
    lbu     t0, 0x1C(s3)
    andi    t0, t0, 1
    beqz    t0, .clic_wait
    bnez    s5, .clic_wait
    li      s5, 1
    li      t0, 0x22
    sw      t0, 0x30(s1)
    j       .clic_wait

.clic_timeout:
    beqz    s5, .clic_no_intip
    li      a0, 0x48            # intip seen but interrupt never taken
    sw      a0, 0x30(s1)
    SIM_HALT

.clic_no_intip:
    li      a0, 0x47            # intip never set
    sw      a0, 0x30(s1)
    SIM_HALT

.clic_pass:
    li      t0, 0x30
    sw      t0, 0x30(s1)

    # ALL PASS
    li      a0, 0x7F
    sw      a0, 0x30(s1)
    SIM_HALT

#=== Legacy vector table (mode 01) ===
.balign 128
.option norvc
legacy_vec_table:
    j       legacy_exc_handler  # 0
    j       legacy_exc_handler  # 1
    j       legacy_exc_handler  # 2
    j       legacy_exc_handler  # 3
    j       legacy_exc_handler  # 4
    j       legacy_exc_handler  # 5
    j       legacy_exc_handler  # 6
    j       legacy_timer_handler # 7
.option rvc

.balign 4
legacy_exc_handler:
    li      a0, 0x50            # unexpected exception
    sw      a0, 0x30(s1)
    SIM_HALT

.balign 4
legacy_timer_handler:
    li      s2, 1
    # Clear timer
    lui     t1, 0x02000
    lui     t0, 0x04
    add     t1, t1, t0
    li      t0, -1
    sw      t0, 0(t1)
    sw      t0, 4(t1)
    mret

#=== CLIC handler (non-SHV: single entry point) ===
.balign 4
clic_handler:
    li      s4, 1
    # Clear timer
    lui     t1, 0x02000
    lui     t0, 0x04
    add     t1, t1, t0
    li      t0, -1
    sw      t0, 0(t1)
    sw      t0, 4(t1)
    mret
