#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
"""
Quartz RV32I Assembly to Hex Converter
Convert .S assembly files to .hex format for simulation
Uses riscv64-unknown-elf toolchain with -march=rv32im -mabi=ilp32
"""

import argparse
import subprocess
import sys
from pathlib import Path

# Toolchain commands
AS_CMD = 'riscv64-unknown-elf-as'
LD_CMD = 'riscv64-unknown-elf-ld'
OBJCOPY_CMD = 'riscv64-unknown-elf-objcopy'

# RV32IM assembly flags (default)
AS_FLAGS_BASE = ['-mabi=ilp32']
LD_FLAGS = ['-m', 'elf32lriscv', '-Ttext', '0x80000000']


def assemble_to_hex(input_file, output_file=None, rvc=False, march=None):
    """Convert RV32I assembly to hex format."""
    if not output_file:
        output_file = input_file.with_suffix('.hex')

    obj_file = input_file.with_suffix('.o')
    elf_file = input_file.with_suffix('.elf')
    bin_file = input_file.with_suffix('.bin')

    if march:
        march_flag = f'-march={march}'
    else:
        march_flag = '-march=rv32imafc_zicsr' if rvc else '-march=rv32imaf_zicsr'
    as_flags = [march_flag] + AS_FLAGS_BASE

    try:
        # Assemble
        subprocess.run(
            [AS_CMD] + as_flags + ['-o', str(obj_file), str(input_file)],
            check=True
        )

        # Link
        subprocess.run(
            [LD_CMD] + LD_FLAGS + ['-o', str(elf_file), str(obj_file)],
            check=True
        )

        # Extract binary
        subprocess.run(
            [OBJCOPY_CMD, '-O', 'binary', str(elf_file), str(bin_file)],
            check=True
        )

        # Convert to hex (one 32-bit word per line)
        with open(bin_file, 'rb') as f, open(output_file, 'w') as out:
            while True:
                data = f.read(4)
                if not data:
                    break
                data = data.ljust(4, b'\0')
                word = int.from_bytes(data, byteorder='little')
                out.write(f'{word:08x}\n')

    except subprocess.CalledProcessError as e:
        print(f"Assembly failed: {e}")
        return False
    finally:
        # Clean up intermediate files (keep .elf for QEMU difftest)
        for f in [obj_file, bin_file]:
            f.unlink(missing_ok=True)

    return True


def main():
    parser = argparse.ArgumentParser(description='Quartz RV32I Assembly to Hex Converter')
    parser.add_argument('input', help='Input .S file')
    parser.add_argument('-o', '--output', help='Output .hex file')
    parser.add_argument('--rvc', action='store_true',
                        help='Enable RVC (compressed instructions): use -march=rv32imc_zicsr')
    parser.add_argument('--march', type=str, default=None,
                        help='Override -march flag (e.g. rv32im_zicsr)')

    args = parser.parse_args()

    input_file = Path(args.input)
    output_file = Path(args.output) if args.output else None

    if not input_file.exists():
        print(f"Input file {input_file} not found")
        return 1

    if assemble_to_hex(input_file, output_file, rvc=args.rvc, march=args.march):
        return 0
    else:
        return 1


if __name__ == '__main__':
    sys.exit(main())
