<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Known bugs

Open bugs only. The commit that fixes a bug deletes its entry; git history
records the fix.

## Difftest list misses generated tests on a fresh clone

- **Symptom:** a fresh clone's first `make check` (and CI) checks 246
  difftest items; later runs check 362.
- **Cause:** `ALL_QUARTZ_ISA_TEST_NAMES` (`tests/tests.mk` line 8) is a
  `$(wildcard tests/isa/*.S)` expanded when make parses the makefiles,
  before the `gen-tests-quartz` prerequisite of `check-quartz`
  (`quartz.mk`) writes the 116 generated tests; only 30 `.S` files are
  tracked in git.
- **Origin:** g6.

## Board-level ECP5 synthesis runs out of memory

- **Symptom:** `make docker-synth-quartz-ecp5` is killed (exit 137) in yosys
  with `--memory=30g` and with `--memory=55g`.
- **Cause:** the board flow (`ECP5_DSP_FLOW` with `share -aggressive`,
  `fpga/ecp5/ecp5.mk` line 51) exhausts memory in the resource-sharing
  pass. Plain `synth_ecp5` of `quartz_cpu_top` takes ~5 s and ~178 MB, so
  the aggressive sharing step is the culprit.
- **Origin:** g6 (same failure there).

## FLW and FSW ignore their address offset

- **Symptom:** `flw f3, 8(a1)` loads from `0(a1)`; `fsw f3, 4(a1)` stores
  to `0(a1)` (confirmed in simulation on `tb_cpu_quartz`).
- **Cause:** `rtl/immgen.vhd` (case at lines 30-44) has no `OP_LOAD_FP` or
  `OP_STORE_FP` branch, so the immediate is zero for both; `alu_src` in
  `rtl/cpu_top.vhd` selects that zero immediate as the address offset. The
  ISA tests only use offset 0.

## Compressed FP loads and stores decode as illegal

- **Cause:** `rtl/rvc_expand.vhd` handles quadrant 0 funct3 000/010/110 and
  quadrant 2 funct3 000/010/100/110 only (the `when others` arms at lines
  122 and 367), so C.FLW, C.FSW (quadrant 0, 011/111) and C.FLWSP, C.FSWSP
  (quadrant 2, 011/111) trap as illegal. GAS emits them for profiles built
  with `-march=rv32imafc` (Q500), while `misa` advertises both C and F. No
  ISA test uses compressible flw/fsw.

## FSW stores a stale FP value after a dependent FP write

- **Symptom:** `fadd.s f2, f1, f1` followed directly by `fsw f2, 0(a1)`
  stores the old `f2` (confirmed in simulation; with four NOPs in between
  the value is correct).
- **Cause:** the FP-source hazard checks in `rtl/hazard.vhd` are enabled by
  `id_uses_fp_rs1/2/3 => is_fpu_d` (`rtl/cpu_top.vhd` line 740), and
  `rtl/decode.vhd` (OP_STORE_FP, line 310) sets `fp_src2` but not `is_fpu`
  for FSW. FP has no forwarding, so FSW takes `id_ex.fp_rs2_val`
  (`store_data_mux`, line 972) from the register file before the producer
  (FPU op or FLW) has written back.

## Q100 and Q300 builds have the A extension enabled

- **Cause:** `rtl/profiles.toml` sets `G_ATOMICS` only for Q500, and
  `tools/quartz_profile.py` emits only the generics a profile lists
  (`--ghdl-flags`, `--synth-wrapper`). The omitted generic falls back to
  `G_ATOMICS := true` in `sim/tb_cpu.vhd` (line 28) for the profile
  difftests and in `fpga/ecp5/quartz_ecp5_top.vhd` (line 36) for FPGA
  builds, so Q100/Q300 hardware decodes AMOs and sets `misa.A` although
  their `-march` has no `a`.

## Floating-point flag and CSR-alias reads can be stale

- **Symptom:** `fdiv.s` by zero followed directly by `csrr a1, fflags`
  reads 0; a later read returns DZ (confirmed in simulation).
- **Cause:** CSRs are read in ID and written at the end of EX. The only
  CSR interlock, `csr_hazard` (`rtl/cpu_top.vhd` line 520), compares the
  exact CSR address of two CSR instructions. It misses the FP flag update
  from EX (`fp_flags_we`, line 1784) and the `mstatus.FS` update at WB,
  and aliased pairs back to back (`fflags`/`frm`/`fcsr`, `mstatus` via
  `mnxti`) also read the value from before the write.

## Legacy vectored interrupts can use the previous cycle's cause

