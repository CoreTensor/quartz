# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Quartz RV32I standalone CPU build and test rules
# No codegen step — all VHDL hand-written

CT_GROUP := quartz

# Single-test knobs (from the g6 top-level Makefile)
TEST      ?= add
CYCLES    ?= 10000

-include $(COMMON)/sources.mk
include sources.mk
include tests/skip.mk
include tests/tests.mk

QUARTZ_VHDL_ALL := $(QUARTZ_PKGS) $(QUARTZ_RTL) $(QUARTZ_SIM)

# ===========================================================================
# Quartz Standalone Targets
# ===========================================================================

lint-quartz: work/quartz
	@echo "Linting quartz..."
	@for f in $(QUARTZ_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/quartz --warn-error $$f || exit 1; \
	done
	@echo "Lint passed."

analyze-quartz: work/quartz
	@echo "Analyzing quartz..."
	@for f in $(QUARTZ_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/quartz $$f || exit 1; \
	done

elaborate-quartz: analyze-quartz
	$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_cpu_quartz

# ===========================================================================
# Quartz Debug Testbenches
# ===========================================================================

tb-dtm-quartz: analyze-quartz
	@echo "--- Running tb_dtm ---"
	$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_dtm
	$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_dtm $(GHDL_SIM) --stop-time=50ms 2>&1 | tee $(LOGDIR)/tb_quartz_dtm.log
	@if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_quartz_dtm.log; then echo "--- tb_dtm: FAILED ---"; exit 1; fi
	@echo "--- tb_dtm: PASSED ---"

tb-dm-quartz: analyze-quartz
	@echo "--- Running tb_dm ---"
	$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_dm
	$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_dm $(GHDL_SIM) --stop-time=50ms 2>&1 | tee $(LOGDIR)/tb_quartz_dm.log
	@if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_quartz_dm.log; then echo "--- tb_dm: FAILED ---"; exit 1; fi
	@echo "--- tb_dm: PASSED ---"

tb-triggers-quartz: analyze-quartz
	@echo "--- Running tb_triggers ---"
	$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_triggers
	$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_triggers $(GHDL_SIM) --stop-time=50ms 2>&1 | tee $(LOGDIR)/tb_quartz_triggers.log
	@if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_quartz_triggers.log; then echo "--- tb_triggers: FAILED ---"; exit 1; fi
	@echo "--- tb_triggers: PASSED ---"

tb-jtag-quartz: analyze-quartz
	@echo "--- Running tb_jtag ---"
	$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_jtag
	$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_jtag $(GHDL_SIM) --stop-time=100ms 2>&1 | tee $(LOGDIR)/tb_quartz_jtag.log
	@if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_quartz_jtag.log; then echo "--- tb_jtag: FAILED ---"; exit 1; fi
	@echo "--- tb_jtag: PASSED ---"

metavalue-quartz: analyze-quartz
	@echo "--- Metavalue check ---"
	@$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_cpu_quartz
	@$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_cpu_quartz $(GHDL_SIM) --stop-time=1ns 2>&1 | tee $(LOGDIR)/tb_quartz_metavalue.log
	@if grep -qi 'metavalue' $(LOGDIR)/tb_quartz_metavalue.log; then \
		echo "FAIL: NUMERIC_STD metavalue warnings detected"; \
		grep -i 'metavalue' $(LOGDIR)/tb_quartz_metavalue.log; \
		exit 1; \
	fi
	@echo "--- Metavalue check: PASSED ---"

debug-tests-quartz: tb-dtm-quartz tb-dm-quartz tb-triggers-quartz tb-jtag-quartz
	@echo "======================================"
	@echo "ALL DEBUG TESTS PASSED: quartz"
	@echo "======================================"

fast-quartz: elaborate-quartz gen-tests-quartz
	@echo "======================================"
	@echo "Fast gate: quartz"
	@echo "======================================"
	@python3 tools/asm2hex.py --rvc tests/isa/slli.S
	@python3 tools/difftest/harness.py --test slli --qemu --ignore-pc
	@echo ""
	@echo "======================================"
	@echo "FAST GATE PASSED: quartz"
	@echo "======================================"

# ===========================================================================
# Quartz Unit Tests
# ===========================================================================

QUARTZ_UNIT_TESTS_ALL := $(patsubst tests/vunit/tb_%.vhd,%,$(wildcard tests/vunit/tb_*.vhd))

unit-tests-quartz: work/quartz
	@for f in $(QUARTZ_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/quartz $$f || exit 1; \
	done
	@for mod in $(QUARTZ_UNIT_TESTS_ALL); do \
		echo "--- Testing: $$mod ---"; \
		$(GHDL) -a $(GHDL_STD) --workdir=work/quartz tests/vunit/tb_$$mod.vhd || exit 1; \
		$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_$$mod || exit 1; \
		$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_$$mod $(GHDL_SIM) --stop-time=10ms 2>&1 | tee $(LOGDIR)/tb_quartz_$$mod.log; \
		if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_quartz_$$mod.log || { grep -q 'FAILED\|FAIL' $(LOGDIR)/tb_quartz_$$mod.log && ! grep -q 'ALL.*PASSED' $(LOGDIR)/tb_quartz_$$mod.log; }; then \
			echo "--- $$mod: FAILED ---"; \
			exit 1; \
		fi; \
		echo "--- $$mod: PASSED ---"; \
	done
	@echo ""
	@echo "======================================"
	@echo "ALL UNIT TESTS PASSED: quartz"
	@echo "======================================"

# ===========================================================================
# Quartz Difftests
# ===========================================================================

# Generated test .S files from TOML
QUARTZ_TEST_TOML := tests/testdata.toml
gen-tests-quartz: $(QUARTZ_TEST_TOML) tools/gen_quartz_tests.py
	@python3 tools/gen_quartz_tests.py $(QUARTZ_TEST_TOML) tests/isa/

# Single difftest
difftest-quartz: elaborate-quartz
	@python3 tools/difftest/harness.py --test $(TEST) --cycles $(CYCLES) --qemu --ignore-pc

difftests-quartz: work/quartz gen-tests-quartz
	@for f in $(QUARTZ_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/quartz $$f || exit 1; \
	done
	@$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_cpu_quartz
	@for t in $(QUARTZ_ISA_TEST_NAMES); do \
		python3 tools/asm2hex.py --rvc tests/isa/$$t.S || exit 1; \
		if python3 tools/difftest/harness.py --test $$t --qemu --ignore-pc 2>&1 | tail -1 | grep -q PASSED; then \
			echo "PASS: $$t"; \
		else \
			echo "FAIL: $$t"; exit 1; \
		fi; \
	done
	@echo ""
	@echo "======================================"
	@echo "ALL QUARTZ DIFFTESTS PASSED"
	@echo "======================================"

# ===========================================================================
# check-quartz: Single atomic recipe
# ===========================================================================

check-quartz: work/quartz gen-tests-quartz
	@echo ""
	@echo "================================================================"
	@echo "            VALIDATING: quartz"
	@echo "================================================================"
	@echo ""
	@echo "--- Lint ---"
	@for f in $(QUARTZ_VHDL_ALL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/quartz --warn-error $$f || exit 1; \
	done
	@echo "Lint passed."
	@echo ""
	@echo "--- Metavalue check ---"
	@$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_cpu_quartz
	@$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_cpu_quartz $(GHDL_SIM) --stop-time=1ns 2>&1 | tee $(LOGDIR)/tb_quartz_metavalue.log
	@if grep -qi 'metavalue' $(LOGDIR)/tb_quartz_metavalue.log; then \
		echo "FAIL: NUMERIC_STD metavalue warnings detected"; \
		grep -i 'metavalue' $(LOGDIR)/tb_quartz_metavalue.log; \
		exit 1; \
	fi
	@echo "Metavalue check passed."
	@echo ""
	@echo "--- Unit Tests ---"
	@for mod in $(QUARTZ_UNIT_TESTS_ALL); do \
		echo "--- Testing: $$mod ---"; \
		$(GHDL) -a $(GHDL_STD) --workdir=work/quartz tests/vunit/tb_$$mod.vhd || exit 1; \
		$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_$$mod || exit 1; \
		$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_$$mod $(GHDL_SIM) --stop-time=10ms 2>&1 | tee $(LOGDIR)/tb_quartz_$$mod.log; \
		if grep -qE '\((assertion|report) (error|failure)\)' $(LOGDIR)/tb_quartz_$$mod.log || { grep -q 'FAILED\|FAIL' $(LOGDIR)/tb_quartz_$$mod.log && ! grep -q 'ALL.*PASSED' $(LOGDIR)/tb_quartz_$$mod.log; }; then \
			echo "--- $$mod: FAILED ---"; \
			exit 1; \
		fi; \
		echo "--- $$mod: PASSED ---"; \
	done
	@echo "ALL UNIT TESTS PASSED: quartz"
	@echo ""
	@echo "--- Difftests ---"
	@$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_cpu_quartz
	@for t in $(QUARTZ_ISA_TEST_NAMES); do \
		python3 tools/asm2hex.py --rvc tests/isa/$$t.S || exit 1; \
		if python3 tools/difftest/harness.py --test $$t --qemu --ignore-pc 2>&1 | tail -1 | grep -q PASSED; then \
			echo "PASS: $$t"; \
		else \
			echo "FAIL: $$t"; exit 1; \
		fi; \
	done
	@echo ""
	@echo "--- Profile Difftests (q100, q300) ---"
	@QUIRKS="$(QUIRKS_QUARTZ)"; \
	for prof in q100 q300; do \
		echo ""; \
		echo "--- Difftests: $$prof ---"; \
		MARCH=$$(python3 tools/quartz_profile.py $$prof --march); \
		GFLAGS=$$(python3 tools/quartz_profile.py $$prof --ghdl-flags); \
		TESTS=$$(python3 tools/quartz_profile.py $$prof --test-names); \
		for t in $$TESTS; do \
			case " $$QUIRKS " in *" $$t "*) continue;; esac; \
			python3 tools/asm2hex.py --march $$MARCH tests/isa/$$t.S || exit 1; \
			if python3 tools/difftest/harness.py --test $$t --qemu --ignore-pc $$GFLAGS 2>&1 | tail -1 | grep -q PASSED; then \
				echo "PASS: $$t [$$prof]"; \
			else \
				echo "FAIL: $$t [$$prof]"; exit 1; \
			fi; \
		done; \
		echo "ALL $$prof DIFFTESTS PASSED"; \
	done
	@echo ""
	@echo "================================================================"
	@echo "            quartz VALIDATION PASSED"
	@echo "================================================================"

# ===========================================================================
# Repository aggregates
# ===========================================================================

include fpga/ecp5/ecp5.mk

check: check-quartz
fast: fast-quartz
lint: lint-quartz

_run-quartz-unit-%: analyze-quartz
	@$(GHDL) -a $(GHDL_STD) --workdir=work/quartz tests/vunit/tb_$*.vhd
	@$(GHDL) -e $(GHDL_STD) --workdir=work/quartz tb_$*
	@$(GHDL) -r $(GHDL_STD) --workdir=work/quartz tb_$* $(GHDL_SIM) --stop-time=10ms

clean: clean-work clean-ecp5-board
	rm -f tests/isa/*.elf tests/isa/*.hex tests/isa/*.o tests/isa/*.bin
	rm -f $(ECP5)/quartz_ecp5_top.json $(ECP5)/quartz_ecp5_top.config $(ECP5)/quartz_ecp5_top.bit
	rm -f $(ECP5)/quartz_boot_rom_synth.vhd $(ECP5)/quartz_ecp5_profile_top.vhd
	rm -f $(ECP5)/quartz_*.o $(ECP5)/quartz_*.elf $(ECP5)/quartz_*.bin $(ECP5)/quartz_megatest.S
	rm -rf $(ECP5)/cloud-quartz-*

help::
	@echo "quartz targets:"
	@echo "  check                    Lint, metavalue gate, unit tests, difftests vs QEMU (+ q100/q300 profiles)"
	@echo "  fast                     Elaborate + one difftest"
	@echo "  lint                     Lint only"
	@echo "  unit-tests-quartz        Unit tests only"
	@echo "  debug-tests-quartz       JTAG/debug-module testbenches"
	@echo "  difftests-quartz         All ISA difftests vs qemu-system-riscv32"
	@echo "  difftest-quartz TEST=add Single difftest"
	@echo "  gen-tests-quartz         Regenerate tests/isa/*.S from tests/testdata.toml"
	@echo "  docker-synth-quartz-ecp5 [QUARTZ_PROFILE=q500 QUARTZ_BOOT_PROG=...]  ECP5 bitstream (Docker)"
	@echo "  quartz-megatest          Generate + synth + program the ISA megatest"
	@echo "  cloud-quartz-megatest    Same, via SuperSynth"
	@echo ""

.PHONY: check fast lint clean
