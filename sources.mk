# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz RV32I CPU source aggregation
# Defines compile order for GHDL

# Package files (must be compiled first)
ifndef QUARTZ_SOURCES_MK
QUARTZ_SOURCES_MK := 1
# Self-locating: paths below are relative to this file's directory,
# so an integration repo can include it from a submodule.
QUARTZ_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

QUARTZ_PKGS := $(COMMON_DIR)/rtl/safe_numeric_pkg.vhd \
             $(COMMON_DIR)/rtl/axi4lite_pkg.vhd \
             $(QUARTZ_DIR)/rtl/quartz_pkg.vhd \
             $(QUARTZ_DIR)/rtl/quartz_isa_pkg.vhd

# RTL files (in dependency order)
QUARTZ_RTL := $(COMMON_DIR)/rtl/axil_to_regbus.vhd \
            $(QUARTZ_DIR)/rtl/axil_master.vhd \
            $(QUARTZ_DIR)/rtl/bus_decode.vhd \
            $(QUARTZ_DIR)/rtl/irq_sync.vhd \
            $(QUARTZ_DIR)/rtl/clint.vhd \
            $(QUARTZ_DIR)/rtl/clic.vhd \
            $(QUARTZ_DIR)/rtl/regfile.vhd \
            $(QUARTZ_DIR)/rtl/fp_regfile.vhd \
            $(QUARTZ_DIR)/rtl/rvc_expand.vhd \
            $(QUARTZ_DIR)/rtl/alu.vhd \
            $(QUARTZ_DIR)/rtl/mul.vhd \
            $(QUARTZ_DIR)/rtl/div.vhd \
            $(QUARTZ_DIR)/rtl/fpu.vhd \
            $(QUARTZ_DIR)/rtl/immgen.vhd \
            $(QUARTZ_DIR)/rtl/hazard.vhd \
            $(QUARTZ_DIR)/rtl/csr.vhd \
            $(QUARTZ_DIR)/rtl/pmp.vhd \
            $(QUARTZ_DIR)/rtl/prefetch.vhd \
            $(QUARTZ_DIR)/rtl/decode.vhd \
            $(QUARTZ_DIR)/rtl/fetch.vhd \
            $(QUARTZ_DIR)/rtl/if_id_reg.vhd \
            $(QUARTZ_DIR)/rtl/id_ex_reg.vhd \
            $(QUARTZ_DIR)/rtl/execute.vhd \
            $(QUARTZ_DIR)/rtl/ex_mem_reg.vhd \
            $(QUARTZ_DIR)/rtl/memory.vhd \
            $(QUARTZ_DIR)/rtl/mem_wb_reg.vhd \
            $(QUARTZ_DIR)/rtl/writeback.vhd \
            $(QUARTZ_DIR)/rtl/triggers.vhd \
            $(QUARTZ_DIR)/rtl/dm.vhd \
            $(QUARTZ_DIR)/rtl/dtm.vhd \
            $(QUARTZ_DIR)/rtl/cpu_top.vhd

# Simulation testbenches
QUARTZ_SIM := $(QUARTZ_DIR)/sim/tb_cpu.vhd \
            $(QUARTZ_DIR)/sim/tb_dtm.vhd \
            $(QUARTZ_DIR)/sim/tb_dm.vhd \
            $(QUARTZ_DIR)/sim/tb_triggers.vhd \
            $(QUARTZ_DIR)/sim/tb_jtag.vhd

# All Quartz sources in compile order
QUARTZ_ALL := $(QUARTZ_PKGS) $(QUARTZ_RTL)
endif
