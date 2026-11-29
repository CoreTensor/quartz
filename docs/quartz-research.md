<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Quartz RV32IMACF — Professional MCU Feature Research

## Current State

- 5-stage in-order pipeline (IF/ID/EX/MEM/WB), RV32IMACF, M-mode only
- PMP (0-16 entries, TOR/NA4/NAPOT, L-bit locking, dual-port I/D check)
- CLIC (16 sources, per-interrupt level/priority/trigger, SHV, preemption, mnxti tail-chaining)
- CLINT (mtime/mtimecmp/mtip), timer interrupt routed to CLIC slot 7
- Vectored mtvec (MODE=0 direct, MODE=1 vectored, MODE=3 CLIC), mcountinhibit
- CSRs: mstatus, mtvec, mtvt, mepc, mcause (extended CLIC format), mtval, mintthresh, mintstatus, mscratch, mcycle/minstret, mhartid, pmpcfg/pmpaddr, vendor IDs
- WFI stall (pipeline stall until interrupt pending, no clock gating)
- Instruction prefetch buffer (optional, 2-entry FIFO)
- AXI4-Lite CPU bus (ibus + dbus masters, bus_decode 1:N demux, axil_to_regbus peripheral bridge, bus timeout watchdog)
- Debug Module (JTAG): DTM, DM, triggers (0-4 mcontrol6 breakpoints), dcsr/dpc/dscratch0
- RVC (C extension): full RV32C decode/expand, halfword-aligned fetch with residual buffer
- RV32F FPU (single-precision): all 26 F instructions, IEEE 754 rounding, FP regfile, mstatus.FS, fcsr/fflags/frm
- RV32A Atomics: LR.W, SC.W, 9 RMW AMOs (AMOSWAP/ADD/XOR/AND/OR/MIN/MAX/MINU/MAXU), behind G_ATOMICS generic
- Fast integer divider: CLZ early termination (2 best / ~12 avg / 33 worst cycles)
- FPGA-proven on ECP5 at 24 MHz (Fmax ~36 MHz), 144-test megatest FPGA validated
- Path: `rtl/` (this repository)

## Cortex-M Gap Analysis Summary

| Feature | Priority | Effort | Status |
|---|---|---|---|
| ~~CLIC (replaces PLIC)~~ | ~~Critical~~ | ~~High~~ | **DONE** — FPGA validated |
| ~~RV32A Atomics~~ | ~~High~~ | ~~Medium~~ | **DONE** — FPGA validated |
| ~~Fast divider (CLZ early termination)~~ | ~~High~~ | ~~Medium~~ | **DONE** — FPGA validated |
| Branch prediction | Medium | Medium | Designed (Feature 4) |
| ~~RV32F FPU (single-precision)~~ | ~~Medium~~ | ~~High~~ | **DONE** |
| Low-power modes | Medium | Medium | Designed (Feature 7) |
| ~~AXI4-Lite CPU bus + bus decode~~ | ~~High~~ | ~~Medium~~ | **DONE** — FPGA validated |
| Zbb bit manipulation | Medium | Low-Medium | Not started |
| ~~Bus timeout watchdog~~ | ~~Medium~~ | ~~Low~~ | **DONE** — FPGA validated |

---

## Feature 4: Branch Prediction

### 4.1 Current Penalty Analysis

The Quartz pipeline resolves control flow at three points:

| Instruction | Resolution Stage | Penalty (cycles) | Mechanism |
|---|---|---|---|
| Conditional branch (BEQ/BNE/BLT/BGE/BLTU/BGEU) | EX | 2 | `branch_taken` + `pc_branch` in `execute.vhd`; flush IF/ID + ID/EX |
| JAL | ID | 1 | `jal_in_id` early redirect in `cpu_top.vhd`; flush IF only |
| JALR | EX | 2 | `is_jalr` + `pc_branch` in `execute.vhd`; flush IF/ID + ID/EX |

Current behavior is **always-predict-not-taken**: the fetch unit (line 55 of `fetch.vhd`)
always advances `pc_reg <= pc_reg + 4`. Taken branches/JALR pay a 2-cycle bubble;
not-taken branches pay 0 cycles.

**Typical branch frequency in embedded code:**
- Conditional branches: 15-20% of instructions
- JAL/JALR (calls+returns): 5-8% of instructions
- Total control flow: 20-28%

**IPC impact of current design (no prediction):**
Assume 20% branches, 50% taken rate, 5% JAL, 3% JALR:
- Branch penalty: `0.20 * 0.50 * 2 = 0.20` CPI contribution
- JAL penalty: `0.05 * 1 = 0.05` CPI contribution
- JALR penalty: `0.03 * 2 = 0.06` CPI contribution
- Baseline CPI (no stalls): 1.0
- **Effective CPI: ~1.31** (IPC = 0.76)

With tight loops (higher taken rate ~70%):
- Branch penalty: `0.25 * 0.70 * 2 = 0.35`
- **Effective CPI: ~1.46** (IPC = 0.68)

### 4.2 Static Prediction Schemes

#### Always Not-Taken (current)
- Prediction: never redirect speculatively; fetch PC+4
- Accuracy: ~50% for conditional branches (workload-dependent)
- Cost: zero (already implemented)
- Penalty: 2 cycles per misprediction (taken branch)

#### Always Taken
- Prediction: always redirect to branch target
- Requires: computing branch target in IF or ID stage
- Accuracy: ~50-60% (better for loop-heavy code, worse for if/else)
- Problem: target address not available until ID (need PC+immediate computation)
- Would convert branch penalty from 2 cycles (wrong) to 1 cycle (always redirect in ID)

#### Backward-Taken, Forward-Not-Taken (BTFNT)
- Prediction: if branch offset < 0 (backward), predict taken; else not-taken
- Rationale: backward branches are loop exits (usually taken); forward branches are
  if/else or error checks (often not-taken)
- Detection: `imm(31)` = sign bit of B-immediate; '1' = backward, '0' = forward
- Accuracy: **65-75%** on embedded workloads (most branches are loops)
- Cost: 1 comparator (already free — just check immediate sign bit)
- Implementation: check `imm(31)` in ID stage, redirect if backward

**BTFNT in Quartz specifically:**
The B-immediate sign bit is `instr(31)` (instruction bit 31), available immediately
in the IF/ID register. BTFNT prediction can happen in ID at the same time as decode,
with the target `PC + imm` computed from the existing `pc_target_id` adder (currently
used only for JAL). For backward-predicted-taken branches, redirect in ID → **1-cycle
penalty on mispredict** (down from 2). Forward-not-taken uses current behavior (0 cycles
if correct, 2 if wrong).

#### Compiler Hints
- RISC-V reserved funct3 encodings could carry hint bits (not standardized)
- GCC `__builtin_expect()` / `likely()`/`unlikely()` reorder basic blocks but
  do not emit prediction hints in RV32I encoding
- Not practical for Quartz without toolchain changes

#### Static Prediction Summary

| Scheme | Accuracy | Avg penalty/branch | HW cost |
|---|---|---|---|
| Not-taken (current) | ~50% | 1.0 cycles | 0 |
| Always-taken (ID) | ~55% | 0.45 cycles | Adder reuse |
| BTFNT (ID) | ~70% | 0.40 cycles | ~10 LUTs |
| Compiler hints | ~75% | 0.35 cycles | Toolchain changes |

### 4.3 Dynamic Prediction: Bimodal (1-bit / 2-bit Saturating Counters)

#### Branch History Table (BHT)

Indexed by low-order PC bits (ignoring bits [1:0] since instructions are 4-byte aligned).
Each entry holds a counter that tracks past branch behavior at that PC.

**1-bit counter:** Predicts the same direction as last time. Accuracy ~80-85%.
Problem: ping-pongs on loop exits (wrong twice per loop: entry + exit).

**2-bit saturating counter:** Four states:
```
  00 = strongly not-taken
  01 = weakly not-taken
  10 = weakly taken
  11 = strongly taken
```
Update: increment on taken, decrement on not-taken, saturate at 00/11.
Predict: MSB of counter (bit 1). Accuracy: **85-92%**.
Advantage over 1-bit: tolerates one-off deviations (loop exit only mispredicts once).

#### Size Tradeoffs

| Entries | Index bits | Storage | Aliasing | Expected accuracy |
|---|---|---|---|---|
| 64 | PC[7:2] | 128 bits (2b counters) | High | 82-85% |
| 128 | PC[8:2] | 256 bits | Moderate | 85-88% |
| 256 | PC[9:2] | 512 bits | Low | 87-90% |
| 512 | PC[10:2] | 1024 bits | Very low | 88-92% |

For MCU workloads with small code footprints (4-16 KB), 128-256 entries are
sufficient. Larger tables waste area on aliasing that rarely occurs.

#### ECP5 BRAM Fit Analysis

ECP5 DP16KD: 16384 bits configurable as:
- 16K x 1, 8K x 2, 4K x 4, 2K x 9, 1K x 18, 512 x 36

A 256-entry x 2-bit BHT = 512 bits total. This is far too small for a DP16KD
(wastes 97% of the BRAM). **Use LUT-based distributed RAM instead.**
A 256 x 2-bit table consumes ~16 LUT4s on ECP5 using distributed RAM inference
(VHDL `signal` array with sync write, async read).

For BRAM-based BHT: would need 512+ entries at 9+ bits wide to justify a DP16KD.
Not practical for a simple bimodal predictor. **Conclusion: BHT should be LUT-based.**

#### BHT Pipeline Integration

BHT read must happen in IF to have prediction available before ID:
- **IF stage**: index BHT with `pc_reg[9:2]`, get 2-bit counter → predict taken/not-taken
- **EX stage**: branch resolves → update BHT counter at the branch's PC index

This requires the BHT to be **dual-ported**: read in IF, write in EX.
A simple VHDL signal array with two process blocks (one async read, one clocked write)
works on ECP5 without BRAM, since the table is small.

### 4.4 Branch Target Buffer (BTB)

The BHT predicts direction (taken/not-taken) but not the target address. Without
a target, the pipeline cannot redirect in IF even if it predicts taken — it must wait
until ID to compute `PC + imm`. The BTB caches the target address of previously-taken
branches.

#### Structure

Each BTB entry contains:
```
  valid  : 1 bit
  tag    : N bits (upper PC bits for match verification)
  target : 32 bits (branch target address)
```

Indexed by low-order PC bits, tagged with upper bits to detect aliasing.

#### Size Analysis

| Entries | Tag bits | Entry width | Total bits | Implementation |
|---|---|---|---|---|
| 16 | 24 | 57 | 912 | LUT-based |
| 32 | 23 | 56 | 1792 | LUT-based or 1 DP16KD |
| 64 | 22 | 55 | 3520 | 1 DP16KD |

For MCU class: 32 entries is the sweet spot. Covers the inner loops and frequently
called functions. 64 entries adds marginal benefit for small code footprints.

#### BTB Operation

1. **IF stage**: index BTB with `pc_reg`, compare tag.
   - Hit + BHT predicts taken → redirect PC to `btb_target` (0-cycle branch if correct)
   - Hit + BHT predicts not-taken → ignore BTB, fetch PC+4
   - Miss → fetch PC+4 (equivalent to predict-not-taken)

2. **EX stage**: on taken branch, allocate/update BTB entry with target address.
   On not-taken branch with BTB hit, optionally invalidate entry (saves power).

#### ECP5 Implementation

A 32-entry BTB with 23-bit tag + 32-bit target + 1-bit valid = 56 bits/entry,
1792 bits total. This fits in LUT-based distributed RAM (~112 LUT4s). Alternatively,
it fits in a single DP16KD configured as 512x36 (using 32 of 512 entries), but this
wastes BRAM capacity. **Recommendation: LUT-based for 32 entries, BRAM for 64+.**

A critical timing consideration: BTB read is in the IF stage critical path.
The lookup must complete within one clock cycle: index → tag compare → target mux.
At 24 MHz (41.7 ns period) this is easily achievable even with LUT-based storage.

#### 0-Cycle Branch Optimization

With BTB + BHT together:
- Correct prediction of taken branch: **0-cycle penalty** (PC redirected in IF)
- Misprediction (wrong direction): **2-cycle penalty** (flush IF + ID, same as now)
- Misprediction (wrong target): **2-cycle penalty** (detected in EX)

Net improvement: converts most taken branches from 2-cycle penalty to 0-cycle.

### 4.5 Return Address Stack (RAS)

Function returns (JALR x0, x1, offset=0) are highly predictable: the target is
always the address pushed by the matching call (JAL/JALR with rd=x1 or rd=x5).

#### RAS Design

- Small circular stack: 4-8 entries of 32 bits each
- **Push** on function call: `JAL rd` or `JALR rd` where `rd = x1` or `rd = x5`
- **Pop** on function return: `JALR rs1` where `rs1 = x1` or `rs1 = x5` and `rd = x0`
- RISC-V spec defines the call/return detection rules (Table 2.1 in ISA manual):
  - Call: `rd` is link register (x1 or x5)
  - Return: `rs1` is link register, `rd` is not link register (or rd=x0)
  - Call+Return (coroutine): both `rd` and `rs1` are link registers → pop then push

