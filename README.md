<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# quartz

Quartz is a RISC-V RV32IMAFC microcontroller CPU in VHDL-2008, aimed at
the Cortex-M class: a 5-stage in-order pipeline, machine mode only, with a
CLIC interrupt controller, PMP, a JTAG debug module, compressed
instructions, a single-precision FPU and atomics. It has AXI4-Lite
instruction and data buses. Product profiles (`rtl/profiles.toml`) select
features by generics:

| Profile | ISA (`-march`) | Notes |
|---|---|---|
| Q100 | `rv32im_zicsr` | Integer core |
| Q300 | `rv32imc_zicsr` | + compressed instructions |
| Q500 | `rv32imafc_zicsr` | + atomics, single-precision FPU (default FPGA build) |

Feature inventory and Cortex-M gap analysis:
[docs/quartz-research.md](docs/quartz-research.md).

## Blocks (`rtl/`)

| File | Entity / package | Purpose |
|---|---|---|
| `cpu_top.vhd` | `quartz_cpu_top` | CPU top: 5-stage pipeline (fetch, decode, execute, memory, writeback), buses, interrupt and debug hookup |
| `fetch.vhd`, `prefetch.vhd` | fetch | PC register and instruction-bus interface; optional 2-entry prefetch FIFO |
| `rvc_expand.vhd` | `rvc_expand` | RV32C 16-bit to 32-bit instruction expander |
| `decode.vhd`, `immgen.vhd` | decode | Instruction decoder; immediate generator |
| `execute.vhd`, `alu.vhd` | execute | ALU, forwarding, branch evaluation, CSR access |
| `mul.vhd`, `div.vhd` | RV32M | 1-stall pipelined multiplier (ECP5 MULT18X18D); restoring divider with CLZ early termination |
| `fpu.vhd`, `fp_regfile.vhd` | RV32F | IEEE 754 single-precision FPU (flush-to-zero subnormals); 32x32 FP register file |
| `memory.vhd`, `writeback.vhd` | MEM/WB | Load alignment/sign extension, store byte enables; writeback mux |
| `regfile.vhd` | `regfile` | 32x32 integer register file, 2R/1W, write-first bypass |
| `hazard.vhd` | `hazard` | Load-use and FP RAW hazard detection |
| `if_id_reg.vhd`, `id_ex_reg.vhd`, `ex_mem_reg.vhd`, `mem_wb_reg.vhd` | pipeline registers | Stage registers with reset/flush/stall priority |
| `csr.vhd` | `csr` | Machine-mode CSRs (mstatus, mtvec, mepc, mcause, counters, PMP, CLIC, vendor IDs) |
| `pmp.vhd` | `pmp` | Physical memory protection, dual-port (instruction + data) checker |
| `clic.vhd` | `clic` | Core-local interrupt controller (RISC-V CLIC v0.9, M-mode subset) |
| `clint.vhd` | `clint` | Machine timer (mtime/mtimecmp) with split counters for Fmax |
| `irq_sync.vhd` | `irq_sync` | Synchronizer for asynchronous interrupt inputs |
| `axil_master.vhd` | `axil_master` | Stall-based core bus to AXI4-Lite bridge |
| `bus_decode.vhd` | `bus_decode` | AXI4-Lite 1:N address decoder with bus-timeout watchdog |
| `dtm.vhd`, `dm.vhd`, `triggers.vhd` | debug | JTAG TAP + debug transport module, debug module (abstract commands), address-match triggers (RISC-V Debug v0.13.2) |
| `quartz_pkg.vhd`, `quartz_isa_pkg.vhd` | packages | Core types; RV32 encodings |
| `profiles.toml` | data | Q100/Q300/Q500 product profiles |

## Simulation, tools and FPGA

| Path | Purpose |
|---|---|
| `sim/tb_cpu.vhd` | CPU testbench (`tb_cpu_quartz`) loading a hex program; used by the difftests |
| `sim/tb_dtm.vhd`, `tb_dm.vhd`, `tb_triggers.vhd`, `tb_jtag.vhd` | Debug-subsystem testbenches |
| `tests/vunit/` | 27 unit testbenches |
| `tests/isa/*.S`, `tests/testdata.toml` | ISA difftest programs; most are generated from `testdata.toml` by `tools/gen_quartz_tests.py` |
| `tools/asm2hex.py` | Assemble a test with riscv64-unknown-elf binutils into a hex image |
| `tools/difftest/harness.py` | Run a test on the RTL (GHDL) and on `qemu-system-riscv32`; compare architectural state |
| `tools/quartz_profile.py` | Profile queries (march, GHDL generics, test list) and synthesis wrapper generation |
| `tools/gen_quartz_megatest.py` | Build one FPGA firmware that runs the whole ISA suite |
| `tools/stage_cloud_quartz.py` | Stage a flat source tree for SuperSynth cloud synthesis |
| `fpga/ecp5/` | ECP5 tops (`quartz_ecp5_top`, pure-VHDL `quartz_ecp5_cloud_top`), PLL, linker script, diagnostic and FPGA test firmware, `ecp5.mk` targets |

`sources.mk` exports `QUARTZ_PKGS`, `QUARTZ_RTL`, `QUARTZ_SIM` and
`QUARTZ_ALL` (compile order, prefixed with `$(QUARTZ_DIR)`). Dependencies:
`common` (`safe_numeric_pkg`, `axi4lite_pkg`, `axil_to_regbus`).

## Quick start

Requirements beyond GHDL: Python 3, `riscv64-unknown-elf` binutils,
`qemu-system-riscv32`.

```sh
git clone https://github.com/CoreTensor/quartz.git
cd quartz
make setup
make fast                      # elaborate + one difftest
make check                     # lint, metavalue gate, unit tests, difftests (all profiles)
make difftest-quartz TEST=add  # one difftest
```

Live dependency checkouts: `make check RTL_BUILD=../rtl-build COMMON=../common`.

FPGA (ECP5-5G EVN): `make docker-build-ecp5` once, then
`make docker-synth-quartz-ecp5 QUARTZ_PROFILE=q500` and
`make program-quartz-ecp5`. `make quartz-megatest` builds and programs the
full ISA megatest; `make cloud-quartz-megatest` uses SuperSynth.

## Validation status

- Simulation: `make check` passes 27 unit testbenches and the ISA
  difftests against QEMU (base suite plus Q100 and Q300 profile runs).
  The difftest list is computed when make starts, before the generated
  tests exist, so a fresh clone's first run checks 246 items; later runs
  include the generated tests and check 362 (all pass). Same behavior as
  in g6.
- FPGA: ECP5-5G EVN at 24 MHz, including the 144-test ISA megatest
  (per `docs/quartz-research.md`).
- Not silicon-validated.

## License

Copyright 2026 CoreTensor Inc.

This source describes Open Hardware and is licensed under the CERN-OHL-S v2
(CERN Open Hardware Licence Version 2 - Strongly Reciprocal). You may
redistribute and modify this source and make products using it under the
terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl). This source is
distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING OF
MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
Please see the CERN-OHL-S v2 for applicable conditions.

Source location: https://github.com/CoreTensor/quartz

CoreTensor Inc. also offers alternative commercial licensing for
proprietary integration.

See [LICENSE](LICENSE).
