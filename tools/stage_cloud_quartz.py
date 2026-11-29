#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
"""Stage Quartz VHDL sources for SuperSynth cloud synthesis.

Copies all VHDL files needed to synthesize quartz_ecp5_cloud_top into
a clean flat directory suitable for ssynth upload. The cloud worker
analyzes all .vhd files alphabetically and elaborates the --top module.

Usage:
    python3 tools/stage_cloud_quartz.py --profile q100 --output boards/ecp5/cloud-quartz-q100
"""

import argparse
import shutil
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent

# Quartz RTL source list (matches sources.mk)
QUARTZ_PKGS = [
    "common/rtl/safe_numeric_pkg.vhd",
    "common/rtl/axi4lite_pkg.vhd",
    "rtl/quartz_pkg.vhd",
    "rtl/quartz_isa_pkg.vhd",
]

QUARTZ_RTL = [
    "common/rtl/axil_to_regbus.vhd",
    "rtl/axil_master.vhd",
    "rtl/bus_decode.vhd",
    "rtl/irq_sync.vhd",
    "rtl/clint.vhd",
    "rtl/clic.vhd",
    "rtl/regfile.vhd",
    "rtl/fp_regfile.vhd",
    "rtl/rvc_expand.vhd",
    "rtl/alu.vhd",
    "rtl/mul.vhd",
    "rtl/div.vhd",
    "rtl/fpu.vhd",
    "rtl/immgen.vhd",
    "rtl/hazard.vhd",
    "rtl/csr.vhd",
    "rtl/pmp.vhd",
    "rtl/prefetch.vhd",
    "rtl/decode.vhd",
    "rtl/fetch.vhd",
    "rtl/if_id_reg.vhd",
    "rtl/id_ex_reg.vhd",
    "rtl/execute.vhd",
    "rtl/ex_mem_reg.vhd",
    "rtl/memory.vhd",
    "rtl/mem_wb_reg.vhd",
    "rtl/writeback.vhd",
    "rtl/triggers.vhd",
    "rtl/dm.vhd",
    "rtl/dtm.vhd",
    "rtl/cpu_top.vhd",
]

BOARD_FILES = [
    "fpga/ecp5/quartz_boot_rom_synth.vhd",
    "fpga/ecp5/quartz_ecp5_top.vhd",
    "fpga/ecp5/quartz_ecp5_cloud_top.vhd",
    "rtl-build/boards/ecp5/ecp5_evn.lpf",
]

SSYNTHIGNORE = """\
*.bit
*.config
*.json
*.bin
*.elf
*.o
*.hex
*.ld
*.S
*.sh
*.py
*.v
*.md
__pycache__/
Dockerfile
Makefile.inc
hwbuild.yml
"""


def main():
    parser = argparse.ArgumentParser(description="Stage Quartz for cloud synthesis")
    parser.add_argument("--profile", default="q500", help="Product profile (q100, q300, q500)")
    parser.add_argument("--output", required=True, help="Output staging directory")
    args = parser.parse_args()

    out = Path(args.output)
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)

    all_srcs = QUARTZ_PKGS + QUARTZ_RTL + BOARD_FILES
    for src in all_srcs:
        src_path = REPO / src
        if not src_path.exists():
            raise FileNotFoundError(f"Missing: {src_path}")
        shutil.copy2(src_path, out / src_path.name)

    (out / ".ssynthignore").write_text(SSYNTHIGNORE)

    vhd_count = len(list(out.glob("*.vhd")))
    print(f"Staged {vhd_count} VHDL files + constraints in {out}")


if __name__ == "__main__":
    main()