#### Detection in Quartz

Detection happens in ID stage using decoded fields already available:
```
is_call   <= '1' when (jump_d = '1') and (rd_d = 1 or rd_d = 5)
is_return <= '1' when (is_jalr_d = '1') and (rs1_d = 1 or rs1_d = 5)
                      and (rd_d = 0 or rd_d /= rs1_d)
```

On `is_return`: pop RAS, redirect PC to popped value (1-cycle penalty in ID, same as JAL).
On `is_call`: push `PC + 4` onto RAS (link address).

#### Accuracy

Near-perfect for non-recursive call/return pairs: **95-99%** accuracy.
Failure modes: stack overflow (deep call chains > stack depth), longjmp/setjmp,
function pointers stored in registers other than x1/x5.

#### ECP5 Cost

4 entries x 32 bits = 128 bits = 4 flip-flop registers + 2-bit stack pointer + push/pop logic.
**Total: ~20-30 LUTs, ~130 FFs.** Negligible cost, high value.

8 entries doubles FF cost but only matters for deeply recursive code.
**Recommendation: 4 entries for MCU class.** Embedded code rarely recurses deeply.

#### RAS vs Current JALR Handling

Currently, ALL JALR instructions (including returns) resolve in EX with a 2-cycle
penalty. With RAS, function returns resolve in ID with a 1-cycle penalty (and
0-cycle if combined with BTB prediction in IF). This covers ~60-70% of all JALR
instructions in typical embedded code.

### 4.6 Gshare / Tournament Predictors

#### Gshare
XORs global branch history register (GHR) with PC to index the BHT.
Captures correlations between branches (e.g., "if A then ... if B" where
B's outcome depends on A's).

- GHR: N-bit shift register of recent branch outcomes
- Index: `PC[N+1:2] XOR GHR` → BHT lookup
- Accuracy: 90-95% on general-purpose workloads

**Cost for Quartz:**
- N-bit GHR: N flip-flops (trivial)
- Same BHT size but better utilization (fewer aliases for correlated branches)
- Speculative GHR update on prediction, repair on mispredict (adds complexity)
- GHR repair: checkpoint GHR at prediction time, restore on flush

#### Tournament (hybrid)
Two predictors (e.g., bimodal + gshare) with a chooser table.
Meta-predictor selects which predictor to trust per-branch.

**Cost for Quartz:**
- 3 tables instead of 1 (BHT-local, BHT-global, chooser)
- ~3x area of single predictor
- Chooser adds 1 pipeline stage or critical path pressure

#### Assessment: Overkill for MCU

| Predictor | Accuracy | LUTs | FFs | BRAMs | Complexity |
|---|---|---|---|---|---|
| BTFNT | 70% | ~10 | 0 | 0 | Trivial |
| 2-bit bimodal (256) | 88% | ~30 | ~10 | 0 | Low |
| Gshare (256, 8-bit GHR) | 92% | ~40 | ~20 | 0 | Moderate |
| Tournament | 94% | ~100 | ~50 | 0 | High |

The 4% accuracy gain from gshare over bimodal translates to:
- 20% branch frequency x 4% improvement x 2 cycle penalty = **0.016 CPI** savings
- At 24 MHz: 0.016 * 24M = 384K fewer wasted cycles/sec

Not worth the complexity for an MCU. **Bimodal is the right choice for Quartz.**
Gshare could be offered as a generic option for larger configurations.

### 4.7 Pipeline Integration

#### Prediction Timing: IF vs ID

**Option A: Predict in IF (requires BTB)**
- BHT + BTB read indexed by `pc_reg` in IF stage
- Taken prediction with BTB hit → redirect PC immediately (0-cycle taken branch)
- BTB miss + taken prediction → cannot redirect (no target), fall through to ID
- Requires BTB, adds critical path in IF (BTB lookup + tag compare + PC mux)

**Option B: Predict in ID (simpler)**
- BHT read indexed by `if_id.pc` in ID stage
- Target computed from `if_id.pc + imm` (reuse existing `pc_target_id` adder)
- Taken prediction → redirect in ID, 1-cycle penalty (same as current JAL)
- No BTB needed (target computed from instruction)
- Simpler: prediction and target available at same time

**Recommendation for Quartz: Start with ID-stage prediction (Option B).**
Eliminates need for BTB. Reduces taken-branch penalty from 2 to 1 cycle.
BTB can be added later as Option A for 0-cycle taken branches.

#### Misprediction Recovery

Same mechanism as current taken-branch path:
1. EX stage computes actual branch outcome (`branch_taken` in `execute.vhd`)
2. Compare with prediction carried in ID/EX register
3. If mismatch: assert `flush`, redirect PC to correct target

Two mispredict scenarios:
- **Predicted taken, actually not-taken**: redirect to PC+4 of branch instruction
  (carried in ID/EX pipeline register as `id_ex.pc + 4`)
- **Predicted not-taken, actually taken**: redirect to branch target
  (same as current taken-branch path, `pc_branch` from execute)

#### New Pipeline Signals

```vhdl
-- In id_ex_t record (quartz_isa_pkg.vhd):
predicted_taken : std_logic;         -- prediction made in ID
predicted_pc    : word_t;            -- PC+4 of branch (for recovery)

-- In cpu_top.vhd:
signal mispredict      : std_logic;  -- prediction was wrong
signal mispredict_pc   : word_t;     -- correct PC after mispredict
```

#### Mispredict Detection Logic (in cpu_top.vhd)

```vhdl
-- Mispredict: prediction disagrees with actual outcome
mispredict <= id_ex.branch and (id_ex.predicted_taken xor branch_taken);

-- Correct target on mispredict:
mispredict_pc <= std_logic_vector(unsigned(id_ex.pc) + 4)
                 when branch_taken = '0'       -- predicted taken, actually not-taken
                 else pc_branch;               -- predicted not-taken, actually taken
```

#### Modified Flush/Redirect Priority

Current priority: `trap > mret > branch_taken > jalr > jal_in_id`

New priority: `trap > mret > mispredict > jalr > predicted_taken > jal_in_id`

Key change: `branch_taken` in EX is replaced by `mispredict` (only flush when
prediction was wrong). `predicted_taken` in ID provides the speculative redirect
(replaces the current always-not-taken implicit policy).

### 4.8 Recommended Designs for Quartz

#### Option A: BTFNT Static (Minimal Cost)

**Components:** BTFNT logic in ID stage, RAS (4 entries)

| Resource | Cost |
|---|---|
| LUT4 | ~30-40 |
| FFs | ~140 |
| BRAM | 0 |

**Performance:**
- Backward branches (loops): 1-cycle penalty (predict taken in ID)
- Forward branches: 0-cycle if not-taken (correct), 2-cycle if taken (wrong)
- Function returns: 1-cycle penalty (RAS pop in ID)
- Expected accuracy: ~70% branches, ~97% returns
- **Expected CPI: ~1.14** (IPC = 0.88), up from 1.31

**Effort:** Low. ~200 lines of new VHDL, minor modifications to `cpu_top.vhd` and
`fetch.vhd`. No new pipeline registers needed beyond RAS stack.

#### Option B: 2-bit Bimodal + RAS (Best Value)

**Components:** 128-entry 2-bit BHT (LUT-based), RAS (4 entries), ID-stage prediction

| Resource | Cost |
|---|---|
| LUT4 | ~60-80 |
| FFs | ~160 |
| BRAM | 0 |

**Performance:**
- All branches: 1-cycle penalty if predicted taken (correct), 2-cycle if mispredict
- Not-taken correct: 0-cycle
- Function returns: 1-cycle penalty (RAS pop in ID)
- Expected accuracy: ~87% branches, ~97% returns
- **Expected CPI: ~1.08** (IPC = 0.93), up from 1.31

**Effort:** Medium. ~350 lines new VHDL (`quartz_bpu.vhd`), moderate changes to
pipeline control in `cpu_top.vhd`.

#### Option C: Full Dynamic (Maximum Performance)

**Components:** 256-entry 2-bit BHT, 32-entry BTB, RAS (4 entries), IF-stage prediction

| Resource | Cost |
|---|---|
| LUT4 | ~200-250 |
| FFs | ~200 |
| BRAM | 0 (LUT-based) or 1 (BRAM BTB) |

**Performance:**
- Correctly predicted taken: 0-cycle (BTB supplies target in IF)
- Mispredict: 2-cycle (same as now)
- Expected accuracy: ~88% branches, ~97% returns
- **Expected CPI: ~1.04** (IPC = 0.96)

**Effort:** High. ~600 lines new VHDL, significant rework of fetch stage and
pipeline control. BTB tag comparison in IF adds critical path pressure.

#### Recommendation

**Start with Option A (BTFNT + RAS)**, then upgrade to Option B (bimodal BHT)
if profiling shows inadequate prediction accuracy. Option C is only justified
if the application is branch-heavy and every cycle matters.

Option A gives 80% of the IPC benefit for 20% of the implementation effort.
The RAS alone eliminates the majority of JALR penalties, which are the most
expensive control flow events in function-call-heavy embedded code.

### 4.9 Implementation Sketch

#### New file: `rtl/bpu.vhd`

```vhdl
-- Quartz Branch Prediction Unit
-- VHDL-2008
-- Configurable: BTFNT static or 2-bit bimodal dynamic
--
-- Prediction made in ID stage. Resolution in EX stage (update + mispredict).

entity quartz_bpu is
    generic (
        G_DYNAMIC  : boolean := false;   -- false=BTFNT, true=2-bit bimodal
        G_BHT_SIZE : natural := 128;     -- BHT entries (power of 2)
        G_RAS_DEPTH: natural := 4        -- Return address stack depth
    );
    port (
        clk            : in  std_logic;
        rst            : in  std_logic;

        -- ID stage inputs (prediction)
        id_pc          : in  word_t;           -- branch PC
        id_is_branch   : in  std_logic;        -- conditional branch in ID
        id_imm_sign    : in  std_logic;        -- imm[31] = backward if '1'
        id_is_call     : in  std_logic;        -- JAL/JALR with rd=x1|x5
        id_is_return   : in  std_logic;        -- JALR with rs1=x1|x5, rd!=link
        id_link_addr   : in  word_t;           -- PC+4 for call push

        -- ID stage outputs (prediction result)
        predict_taken  : out std_logic;        -- predict this branch as taken
        ras_target     : out word_t;           -- RAS target for returns
        ras_valid      : out std_logic;        -- RAS has valid entry

        -- EX stage inputs (update)
        ex_valid       : in  std_logic;        -- branch in EX is valid
        ex_pc          : in  word_t;           -- branch PC (for BHT index)
        ex_taken       : in  std_logic;        -- actual outcome
        ex_mispredict  : in  std_logic         -- prediction was wrong (for stats)
    );
end entity quartz_bpu;
```

#### Modifications to `cpu_top.vhd`

1. Add generic `G_BRANCH_PREDICT : boolean := false`
2. Instantiate `quartz_bpu` inside `if G_BRANCH_PREDICT generate`
3. Add `predicted_taken` field to `id_ex_t` record
4. Modify PC control priority to include `predicted_taken` and `mispredict`
5. Modify flush logic: replace `branch_taken` with `mispredict` as EX-stage redirect
6. Add `predicted_taken` redirect path in ID (alongside existing `jal_in_id`)

#### Modifications to `fetch.vhd`

Minimal changes: the BPU prediction feeds into the existing `pc_src` / `pc_target`
mux in `cpu_top.vhd`. Fetch stage itself does not need modification for ID-stage
prediction (Option A/B). For IF-stage prediction (Option C), the BTB lookup would
be added to `fetch.vhd`.

#### Modifications to `quartz_isa_pkg.vhd`

Add `predicted_taken : std_logic` to `id_ex_t` record and `ID_EX_INIT`.

### 4.10 Cortex-M Comparison

| ARM Core | Branch Prediction | Pipeline | Clock | Quartz Equivalent |
|---|---|---|---|---|
| Cortex-M0 | None | 3-stage | ~48 MHz | Current Quartz (no prediction) |
| Cortex-M0+ | None (1-cycle branch) | 2-stage | ~48 MHz | N/A (shorter pipeline) |
| Cortex-M3 | Static (speculative fetch) | 3-stage | ~100 MHz | Option A (BTFNT + RAS) |
| Cortex-M4 | Static + micro-BTB | 3-stage | ~168 MHz | Option A/B |
| Cortex-M7 | Dynamic BHT + BTB | 6-stage dual-issue | ~400 MHz | Option C (full dynamic) |
| Cortex-M33 | Static | 3-stage TrustZone | ~100 MHz | Option A (BTFNT + RAS) |
| Cortex-M55 | Dynamic (Helium) | 4-stage + MVE | ~250 MHz | Option B/C |

**Quartz positioning:** With Option A (BTFNT + RAS), Quartz matches Cortex-M3 prediction
capability. This is appropriate for its 5-stage pipeline at 24 MHz. A 5-stage pipeline
with no prediction is worse than Cortex-M0's 3-stage pipeline with no prediction,
because the penalty is proportionally larger (2/5 stages vs 1/3 stages).