- **Cause:** `trap_vec_target_r` (`rtl/cpu_top.vhd` line 1298) registers
  `mtvec_base + 4*trap_cause` every cycle, and `pc_target` uses that
  registered value when an interrupt traps in vectored mode. When an
  interrupt is taken in the first cycle it is pending, the previous cycle's
  `trap_cause` was the idle default `MCAUSE_M_TIMER` (`rtl/csr.vhd`
  interrupt process), so external and software interrupts vector to
  `base + 0x1C`. `mcause` is still correct. The reference SoCs connect only
  `mtip`, which hides it.

## WFI outside CLIC mode needs mstatus.MIE

- **Cause:** `wfi_stall` (`rtl/cpu_top.vhd` line 513) and the WFI process
  release only on `interrupt_pending`, which `rtl/csr.vhd` (line 340)
  computes only when `mstatus.MIE=1`. The spec wakes WFI on any pending
  interrupt enabled in `mie`, regardless of `mstatus.MIE`, so a
  `csrci mstatus, 8; wfi` idle loop never wakes.

## Triggers have no effect without G_DEBUG, and action 0 does nothing

- **Cause:** `trigger_hit` is consumed only by the debug FSM inside
  `gen_debug` (`rtl/cpu_top.vhd` line 1699) and only with action 1.
  `rtl/triggers.vhd` (line 154) accepts action 0 (breakpoint exception, the
  reset value), but nothing raises the exception. Q300/Q500 set
  `G_TRIGGERS=2` and the ECP5 top hardwires `G_DEBUG => false`, so their
  trigger CSRs are writable but inert.

## PMP NAPOT/NA4 regions ending at 0xFFFFFFFF never match

- **Cause:** the pre-decode in `rtl/csr.vhd` computes the exclusive upper
  bound in 30 bits (`v_upper := v_addr + 1` line 957, `v_lower + v_mask + 1`
  line 962). For a region ending at the top of memory, including the
  all-ones whole-address-space NAPOT entry, it wraps to 0 and
  `addr < upper` in `rtl/pmp.vhd` is never true.

## AMO error handling

- **Cause:**
  - `rtl/memory.vhd` has no AMO input; AMOs decode with `mem_read=1`, so a
    misaligned AMO raises load-misaligned (cause 4, lines 172-176) instead
    of store/AMO-misaligned (6).
  - The AMO FSM (`rtl/cpu_top.vhd` line 1944) checks only the upstream
    `ex_mem.exc`, not the misalign, PMP or bus-error fault the MEM stage
    raises, so it still performs the write phase for a faulting AMO.
  - The write phase runs after the AMO has left MEM, so the PMP data port
    (`pmp_d_access`, line 529) never checks it as a write; SC.W has
    `mem_read=mem_write=0` and gets no PMP check at all.
  - `AMO_WRITE_WAIT` (line 2012) ignores `dbus_error_s`, so a write-phase
    bus error is lost.

## mnxti writes corrupt mstatus.MPIE

- **Cause:** a CSRRS/CSRRC to `mnxti` writes `mstatus.MIE/MPIE` from
  `csr_wdata` (`rtl/csr.vhd` line 831), but `csr_wdata` is the `mnxti`
  read value (the handler pointer, or 0) combined with the operand, so
  MPIE takes bit 7 of the pointer.

## Missing illegal-instruction traps

- **Cause:** accesses to unimplemented CSRs read zero and ignore writes
  (`rtl/csr.vhd` read mux `when others`, line 543; write case line 899),
  writes to read-only CSRs (`mvendorid` etc.) are ignored, and
  `rtl/decode.vhd` does not check the rounding-mode field of OP-FP/FMA
  instructions, so reserved modes 101/110 (and dynamic mode with an invalid
  `frm`) execute instead of trapping.

## Suspected (found by code reading, not yet confirmed)

- **Side effects before an older trap:** CSR writes commit in EX and
  stores/AMO reads complete in MEM, before an older instruction's trap or
  interrupt is taken at WB, so they can happen twice after the handler
  returns. Not reproduced on `tb_cpu_quartz`, whose fetch latency leaves
  bubbles between instructions.
- **MRET drops the instruction just before it:** `mret_exec` is part of
  `ex_mem_flush_hard` (`rtl/cpu_top.vhd` line 1398), which also flushes
  MEM/WB while the instruction older than MRET is in MEM. `tests/isa/c_ebreak.S`
  pads with a NOP for this reason; not reproduced without the NOP on
  `tb_cpu_quartz` (fetch bubbles again).
- **CLIC:** `mnxti` writes overwrite `mcause.mpil` with the current level;
  edge-triggered pending bits are not cleared on SHV vectoring or an
  `mnxti` claim (check against the CLIC spec).
- **Smaller:** CLINT `mtime_hi` lags one cycle after the low word wraps;
  a late AXI response after a bus timeout is not discarded; FENCE.I does not
  flush the prefetch buffer or the instructions already in the pipeline;
  the CLIC arbiter handles at most 32 sources but the generic is unbounded.
