# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# RVC C.LUI test
# C.LUI rd, nzimm — rd = sign-extended imm << 12
# nzimm is 6 bits sign-extended, shifted left by 12
.global _start
.option rvc
_start:
    c.lui a0, 1                # a0 = 0x00001000
    c.lui a1, 2                # a1 = 0x00002000
    c.lui a2, 31               # a2 = 0x0001F000
    c.lui a3, 0xFFFFF         # a3 = 0xFFFFF000 (nzimm = -1, sign-extended)
    c.lui a4, 0xFFFF0         # a4 = 0xFFFF0000 (nzimm = -16)
    c.lui a5, 4                # a5 = 0x00004000
    c.lui a6, 8                # a6 = 0x00008000

    csrw 0x7C0, zero
    j .
