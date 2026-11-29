# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# quartz FPGA targets for the Lattice ECP5-5G Evaluation Board.
# Extracted from g6 boards/ecp5/Makefile.inc.  Shared board files
# (constraints, common PLL wrappers, scripts) come from
# $(ECP5_BOARD) = rtl-build/boards/ecp5; this core's tops,
# firmware and PLLs live in $(ECP5) = fpga/ecp5.

ECP5 := fpga/ecp5
include $(RTL_BUILD_DIR)/mk/ecp5.mk

# Quartz RV32I CPU — BRAM boot, no SPI flash
# ---------------------------------------------------------------------------
QUARTZ_ECP5_SRCS := $(QUARTZ_PKGS) $(QUARTZ_RTL) \
    $(ECP5)/quartz_boot_rom_synth.vhd \
    $(ECP5)/quartz_ecp5_top.vhd

QUARTZ_ECP5_ABS := $(abspath $(QUARTZ_ECP5_SRCS)) $(abspath $(ECP5)/quartz_ecp5_profile_top.vhd)

# Firmware to embed in Quartz boot ROM
QUARTZ_BOOT_PROG ?= quartz_diag_timer

# Product profile (q100, q300, q500) — drives generics + march
QUARTZ_PROFILE ?= q500
QUARTZ_MARCH := $(shell python3 tools/quartz_profile.py $(QUARTZ_PROFILE) --march)

quartz-ecp5: $(ECP5)/quartz_ecp5_top.bit

# Build Quartz firmware binary (RV32I, BRAM boot at 0x80000000)
# Pattern rule: quartz_%.bin has shorter stem than %.bin, so Make prefers it for quartz-prefixed files
$(ECP5)/quartz_%.bin: $(ECP5)/quartz_%.S $(ECP5)/quartz_boot.ld
	cd $(ECP5) && ./gen_quartz_bin.sh --march $(QUARTZ_MARCH) quartz_$*.S quartz_$*.bin

# Generate Quartz boot ROM VHDL with embedded firmware binary
$(ECP5)/quartz_boot_rom_synth.vhd: $(ECP5)/$(QUARTZ_BOOT_PROG).bin $(ECP5_BOARD)/gen_boot_rom.py
	python3 $(ECP5_BOARD)/gen_boot_rom.py --arch quartz $< $@ 8192

# Profile synthesis wrapper — hardcodes generics (ghdl-yosys doesn't support -g overrides)
# .PHONY because QUARTZ_PROFILE is a variable, not a file dep
.PHONY: $(ECP5)/quartz_ecp5_profile_top.vhd
$(ECP5)/quartz_ecp5_profile_top.vhd:
	python3 tools/quartz_profile.py $(QUARTZ_PROFILE) --synth-wrapper $@

$(ECP5)/quartz_ecp5_top.json: $(QUARTZ_ECP5_SRCS) $(ECP5)/quartz_ecp5_profile_top.vhd $(ECP5)/quartz_pll_top.v
	cd $(ECP5) && $(ECP5_GHDL_PFX) yosys -m ghdl -p \
	  "ghdl --std=08 $(QUARTZ_ECP5_ABS) -e quartz_ecp5_profile_top; \
	   rename quartz_ecp5_profile_top quartz_ecp5_core; \
	   read_verilog quartz_pll_top.v; \
	   hierarchy -top quartz_ecp5_top; \
	   $(call ECP5_DSP_FLOW,quartz_ecp5_top,-abc9,share -aggressive,scratchpad -set abc9.D 20833;) \
	   write_json quartz_ecp5_top.json"

$(ECP5)/quartz_ecp5_top.config: $(ECP5)/quartz_ecp5_top.json $(ECP5_BOARD)/ecp5_evn.lpf
	nextpnr-ecp5 $(ECP5_DEV) --package $(ECP5_PKG) \
	  --freq 24 \
	  --json $< --lpf $(ECP5_BOARD)/ecp5_evn.lpf --textcfg $@

$(ECP5)/quartz_ecp5_top.bit: $(ECP5)/quartz_ecp5_top.config
	ecppack $< $@

program-quartz-ecp5: $(ECP5)/quartz_ecp5_top.bit
	openFPGALoader -b $(ECP5_BRD) $<

docker-synth-quartz-ecp5:
	$(ECP5_DOCKER_RUN) make quartz-ecp5 $(ECP5_DOCKER_VARS) QUARTZ_BOOT_PROG=$(QUARTZ_BOOT_PROG) \
	  QUARTZ_PROFILE=$(QUARTZ_PROFILE)

# Convenience: build + program Quartz FPGA test
# Usage: make quartz-fpga-test QUARTZ_BOOT_PROG=quartz_fpga_test_alu
quartz-fpga-test:
	$(MAKE) docker-synth-quartz-ecp5 QUARTZ_BOOT_PROG=$(QUARTZ_BOOT_PROG)
	$(MAKE) program-quartz-ecp5

# Quartz megatest: all ISA tests in one firmware
# Usage:
#   make gen-quartz-megatest                  — generate .S (all tests)
#   make gen-quartz-megatest MEGATEST_COUNT=10 — generate .S (first N tests)
#   make docker-synth-quartz-megatest         — generate + synth in Docker
#   make quartz-megatest                      — generate + synth + program
gen-quartz-megatest:
	python3 tools/gen_quartz_megatest.py $(if $(MEGATEST_COUNT),--count $(MEGATEST_COUNT)) \
	  --profile $(QUARTZ_PROFILE)

docker-synth-quartz-megatest: gen-quartz-megatest
	$(MAKE) docker-synth-quartz-ecp5 QUARTZ_BOOT_PROG=quartz_megatest \
	  QUARTZ_PROFILE=$(QUARTZ_PROFILE)

quartz-megatest: gen-quartz-megatest
	$(MAKE) docker-synth-quartz-ecp5 QUARTZ_BOOT_PROG=quartz_megatest \
	  QUARTZ_PROFILE=$(QUARTZ_PROFILE)
	$(MAKE) program-quartz-ecp5

# Cloud synthesis: quartz megatest via SuperSynth
# Usage: make cloud-quartz-megatest QUARTZ_PROFILE=q100
# Steps: gen firmware → gen boot ROM → gen profile wrapper → stage → upload → synth
cloud-quartz-megatest: gen-quartz-megatest
	cd $(ECP5) && ./gen_quartz_bin.sh --march $$(python3 ../../tools/quartz_profile.py $(QUARTZ_PROFILE) --march) \
	  quartz_megatest.S quartz_megatest.bin
	python3 $(ECP5_BOARD)/gen_boot_rom.py --arch quartz $(ECP5)/quartz_megatest.bin $(ECP5)/quartz_boot_rom_synth.vhd 8192
	python3 tools/quartz_profile.py $(QUARTZ_PROFILE) --synth-wrapper $(ECP5)/quartz_ecp5_profile_top.vhd
	python3 tools/stage_cloud_quartz.py --profile $(QUARTZ_PROFILE) --output $(ECP5)/cloud-quartz-$(QUARTZ_PROFILE)
	cd $(ECP5)/cloud-quartz-$(QUARTZ_PROFILE) && ssynth job submit . \
	  --project $(SSYNTH_PROJ) --top quartz_ecp5_cloud_top \
	  --target ecp5-um5g-85k-cabga381 \
	  --constraints ecp5_evn.lpf \
	  --seeds 1 --pick best_timing \
	  --steps synth,pnr,bitstream \
	  --max-runtime 30m --max-memory 8GB \
	  --wait

