# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz RV32I milestone diagnostic for ECP5
# Knight rider sweep on LEDs proves CPU alive + interrupts working
#
# LED mapping (active-low, D11..D5 = GPIO bits 6..0):
#   Pattern 0x01 (D5 ON):          reached boot
#   Pattern 0x03 (D6+D5 ON):       mtvec set
#   Pattern 0x07 (D7+D6+D5 ON):    mtimecmp written
#   Pattern 0x0F (D8..D5 ON):      interrupts enabled
#   Knight rider sweep:             ALL PASS (CPU running + interrupts)
#   Frozen pattern:                 CPU hung at that milestone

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

    # Milestone 2: set mtvec
    la      t0, trap_handler
    csrw    mtvec, t0
    li      t0, 0x03
    sw      t0, 0x30(s1)

    # Milestone 3: write mtimecmp (full 64-bit)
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
    li      t0, 0x07
    sw      t0, 0x30(s1)        # milestone: mtimecmp written

    # Milestone 4: enable interrupts
    li      t0, 0x80            # MTIE = bit 7
    csrs    mie, t0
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
.align 2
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
