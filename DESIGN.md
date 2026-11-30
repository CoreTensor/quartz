<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Quartz RV32 microarchitecture

Quartz is a single-issue RV32 machine-mode core for microcontroller
systems. Instruction fetch and data access use independent AXI4-Lite
masters. The pipeline decodes base and optional compressed instructions
into the same execution path, with optional floating point, atomics,
physical memory protection and debug. Peripherals and interrupt
controllers live at the system boundary.

```mermaid
flowchart TB
    IMEM["Instruction AXI4-Lite"] --> IF["Fetch, prefetch and RVC expansion"]
    IF --> ID["Decode, operands and hazards"]
    ID --> EX["Integer, FP and CSR execute"]
    EX --> MEM["Memory, permissions and atomics"]
    MEM --> WB["Writeback and trap entry"]
    MEM <--> DBUS["Data AXI4-Lite"]
    WB -->|Register results| ID
    WB -->|Trap redirect| IF
    IRQ["Legacy IRQs or CLIC sideband"] --> WB
    JTAG["Optional JTAG debug"] --> ID
```

## Pipeline and platform decisions

Instructions enter through the read-only master. The compressed
instruction expander constructs the normal decode word and preserves
instruction length for link and next-PC calculation. The core handles
integer dependencies with forwarding and stalls. Float register
dependencies rely on interlocks. Long execution and data-bus operations
hold the relevant stages. A redirect discards younger work.

The data interface carries memory and peripheral traffic. The optional
PMP logic checks instruction and data accesses. The AMO sequencer and
reservation state depend on lock and invalidation sidebands when the
core shares a fabric. The platform supplies legacy machine interrupts
or an external CLIC that communicates over the sideband, including the
interrupt level, ID and selective vectoring control.

The three named profiles describe intended feature sets. Resolve
omitted generics against the actual top-level instantiation before
using a profile as a software contract. In particular, the reference
wrappers enable atomics in Q100 and Q300 despite their base `-march`.
Known FP, trap and debug limitations are tracked in [BUGS.md](BUGS.md).

## External interfaces

| Port group | Signals | Notes |
|---|---|---|
| Clock/reset | `clk`, `rst` | |
| Instruction bus | `m_ibus_out`, `m_ibus_in` | AXI4-Lite read channels only |
| Data bus | `m_dbus_out`, `m_dbus_in` | AXI4-Lite, also carries CLIC/CLINT register accesses in the reference SoC |
| Legacy interrupts | `mtip_in`, `meip_in`, `msip_in` | Used when the CLIC is absent or not in CLIC mode |
| CLIC sideband | `clic_irq_valid/id/level/shv/wake_in`, `clic_mil_out`, `clic_thresh_out`, `clic_mie_out` | The `clic` entity sits outside the core |
| Atomics (SMP hooks) | `bus_lock_hold`, `ext_inv_valid`, `ext_inv_addr` | Lock held during an AMO read-modify-write; external reservation invalidation |
| Bus error | `ibus_error` | Extra instruction-fetch fault input from the SoC |
| JTAG | `jtag_tck/tms/tdi/tdo/trst_n`, `ndm_reset_o` | Used when `G_DEBUG` |
| Simulation/status | `pc_out`, `instr_out`, `halted`, `dbg_gpr_addr/data` | Testbench observation; `halted` follows the simulation-halt CSR |

## Generics

| Generic | Default | Effect |
|---|---|---|
| `G_RESET_PC` | `x"80000000"` | First fetch address |
| `G_RVC` | false | C extension: halfword fetch alignment, `rvc_expand`, IALIGN=16 |
| `G_FPU` | false | F extension: FP register file, `fpu`, `fflags`/`frm`/`fcsr`, `mstatus.FS` |
| `G_ATOMICS` | false | A extension: LR/SC and AMO decode, AMO FSM, reservation |
| `G_CLIC` | false | CLIC CSRs, `mtvec` mode 3, SHV vector fetch |
| `G_CLIC_INTERRUPTS` | 32 | Not used inside the core (the SoC sizes the `clic` entity) |
| `G_PMP_ENTRIES` | 0 | PMP entries, 0-16 |
| `G_PREFETCH` | false | Instruction prefetch buffer |
| `G_DEBUG` | false | JTAG DTM, debug module, debug CSRs, debug FSM |
| `G_TRIGGERS` | 0 | Trigger count (0, 2 or 4); see Debug for the effect without `G_DEBUG` |
| `G_BUS_TIMEOUT` | 0 | Cycles before an unanswered bus transaction faults; 0 = no counter |

