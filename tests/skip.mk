# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz RV32I ISA Tests - Skip Lists
#
# BROKEN  = RTL bugs (should be fixed)
# QUIRKS  = Intentionally skipped (tool mismatch, spec ambiguity, etc.)

BROKEN_QUARTZ :=

# QEMU may handle misaligned accesses instead of trapping
# c_ebreak: QEMU doesn't have SIM_HALT CSR (0x7C0), causes double-trap
QUIRKS_QUARTZ := misalign_load misalign_store c_ebreak
