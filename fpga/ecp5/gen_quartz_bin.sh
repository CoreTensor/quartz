#!/bin/bash
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
# Build Quartz RV32I test program for BRAM boot
# Output: raw binary suitable for gen_boot_rom.py
#
# Usage: ./gen_quartz_bin.sh [--march <march>] <source.S> [output.bin]
#   Default output: same basename as source with .bin extension
#   --march: explicit -march string (overrides auto-detect)
set -euo pipefail

cd "$(dirname "$0")"

# Parse optional --march flag
MARCH=""
if [[ "${1:-}" == "--march" ]]; then
    MARCH="$2"
    shift 2
fi

SRC="${1:?Usage: gen_quartz_bin.sh [--march <march>] <source.S> [output.bin]}"
BASE="${SRC%.S}"
OUT="${2:-${BASE}.bin}"

# If no explicit --march, auto-detect from source
if [[ -z "$MARCH" ]]; then
    MARCH="rv32imc_zicsr"
    if grep -qE '\b(fadd|fsub|fmul|fdiv|fsqrt|fmadd|fmsub|fnmadd|fnmsub|fsgnj|fsgnjn|fsgnjx|fmin|fmax|feq|flt|fle|fclass|fcvt\.[ws]|fmv\.[wx]|flw|fsw)\b' "${SRC}"; then
        MARCH="rv32imfc_zicsr"
    fi
fi

echo "=== Assembling ${SRC} (${MARCH}) ==="
riscv64-unknown-elf-as -march="${MARCH}" -mabi=ilp32 -o "${BASE}.o" "${SRC}"

echo "=== Linking (.text at 0x80000000) ==="
riscv64-unknown-elf-ld -m elf32lriscv -T quartz_boot.ld -o "${BASE}.elf" "${BASE}.o"

echo "=== Extracting binary ==="
riscv64-unknown-elf-objcopy -O binary "${BASE}.elf" "${OUT}"

echo "=== Disassembly ==="
riscv64-unknown-elf-objdump -d "${BASE}.elf"

echo "=== Done ==="
ls -la "${OUT}"
