# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz FPGA Validation: Interrupt Stress Test
# Verifies timer interrupts correctly preempt and resume normal execution.
#
# Tests:
#   1: Interrupt fires during ALU loop (sum 0..99 = 4950, count > 0)
#   2: Many interrupts during longer loop (sum 0..499, count >= 3)
#   3: Interrupt during store+load loop (values correct despite preemption)
#   4: Correct sum under heavy interrupt pressure (sum 0..999 = 499500)
#
# Handler saves/restores t0-t2 via BRAM save area (mscratch = base).
# s3 = interrupt counter (dedicated, handler increments).
# Handler reschedules mtimecmp = mtime + 200 to prevent continuous firing.
#
# LED protocol:
#   a0 = current test number
#   Knight rider sweep = all pass
#   Blinking number = test N failed
#   Frozen number = CPU hung on test N

.equ SAVE_AREA, 0x80000FC0
.equ SCRATCH,   0x80000800

.section .text
.globl _start
_start:
    lui   s1, 0xA0000          # GPIO base
    sw    zero, 0x30(s1)       # boot signal

    # Set up interrupt handler
    la    t0, int_handler
    csrw  mtvec, t0

    # Set up handler save area
    li    t0, SAVE_AREA
    csrw  mscratch, t0

    # ===================================================================
    # Test 1: Interrupt fires during ALU computation
    # ===================================================================
    li    a0, 1
    sw    a0, 0x30(s1)

    li    s2, 0                # sum
    li    s3, 0                # interrupt count
    li    s4, 0                # i
    li    s5, 100              # limit

    # Set timer: mtimecmp = mtime + 200
    jal   ra, setup_timer_200

    # Enable interrupts
    jal   ra, enable_interrupts

test1_loop:
    add   s2, s2, s4           # sum += i
    addi  s4, s4, 1            # i++
    blt   s4, s5, test1_loop

    jal   ra, disable_interrupts

    # Verify sum = 4950
    li    t0, 4950
    bne   s2, t0, fail

    # Verify at least 1 interrupt fired
    beqz  s3, fail

    # ===================================================================
    # Test 2: Multiple interrupts during longer loop
    # ===================================================================
    li    a0, 2
    sw    a0, 0x30(s1)

    li    s2, 0
    li    s3, 0
    li    s4, 0
    li    s5, 500

    jal   ra, setup_timer_50

    jal   ra, enable_interrupts

test2_loop:
    add   s2, s2, s4
    addi  s4, s4, 1
    blt   s4, s5, test2_loop

    jal   ra, disable_interrupts

    # sum(0..499) = 124750
    li    t0, 124750
    bne   s2, t0, fail

    # At least 3 interrupts
    li    t0, 3
    blt   s3, t0, fail

    # ===================================================================
    # Test 3: Interrupt during store + load operations
    # ===================================================================
    li    a0, 3
    sw    a0, 0x30(s1)

    li    s2, 0                # loop counter / stored value
    li    s3, 0                # interrupt count
    li    s4, SCRATCH          # memory pointer
    li    s5, SCRATCH
    addi  s5, s5, 128          # end (32 words)

    jal   ra, setup_timer_100

    jal   ra, enable_interrupts

test3_loop:
    sw    s2, 0(s4)            # store counter value
    lw    t3, 0(s4)            # load back
    bne   t3, s2, fail         # verify correct
    addi  s2, s2, 1            # counter++
    addi  s4, s4, 4            # next word
    blt   s4, s5, test3_loop

    jal   ra, disable_interrupts

    # Should have completed 32 iterations
    li    t0, 32
    bne   s2, t0, fail

    # ===================================================================
    # Test 4: Heavy interrupt pressure, verify exact computation
    # ===================================================================
    li    a0, 4
    sw    a0, 0x30(s1)

    li    s2, 0
    li    s3, 0
    li    s4, 0
    li    s5, 1000

    jal   ra, setup_timer_50

    jal   ra, enable_interrupts

test4_loop:
    add   s2, s2, s4
    addi  s4, s4, 1
    blt   s4, s5, test4_loop

    jal   ra, disable_interrupts

    # sum(0..999) = 499500
    li    t0, 499500
    bne   s2, t0, fail

    # At least 5 interrupts
    li    t0, 5
    blt   s3, t0, fail

    j     pass_sweep

    # ===================================================================
    # Helper: enable MTIE + MIE
    # ===================================================================