`misa` reflects the generics (I and M always; A, C, F as configured).

## Profiles

`rtl/profiles.toml` names fixed generic sets; it is the single source for
the product line. `tools/quartz_profile.py` turns a profile into the
`-march` string for the assembler, GHDL `-g` flags for the difftest
harness, the subset of `tests/testdata.toml` tests whose `requires` list
the profile satisfies (plus the `tests/isa/c_*.S` tests when the profile
has C), and a generated synthesis wrapper
(`quartz_ecp5_profile_top`) that hardcodes the generics, because the
GHDL-yosys flow cannot override generics.

| Profile | `-march` | RVC | FPU | Atomics | CLIC | PMP | Prefetch | Triggers |
|---|---|---|---|---|---|---|---|---|
| Q100 | `rv32im_zicsr` | - | - | - | - | 0 | - | 0 |
| Q300 | `rv32imc_zicsr` | yes | - | - | 16 IRQs | 4 | yes | 2 |
| Q500 | `rv32imafc_zicsr` | yes | yes | yes | 16 IRQs | 4 | yes | 2 |

Generics a profile omits take the default of the instantiating top, not
of `quartz_cpu_top`: Q100 and Q300 omit `G_ATOMICS`, which defaults to true
in both `sim/tb_cpu.vhd` and `quartz_ecp5_top`, so their builds include A
despite the table (see BUGS.md). Profiles do not set `G_DEBUG` or
`G_BUS_TIMEOUT`; the ECP5 top hardwires
`G_DEBUG => false` and defaults `G_BUS_TIMEOUT` to 1024. `QUARTZ_PROFILE`
(default `q500`) selects the profile for FPGA builds.

## Pipeline

Five stages, each separated by a record register (`if_id_t`, `id_ex_t`,
`ex_mem_t`, `mem_wb_t` in `quartz_isa_pkg.vhd`) with reset, flush and
stall inputs:

| Stage | Work |
|---|---|
| IF | PC register, ibus address, RVC alignment and expansion; GPR/FPR read addresses come from the fetched instruction |
| ID | Decode, immediate generation, hazard detection, register-file read data, CSR read, JAL redirect, early exceptions |
| EX | Forwarding, ALU, branch/JALR resolution, CSR write data, MUL/DIV/FPU |
| MEM | Data bus access, load alignment, store byte enables, PMP data check, misalign and access faults |
| WB | GPR/FPR write, trap and interrupt entry, `minstret` commit |

### Stalls and flushes

Two stall levels exist. `pipeline_stall` freezes the whole pipeline: data
bus wait, MUL/DIV/FPU busy, AMO write phase, SHV vector fetch, WFI, debug
halt and the simulation halt. `front_stall` adds the front-end causes
(load-use and FP hazards, CSR hazard, RVC straddle after a redirect,
instruction-bus or prefetch miss) and freezes only IF, IF/ID and ID/EX; EX/MEM keeps
advancing. A flag (`id_ex_consumed`) squashes the duplicate that would
otherwise re-execute from a held ID/EX register, and keeps a held CSR
instruction from writing twice.

After reset a counter keeps `pipeline_valid` low for five cycles while the
pipeline fills. Per-stage valid bits stop interrupts from being taken on
bubbles.

### Control flow

The front end always fetches sequentially (no prediction).

| Event | Resolved in | Taken penalty | Flushes |
|---|---|---|---|
| JAL | ID (`jal_in_id`, `if_id.pc + imm`) | 1 cycle | IF |
| Conditional branch | EX | 2 cycles | IF, ID |
| JALR | EX | 2 cycles | IF, ID |
| Trap, MRET, debug halt/resume | WB / EX / debug FSM | - | IF/ID, ID/EX, EX/MEM, MEM/WB |
| SHV redirect | after the vector fetch | - | IF/ID |

Redirect priority: debug resume, SHV target, trap, MRET, EX branch/JALR,
JAL in ID. Not-taken branches cost nothing. Without RVC, a taken branch,
JAL or JALR to a target with bit 1 set raises an instruction-misaligned
exception (the JAL-in-ID shortcut is suppressed and EX reports it).

