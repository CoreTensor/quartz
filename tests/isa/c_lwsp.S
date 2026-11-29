# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.LWSP test
# C.LWSP rd, offset(sp) — load word from stack-relative address
.global _start
.option rvc
_start:
    # Save original SP
    mv t0, sp

    # Point SP to our test data
    la sp, testdata

    # Load from various offsets (multiples of 4, range 0..252)
    c.lwsp a0, 0(sp)           # a0 = 0x11111111
    c.lwsp a1, 4(sp)           # a1 = 0x22222222
    c.lwsp a2, 8(sp)           # a2 = 0x33333333
    c.lwsp a3, 12(sp)          # a3 = 0x44444444
    c.lwsp a4, 16(sp)          # a4 = 0x55555555
    c.lwsp a5, 20(sp)          # a5 = 0x66666666

    # Restore original SP
    mv sp, t0

    csrw 0x7C0, zero
    j .

.align 2
testdata:
    .word 0x11111111
    .word 0x22222222
    .word 0x33333333
    .word 0x44444444
    .word 0x55555555
    .word 0x66666666
