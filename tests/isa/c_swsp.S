# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.SWSP test
# C.SWSP rs2, offset(sp) — store word to stack-relative address
.global _start
.option rvc
_start:
    # Save original SP
    mv t0, sp

    # Point SP to our data area
    la sp, testdata

    # Store known values at various offsets
    li t1, 0xAAAAAAAA
    li t2, 0xBBBBBBBB
    li t3, 0xCCCCCCCC
    li t4, 0xDDDDDDDD

    c.swsp t1, 0(sp)
    c.swsp t2, 4(sp)
    c.swsp t3, 8(sp)
    c.swsp t4, 12(sp)

    # Load back to verify
    lw a0, 0(sp)               # a0 = 0xAAAAAAAA
    lw a1, 4(sp)               # a1 = 0xBBBBBBBB
    lw a2, 8(sp)               # a2 = 0xCCCCCCCC
    lw a3, 12(sp)              # a3 = 0xDDDDDDDD

    # Restore original SP
    mv sp, t0

    csrw 0x7C0, zero
    j .

.align 2
testdata:
    .word 0, 0, 0, 0