enable_interrupts:
    li    t0, 0x80
    csrs  mie, t0
    li    t0, 0x8
    csrs  mstatus, t0
    jalr  zero, ra, 0

    # ===================================================================
    # Helper: disable MIE
    # ===================================================================
disable_interrupts:
    li    t0, 0x8
    csrc  mstatus, t0
    jalr  zero, ra, 0

    # ===================================================================
    # Helper: set mtimecmp = mtime + delta
    # ===================================================================
setup_timer_200:
    li    t3, 200
    j     setup_timer
setup_timer_100:
    li    t3, 100
    j     setup_timer
setup_timer_50:
    li    t3, 50
setup_timer:
    lui   t0, 0x02000          # CLINT base
    lui   t1, 0x0C
    addi  t1, t1, -8
    add   t1, t0, t1           # 0x0200_BFF8 = mtime
    lw    t2, 0(t1)            # mtime_lo
    add   t2, t2, t3           # + delta
    lui   t1, 0x04
    add   t1, t0, t1           # 0x0200_4000 = mtimecmp
    li    t4, -1
    sw    t4, 4(t1)            # mtimecmp_hi = 0xFFFFFFFF (prevent spurious)
    sw    t2, 0(t1)            # mtimecmp_lo = mtime + delta
    sw    zero, 4(t1)          # mtimecmp_hi = 0
    jalr  zero, ra, 0

    # ===================================================================
    # Interrupt handler
    # Saves t0-t2 to BRAM save area, increments s3, reschedules timer.
    # For interrupts: mret to mepc (un-committed instruction, re-executes).
    # For exceptions: advance mepc+4, mret.
    # ===================================================================
.align 2
int_handler:
    csrrw tp, mscratch, tp     # tp = save area, mscratch = old tp
    sw    t0, 0(tp)
    sw    t1, 4(tp)
    sw    t2, 8(tp)

    csrr  t0, mcause
    bltz  t0, is_interrupt     # bit 31 set = interrupt

    # Exception (shouldn't happen) — advance mepc, return
    csrr  t0, mepc
    addi  t0, t0, 4
    csrw  mepc, t0
    j     handler_done

is_interrupt:
    # Increment interrupt counter
    addi  s3, s3, 1

    # Reschedule: mtimecmp = mtime + 200
    lui   t0, 0x02000          # CLINT base
    lui   t1, 0x0C
    addi  t1, t1, -8
    add   t1, t0, t1           # mtime addr
    lw    t2, 0(t1)            # mtime_lo
    addi  t2, t2, 200          # next deadline
    lui   t1, 0x04
    add   t1, t0, t1           # mtimecmp addr
    li    t0, -1
    sw    t0, 4(t1)            # mtimecmp_hi = max
    sw    t2, 0(t1)            # mtimecmp_lo
    sw    zero, 4(t1)          # mtimecmp_hi = 0

handler_done:
    lw    t0, 0(tp)
    lw    t1, 4(tp)
    lw    t2, 8(tp)
    csrrw tp, mscratch, tp     # restore tp
    mret

    # ===================================================================
    # ALL PASS — knight rider sweep
    # ===================================================================
pass_sweep:
    li    s2, 1
    li    s3, 1
pass_loop:
    sw    s2, 0x30(s1)
    li    t0, 3000000
pd:
    addi  t0, t0, -1
    bnez  t0, pd
    li    t1, 0x40
    beq   s2, t1, go_right
    li    t1, 0x01
    beq   s2, t1, go_left
    j     shift
go_right:
    li    s3, -1
    j     shift
go_left:
    li    s3, 1
shift:
    bltz  s3, shr
    slli  s2, s2, 1
    j     pass_loop
shr:
    srli  s2, s2, 1
    j     pass_loop

    # ===================================================================
    # FAIL — blink error code
    # ===================================================================
fail:
    sw    a0, 0x30(s1)
blink_loop:
    li    t0, 3000000
d1:
    addi  t0, t0, -1
    bnez  t0, d1
    sw    zero, 0x30(s1)
    li    t0, 3000000
d2:
    addi  t0, t0, -1
    bnez  t0, d2
    sw    a0, 0x30(s1)
    j     blink_loop