The M0+ achieves effective 0-cycle branches by having only a 2-stage pipeline
(fetch+execute) — branches resolve at the end of stage 2 with only 1 wasted fetch.
Quartz cannot match this without reducing pipeline depth, but prediction closes the gap.

**Key insight:** For a 5-stage in-order MCU, static prediction with RAS (Option A)
is the correct design point. Dynamic prediction (Option B) is the natural upgrade
path if workload profiling shows benefit. Full dynamic with BTB (Option C) is only
justified if the clock frequency increases enough that the deeper prediction pipeline
is needed for timing closure.

---

## Additional Quality Items Identified

### Should Fix
- ~~**Division speed**: 34-cycle restoring → consider SRT radix-2 or early termination~~ **DONE** — CLZ early termination (2-18 cycles, FPGA validated)
- ~~**Bus timeout**: no watchdog for hung peripherals. Add a configurable cycle counter that forces bus error after N cycles of no response.~~ **DONE** — G_BUS_TIMEOUT generic in axil_master.vhd, FPGA validated (3-phase megatest: DECERR + read timeout + write timeout)

### Design Notes
- **Reset hygiene**: `fetch.vhd` uses signal initial values (FPGA-only; ASIC needs pure reset path). Already has reset, so functional, but mixed style is a lint warning. Address before ASIC tapeout.
- **Sync regfile reads**: design choice, not a bug. Constrains pipeline but matches BRAM inference.
- ~~**No nested interrupts**: PLIC design is non-preemptive. CLIC (Feature 8) will replace PLIC and provide hardware preemption, tail-chaining, and SHV.~~ **DONE** — CLIC deployed

---

## Implementation Order (Recommended)

See **Implementation Roadmap** at end of document for full phased plan.

1. ~~**Fast divider** — drop-in replacement, low risk~~ **DONE** — CLZ early termination, FPGA validated
2. ~~**RV32A Atomics** — toolchain compatibility~~ **DONE** — FPGA validated
3. ~~**CLIC (replaces PLIC)** — NVIC-class interrupt performance, parameterized scaling~~ **DONE**
4. ~~**AXI4-Lite CPU bus + bus decode** — standard bus, SoC integration~~ **DONE**
5. **Branch prediction** — IPC uplift (designed, not started)
6. ~~**RV32F FPU** — sensor/motor/audio markets~~ **DONE**
7. **Low-power modes** — battery IoT market (designed, not started)

---

---

## Feature 7: Low-Power Modes

### 7.1 Current State

WFI is implemented in `cpu_top.vhd` (lines 795-810). On WFI decode:
- `wfi_active` asserts, feeds `wfi_stall` into `pipeline_stall`
- Pipeline freezes: fetch stalls, pipeline registers hold, no new instructions issue
- Wake condition: `interrupt_pending` goes high (from CSR module priority encoder)
- After wake: `wfi_active` clears, pipeline resumes at WFI+4

What WFI does **not** do today:
- Clock tree continues toggling every flip-flop in the design
- CLINT `mtime` counter continues incrementing (correct behavior)
- CLIC combinational priority encoder re-evaluates every cycle (wasted power)
- Pipeline register enables are gated by `front_stall`/`pipeline_stall`, but clock still reaches all FFs
- No PLL control, no voltage regulator control, no power domain separation

Dynamic power dissipation is proportional to `alpha * C * V^2 * f` where alpha is switching activity. WFI reduces alpha to near-zero for pipeline data paths (frozen values), but clock distribution network and always-toggling logic (counters, synchronizers) still consume significant power.

### 7.2 Sleep Mode Taxonomy

Three tiers, matching ARM Cortex-M conventions (SCB.SCR register):

| Mode | CPU | Peripherals | Clock | PLL | Wake Latency | State |
|---|---|---|---|---|---|---|
| **Sleep (WFI)** | Gated | Running | Gated to CPU | On | 0-1 cycles | Full retention |
| **Deep Sleep** | Gated | Gated | Stopped | Off | ~100 us (PLL relock) | Partial retention |
| **Standby** | Off | Off | Off | Off | ~1 ms (full boot) | Lost (except always-on) |

#### Sleep (WFI) -- Enhanced

Current WFI already stalls the pipeline. Enhancement: gate the CPU clock so toggling stops entirely. Peripherals (CLINT, PLIC, GPIO) keep their clocks. Wake on any enabled interrupt -- latency is 1 cycle (clock re-enable).

On FPGA (ECP5), this means asserting clock-enable=0 on all CPU pipeline registers. On ASIC, this means an ICG (Integrated Clock Gating) cell on the CPU clock tree.

#### Deep Sleep

System clock stopped, PLL disabled. Only an always-on low-frequency oscillator (32.768 kHz RTC or ECP5 OSCG ~2.4 MHz) keeps the wake detection logic running. CPU state (register file, CSRs, pipeline registers) is retained because power remains applied, but all clocked logic is frozen.

Wake sources: RTC alarm, external wake pin (GPIO edge), or PLIC external interrupt. Wake latency dominated by PLL relock time (~50-200 us for ECP5, ~10-100 us for typical ASIC PLLs).

Requires:
- PMU FSM running on always-on clock
- WIC (Wake-up Interrupt Controller) monitoring interrupt lines asynchronously
- SLEEPDEEP control bit in CSR

#### Standby/Shutdown

Power removed from CPU + peripheral domains. Only the always-on domain survives (RTC counter, wake-pin detector, PMU FSM, WIC). All CPU state is lost; wake-up is equivalent to a full reset, optionally with a "wakeup cause" register readable by boot code.

Only meaningful for ASIC (ECP5 cannot selectively power-gate logic blocks). For FPGA, simulate by holding everything in reset and gating all clocks.

### 7.3 Clock Gating Implementation in VHDL-2008

#### ASIC: Latch-Based ICG Cell

The standard integrated clock gating cell avoids glitches by latching the enable on the inactive (low) clock phase:

```vhdl
-- quartz_icg.vhd -- Integrated Clock Gating Cell
-- ASIC: maps to library ICG cell (e.g., TLATNCAX12)
-- FPGA: bypassed; use register CE instead
entity quartz_icg is
    generic (G_FPGA : boolean := false);
    port (
        clk_in  : in  std_logic;
        enable  : in  std_logic;  -- may change only when clk_in='1'
        clk_out : out std_logic
    );
end entity quartz_icg;

architecture rtl of quartz_icg is
    signal en_latched : std_logic := '0';
begin
    g_asic : if not G_FPGA generate
        -- Latch enable on falling edge (transparent when clk='0')
        process(clk_in, enable)
        begin
            if clk_in = '0' then
                en_latched <= enable;
            end if;
        end process;
        clk_out <= clk_in and en_latched;
    end generate;

    g_fpga : if G_FPGA generate
        -- FPGA: pass clock through, gating done via register CE
        clk_out <= clk_in;
    end generate;
end architecture rtl;
```

On ASIC, the synthesis tool replaces this pattern with a library ICG cell (lower area, guaranteed glitch-free). On FPGA, the ICG is bypassed because FPGA routing fabric does not support gated clocks cleanly -- instead, all registers receive the free-running clock and use their dedicated clock-enable (CE) input.

#### ECP5 FPGA: Clock Enable Strategy

ECP5 has no `BUFGCE` equivalent (unlike Xilinx 7-series). Every ECP5 slice register has a dedicated CE input. The approach:

1. Generate a `cpu_clk_en` signal: `'1'` when CPU should be active, `'0'` during WFI/sleep.
2. Route `cpu_clk_en` to the CE input of all CPU pipeline registers, regfile, and CSR registers.
3. Peripheral registers (CLINT, PLIC, GPIO) use a separate `periph_clk_en` -- always `'1'` in Sleep mode, `'0'` in Deep Sleep.

For the current Quartz pipeline, the stall mechanism already gates register updates via `front_stall`/`pipeline_stall`. The enhancement is to also gate:
- The `mcycle` counter (already has `mcountinhibit` bit 0 -- set it on WFI entry)
- The fetch unit (already stalled, but address output still toggles combinational logic)
- The CSR read mux (combinational, but inputs frozen so switching activity is near-zero)

Practically, on ECP5, the power savings from CE-based gating during WFI are modest (clock tree still toggles), but measurable. The real wins come from reducing clock frequency or stopping the PLL.

#### Per-Peripheral Clock Enables

Each peripheral gets its own clock enable, controllable via a PMU register:

```vhdl
signal pmu_clk_en : std_logic_vector(3 downto 0);
-- Bit 0: CPU pipeline
-- Bit 1: CLINT
-- Bit 2: PLIC
-- Bit 3: GPIO
```

During Sleep: bits 1-3 remain `'1'`, bit 0 = `'0'`.
During Deep Sleep: all bits `'0'` except those needed for wake detection.

### 7.4 SLEEPONEXIT Mechanism

After an ISR returns (MRET), if the `SLEEPONEXIT` bit is set, the CPU re-enters sleep immediately without executing any main-loop instructions. This eliminates the overhead of unstacking, fetching the next main-loop instruction, re-executing WFI, and restacking.

#### Implementation

In `cpu_top.vhd`, the MRET handling path (line 816). The check occurs in the WFI process (lines 795-810 of `cpu_top.vhd`):

```vhdl
-- Extended WFI process with SLEEPONEXIT
process(clk)
begin
    if rising_edge(clk) then
        if rst = '1' then
            wfi_active <= '0';
        elsif wfi_active = '1' then
            if interrupt_pending = '1' then
                wfi_active <= '0';
            end if;
        elsif id_ex.wfi = '1' and pipeline_stall = '0' then
            wfi_active <= '1';
        elsif mret_exec = '1' and sleeponexit_bit = '1' then
            wfi_active <= '1';  -- re-enter sleep after ISR
        end if;
    end if;
end process;
```

No pipeline flush needed -- the pipeline is already being flushed by MRET. The `wfi_active` assertion simply prevents new instructions from issuing after the MRET target address is loaded into the PC.

### 7.5 Wake-up Interrupt Controller (WIC)

The WIC is a small, always-on block that monitors interrupt sources when the main clock domain is stopped (Deep Sleep / Standby). It does not replace the PLIC -- it works alongside it.

#### Architecture

```
                    +-----------+
  irq_sources[15:0] -->|           |
                    |    WIC    |--> wic_wakeup (to PMU)
  wake_pin -------->|           |
  rtc_alarm ------->|           |
                    +-----------+
                     clk_always_on
```

The WIC consists of:
- A 2-stage synchronizer per interrupt line (running on always-on clock)
- An enable mask register (set by CPU before entering deep sleep, retained)
- A combinational OR of `(synced_irq AND enable_mask)` producing `wic_wakeup`

```vhdl
entity quartz_wic is
    generic (
        G_NUM_IRQ : positive := 16
    );
    port (
        clk_ao    : in  std_logic;  -- always-on clock (32 kHz or OSCG)
        rst_ao    : in  std_logic;
        -- IRQ inputs (directly from pads, async to clk_ao)
        irq_in    : in  std_logic_vector(G_NUM_IRQ-1 downto 0);
        wake_pin  : in  std_logic;
        rtc_alarm : in  std_logic;
        -- Enable mask (written by CPU before sleep, retained)
        wic_enable : in  std_logic_vector(G_NUM_IRQ-1 downto 0);
        wake_en    : in  std_logic;  -- external wake pin enable
        rtc_en     : in  std_logic;  -- RTC alarm enable
        -- Output
        wic_wakeup : out std_logic   -- to PMU: request power-up
    );
end entity quartz_wic;
```

The WIC reuses the existing `quartz_irq_sync` synchronizer module. Size: ~50 FFs (synchronizers) + ~20 LUTs (mask + OR). Negligible area.

### 7.6 Power Management Unit (PMU)

The PMU is an FSM that orchestrates sleep entry, clock/PLL control, and wake-up sequencing. It runs on the always-on clock domain.

#### State Machine

```
        +---------+     sleep_req      +---------+
        |         |  (SLEEPDEEP=0)     |         |
        |   RUN   +-------------------->  SLEEP  |
        |         |                    |         |
        +----^----+                    +----+----+
             |                              |
             | clk_restore_done             | wic_wakeup
             |                              v
        +----+----+    sleep_req       +----+----+
        |         |  (SLEEPDEEP=1)     |         |
        | WAKING  <----+               | DEEP_SL |
        |         |    |               |         |
        +----^----+    |               +----+----+
             |         |                    ^
             |         |                    |
             |    +----+----+               |
             +----|         |               |
  pll_locked      | PLL_WAIT+---------------+
                  |         | pll_off_done
                  +---------+
```

