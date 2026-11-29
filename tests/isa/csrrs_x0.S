# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# CSRRS with rs1=x0: read-only behavior (no CSR write per spec)
.global _start
_start:
    li t0, 0xAB
    csrrw zero, 0x340, t0    # mscratch = 0xAB
    csrrs a0, 0x340, zero    # read mscratch via x0 (no write)
    csrr a1, 0x340           # verify mscratch unchanged
    csrw 0x7C0, zero
