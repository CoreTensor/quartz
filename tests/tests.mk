# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz RV32I ISA Test Discovery
# Auto-discover tests from tests/isa/

# All .S files in isa/
ALL_QUARTZ_ISA_TEST_NAMES := $(basename $(notdir $(wildcard tests/isa/*.S)))

# Enabled: all discovered minus skip lists
QUARTZ_ISA_TEST_NAMES := $(filter-out $(BROKEN_QUARTZ) $(QUIRKS_QUARTZ),$(ALL_QUARTZ_ISA_TEST_NAMES))