States:
1. **RUN**: Normal operation. All clocks enabled. Transition to SLEEP on `sleep_req`.
2. **SLEEP**: CPU clock gated (CE=0). Peripherals running. PLL on. Transition back to RUN on `wic_wakeup` or `interrupt_pending`.
3. **DEEP_SLEEP_ENTRY**: Entered when `sleep_req` with `SLEEPDEEP=1`. Stop peripheral clocks, disable PLL. Transition to DEEP_SLEEP when PLL is confirmed off.
4. **DEEP_SLEEP**: All main clocks stopped. Only always-on domain running. Wait for `wic_wakeup`.
5. **PLL_WAIT**: PLL re-enabled, waiting for `pll_locked`. Typically 50-200 us.
6. **WAKING**: PLL locked. Re-enable peripheral clocks, then CPU clock. Hold CPU reset for a few cycles to stabilize. Transition to RUN.

#### VHDL Interface

```vhdl
entity quartz_pmu is
    port (
        -- Always-on clock domain
        clk_ao       : in  std_logic;
        rst_ao       : in  std_logic;

        -- Sleep request from CPU (sync'd to clk_ao)
        sleep_req    : in  std_logic;  -- WFI executed
        sleep_deep   : in  std_logic;  -- SLEEPDEEP bit
        sleep_ack    : out std_logic;  -- PMU accepted, CPU may stop

        -- Wake-up
        wic_wakeup   : in  std_logic;  -- from WIC

        -- Clock/PLL control outputs
        cpu_clk_en   : out std_logic;  -- gate CPU clock (or CE)
        periph_clk_en: out std_logic;  -- gate peripheral clocks
        pll_enable   : out std_logic;  -- PLL power-down pin
        pll_locked   : in  std_logic;  -- PLL lock indicator

        -- CPU reset (hold during wake-up settling)
        cpu_rst_req  : out std_logic;

        -- Voltage regulator control (ASIC only, directly to pad)
        vreg_enable  : out std_logic;

        -- Status
        pmu_state    : out std_logic_vector(2 downto 0)  -- debug visibility
    );
end entity quartz_pmu;
```

The PMU generates `sleep_req` by monitoring the CPU's `wfi_active` signal, cross-domain synchronized into the always-on clock domain. On ECP5, `pll_enable` maps to the PLL's ENCLKOP/ENCLKOS signals or the POWERDOWN input of the EHXPLLL primitive.

#### Wake-Up Sequence (Deep Sleep)

1. WIC detects interrupt, asserts `wic_wakeup`
2. PMU asserts `pll_enable`, enters PLL_WAIT
3. PLL relocks (ECP5: ~100 us, ASIC: ~10-100 us)
4. PMU asserts `periph_clk_en`, then `cpu_clk_en` after 2 always-on-clock cycles
5. PMU asserts `cpu_rst_req` for 4 cycles (stabilize clocks before releasing CPU)
6. CPU resumes execution at WFI+4, interrupt taken normally via PLIC/CSR path

### 7.7 CSR Interface for Power Management

Use a vendor CSR at address `0x7C1` (in the custom read/write range `0x7C0-0x7FF`, adjacent to existing `CSR_SIM_HALT` at `0x7C0`):

```vhdl
constant CSR_PMCR : csr_addr_t := x"7C1";  -- Power Management Control Register
```

#### PMCR Bit Fields

| Bit | Name | R/W | Description |
|-----|------|-----|-------------|
| 0 | SLEEPDEEP | R/W | 0=WFI enters Sleep, 1=WFI enters Deep Sleep |
| 1 | SLEEPONEXIT | R/W | 1=re-enter sleep after ISR return (MRET) |
| 2 | SEVONPEND | R/W | 1=any new pending interrupt generates event (even if masked) |
| 3 | SLP_PERIPH_EN | R/W | 1=keep peripherals running in Sleep (default 1) |
| [7:4] | WAKEUP_CAUSE | RO | Last wake-up source (0=interrupt, 1=wake pin, 2=RTC, 3=reset) |
| [15:8] | WIC_ENABLE | R/W | Per-source wake enable mask (low 8 bits; extend as needed) |
| 31 | SLEEP_STATUS | RO | 1=PMU is in a sleep state (debug use) |

Alternatively, split into two CSRs if the single register becomes overloaded:
- `0x7C1` (PMCR): control bits (SLEEPDEEP, SLEEPONEXIT, SEVONPEND)
- `0x7C2` (PMSR): status + wake enable mask

#### Integration with Existing CSR Module

In `csr.vhd`, add:

```vhdl
-- New register
signal pmcr_reg : word_t := x"00000008";  -- default: SLP_PERIPH_EN=1

-- In CSR read process:
when CSR_PMCR => csr_rdata <= pmcr_reg;

-- In CSR write process:
when CSR_PMCR =>
    -- WARL: only defined bits writable
    pmcr_reg(3 downto 0) <= csr_wdata(3 downto 0);
    pmcr_reg(15 downto 8) <= csr_wdata(15 downto 8);

-- Output ports:
sleepdeep   <= pmcr_reg(0);
sleeponexit <= pmcr_reg(1);
sevonpend   <= pmcr_reg(2);
```

#### Software Usage Pattern

```c
// Enter deep sleep with RTC wake
csrw(PMCR, (1 << 0) | (1 << 8));  // SLEEPDEEP=1, WIC_ENABLE bit 0 (RTC)
wfi();                              // CPU halts, PMU enters deep sleep

// Sleep-on-exit pattern (interrupt-driven workload)
csrw(PMCR, (1 << 1));  // SLEEPONEXIT=1
wfi();                  // enters sleep
// ...ISR runs on each interrupt, CPU sleeps between them automatically
```

### 7.8 RTC (Real-Time Clock) for Deep Sleep Wake

A minimal RTC provides a time reference that survives deep sleep. Runs on 32.768 kHz external crystal or ECP5 OSCG (~2.4 MHz with prescaler).

#### Design

```vhdl
entity quartz_rtc is
    generic (
        G_CLK_FREQ : positive := 32768  -- always-on clock frequency
    );
    port (
        clk_ao    : in  std_logic;
        rst_ao    : in  std_logic;
        -- Bus interface (active only when main domain is up)
        addr      : in  std_logic_vector(3 downto 0);
        rdata     : out std_logic_vector(31 downto 0);
        wdata     : in  std_logic_vector(31 downto 0);
        we        : in  std_logic;
        -- Alarm output (directly to WIC)
        rtc_alarm : out std_logic
    );
end entity quartz_rtc;
```

Register map (4 registers, 16 bytes):

| Offset | Name | Description |
|--------|------|-------------|
| 0x00 | RTC_CNT | 32-bit free-running counter (read-only or writable) |
| 0x04 | RTC_CMP | Alarm compare register |
| 0x08 | RTC_CTRL | Bit 0: alarm enable, Bit 1: alarm flag (W1C) |
| 0x0C | RTC_PRESCALE | Prescaler value (if using faster always-on clock) |

At 32.768 kHz, a 32-bit counter overflows every ~36 hours. For longer periods, add a 48-bit or 64-bit counter with a split-word read (same pattern as CLINT `mtime`).

The alarm fires when `RTC_CNT >= RTC_CMP` and alarm enable is set. This level-sensitive output feeds the WIC directly.

#### Bus Access During Deep Sleep

The RTC registers are in the always-on domain. When the CPU is active, bus accesses cross from the main clock domain to the always-on domain. This requires a simple CDC handshake (req/ack) or, more practically, the RTC registers can be shadowed in the main domain and synchronized periodically. For simplicity, if the always-on clock is slow enough (32 kHz), a 2FF synchronizer on the counter output suffices for reads.

### 7.9 ECP5 FPGA-Specific Considerations

#### What Works on ECP5

| Feature | ECP5 Support | Notes |
|---------|-------------|-------|
| WFI pipeline stall | Yes (existing) | Already implemented |
| Register CE gating | Yes | All ECP5 FFs have CE input; synthesis infers from `if en='1'` |
| Per-peripheral clk enable | Yes | Use CE-based gating |
| PLL power-down | Yes | EHXPLLL `ENCLKOP` and `POWERDOWN` attributes |
| PLL relock detection | Yes | EHXPLLL `LOCK` output signal |
| OSCG (internal osc) | Yes | ~2.4 MHz, no external crystal needed |
| True clock gating (ICG) | No | No BUFGCE; use CE on registers instead |
| Power domain switching | No | Entire FPGA fabric shares one supply |
| Retention flip-flops | No | Not available in FPGA fabric |
| Voltage regulator control | Via GPIO | Output pin to external PMIC |

#### OSCG as Always-On Clock

The ECP5 contains an internal oscillator (OSCG) that can serve as the always-on clock for WIC and PMU during deep sleep:

```vhdl
-- ECP5 OSCG instantiation (Yosys recognizes this)
component OSCG is
    generic (DIV : integer := 128);  -- 2.4 MHz / DIV
    port (OSC : out std_logic);
end component;

signal clk_ao : std_logic;

u_oscg : OSCG generic map (DIV => 128) port map (OSC => clk_ao);
-- Result: ~19 kHz always-on clock (close enough to 32 kHz for RTC)
```

Caveat: OSCG frequency tolerance is +/-50% (not suitable for accurate timekeeping). For accurate RTC, an external 32.768 kHz crystal is needed.

#### Practical FPGA Power Savings

On ECP5-5G-EVN at 24 MHz:
- **Idle (no WFI)**: ~100 mW typical for small designs
- **WFI with CE gating**: eliminates switching in CPU datapath (~20-30% reduction)
- **PLL stopped (Deep Sleep)**: PLL consumes ~10-15 mW; stopping it helps modestly
- **Main benefit**: reduced clock distribution switching activity

For battery-powered FPGA prototypes, the dominant power is the FPGA configuration SRAM and I/O, which cannot be reduced by RTL-level changes. True low-power requires ASIC.

### 7.10 ASIC Considerations

#### Power Domains

For ASIC implementation, define three power domains:

```
+--------------------------------------------------+
|  VDD_AO (Always-On, 0.9V)                       |
|  +----+ +-----+ +-----+                         |
|  | RTC| | WIC | | PMU |                         |
|  +----+ +-----+ +-----+                         |
|                                                  |
|  +----------------------------------------------+
|  | VDD_PERIPH (Switchable, 0.9V)                |
|  |  +-------+ +------+ +------+                 |
|  |  | CLINT | | PLIC | | GPIO |                 |
|  |  +-------+ +------+ +------+                 |
|  +----------------------------------------------+
|                                                  |
|  +----------------------------------------------+
|  | VDD_CPU (Switchable, 0.9V)                   |
|  |  +----------+ +---------+ +-----+            |
|  |  | Pipeline | | Regfile | | CSR |            |
|  |  +----------+ +---------+ +-----+            |
|  +----------------------------------------------+
+--------------------------------------------------+
```

#### Isolation Cells

At every signal crossing from a switchable domain to an always-on (or other powered) domain, insert isolation cells. These clamp outputs to a known value when the source domain is powered off:

```vhdl
-- Isolation cell: clamp to '0' when isolate='1'
signal cpu_to_periph_iso : std_logic;
cpu_to_periph_iso <= cpu_signal and not isolate_cpu;
```

In UPF (for EDA tools):
```
create_power_domain PD_CPU -elements {u_cpu}
create_power_domain PD_PERIPH -elements {u_clint u_plic u_gpio}
create_power_domain PD_AO -elements {u_rtc u_wic u_pmu}
set_isolation iso_cpu -domain PD_CPU -clamp_value 0
set_isolation iso_periph -domain PD_PERIPH -clamp_value 0
```

#### Retention Flip-Flops

For Deep Sleep with CPU state retention (avoiding full re-boot on wake):
- Use retention FFs for critical state: `mepc`, `mcause`, `mstatus`, `mtvec`, a few scratch GPRs
- PMU asserts `SAVE` before power-off and `RESTORE` after power-on
- Retention FFs have a balloon latch powered by VDD_AO that holds state across VDD_CPU power cycling

Cost: ~2x area per retention FF vs standard FF. Use sparingly -- only for CSRs and the PC. The full register file (32x32 = 1024 FFs) may not justify retention; a full re-boot from flash may be acceptable for Standby.

#### Rush Current Limiting

When VDD_CPU switches on, inrush current can cause supply droop. Mitigation:
- PMU ramps the power switch in stages (coarse + fine header transistors)
- Decoupling capacitance on VDD_CPU rail
- PMU waits for voltage monitor "OK" signal before releasing reset

#### Level Shifters

If VDD_AO and VDD_CPU operate at different voltages (e.g., 0.9V vs 0.7V for ultra-low-power CPU domain), level shifters are needed at domain crossings. For same-voltage domains, only isolation cells are required.

### 7.11 Generic Parameterization

```vhdl
-- In quartz_cpu_top entity
generic (
    G_RESET_PC   : word_t  := x"80000000";
    G_SYNC_MEM   : boolean := false;
    G_LOW_POWER  : boolean := false;  -- enable clock gating + PMCR CSR
    G_HAS_RTC    : boolean := false;  -- include RTC wake source
    G_HAS_WIC    : boolean := false;  -- include Wake-up Interrupt Controller
    G_FPGA       : boolean := false   -- true=CE gating, false=ICG cells
);
```

