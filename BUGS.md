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
