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
- **Cause:** the difftest list is a wildcard expanded when make parses the
  makefiles, before the test-generation prerequisite creates the generated
  tests.
- **Origin:** g6.

## Board-level ECP5 synthesis runs out of memory

- **Symptom:** `make docker-synth-quartz-ecp5` is killed (exit 137) in yosys
  with `--memory=30g` and with `--memory=55g`.
- **Cause:** the board flow (`ECP5_DSP_FLOW` with `share -aggressive`,
  `fpga/ecp5/ecp5.mk`) exhausts memory in the resource-sharing pass. Plain
  `synth_ecp5` of `quartz_cpu_top` takes ~5 s and ~178 MB, so the
  aggressive sharing step is the culprit.
- **Origin:** g6 (same failure there).

## Compressed FP loads and stores decode as illegal

- **Cause:** `rtl/rvc_expand.vhd` handles quadrant 0 funct3 000/010/110 and
  quadrant 2 funct3 000/010/100/110 only, so C.FLW, C.FSW (quadrant 0,
  011/111) and C.FLWSP, C.FSWSP (quadrant 2, 011/111) trap as illegal. GAS
  emits them for profiles built with `-march=rv32imafc` (Q500), while
  `misa` advertises both C and F. No ISA test uses compressible flw/fsw.

## Suspected (found by code reading, not yet confirmed)

- **FSW data hazard:** the hazard unit's FP-source checks use `is_fpu_d`,
  which is 0 for FSW, and FP has no forwarding, so FADD->FSW or FLW->FSW
  back to back may store a stale value.
- **Side effects before an older trap:** CSR writes commit in EX and
  stores/AMO reads complete in MEM, before an older instruction's trap or
  interrupt is taken at WB, so they can happen twice after the handler
  returns; the AMO FSM starts without checking `trap_entry`.
- **AMO/SC and PMP:** the AMO/SC write phase is checked as a read (or not
  at all for SC); AMO write-phase bus errors are ignored; a misaligned AMO
  raises cause 4 instead of 6.
- **PMP regions ending at 0xFFFFFFFF never match:** the 30-bit `upper`
  bound overflows to 0 for such NAPOT/NA4 entries.
- **Legacy vectored mode:** `trap_vec_target_r` uses the previous cycle's
  `trap_cause`, so an interrupt pending in the same cycle the trap fires
  may vector through the stale cause.
- **WFI outside CLIC mode** wakes only with `mstatus.MIE=1`; the spec wakes
  on a pending enabled interrupt regardless of MIE.
- **CLIC:** `mnxti` writes set mstatus MIE/MPIE from the pointer value and
  overwrite `mcause.mpil`; edge-triggered pending bits are not cleared on
  SHV vectoring (check against the CLIC spec).
- **Triggers:** action 0 (breakpoint exception) does nothing, and with
  `G_DEBUG=false` (all profiles and the FPGA top) trigger hits are ignored
  even though Q300/Q500 set `G_TRIGGERS=2`.
- **CSR hazards** compare exact addresses, so aliased CSRs back to back
  (fcsr/frm/fflags, mstatus.FS, mnxti) may read stale values.
- **Missing illegal-instruction traps:** unimplemented CSRs, writes to
  read-only CSRs, and reserved FP rounding modes 101/110.
- **Smaller:** CLINT `mtime_hi` lags one cycle after the low word wraps;
  a late AXI response after a bus timeout is not discarded; FENCE.I does not
  flush the prefetch buffer; the CLIC arbiter handles at most 32 sources
  but the generic is unbounded.