When `G_LOW_POWER = false`:
- PMCR CSR reads as zero, writes ignored (or raises illegal instruction)
- No ICG/CE gating infrastructure generated
- WFI behavior unchanged (pipeline stall only)
- Zero area overhead

When `G_LOW_POWER = true`:
- PMCR CSR accessible
- SLEEPONEXIT logic in MRET path
- `cpu_clk_en` output signal generated
- PMU port signals exposed on cpu_top

### 7.12 Cortex-M Comparison

#### STM32 Sleep Modes Mapping

| STM32 Mode | Quartz Equivalent | Clock | Regulator | Wake Latency | Notes |
|---|---|---|---|---|---|
| **Sleep** (WFI/WFE) | Sleep (WFI) | CPU off, bus on | On | 1 cycle | Direct equivalent |
| **Stop** | Deep Sleep | All clocks off, HSI/HSE off | Low-power | ~4 us (STM32), ~100 us (Quartz) | PLL relock dominates Quartz latency |
| **Standby** | Standby | All off | Off | ~50 us + boot | State lost except backup domain |

#### Competitive Minimum (for "real MCU" parity)

For Quartz to be competitive with entry-level Cortex-M0/M0+ parts (STM32L0, nRF51):

**Must-have (achievable on ECP5):**
1. WFI with CPU clock gating (CE-based) -- reduces switching power ~25%
2. SLEEPONEXIT -- eliminates main-loop overhead in interrupt-driven apps
3. Per-peripheral clock enable -- disable unused peripherals
4. PMCR vendor CSR -- software interface for sleep control

**Should-have (meaningful on ASIC, simulatable on ECP5):**
5. Deep Sleep with PLL stop -- major power reduction, ~100 us wake latency
6. WIC for async wake detection -- enables PLL-off sleep with interrupt wake
7. RTC with alarm -- timed wake from deep sleep
8. PMU FSM -- automated sleep entry/exit sequencing

**ASIC-only:**
9. Power domain gating -- 10-100x leakage reduction
10. Retention FFs for critical state -- fast wake without re-boot
11. UPF specification -- EDA tool integration

#### Power Numbers (Cortex-M0+ Reference)

| Metric | Cortex-M0+ (typical ASIC) | Quartz Target |
|---|---|---|
| Active @ 1 MHz | 30-50 uW/MHz | Similar (comparable gate count) |
| Sleep (clock gated) | 5-15 uW/MHz | Similar with ICG |
| Deep Sleep (PLL off) | 1-5 uA | Requires power gating |
| Standby | 0.5-2 uA | Requires power domain off |

The gate count of Quartz (~5k-8k LUT4 on ECP5) is comparable to Cortex-M0+ (~12k gates), so active power per MHz should be in the same ballpark once implemented in a comparable ASIC process node.

### 7.13 Implementation Plan

1. **PMCR CSR** -- add vendor CSR, SLEEPONEXIT in MRET path (~50 lines in `csr.vhd` + `cpu_top.vhd`)
2. **CPU CE gating** -- `cpu_clk_en` signal gating pipeline registers during WFI (~30 lines)
3. **Per-peripheral clock enable** -- PMU register controlling CLINT/PLIC/GPIO clock enables (~40 lines in SoC top)
4. **PMU FSM** -- new `quartz_pmu.vhd` (~200 lines)
5. **WIC** -- new `quartz_wic.vhd` (~80 lines)
6. **RTC** -- new `quartz_rtc.vhd` (~120 lines)
7. **Deep Sleep integration** -- wire PMU to PLL, test wake-up sequence on ECP5

Items 1-3 are immediately useful on ECP5. Items 4-7 are needed for deep sleep and primarily benefit ASIC targets.

### 7.14 New Files

| File | Lines (est.) | Domain |
|------|-------------|--------|
| `rtl/quartz_pmu.vhd` | 200 | Always-on |
| `rtl/quartz_wic.vhd` | 80 | Always-on |
| `rtl/quartz_rtc.vhd` | 120 | Always-on |
| `rtl/quartz_icg.vhd` | 30 | ASIC only (bypassed on FPGA) |

### 7.15 Modified Files

| File | Changes |
|------|---------|
| `rtl/csr.vhd` | Add PMCR CSR (0x7C1), SLEEPDEEP/SLEEPONEXIT/SEVONPEND bits, output ports |
| `rtl/cpu_top.vhd` | SLEEPONEXIT check in WFI process, `cpu_clk_en` output, PMU interface ports |
| `rtl/quartz_pkg.vhd` | (no changes needed -- existing types sufficient) |
| `fpga/ecp5/quartz_ecp5_top.vhd` | PMU instantiation, PLL control wiring, optional OSCG + RTC |

### 7.16 Unresolved Questions

1. **SEVONPEND vs WFE**: RISC-V has no `WFE` instruction. Should SEVONPEND wake from WFI on any pending interrupt even if `mstatus.MIE=0`? Current WFI only checks `interrupt_pending` which requires `mstatus.MIE=1`. Cortex-M WFI wakes on pending regardless of PRIMASK; should we match that behavior?
2. **CLINT behavior in Deep Sleep**: Should `mtime` freeze or keep running? If the CLINT is in the peripheral power domain (stopped), `mtime` freezes and `mtimecmp` alarms are lost. Alternative: move `mtime` to always-on domain (running on slow clock -- but then mtime rate changes, breaking software assumptions).
3. **Wake-up latency guarantee**: Should the PMU provide a maximum wake-up latency CSR (read-only, so software can bound real-time response)?
4. **CSR address allocation**: Use `0x7C1` (vendor custom) or propose a standard extension? The RISC-V platform spec does not yet define a standard sleep control CSR.
5. **ECP5 OSCG accuracy**: +/-50% is unsuitable for RTC timekeeping. Require external 32.768 kHz crystal for RTC, or accept inaccurate sleep timing on FPGA prototypes?

---

## Cortex-M Competitive Gap Analysis

### 1. Cortex-M Tier Mapping

**The honest assessment:** Quartz's CPU core is strong — RV32IMACF with CLIC, PMP, JTAG debug, atomics, fast divider, single-precision FPU, and AXI4-Lite bus, all FPGA-validated. But a CPU core is not an MCU. The SoC infrastructure and peripheral ecosystem are nearly empty. No GPIO input, no UART, no SPI, no timers, no DMA, no C startup, no RTOS port. You can't read a button or print "hello world."

| ARM Tier | ISA | Quartz Profile | Credible Today? | Critical Blockers |
|----------|-----|----------------|-----------------|-------------------|
| **M0/M0+** (ARMv6-M) | Thumb subset, no HW div, no atomics | **Q100** | **YES** — CPU far exceeds M0 | Peripherals only. CPU has HW divide, FPU, atomics — all absent from M0. |
| **M3** (ARMv7-M) | Full Thumb-2, HW div, deterministic interrupts | **Q300** | **ALMOST** | Branch prediction. CLIC already matches NVIC. Bus timeout done. |
| **M4F** (ARMv7E-M) | M3 + DSP (SIMD), SP FPU | **Q500** | **ALMOST** | Same as M3 gaps. DSP gap acceptable — no packed SIMD, but Zbb compensates for bit manipulation. |
| **M7** (ARMv7E-M) | M4F + I/D cache, branch pred, dual-issue, DP FPU | **Q700** | **NO** | I-cache, D-cache, branch predictor. Dual-issue is aspirational (long-term). |
| **M23** (ARMv8-M Baseline) | M0 + TrustZone, stack limit | **Q100S** | **NO** | U-mode, ePMP, stack limit CSR. CPU micro already stronger than M23. |
| **M33** (ARMv8-M Mainline) | M4F + TrustZone, stack limit, coprocessor i/f | **Q900** | **NO** | U-mode, ePMP, IOPMP, stack limit, secure boot. |
| **M55** (ARMv8.1-M) | M33 + Helium (MVE), branch pred, cache | **Q1100** | **NO** | Vector extension (Zve32f), I/D cache, security stack from Q900. |
| **M85** (ARMv8.1-M) | M55 + high-perf pipeline, BTB, I/D cache | **Q1300** | **NO** | Everything in Q1100 + deeper pipeline, larger caches, BTB. Top of line. |

**Opinionated take:** The goal is commercial competitiveness across the **entire** Cortex-M line — M0 through M85. This is achievable because RISC-V has real answers at every tier:

- **M0→M4F** (volume market): CPU core already exceeds these. Gap is peripherals and ecosystem only.
- **M7** (performance): Cache + branch prediction. Achievable — no exotic microarchitecture, just BRAM and combinational logic. Dual-issue is the only M7 feature we skip (single-issue at higher MHz is the right MCU path).
- **M23/M33** (security): U-mode + ePMP (Smepmp) + IOPMP. RISC-V's answer to TrustZone is arguably better — PMP regions are more flexible than SAU's fixed 8-region partition, and ePMP's MML can constrain M-mode itself, which TrustZone cannot do to its secure world. Not a clone — a competitive alternative.
- **M55/M85** (vector/ML): Zve32f (RISC-V vector subset for embedded, ratified) is the Helium competitor. 32-bit element, configurable VLEN, chained execution. FPGA DSP blocks (ECP5 MULT18X18D) provide free multiply-accumulate hardware. This is the longest pole, but the RISC-V vector ecosystem is maturing fast (compiler support in GCC/LLVM, intrinsics API).

No tier is out of reach. The question is sequencing — peripherals and ecosystem first (every tier needs them), then security (M33 market is growing fastest), then vector (M55/M85 is the future but the market is still nascent).

---

### 2. Infrastructure Gap Inventory

Six categories. Every item gets priority, effort estimate, and an opinion.

#### 2.1 CPU Core Gaps

| Gap | Priority | Effort | Status | Opinion |
|-----|----------|--------|--------|---------|
| **I-Cache** (parameterized 0-16KB) | **CRITICAL** | High | Not started | Every instruction fetch hits the AXI bus. The prefetch buffer is a band-aid — it helps sequential code but any branch flushes it. Direct-mapped, 16-byte line (fits AXI4-Lite 32-bit naturally — 4 sequential reads per fill), write-allocate-never. ECP5 cost: 4KB = 4 DP16KD (tag + data). This is the single biggest performance win after branch prediction. |
| **D-Cache** (parameterized 0-16KB) | **CRITICAL** | High | Not started | Write-through policy — no dirty tracking, no writeback buffer. DMA coherence via software fence instruction. Simplicity is the point: M0-M4F class doesn't need writeback caches. Same line size (16B), same direct-mapped structure. Add when bus contention from I-cache fills degrades load/store throughput. |
| **Branch predictor** | **HIGH** | Medium | Designed (Feature 4) | Already fully designed. BTFNT + RAS first (Option A, ~40 LUT4, CPI 1.31→1.14). BHT upgrade (128-entry, ~200 LUT4) for Q500/Q700 profiles. This is the biggest IPC win remaining. Should be Phase 2 — after basic peripherals exist so benchmarks are meaningful. |
| **Zbb bit manipulation** | **HIGH** | Low-Med | Not started | CLZ, CTZ, CPOP, REV8, ORC.B, MIN/MAX, ANDN/ORN/XNOR, ROL/ROR, SEXT.B/H, ZEXT.H. ~30 new ALU decode entries, modest mux expansion. Compensates for no packed SIMD DSP — CLZ replaces ARM's CLZ, CPOP replaces VCNT. Every modern RISC-V ships Zbb (ratified 2023). Plan Zp packed-SIMD for a later phase — exploit FPGA DSP blocks for 2×16 multiply-accumulate. |
| **Performance counters** | Medium | Low | Not started | mhpmcounter3-31 (parameterized count). Events: cache miss, branch mispredict, CPI stall cycles, load-use stalls. Cortex-M DWT equivalent. Essential for optimization but not for correctness. |
| **U-mode (User privilege level)** | **HIGH** | Medium | Not started | Required for M33-class security isolation. Separates application code from kernel/firmware. Enables FreeRTOS MPU port (tasks in U-mode, kernel in M-mode). PMP enforces per-task memory boundaries. RISC-V spec already defines M+U mode combination for embedded. ~500 lines: privilege checks in CSR access, PMP enforcement on U-mode fetches/loads/stores, mstatus.MPP save/restore, ECALL/MRET privilege transitions. |
| **ePMP (Smepmp)** | **HIGH** | Low | Not started | Enhanced PMP — Machine Security Configuration (mseccfg CSR). Adds: MML (Machine Mode Lockdown — M-mode constrained by PMP too), MMWP (Machine Mode Whitelist Policy), RLB (Rule Locking Bypass). ~100 lines on top of existing PMP. This is the RISC-V answer to TrustZone's secure/non-secure split: lock PMP regions so even M-mode can't access U-mode secrets (MML), or whitelist M-mode to specific regions only (MMWP). Ratified extension. |
| **Stack limit checking** | **HIGH** | Low | Not started | Cortex-M33 has MSPLIM/PSPLIM registers — trap on stack overflow before corruption. RISC-V has no standard equivalent, but a custom CSR pair (mstklim/ustklim) with hardware SP comparison is ~50 lines. Check SP against limit on every push/call. Critical for RTOS task stacks. |
| **IOPMP** | Medium | High | Not started | I/O Physical Memory Protection — PMP for DMA. Without this, a compromised DMA channel can read/write any memory, bypassing CPU PMP. RISC-V IOPMP spec (draft) defines per-master access control. Needed when DMA exists (Phase 4+). |
| **Zve32f vector extension** | **HIGH** (long-term) | Very High | Not started | The Helium (MVE) competitor. RISC-V V subset for embedded: 32-bit elements, configurable VLEN (64-256 bits), SP float vectors. Chained execution model — one element per cycle through existing ALU/FPU, no wide datapath needed initially. GCC/LLVM have Zve32f codegen. FPGA DSP blocks provide free 18×18 multiply-accumulate (ECP5 MULT18X18D: 2 per DSP tile, 156 tiles on 85F). This is the M55/M85 play — without it, those tiers are unreachable. Phase 6+. |
| **Dual-issue** | **SKIP** | Very High | — | Complete pipeline redesign — rename, issue queue, dependency tracking, retirement. Not worth it for MCU class. Single-issue at higher MHz is the right path. ARM M7 does dual-issue because they had 20 years of incremental investment. We don't. |
| **Double-precision FPU** | Low | High | — | Niche for MCU. SP covers 95%+ of embedded use cases (sensor fusion, motor control, audio DSP). DP adds ~2x FPU area for marginal benefit. Only consider if a specific application demands it. |