### Register files and forwarding

The GPR file (`regfile.vhd`, 32x32, 2R/1W, x0 hardwired) and the FP file
(`fp_regfile.vhd`, 32x32, 3R/1W, f0 writable) both read synchronously,
which matches block-RAM inference: the read address comes from the IF
stage so the data is ready in ID. During a front-end stall the address
switches to the IF/ID instruction so writes that land during the stall
are re-read. Both files are write-first.

GPR operands are forwarded in two places:

- ID: the current WB write and the previous cycle's WB write override the
  register-file output.
- EX: from EX/MEM (ALU result) and MEM/WB (final write data, including
  load and AMO results), EX/MEM first.

A load followed by a dependent instruction stalls one cycle (bubble into
EX). There is no FP forwarding: an FP instruction in ID stalls while any of
EX, MEM or WB will write one of its FP sources, and while the FPU is busy.
A CSR instruction in ID stalls while EX holds a CSR instruction to the
same address, because CSRs are read in ID (registered at the ID/EX
boundary) and written in EX.

## Decoder

`decode.vhd` is a single combinational decoder over the 32-bit (expanded)
instruction. It drives the ALU op, MUL/DIV/FPU/AMO selects, memory
controls, branch/jump flags, CSR op and address, the system-instruction
flags and `illegal_instr`. Undefined funct3/funct7 combinations, A or F
opcodes when the extension is absent, and F opcodes while `mstatus.FS` is
Off decode as illegal. FENCE (any funct3, so also FENCE.I) is a no-op. WFI
is decoded as its own flag. CSR addresses are not checked: accesses to
unimplemented CSRs read zero and writes are ignored; only the debug CSRs
`0x7B0`-`0x7B3` outside debug mode (with `G_DEBUG`) are illegal.

With `G_RVC`, `rvc_expand.vhd` expands 16-bit instructions in IF. It
covers the RV32C integer subset (quadrants 0-2: C.ADDI4SPN, C.LW, C.SW,
C.ADDI/NOP, C.JAL, C.LI, C.LUI, C.ADDI16SP, C.SRLI/SRAI/ANDI, C.SUB/XOR/
OR/AND, C.J, C.BEQZ/BNEZ, C.SLLI, C.LWSP, C.SWSP, C.JR, C.MV, C.JALR,
C.ADD, C.EBREAK). Reserved encodings expand to zero, which decodes as
illegal. The fetch unit keeps a 16-bit residual buffer, so sequential
32-bit instructions that straddle a word boundary need no extra cycle; only
a redirect to a halfword-aligned 32-bit instruction costs one extra fetch
cycle.
`mepc`, `dpc` and branch targets are then halfword aligned.

## Execution units

| Unit | File | Implementation | Latency |
|---|---|---|---|
| ALU | `alu.vhd` | Add/sub, logic, compare, shifts, LUI/AUIPC, link address (PC+2 or PC+4); flags feed branch evaluation | Combinational |
| Multiplier | `mul.vhd` | Operands registered as signed 33-bit, one `signed(33) x signed(33)` product for MUL/MULH/MULHSU/MULHU (DSP inference) | 1 stall cycle |
| Divider | `div.vhd` | Restoring, one quotient bit per cycle; the dividend is pre-shifted by its leading-zero count, so a normal division takes 32 - clz(\|dividend\|) iterations; divide by zero, signed overflow and zero dividend finish in the setup cycle | 2 to 34 cycles |
| FPU | `fpu.vhd` | IEEE 754 single precision, multi-cycle FSM: add/sub, multiply (one 25x25 product), restoring divide and square root (25 iterations), fused multiply-add, sign injection, min/max, compare, classify, int/float conversion; all five rounding modes; subnormal inputs and results flush to zero; canonical NaN `0x7FC00000` | Multi-cycle |

MUL, DIV and FPU start from EX and stall the pipeline while busy. Their
results share one mux into EX/MEM. FPU results bound for a GPR (compare,
classify, FCVT.W[U].S, FMV.X.W) use that path; results bound for an FPR
travel in a separate `fp_result` field to WB. FMV.W.X bypasses the FPU.
FSW takes its store data from the FP register file. The instruction's
rounding mode is used unless it is dynamic (`111`), in which case `frm`
applies. Exception flags OR into `fflags` when an FP operation completes;
any FP register write or flag update sets `mstatus.FS` to Dirty.

