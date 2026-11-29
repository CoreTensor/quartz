/*
 * SPDX-FileCopyrightText: 2026 CoreTensor Inc.
 * SPDX-License-Identifier: CERN-OHL-S-2.0
 */

/* Quartz RV32I ECP5 boot linker script
 *
 * .text at 0x80000000 — mapped to on-chip BRAM (read/write)
 * Stack at top of 8KB BRAM (0x80002000)
 *
 * For simple test programs, use .text-only code with register-based state.
 */
ENTRY(_start)

_stack_top = 0x80002000;

SECTIONS {
    . = 0x80000000;
    .text : { *(.text) *(.text.*) }
    .rodata : { *(.rodata) *(.rodata.*) }
    .data : { *(.data) *(.data.*) }
    .bss  : { *(.bss) *(.bss.*) *(COMMON) }
}