#### 2.2 SoC Infrastructure Gaps

This is where the real gap is. The CPU core is strong. The SoC is a skeleton.

| Gap | Priority | Effort | Status | Opinion |
|-----|----------|--------|--------|---------|
| **GPIO** (bidirectional, input, interrupt) | **CRITICAL** | Low (~200 lines) | Not started | Currently output-only LED register. Cannot read a button. Cannot detect edges. Parameterized width (G_GPIO_WIDTH), per-pin direction, per-pin interrupt (rise/fall/level), open-drain mode. This is literally the first thing every MCU needs. |
| **UART** (TX+RX, FIFO, baud generator) | **CRITICAL** | Low (~250 lines) | Not started | No serial = no printf = no developer adoption. 16-deep TX/RX FIFOs, configurable baud from bus clock, 8N1/parity/stop options, TX/RX interrupt, overrun/framing error flags. This is the second thing every MCU needs. |
| ~~**Bus timeout**~~ | ~~**HIGH**~~ | ~~Low (~50 lines)~~ | **DONE** | ~~Hung peripheral = hung CPU forever.~~ G_BUS_TIMEOUT generic in axil_master.vhd. Down-counter fires access fault after N cycles of no slave response. FPGA validated (3-phase megatest: DECERR, read timeout, write timeout). |
| **SPI master** | **HIGH** | Medium (~300 lines) | Not started | Flash, sensors, displays, SD cards. CPOL/CPHA modes, parameterized clock divider, 8/16/32-bit frames, TX/RX FIFOs, chip-select GPIO. Could reuse qspi_xip.vhd patterns (already validated on ECP5). |
| **General-purpose timer/PWM** | **HIGH** | Medium (~400 lines) | Not started | Every MCU has timers. CLINT mtime is not a GP timer — no capture, no compare, no PWM. 32-bit counter, prescaler, up/down/center-aligned, 2-4 capture/compare channels, PWM output, one-pulse mode. Follow RISC-V Platform Timer spec where it exists. |
| **DMA** (2-4 channels) | **HIGH** | High (~800 lines) | Not started | Zero-copy UART/SPI transfers, ADC streaming, memory-to-memory. Needs AXI4-Lite master port + arbiter (soc/rtl/axil_arbiter_2to1.vhd exists as starting point). Channel priority, circular mode, transfer-complete interrupt. |
| **I2C master** | Medium | Medium (~400 lines) | Not started | Sensors, EEPROMs, PMICs. Standard/Fast mode (100/400 kHz). Clock stretching, repeated start, 7-bit addressing. 10-bit addressing is rare — skip initially. |
| **Watchdog** | Medium | Low (~100 lines) | Not started | Field reliability. Independent clock domain (or prescaled from bus clock). Window watchdog mode (must kick within window, not just before timeout). Write-once enable (cannot disable after start). |
| **SoC top wrapper** | Medium | Medium | Not started | Factor peripheral instantiation out of board-specific quartz_ecp5_top.vhd into reusable quartz_soc_top.vhd. Profile generics drive which peripherals are instantiated. Board wrappers only do pin mapping + clock/reset. |
| **Flash controller** | Low | Medium | — | XIP via SPI is sufficient for FPGA (already working). ASIC tape-out would need on-chip flash controller — cross that bridge later. |
| **ADC interface** | Low | Medium | — | Analog is board-specific. Provide a generic SPI-ADC bridge or parallel ADC interface. Don't integrate analog IP — that's an ASIC concern. |
| **CRC unit** | Low | Low (~150 lines) | — | Hardware CRC-32/16/8. Nice for protocols (Ethernet, USB, storage). Low effort, low priority. Zbb CLMUL would be better but is Zbc, not Zbb. |

#### 2.3 Power Management Gaps

Already designed in Feature 7 (Section 7 above). Summary of implementation status:

| Gap | Priority | Effort | Status | Notes |
|-----|----------|--------|--------|-------|
| WFI clock gating | High | Low | Designed | Gate pipeline clock on WFI. CLIC wake. ~30 lines in cpu_top. |
| SLEEPONEXIT + PMCR CSR | High | Low | Designed | CSR 0x7C1. Return-from-ISR auto-sleep. |
| Sleep/Deep Sleep modes | High | Medium | Designed | Clock gating (sleep) vs power gating (deep sleep). |
| PMU + WIC (Wake Interrupt Controller) | Medium | Medium | Designed | Always-on domain captures wake events during power-down. |
| RTC | Medium | Low | Designed | 32-bit counter on slow clock. Wake source. ECP5 OSCG is +/-50% — need external 32.768 kHz for accuracy. |
| Voltage scaling | Low | — | — | ASIC-only. FPGA has fixed supply. |

#### 2.4 Security Gaps

**Opinion: Build the RISC-V answer to TrustZone, don't clone it.** ARM TrustZone (M23/M33) uses a secure/non-secure world split with SAU (Security Attribution Unit), IDAU, and secure gateway instructions. The RISC-V equivalent is U-mode + ePMP (Smepmp) + IOPMP — different mechanism, equivalent outcome. In some ways it's better: PMP regions are more flexible than SAU's fixed 8-region partition, and ePMP's MML (Machine Mode Lockdown) can constrain M-mode itself, which TrustZone cannot do to its secure world.

The path to M33-class security:

| Feature | Priority | Effort | Status | TrustZone Equivalent | Opinion |
|---------|----------|--------|--------|---------------------|---------|
| **PMP** (0-16 regions) | CRITICAL | — | **DONE** | SAU (8 regions) | Foundation. Per-region R/W/X, lock bits, NAPOT/TOR addressing. Already parameterized. |
| **U-mode** | **CRITICAL** | Medium | Not started | Non-secure world | The privilege split. Application tasks in U-mode, kernel/firmware in M-mode. PMP enforces boundaries. Enables FreeRTOS MPU port. This is the single most important security feature remaining. |
| **ePMP (Smepmp)** | **CRITICAL** | Low | Not started | Secure world lockdown | mseccfg CSR: MML (M-mode constrained by PMP), MMWP (whitelist policy), RLB (rule lock bypass). ~100 lines on existing PMP. Ratified RISC-V extension. MML is the key — it means M-mode firmware can lock itself out of U-mode memory regions, achieving the same isolation as TrustZone NS→S boundary. |
| **Stack limit checking** | **HIGH** | Low | Not started | MSPLIM/PSPLIM | Custom CSR pair + SP comparison. Trap before stack overflow corrupts memory. Critical for RTOS multi-task stacks. |
| **IOPMP** | **HIGH** | High | Not started | TrustZone-aware DMA | Per-DMA-channel memory access control. Without this, DMA bypasses CPU PMP entirely. Needed when DMA arrives (Phase 4). RISC-V IOPMP spec is in draft — follow it. |
| **Secure boot** | Medium | Medium | Not started | Secure boot ROM | Flash signature verification. Boot ROM checks firmware hash before jumping. Orthogonal to CPU — it's a SoC-level feature. |
| **Crypto accelerator** | Low | High | — | Optional in M33 | Software AES/SHA is fine at MCU speeds (< 200 MHz). Add as optional peripheral if a specific application demands it. Don't gate M33-class on this. |

**What we DON'T need to clone from TrustZone:**
- **SAU/IDAU**: PMP + ePMP covers this with more flexible region configuration.
- **Secure gateway (SG) instruction**: RISC-V uses ECALL for privilege transitions. Same effect, standard mechanism.
- **Non-secure callable (NSC) regions**: ePMP lock bits + M-mode entry points achieve the same controlled handoff.
- **Banked registers**: RISC-V saves/restores via mepc/mstatus/mcause on trap. No need for shadow register banks.

#### 2.5 Software Ecosystem Gaps

This is the real competitive moat. ARM has 20+ years of CMSIS, Keil, IAR, STM32Cube, mbed. We have zero.

| Gap | Priority | Effort | Opinion |
|-----|----------|--------|---------|
| **C startup + linker script** | **CRITICAL** | Low | Can't run C code without this. Already have quartz_boot.ld for FPGA — generalize for RAM/flash/XIP configurations. crt0.S: zero BSS, copy data, init FPU (mstatus.FS), call main(). |
| **HAL headers** (register definitions) | **CRITICAL** | Low | #define for every peripheral register base, offset, bitfield. Auto-generate from SVD file (write SVD first, generate headers). Hand-written initially, SVD-generated long-term. |
| **FreeRTOS port** | **CRITICAL** | Medium | Context switch via mepc/mstatus save/restore. Tick via CLINT mtimecmp. Atomics (LR/SC) for task notification and queues. CLIC preemption maps naturally to FreeRTOS priority levels. Existing RISC-V FreeRTOS ports are close — adapt, don't write from scratch. |
| **SVD file** | HIGH | Medium | System View Description — XML describing every peripheral register, bitfield, access type. Enables: IDE register debug (Ozone, VS Code Cortex-Debug), auto-generated headers, documentation. Write by hand initially; it's tedious but foundational. |
| **OpenOCD config** | HIGH | Low | Already have JTAG (DTM+DM). Need a target config file and flash driver. riscv_openocd.cfg template exists in RISC-V ecosystem — adapt for Quartz IDCODE/memory map. |
| **Zephyr port** | Medium | Medium | Second RTOS ecosystem. Reuse FreeRTOS patterns for context switch. Zephyr's device tree model maps well to parameterized SoC. |
| **CoreMark benchmark** | Medium | Low | Establish competitive performance claims. Single-issue in-order at 24 MHz won't win on raw throughput — but CoreMark/MHz (efficiency) is the right metric for MCU class. |
| **Driver library** | Medium | Medium | C drivers for each peripheral (GPIO, UART, SPI, I2C, Timer, DMA). After peripherals exist. Follow a consistent API pattern (init/config/read/write/irq_handler). |
| **Documentation** | Medium | Ongoing | Architecture manual, programmer's guide, peripheral register reference. Without docs, no external contributors. |

---

### 3. Parameterization Strategy

The goal: a single parameterized VHDL source producing an entire MCU product line — Q100 through Q1300 — from one codebase. Synthesis tools strip unused logic when generics disable features.

#### 3.1 New CPU Generics (on cpu_top)

| Generic | Type | Default | Purpose |
|---------|------|---------|---------|
| G_ICACHE_SIZE_KB | natural | 0 | I-cache size in KB (0 = no cache, prefetch only) |
| G_DCACHE_SIZE_KB | natural | 0 | D-cache size in KB (0 = no cache, direct bus access) |
| G_BRANCH_PRED | boolean | false | Branch prediction unit (BTFNT+RAS, optionally BHT) |
| G_BHT_ENTRIES | natural | 0 | BHT size (0 = BTFNT+RAS only, 128/256 for dynamic) |
| G_ZBB | boolean | false | Zbb bit manipulation extension |
| G_HPM_COUNTERS | natural | 0 | Hardware performance counters (0-29, maps to mhpmcounter3-31) |
| G_LOW_POWER | boolean | false | PMCR CSR (0x7C1), WFI clock gating, SLEEPONEXIT |
| G_BUS_TIMEOUT | natural | 0 | Bus timeout in cycles (0 = no timeout, >0 = access fault after N cycles) — **DONE** |
| G_U_MODE | boolean | false | U-mode privilege level (M+U mode, enables PMP enforcement on U-mode) |
| G_EPMP | boolean | false | Enhanced PMP (Smepmp — mseccfg CSR, MML, MMWP, RLB) |
| G_STACK_LIMIT | boolean | false | Stack limit checking CSRs (mstklim/ustklim) |
| G_VECTOR | boolean | false | Zve32f vector extension |
| G_VLEN | natural | 64 | Vector register length in bits (64, 128, 256) |

