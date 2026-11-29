<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# CLAUDE.md

## Project Overview

quartz: RV32IMAFC M-mode microcontroller CPU (5-stage pipeline, CLIC, PMP,
JTAG debug, RVC, FPU, atomics) with Q100/Q300/Q500 product profiles. See
README.md, DESIGN.md (architecture) and ROADMAP.md (future work).

**Language constraint:** VHDL-2008 only (Verilog only for ECP5 PLL wrappers).

## Layout

```
rtl/            CPU sources + profiles.toml
sim/            CPU and debug testbenches (tb_cpu_quartz drives the difftests)
tests/vunit/    unit testbenches; tests/isa/ difftest programs; tests/testdata.toml
tools/          asm2hex, difftest harness, profile tool, test/megatest generators
fpga/ecp5/      ECP5 tops, firmware, ecp5.mk
quartz.mk       project rules; sources.mk manifest; Makefile thin entry point
rtl-build/ common/   pinned submodules
*.md            README, DESIGN (architecture), ROADMAP (future work), BUGS, CONTRIBUTING
```

## Build

```bash
make fast                       # quick gate (~1 min) during development
make check                      # full validation (~6 min) before commit
make unit-test MODULE=<mod>     # single unit test
make difftest-quartz TEST=add   # RTL vs qemu-system-riscv32
make gen-tests-quartz           # regenerate tests/isa/*.S from testdata.toml
make check RTL_BUILD=../rtl-build COMMON=../common   # live dependency checkouts
```

Run make from the repository root: the harness and testbench generics use
repository-relative paths (`tests/isa/...`, `work/quartz`). Logs go to
`work/logs/`.

## ECP5 FPGA Synthesis

**Always use Docker** (OOM protection): `make docker-synth-quartz-ecp5`,
never `make quartz-ecp5` on the host. Run synthesis in the background and
poll every 60s (`docker logs --tail 5 <id>`). After every synthesis report
Fmax, LUTs, FFs, BRAMs, the bitstream path and its SHA256. Cloud:
`make cloud-quartz-megatest` (see rtl-build/docs/synth.md).

## Policies

- Known bugs are listed in BUGS.md. Record a bug you find but do not fix
  there; the commit that fixes a bug deletes its entry.
- If the test is correct, fix the RTL.
- Never commit code that breaks `make fast`; run `make check` before committing.
- Debugging sequence: `make lint`, `make fast`, isolate with one difftest or
  unit test, then `make check`.
- New files carry the SPDX header (copyright CoreTensor Inc.,
  license CERN-OHL-S-2.0).
