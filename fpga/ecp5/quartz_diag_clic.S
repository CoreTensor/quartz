# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz RV32I CLIC diagnostic for ECP5
# Proves CLIC interrupt path works on real hardware.
# Knight rider sweep on LEDs driven by timer interrupt through CLIC.
#
# CLIC mode: mtvec[1:0] = "11", timer fires through CLIC slot 7.
# CPU jumps to mtvec_base on interrupt (non-SHV: single entry point).
#
# LED mapping (active-low, D11..D5 = GPIO bits 6..0):
#   Pattern 0x01:               reached boot
#   Pattern 0x03:               mtvec set (CLIC mode)
#   Pattern 0x07:               CLIC slot 7 configured
#   Pattern 0x0F:               mtimecmp + interrupts enabled
#   Knight rider sweep:         ALL PASS (CLIC interrupts working)
#   Frozen pattern:             CPU hung at that milestone

.section .text
.globl _start

_start:
    # s1 = GPIO base (0xA000_0000)
    lui     s1, 0xA0000
    # s0 = CLINT base (0x0200_0000)
    lui     s0, 0x02000
    # s2 = knight rider position (0..6)
    li      s2, 0
    # s3 = knight rider direction (0=left, 1=right)
    li      s3, 0
    # s4 = timer interval
    lui     s4, 0x200       # ~8M cycles (~333ms at 24 MHz) between interrupts

    # Milestone 1: boot reached
    li      t0, 0x01
    sw      t0, 0x30(s1)

    # Milestone 2: set mtvec to CLIC mode (mode=11)
    # CLIC non-SHV: all interrupts dispatch to mtvec_base (single entry point)
    la      t0, trap_handler
    ori     t0, t0, 3       # mode = 11 (CLIC)
    csrw    mtvec, t0
    li      t0, 0x03
    sw      t0, 0x30(s1)

    # Milestone 3: configure CLIC
    # CLIC base = 0x02010000 (inside CPU, memory-mapped)
    # Interrupt 7 (timer) at offset 0x1000 + 4*7 = 0x101C
    #   byte 0 (0x101C): clicintip  — read-only for level-triggered
    #   byte 1 (0x101D): clicintie  — enable bit
    #   byte 2 (0x101E): clicintattr — trigger mode (0x00 = level pos)
    #   byte 3 (0x101F): clicintctl — priority/level (0xFF = max)
    lui     t1, 0x02011     # t1 = 0x02011000
    li      t0, 0xFF
    sb      t0, 0x1F(t1)    # clicintctl[7] = 0xFF (max priority)
    li      t0, 0x01
    sb      t0, 0x1D(t1)    # clicintie[7] = 1 (enabled)
    li      t0, 0x07
    sw      t0, 0x30(s1)    # milestone: CLIC configured

    # Milestone 4: write mtimecmp + enable interrupts
    # Read mtime
    lui     t1, 0x0C
    addi    t1, t1, -8
    add     t1, s0, t1          # t1 = 0x0200_BFF8
    lw      t0, 0(t1)           # read mtime[31:0]
    lw      t3, 4(t1)           # read mtime[63:32]

    # Compute 64-bit target = mtime + interval
    add     t0, t0, s4          # target_low = mtime_low + interval
    sltu    t4, t0, s4          # carry = (target_low < interval)
    add     t3, t3, t4          # target_high = mtime_high + carry

    # Write mtimecmp (0x0200_4000)
    lui     t1, 0x04
    add     t1, s0, t1          # t1 = 0x0200_4000
    li      t2, -1
    sw      t2, 4(t1)           # mtimecmp[63:32] = 0xFFFFFFFF (prevent spurious)
    sw      t0, 0(t1)           # mtimecmp[31:0] = target_low
    sw      t3, 4(t1)           # mtimecmp[63:32] = target_high

    # Enable global interrupts (CLIC mode: mie CSR ignored, use mstatus.MIE)
    li      t0, 0x8             # MIE = bit 3
    csrs    mstatus, t0
    li      t0, 0x0F
    sw      t0, 0x30(s1)        # milestone: interrupts enabled

    # Main loop: polling delay (interrupt handler updates LEDs)
spin:
    li      t0, 400000
.delay:
    addi    t0, t0, -1
    bnez    t0, .delay
    j       spin

# Trap handler: advance knight rider pattern + reprogram timer
.balign 4
trap_handler:
    # Update position based on direction
    beqz    s3, .move_left
    # Moving right (decrement)
    addi    s2, s2, -1
    bgez    s2, .update_led
    li      s2, 1
    li      s3, 0               # reverse to left
    j       .update_led
.move_left:
    addi    s2, s2, 1
    li      t0, 7
    blt     s2, t0, .update_led
    li      s2, 5
    li      s3, 1               # reverse to right

.update_led:
    # LED pattern: single bit at position s2
    li      t0, 1
    sll     t0, t0, s2
    sw      t0, 0x30(s1)

    # Reprogram mtimecmp for next interrupt (full 64-bit)
    lui     t1, 0x0C
    addi    t1, t1, -8
    add     t1, s0, t1          # t1 = 0x0200_BFF8
    lw      t0, 0(t1)           # read mtime[31:0]
    lw      t3, 4(t1)           # read mtime[63:32]

    # Compute 64-bit target = mtime + interval
    add     t0, t0, s4          # target_low = mtime_low + interval
    sltu    t4, t0, s4          # carry = (target_low < interval)
    add     t3, t3, t4          # target_high = mtime_high + carry

    lui     t1, 0x04
    add     t1, s0, t1          # t1 = 0x0200_4000
    li      t2, -1
    sw      t2, 4(t1)           # mtimecmp[63:32] = 0xFFFFFFFF (prevent spurious)
    sw      t0, 0(t1)           # mtimecmp[31:0] = target_low
    sw      t3, 4(t1)           # mtimecmp[63:32] = target_high

    mret