Existing CPU generics (already implemented): G_PMP_REGIONS, G_FPU, G_RVC, G_ATOMIC, G_DEBUG.

#### 3.2 New SoC Generics (on quartz_soc_top)

| Generic | Type | Default | Purpose |
|---------|------|---------|---------|
| G_GPIO_WIDTH | natural | 0 | GPIO pin count (0 = no GPIO) |
| G_UART_COUNT | natural | 0 | Number of UART peripherals |
| G_SPI_COUNT | natural | 0 | Number of SPI master peripherals |
| G_I2C_COUNT | natural | 0 | Number of I2C master peripherals |
| G_TIMER_COUNT | natural | 0 | Number of GP timer/PWM peripherals |
| G_DMA_CHANNELS | natural | 0 | DMA channel count (0 = no DMA) |
| G_WATCHDOG | boolean | false | Watchdog timer |
| G_RTC | boolean | false | Real-time counter (needs slow clock input) |
| G_CRC | boolean | false | Hardware CRC unit |
| G_IOPMP | boolean | false | I/O PMP for DMA channel access control |

#### 3.3 Updated Product Profiles

| Profile | Class | CPU Config | SoC Config | Target Area (ECP5 LUT4) |
|---------|-------|------------|------------|-------------------------|
| **Q100** | M0/M0+ | All defaults (no cache, no branch pred, no FPU) | GPIO(16), UART(1), Timer(1), Watchdog | ~4K |
| **Q100S** | M23 | Q100 + G_U_MODE, G_EPMP, G_STACK_LIMIT | Same as Q100 | ~5K |
| **Q300** | M3/M4 | + G_BRANCH_PRED, G_ZBB, G_LOW_POWER, G_BUS_TIMEOUT=1024, G_HPM_COUNTERS=3 | + SPI(1), I2C(1), Timer(2), DMA(2) | ~7K |
| **Q500** | M4F | + G_FPU, G_ATOMIC, G_ICACHE_SIZE_KB=4, G_BHT_ENTRIES=128, G_HPM_COUNTERS=6 | + SPI(2), I2C(2), Timer(4), DMA(4), CRC | ~12K |
| **Q700** | M7 | + G_ICACHE_SIZE_KB=8, G_DCACHE_SIZE_KB=8, G_BHT_ENTRIES=256, G_HPM_COUNTERS=29 | Full peripheral suite | ~18K |
| **Q900** | M33 | Q500 + G_U_MODE, G_EPMP, G_STACK_LIMIT, IOPMP | Full peripheral suite + secure boot | ~15K |
| **Q1100** | M55 | Q900 + G_VECTOR, G_VLEN=128, G_ICACHE_SIZE_KB=8, G_DCACHE_SIZE_KB=8 | Full peripheral suite + IOPMP | ~25K |
| **Q1300** | M85 | Q1100 + G_VLEN=256, G_BHT_ENTRIES=256, larger caches | Full peripheral suite | ~35K |

Note: Q100 at ~4K LUT4 fits ECP5-25K. Q500/Q900 at ~12-15K fit ECP5-45K. Q700+ needs ECP5-85F. Q1100/Q1300 may exceed ECP5-85F (83K LUT4) — target larger FPGAs or ASIC. These are estimates — actual utilization depends on synthesis optimization.

---

### 4. RISC-V Competitor Comparison (Updated)

| Feature | **Quartz Q500** | ESP32-C3 | GD32VF103 | CH32V307 | SiFive E31 |
|---------|----------------|----------|-----------|----------|------------|
| **ISA** | RV32IMACF | RV32IMC | RV32IMAC | RV32IMAFC | RV32IMAC |
| **Pipeline** | 5-stage in-order | 4-stage | 5-stage | 5-stage | 5-stage in-order |
| **FPU** | F (SP, IEEE 754) | None | None | F (SP) | None |
| **Debug** | JTAG (DTM+DM, RISC-V 0.13) | JTAG | JTAG | SWD | JTAG |
| **Memory protect** | PMP (0-16 regions) | PMP (4) | PMP | PMP | PMP (8) |
| **Interrupt ctrl** | CLIC (RISC-V spec, SHV, preemption) | PLIC | ECLIC (non-standard) | PFIC (non-standard) | CLIC |
| **Compressed** | RVC | C | C | C | C |
| **Atomics** | A (LR/SC, AMO) | None | A | A | A |
| **Branch predict** | Planned (BTFNT+RAS+BHT) | Yes | No | No | Yes (BTB+BHT) |
| **I-Cache** | Planned (0-16KB) | 16KB | None | None | 16KB |
| **D-Cache** | Planned (0-16KB) | None | None | None | 16KB |
| **Clock speed** | 24 MHz (ECP5 FPGA) | 160 MHz (ASIC) | 108 MHz (ASIC) | 144 MHz (ASIC) | 320 MHz (ASIC) |
| **GPIO** | Planned | 22 pins | 37 pins | 80 pins | N/A (IP core) |
| **UART** | Planned | 2 | 5 (USART) | 8 (USART) | N/A |
| **SPI** | Planned | 2 + QSPI | 3 | 3 | N/A |
| **I2C** | Planned | 1 | 2 | 2 | N/A |
| **Timers** | CLINT only (GP planned) | 2 GP + systimer | 5 (16-bit) + 1 (32-bit) | 10 | N/A |
| **ADC** | None | 2× 12-bit SAR | 2× 12-bit | 2× 12-bit | N/A |
| **DMA** | Planned | GDMA (3 ch) | 2× DMA (7 ch each) | 2× DMA (8 ch each) | N/A |
| **Watchdog** | Planned | 2 (MWDT + RWDT) | 2 (FWDGT + WWDGT) | 2 | N/A |
| **RTOS** | Planned (FreeRTOS) | FreeRTOS, ESP-IDF | FreeRTOS, RT-Thread | FreeRTOS, RT-Thread | FreeRTOS |
| **HAL/SDK** | None | ESP-IDF (mature) | GD32 firmware lib | WCH firmware lib | Freedom Metal |
| **Licensing** | Open-source (MIT) | Proprietary SoC | Proprietary SoC | Proprietary SoC | Proprietary IP |
| **Price** | Free (FPGA/ASIC) | $0.90 | $1.50 | $2.00 | License fee |

**Key narrative:**

1. **Quartz's advantage is open-source configurability across the full product line.** Every other entry is either a fixed SoC (ESP32-C3, GD32VF103, CH32V307) or proprietary IP (SiFive E31). Quartz is the only option where you can strip the FPU to save area, add PMP regions for security, swap peripheral counts, or scale from M0-class to M85-class from one codebase. This matters for ASIC design houses, FPGA-based custom controllers, and anyone who doesn't want to license ARM or SiFive IP.

2. **The gap is peripherals and ecosystem, not ISA.** The CPU core already matches or exceeds every competitor on ISA features. But GD32VF103 ships with 5 USARTs, 3 SPI, 2 I2C, 14 timers, DMA, ADC, DAC, and a complete firmware library. That's what developers actually evaluate.

3. **The security story is a differentiator, not a gap.** U-mode + ePMP + IOPMP is a coherent, standards-based security model. Most RISC-V competitors ship PMP-only (no U-mode, no ePMP). Implementing M33-class security puts Quartz ahead of every open-source RISC-V MCU on isolation.

4. **SiFive E-series is the real competition** at the IP core level. Both target integration into larger designs. SiFive has cache + branch prediction + commercial support. Quartz will have FPU + CLIC + security + vector + open-source licensing. Different value propositions — and Quartz doesn't charge a license fee.

5. **Don't chase WiFi/BLE.** Espressif's moat is the radio + ESP-IDF. Target wired embedded: industrial control, motor drive, sensor hubs, FPGA prototyping, ASIC integration.

6. **Vector (M55/M85) is the future.** ARM Helium is gaining traction for edge ML (TinyML, keyword spotting, anomaly detection). Zve32f is the RISC-V answer. The compiler ecosystem is maturing (GCC 14+, LLVM 17+). First-mover advantage for open-source RISC-V vector MCU cores is available now.

---

### 5. Implementation Roadmap (Revised)

Eight phases, bottom-up from "minimum viable MCU." Phase 0 is complete. Each subsequent phase produces a usable, testable, demonstrable improvement. Phases are ordered by market impact — peripherals first (every tier needs them), then security (fastest-growing segment), then performance, then vector (emerging market).

#### Phase 0 — Foundation (DONE)

Everything FPGA-validated and passing `make check`:

| Feature | Status |
|---------|--------|
| RV32IMAC pipeline (5-stage, in-order) | **DONE** |
| Fast integer divider (CLZ early termination) | **DONE** |
| RV32A atomics (LR/SC, AMO) | **DONE** |
| CLIC (RISC-V spec, SHV, preemption, mnxti) | **DONE** |
| AXI4-Lite CPU bus + bus decode + bus timeout | **DONE** |
| RV32F single-precision FPU | **DONE** |
| RVC compressed instructions | **DONE** |
| JTAG debug (DTM + DM) | **DONE** |
| PMP (parameterized 0-16 regions) | **DONE** |
| ECP5 FPGA synthesis + hardware validation | **DONE** |

#### Phase 1 — Minimum Viable MCU

**Goal:** Run C code, blink an LED from a button press, printf over serial.

**Outcome:** Q100 profile is real. Developers can evaluate Quartz with actual firmware.

| # | Deliverable | Effort | Notes |
|---|-------------|--------|-------|
| 1 | Bidirectional GPIO (input, output, interrupt) | Low | Read buttons, drive LEDs, edge-detect. |
| 2 | UART (TX+RX, FIFO, baud generator) | Low | printf/scanf. 115200 default. |
| 3 | General-purpose timer (32-bit, PWM, capture/compare) | Medium | Delay loops, PWM output, input capture. |
| 4 | Watchdog timer | Low | Write-once enable, window mode. |
| ~~5~~ | ~~Bus timeout in axil_master~~ | ~~Low~~ | **DONE** — G_BUS_TIMEOUT generic, FPGA validated |
| 6 | C startup (crt0.S) + linker script | Low | Zero BSS, copy .data, init FPU, call main(). |
| 7 | HAL headers (hand-written) | Low | Register base/offset/bitfield #defines for all peripherals. |
| 8 | Blinky + UART echo example firmware | Low | Proof of life. |

**Estimated effort:** 4-6 weeks.

#### Phase 2 — RTOS-Ready

**Goal:** Run FreeRTOS, establish performance baseline, support common peripherals.

**Outcome:** Q300 competitive with GD32VF103 on features (not peripheral count).

| # | Deliverable | Effort | Notes |
|---|-------------|--------|-------|
| 1 | Branch prediction (BTFNT+RAS) | Medium | CPI 1.31→1.14. Already designed (Feature 4, Option A). |
| 2 | SPI master | Medium | Flash, sensors, displays. CPOL/CPHA, FIFO. |
| 3 | I2C master | Medium | Sensors, EEPROMs. Standard/Fast mode. |
| 4 | Additional timers (parameterized count) | Low | Reuse Phase 1 timer design. |
| 5 | FreeRTOS port | Medium | Context switch, tick, atomics. Adapt existing RISC-V port. |
| 6 | SVD file | Medium | XML register description for all peripherals. |
| 7 | OpenOCD target config | Low | JTAG flash programming + GDB debug. |
| 8 | CoreMark benchmark | Low | Establish CoreMark/MHz metric. |

**Estimated effort:** 6-10 weeks.

#### Phase 3 — Power-Optimized

**Goal:** Battery-powered IoT applications. Competitive with nRF52 / STM32L4 class.

**Outcome:** Q500 profile with FPU + low-power + bit manipulation.

| # | Deliverable | Effort | Notes |
|---|-------------|--------|-------|
| 1 | Low-power modes (WFI gating, SLEEPONEXIT, PMCR) | Medium | Already designed (Feature 7). |
| 2 | RTC (32-bit counter on slow clock) | Low | Wake source, timestamping. |
| 3 | PMU + WIC (Wake Interrupt Controller) | Medium | Deep sleep with wake capability. |
| 4 | Zbb bit manipulation extension | Low-Med | ~30 ALU ops. CLZ/CTZ/CPOP/REV8/MIN/MAX/ROL/ROR. |
| 5 | CRC hardware unit | Low | CRC-32/16/8 for protocol use. |
| 6 | Performance counters (parameterized) | Low | mhpmcounter3+. Cache miss, branch mispredict events. |
| 7 | Zephyr RTOS port | Medium | Second ecosystem. Device tree integration. |

**Estimated effort:** 8-12 weeks.

#### Phase 4 — DMA + High-Performance Peripherals

**Goal:** Zero-copy data movement, advanced timer modes, higher bus throughput.

| # | Deliverable | Effort | Notes |
|---|-------------|--------|-------|
| 1 | DMA controller (2-4 channels) | High | Mem↔peripheral, mem↔mem. Channel priority, circular mode. |
| 2 | AXI4-Lite crossbar/arbiter (CPU + DMA) | Medium | Multi-master bus. Extend existing soc/rtl/axil_arbiter_2to1.vhd. |
| 3 | BHT dynamic branch prediction | Medium | 128/256-entry bimodal. Upgrade from BTFNT+RAS. |
| 4 | ADC interface (SPI-ADC bridge) | Medium | Generic external ADC support. |
| 5 | Auto-generated HAL from SVD | Low | svd2header tool. Replace hand-written headers. |
| 6 | Driver library (C, per-peripheral) | Medium | init/config/read/write/irq_handler API pattern. |