### Atomics

With `G_ATOMICS`, the reservation is one address register plus a valid
bit. LR.W is a normal load that sets the reservation. SC.W succeeds when
the reservation is valid for the same word: the AMO FSM issues the store
and writes 0 to rd; otherwise rd gets 1 and nothing is stored. Any SC,
any trap, a normal store to the reserved word or `ext_inv_valid` for that
word clears the reservation; the read-modify-write AMOs clear it too. The nine AMOs (SWAP, ADD, XOR, AND, OR, MIN,
MAX, MINU, MAXU) load through the normal path; once the AMO leaves MEM the
FSM computes the new value and issues the write while holding
`bus_lock_hold` and stalling the pipeline. rd receives the old memory
value. A misaligned SC raises store-misaligned in EX.

## Memory interface

Both buses use `axil_master.vhd`, a single-outstanding-transaction bridge
from a stall-based request port to AXI4-Lite. It skips the address state
when the slave is ready, passes read data through combinationally on the
response cycle, and reports a non-OKAY response as `error`. With
`G_BUS_TIMEOUT > 0`, a down-counter returns the master to idle with an
error after that many cycles without a response. The instruction master
is instantiated read-only and requests continuously.

On the data side, MEM generates byte enables and aligns loads with sign or
zero extension. FLW/FSW currently ignore their offset (see BUGS.md). Misaligned halfword and word accesses trap (no hardware
split). A PMP data fault or bus error becomes a load or store access
fault, and the store is suppressed. The data-bus request is multiplexed
with priority SHV vector fetch, then AMO FSM, then the MEM stage.

`G_PREFETCH` inserts `prefetch.vhd` between fetch and the ibus master:
a one-entry buffer plus one speculative request. While it serves an
instruction it issues `PC + 4` to the bus; a flush invalidates the buffer
and stale responses. Without the prefetcher, a redirect during an
in-flight fetch sets a discard flag so the stale response is dropped.

Outside the core, `bus_decode.vhd` is a 1:N AXI4-Lite demultiplexer with
`(addr and mask) = base` matching, a registered address decode (one extra
cycle) and an internal DECERR response for unmapped addresses. The
reference SoCs (`sim/tb_cpu.vhd`, `fpga/ecp5/quartz_ecp5_top.vhd`) map:

| Address | Slave |
|---|---|
| `0x80000000` | RAM / boot ROM (reset vector) |
| `0x02000000` | CLINT (via `axil_to_regbus`) |
| `0x02010000` | CLIC (via `axil_to_regbus`) |
| `0xA0000000` | GPIO output register (ECP5 top) |
| `0xF0000000` | Hang slave for the bus-timeout test (ECP5 top) |

## CSRs and privilege

The hart runs in M-mode permanently: `mstatus.MPP` reads as 3, and MRET
restores `MIE` from `MPIE` and sets `MPIE`. Implemented CSRs:

| Group | CSRs | Notes |
|---|---|---|
| Machine status | `mstatus`, `misa`, `mie`, `mip`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval` | `mstatus` writable bits: MIE, MPIE, and FS with `G_FPU` (SD derived); `misa` read-only; `mip` reflects the interrupt pins; `mie`/`mip` read as zero in CLIC mode |
| Counters | `mcycle[h]`, `minstret[h]`, `mcountinhibit` | 64-bit, writable; `mcountinhibit` CY and IR bits only |
| ID | `mvendorid`, `marchid`, `mimpid`, `mhartid` | All read zero |
| PMP | `pmpcfg0-3`, `pmpaddr0-15` | Entries above `G_PMP_ENTRIES` read zero |
| FP | `fflags`, `frm`, `fcsr` | With `G_FPU`; writes set FS Dirty |
| CLIC | `mtvt` (0x307), `mnxti` (0x345), `mintthresh` (0x347), `mscratchcswl` (0x349), `mintstatus` (0xFB1) | With `G_CLIC`; `mtvt` 64-byte aligned |
| Debug | `dcsr`, `dpc`, `dscratch0`, `tselect`, `tdata1-3` | With `G_DEBUG` / `G_TRIGGERS` |
| Vendor | `0x7C0` | Any write sets the simulation-halt flag (tests end with `csrw 0x7C0, zero`) |

`mtvec` modes: 0 direct, 1 vectored (interrupts to `base + 4*cause`,
exceptions to `base`), and with `G_CLIC` mode 3 (CLIC). `mepc` and `dpc`
clear bit 0 and, without RVC, bit 1.

## Traps and interrupts

Exceptions travel down the pipeline in each record's `exc` field and are
taken when the instruction reaches WB:

| Stage | Exceptions (in priority order) |
|---|---|
| IF | Instruction access fault (ibus error, `ibus_error` input, PMP execute fault) |
| ID | Illegal instruction, breakpoint (EBREAK unless `dcsr.ebreakm`), ECALL |
| EX | Instruction misaligned (taken branch/JAL/JALR target, no RVC), SC store-misaligned |
| MEM | Load/store misaligned, then load/store access fault (bus error, PMP) |

An older stage's exception wins over a younger stage's. On trap entry the
CSR block saves `mepc` (the faulting PC for exceptions; the next PC,
PC+2 or PC+4, for interrupts), `mcause`, `mtval` (target address for
instruction misaligned, data address for load/store misaligned or access
faults, else zero) and moves MIE to MPIE. The faulting instruction does
not write back; for an interrupt, the instruction in WB retires. EX/MEM
and MEM/WB are flushed, and the vectored target (`mtvec` base plus
4*cause) is pre-registered to keep the adder off the redirect path. MRET
executes in EX.

Without CLIC mode, interrupts come from the `meip_in`, `msip_in` and
`mtip_in` pins, gated by `mie` and `mstatus.MIE`, with priority external,
software, timer.

### CLIC

`clic.vhd` implements the M-mode subset of the RISC-V CLIC draft v0.9 as a
bus slave: `cliccfg` (nlbits), `clicinfo`, and per interrupt
`clicintip`, `clicintie`, `clicintattr` (SHV, trigger: level or edge,
positive or negative) and `clicintctl` (`G_CLICINTCTLBITS` implemented
bits, the rest read as 1). Level-triggered pending bits follow the source
combinationally; edge-triggered bits are set on the edge and cleared by
software. Effective levels and the threshold `max(mil, mintthresh)` are
registered, then a 5-level binary tree picks the highest level, then
highest `clicintctl`, then lowest ID. The tree is padded to 32 entries, so
the ID field is 5 bits. `irq_valid` is gated by `mstatus.MIE`; `irq_wake`
is not.

In CLIC mode (`mtvec[1:0] = 11`) the core:

- takes the CLIC winner as the pending interrupt;
- writes the extended `mcause` (interrupt bit, MPP, MPIE in bit 27,
  previous level `mpil` in bits 23:16, ID in the exception code) and sets
  `mil` to the new level; MRET restores `mil` and MIE from `mcause`;
- for an SHV interrupt, stalls, reads the handler address from
  `mtvt + 4*id` over the data bus and redirects there; non-SHV interrupts
  go to the `mtvec` base;
- supports `mnxti` (read returns `mtvt + 4*id` of a qualifying interrupt;
  a write claims it, updating `mcause` and `mil`), `mintthresh` and
  `mscratchcswl` for preemption and tail-chaining handlers.

### CLINT and WFI

`clint.vhd` provides `mtime` (incremented every clock, split into two
32-bit halves with a registered carry, read-only) and a byte-writable
`mtimecmp` (reset to all ones) at the standard offsets `0xBFF8` and
`0x4000`. The comparison is registered in stages, so `mtip` follows a
compare match after a short delay. The reference SoCs feed `mtip` to the
core's `mtip_in` and to CLIC source 7.

WFI sets a flag that stalls the pipeline until `interrupt_pending` (which
requires `mstatus.MIE`) or, with `G_CLIC`, the MIE-independent CLIC wake
signal. It does not gate clocks.

`irq_sync.vhd` is a parameterized multi-flop synchronizer for
asynchronous interrupt inputs. Neither the core nor the reference SoCs
instantiate it.

## PMP

The CSR block stores `pmpcfg`/`pmpaddr` and re-decodes every entry each
cycle into a registered `[lower, upper)` word-address range (TOR, NA4,
NAPOT), so the checker only compares. `pmp.vhd` has two combinational
ports: instruction (the fetch address, execute permission) and data (the
MEM address, read or write). The lowest-numbered matching entry decides;
since the hart is always in M-mode, only locked entries enforce R/W/X, and
an unmatched address is allowed. WARL rules: locked entries ignore writes,
the `pmpaddr` below a locked TOR entry is locked too, W without R is
cleared and bits 6:5 read zero.

## Debug

With `G_DEBUG`, the core contains the RISC-V Debug Spec 0.13.2 transport
and module:

- `dtm.vhd`: IEEE 1149.1 TAP (5-bit IR: IDCODE `0x10E31913`, DTMCS, DMI,
  BYPASS) with a toggle req/ack handshake from the TCK domain to `clk`.
- `dm.vhd`: single-hart debug module (`data0`, `dmcontrol`, `dmstatus`,
  `hartinfo`, `abstractcs`, `command`, `abstractauto`, `haltsum0`). The
  only abstract command is 32-bit Access Register for GPRs
  (`0x1000-0x101F`) and CSRs. There is no program buffer and no system bus
  access. It drives halt/resume requests, `havereset` and `ndmreset`.
- A debug FSM in `cpu_top.vhd` (running, halting, halted, resuming). Halt
  causes, in priority: single step (one commit after resume with
  `dcsr.step`), trigger, EBREAK with `dcsr.ebreakm`, halt request. Entry
  saves `dpc` and `dcsr.cause`, flushes and drains for four cycles; while
  halted the DM borrows the GPR read/write port and a private CSR port.
  Resume redirects to `dpc`.
- `triggers.vhd`: 0, 2 or 4 type-2 (mcontrol) address-match triggers on
  execute (PC in EX), load or store (address in MEM), M-mode only. The
  action field accepts 0 and 1, but only action 1 (enter debug mode) has an
  effect. Without `G_DEBUG` the trigger CSRs exist but nothing acts on a
  hit.

## Clocking and reset

The core is fully synchronous to `clk` with a synchronous active-high
reset; only the DTM's TAP logic runs on `jtag_tck`. Signals also carry
initial values, which FPGA flows use and ASIC flows would not. The
ECP5 top derives 24 MHz from the board's 12 MHz with a PLL wrapper
(`fpga/ecp5/quartz_pll_top.v`, added by the synthesis script) and holds
reset through a synchronizer and counter after PLL lock.

## Verification

- Unit tests: one VUnit testbench per block in `tests/vunit/` (ALU, AMO,
  AXI master, bus decode, CLIC, CLINT, CSR, decode, divider, execute,
  fetch, FP register file, FPU, hazard, pipeline registers, immgen,
  irq_sync, memory, multiplier, PMP, prefetch, register file, writeback).
  Debug-subsystem testbenches are in `sim/` (`tb_dtm`, `tb_dm`,
  `tb_triggers`, `tb_jtag`).
- Difftests: `tests/isa/*.S` programs, mostly generated from
  `tests/testdata.toml` by `tools/gen_quartz_tests.py`, are assembled by
  `tools/asm2hex.py` and run both on `tb_cpu_quartz` (GHDL) and on
  `qemu-system-riscv32`; `tools/difftest/harness.py` compares the final
  integer registers. `make check` (after lint, a metavalue gate and the
  unit tests) runs the base suite with the `tb_cpu_quartz` defaults (RVC,
  FPU, atomics, CLIC with 32 sources, 4 PMP entries, prefetch; no debug,
  no triggers), then the Q100 and Q300 profiles with their `-march` and
  `-g` overrides. Final state is compared only through GPRs, so FP results are
  moved to integer registers by the tests.
- FPGA: `tools/gen_quartz_megatest.py` links the ISA suite into one
  firmware image for the ECP5-5G EVN board (`make quartz-megatest`);
  `fpga/ecp5/` also has per-area test programs (`quartz_fpga_test_*.S`)
  and diagnostics for the CLIC, timer and bus timeout.


On a fresh checkout, run `make gen-tests-quartz` as a separate
invocation before `make check` to include generated tests in the
initial Makefile file list. Run `make debug-tests-quartz` for the debug
benches, as done in CI. See [CPU top](rtl/cpu_top.vhd),
[profiles](rtl/profiles.toml) and [source order](sources.mk).
