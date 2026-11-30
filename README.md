<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Quartz RV32 microcontroller core

Quartz is a configurable VHDL-2008 RV32 CPU for embedded control within
the CoreTensor RTL family. It targets machine-mode firmware with a
single-issue, five-stage pipeline and independent instruction and data
AXI4-Lite ports. The integrator selects the execution and interrupt
features required by the design.

```mermaid
flowchart LR
    ROM["Instruction memory"] --> IF["Fetch and optional decompression"]
    IF --> CORE["In-order RV32 pipeline"]
    CORE <--> DATA["Data memory and peripherals"]
    IRQ["Platform interrupt controller"] --> CORE
```

| Feature | Current RTL |
| --- | --- |
| Execution | RV32IM with Zicsr. Generics add compressed instructions, single-precision floating point and atomics. |
| Memory | Separate AXI4-Lite instruction and data masters, optional instruction prefetch and up to 16 PMP entries. The core runs in machine mode. |
| Interrupts and debug | Legacy machine interrupts or a CLIC sideband. Optional JTAG debug and triggers. CLIC and CLINT register blocks are instantiated by the platform. |
| Product profiles | Q100 is the base configuration, Q300 adds compressed instructions, CLIC, PMP and prefetch, and Q500 adds floating point and atomics. Wrapper defaults and known limitations affect the realized feature set. |

See [BUGS.md](BUGS.md) for profile inheritance, FP load/store and
interrupt behavior with the current RTL.

## Build and verify

```sh
git clone https://github.com/CoreTensor/quartz.git
cd quartz
make setup
make gen-tests-quartz
make check
make debug-tests-quartz
```

Validation uses GHDL, Python 3, RISC-V binutils and QEMU RV32.
Generate the ISA tests separately on a fresh checkout so the next
make invocation discovers the full suite. The ECP5 reference
integration includes a BRAM boot image and interrupt peripherals.

See [DESIGN.md](DESIGN.md) for architecture, [ROADMAP.md](ROADMAP.md) for planned work, and [CONTRIBUTING.md](CONTRIBUTING.md) for workflow.

## License

Copyright 2026 CoreTensor Inc.

This source describes Open Hardware and is licensed under the CERN-OHL-S v2
(CERN Open Hardware Licence Version 2 - Strongly Reciprocal). You may
redistribute and modify this source and make products using it under the
terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl). This source is
distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING OF
MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
Please see the CERN-OHL-S v2 for applicable conditions.

Source location: https://github.com/CoreTensor/quartz

CoreTensor Inc. also offers alternative commercial licensing for
proprietary integration.

See [LICENSE](LICENSE).