**Estimated effort:** 10-16 weeks.

#### Phase 5 — Security Isolation (M33-Class)

**Goal:** Q900 profile. U-mode + ePMP + stack limit = TrustZone-competitive security.

**Outcome:** Commercially competitive with STM32L5 (M33), nRF5340 (M33), LPC55S69 (M33).

**Market context:** M33 is the fastest-growing Cortex-M tier. IoT security mandates (PSA Certified, SESIP) increasingly require hardware isolation. Every major vendor (ST, Nordic, NXP, Renesas) now leads with M33 parts. This is where the money is moving.

| # | Deliverable | Effort | Notes |
|---|-------------|--------|-------|
| 1 | U-mode (M+U privilege levels) | Medium | Privilege checks on CSR access, PMP enforcement on U-mode, ECALL/MRET transitions. ~500 lines. |
| 2 | ePMP (Smepmp — mseccfg CSR) | Low | MML, MMWP, RLB flags. ~100 lines on existing PMP. Ratified spec. |
| 3 | Stack limit checking (mstklim/ustklim) | Low | Custom CSRs, SP comparison, trap on overflow. ~50 lines. |
| 4 | IOPMP (per-DMA-channel access control) | High | PMP for DMA masters. Follows RISC-V IOPMP draft spec. Requires DMA from Phase 4. |
| 5 | Secure boot ROM | Medium | Hash verification of firmware image before jump. SoC-level, not CPU. |
| 6 | FreeRTOS MPU port | Medium | Tasks in U-mode, kernel in M-mode. PMP reconfiguration on context switch. |

**Estimated effort:** 8-12 weeks.

#### Phase 6 — Cache + M7-Class

**Goal:** Q700 profile. Competitive with SiFive E31 on microarchitecture.

**Market context:** M7 dominates high-performance embedded — motor control, audio DSP, real-time signal processing. Cache is non-negotiable for these workloads.

| # | Deliverable | Effort | Notes |
|---|-------------|--------|-------|
| 1 | I-cache (parameterized, direct-mapped, 4-16KB) | High | 16B line, LRU not needed (direct-mapped). Tag + data in BRAM. |
| 2 | D-cache (parameterized, write-through, 4-16KB) | High | Same structure as I-cache. Write-through simplifies coherence. |
| 3 | Cache + DMA coherence | Medium | Software fence model. DMA invalidate signal for D-cache lines. |
| 4 | BTB (Branch Target Buffer) | Medium | Reduce branch penalty from 2 cycles to 1 (predicted-taken). |
| 5 | Full HPM counter suite (29 counters) | Low | All event types. |
| 6 | quartz_soc_top wrapper | Medium | Profile-driven peripheral instantiation. Board wrappers pin-map only. |

**Estimated effort:** 6-12 months.

#### Phase 7 — Vector Extension (M55/M85-Class)

**Goal:** Q1100/Q1300 profiles. Edge ML, DSP, signal processing competitive with Helium.

**Market context:** ARM Helium (MVE) targets TinyML, keyword spotting, anomaly detection, vibration analysis. The edge AI market is nascent but growing fast. Google, Qualcomm, and Alibaba are all investing in RISC-V vector for embedded ML. First open-source RISC-V vector MCU core is a differentiator.

| # | Deliverable | Effort | Notes |
|---|-------------|--------|-------|
| 1 | Zve32f vector unit (VLEN=64, chained execution) | Very High | One element/cycle through existing ALU/FPU. No wide datapath. Minimal viable vector. |
| 2 | Vector register file (32 × VLEN-bit registers) | High | BRAM-backed. ECP5: VLEN=128 → 32×128 = 4Kbit per register = 8 DP16KD. |
| 3 | VLEN=128/256 parameterization | Medium | Wider VLEN = more elements/instruction. Trade area for throughput. |
| 4 | DSP block integration | Medium | Map vector multiply-accumulate to FPGA DSP primitives (MULT18X18D). |
| 5 | TinyML inference demo | Low | Keyword spotting or anomaly detection using vector instructions. |
| 6 | Auto-vectorization validation | Medium | Verify GCC/LLVM auto-vectorize common DSP patterns (FIR, FFT, matrix multiply). |

**Estimated effort:** 12-18 months.

---

### 6. Market-Demand Prioritization

Features ranked by market impact, drawing on ARM ecosystem data, RISC-V adoption trends, and embedded developer surveys (Embedded Market Survey 2024, IoT Analytics, Arm Ecosystem reports).

#### 6.1 Market Reality Check

| Market Segment | ARM Tier | Annual Volume | Growth | Key Buying Criteria |
|----------------|----------|---------------|--------|---------------------|
| Cost-sensitive IoT (sensors, wearables) | M0/M0+ | ~10B units | Flat | Price, power, footprint. GPIO/UART/SPI is table stakes. |
| General embedded (motor, industrial) | M3/M4F | ~5B units | Moderate | Peripheral richness, RTOS, toolchain. FreeRTOS is mandatory. |
| Secure IoT (smart home, medical, payment) | M33 | ~2B units | **Fast (25%+ YoY)** | PSA Certified, hardware isolation, secure boot. Fastest-growing segment. |
| High-performance embedded (audio, DSP) | M7 | ~1B units | Moderate | Cache, branch prediction, MHz. CoreMark/MHz matters. |
| Edge ML / AI (keyword, anomaly) | M55/M85 | ~100M units | **Very fast (nascent)** | Vector/SIMD, inference throughput, power efficiency. Early adopter market. |

#### 6.2 Feature Priority Stack Rank (Market-Weighted)

Every feature ranked by: (A) how many Cortex-M tiers it unlocks, (B) market size of those tiers, (C) whether competitors already have it. Higher rank = build sooner.

| Rank | Feature | Tiers Unlocked | Market Signal | Phase |
|------|---------|----------------|---------------|-------|
| **1** | GPIO + UART + Timer | ALL | Table stakes. Zero MCU ships without these. Blocks all evaluation. | 1 |
| **2** | C startup + HAL headers | ALL | Can't run firmware = can't evaluate = doesn't exist to the market. | 1 |
| **3** | FreeRTOS port | M3+ (all above M0) | #1 RTOS by deployment count. Every competitor has it. Non-negotiable. | 2 |
| **4** | SPI + I2C | M3+ | #1 and #2 peripheral protocols. Sensors, flash, displays, EEPROMs. | 2 |
| **5** | Branch prediction | M3+ | IPC gap vs M3 (which has it). CoreMark/MHz immediately competitive. | 2 |
| **6** | U-mode + ePMP (security) | M23/M33 (fastest-growing) | PSA Certified requires hardware isolation. EU Cyber Resilience Act (2027) mandates it for IoT. Government/medical/payment verticals require it NOW. | 5 |
| **7** | DMA | M3+ | Zero-copy transfers. High-throughput sensor/audio apps need it. Most M3+ SoCs ship DMA. | 4 |
| **8** | Low-power modes | M0+/M33 (IoT) | Battery IoT is the volume play. Sleep current matters more than active MHz. | 3 |
| **9** | Zbb bit manipulation | M3+ | Compiler-supported. CRC, crypto, string ops. Every new RISC-V design ships Zbb. | 3 |
| **10** | Stack limit checking | M23/M33 | RTOS stack overflow = silent corruption. Field reliability feature. | 5 |
| **11** | I-cache + D-cache | M7/M55/M85 | Performance. Non-negotiable for >50 MHz effective throughput. | 6 |
| **12** | SVD + OpenOCD | ALL | Developer experience. IDE debug, register inspection. Effort is low, impact is high. | 2 |
| **13** | Watchdog | ALL | Field reliability. Certification requires it. Low effort. | 1 |
| **14** | IOPMP | M33 (secure + DMA) | DMA without IOPMP undermines security story. Build after DMA exists. | 5 |
| **15** | Secure boot | M33+ | Flash integrity. SoC-level. After security isolation exists. | 5 |
| **16** | Zephyr port | M33+ | Second ecosystem. Device tree model. Growing faster than FreeRTOS in IoT. | 3 |
| **17** | Zve32f vector | M55/M85 | Edge ML. Nascent market but high growth. First open-source RISC-V vector MCU is a differentiator. | 7 |
| **18** | Performance counters | M4F+ | Optimization, profiling. Nice for benchmarks but not a buying decision. | 3 |
| **19** | CRC hardware | M3+ | Protocol acceleration. Low effort, low priority. Software CRC is fine. | 3 |
| **20** | Double-precision FPU | Niche | Rarely needed in MCU. SP covers 95%+ of use cases. | — |

#### 6.3 Critical Path to Commercial Viability

The minimum feature set to be taken seriously by embedded developers, in order:

1. **Phase 1 (GPIO/UART/Timer/C startup)** — Without this, Quartz is an academic exercise.
2. **Phase 2 (FreeRTOS/SPI/I2C/branch pred)** — Without this, Quartz loses to GD32VF103 on first evaluation.
3. **Phase 5 (U-mode/ePMP/security)** — Without this, Quartz is locked out of the fastest-growing market segment (M33). The EU Cyber Resilience Act (effective 2027) will make hardware isolation *legally mandatory* for most IoT devices sold in Europe. Build this before the deadline.

Everything else is additive. Phases 3-4 (power/DMA) are important but won't make or break commercial viability. Phase 6-7 (cache/vector) are aspirational and address niche markets.

**The uncomfortable truth:** Quartz could ship Q100 (M0-class) with GPIO+UART+Timer+FreeRTOS and be a viable product TODAY on the CPU core alone. The peripheral gap is 4-6 weeks of work. Everything else is upside.

---

### 7. Resolved Design Decisions

Decisions made during the gap analysis that constrain future implementation:

1. **Cache line size: 16 bytes.** Fits AXI4-Lite 32-bit naturally (4 sequential reads per line fill). No need for AXI4 burst or wider bus. Consistent for both I-cache and D-cache.

2. **D-cache write policy: write-through.** No dirty bits, no writeback buffer, no eviction writes. Every store goes to both cache and bus. Simplifies DMA coherence (software fence only, no snoop protocol). Acceptable performance for MCU class — stores are a minority of traffic.

3. **SoC wrapper architecture: profile-sensitive quartz_soc_top.vhd.** Peripheral instantiation driven by SoC generics (G_UART_COUNT, G_SPI_COUNT, etc.). Board-specific wrappers (quartz_ecp5_top.vhd, future quartz_asic_top.vhd) only do: clock/reset generation, pin mapping, external memory interface. No peripheral logic in board wrappers.

4. **DSP strategy: Zbb first, Zp packed-SIMD later.** Zbb is ratified, compiler-supported, and low effort. Packed SIMD (RVP / custom Zp) can exploit FPGA DSP blocks (2×16 multiply-accumulate on ECP5 MULT18X18D) but needs custom compiler support. Phase 3 vs Phase 5+.

5. **Peripheral register map: follow RISC-V Platform Spec where it exists.** Use standard CLINT/CLIC/Debug register layouts. For custom peripherals (GPIO, UART, SPI, Timer), follow the emerging RISC-V SoC Platform spec drafts where applicable. Where no standard exists, follow STM32/GD32 conventions (familiar to embedded developers).

6. **Security model: U-mode + ePMP + IOPMP (not TrustZone clone).** RISC-V's M+U privilege levels + enhanced PMP achieves TrustZone-equivalent isolation through standard mechanisms. ePMP's MML (Machine Mode Lockdown) goes further than TrustZone — it can constrain M-mode itself. Don't invent non-standard secure world extensions; use the ratified specs (Smepmp, IOPMP draft). Stack limit checking is the one custom addition (no RISC-V standard yet).

7. **Single-issue pipeline.** Dual-issue is not worth the complexity for MCU class. Invest in cache + branch prediction + vector + higher Fmax instead. If dual-issue is ever needed, it's a new core beyond Q1300.

8. **FreeRTOS first, Zephyr second.** FreeRTOS has wider MCU adoption and simpler porting requirements. Zephyr's device tree model is better long-term but requires more infrastructure. Port FreeRTOS in Phase 2 (M-mode), FreeRTOS MPU port in Phase 5 (U-mode), Zephyr in Phase 3.

9. **Vector strategy: Zve32f with chained execution.** Start with VLEN=64, one element per cycle through existing ALU/FPU — no wide datapath, no SIMD ALU. This is the minimum viable vector implementation. Scale VLEN (128, 256) for higher throughput in Q1100/Q1300 profiles. Exploit FPGA DSP blocks for multiply-accumulate but don't depend on them.

10. **Full Cortex-M line coverage.** Q100→Q1300 covers M0 through M85. Every profile is a strict superset of the one below it. No feature is permanently out of scope — only a matter of sequencing.
