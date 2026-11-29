<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-S-2.0
-->

# Quartz roadmap

Future work only. What exists is described in [DESIGN.md](DESIGN.md);
known bugs are tracked in BUGS.md. The goal is a Cortex-M-class product
line (M0 through M7, M33 and M55 equivalents) from one parameterized
source, each feature behind a generic so that disabled features cost no
area.

## Recommended order

The CPU core is ahead of the rest of the system: there is no
general-purpose I/O, serial port, timer, DMA, C runtime or RTOS port, so
nothing can be evaluated with real firmware. Peripherals and software come
first (every tier needs them), then security (the M23/M33 tier), then
performance, then vectors.

1. **Minimum viable MCU.** Bidirectional GPIO, UART, general-purpose
   timer/PWM, watchdog; C startup and linker script; hand-written HAL
   headers; blinky and UART-echo examples.
2. **RTOS-ready.** Branch prediction option A (BTFNT + RAS); SPI and I2C
   masters; more timers; FreeRTOS port; SVD file; debug-module memory
   access plus an OpenOCD target config; CoreMark baseline.
3. **Power and bit manipulation.** Low-power steps 1-3 (PMCR CSR,
   SLEEPONEXIT, clock enables), RTC, PMU and WIC; Zbb; CRC unit;
   performance counters; Zephyr port.
4. **DMA.** DMA controller and multi-master arbitration; bimodal BHT
   (branch prediction option B); SVD-generated headers; C driver library.
5. **Security isolation (M33 class).** U-mode, Smepmp, stack-limit
   checking, IOPMP (needs DMA), secure boot ROM, FreeRTOS MPU port.
6. **Caches (M7 class).** I-cache, D-cache, DMA coherence, BTB (option
   C), full performance-counter set, profile-driven `quartz_soc_top`.
7. **Vectors (M55/M85 class).** Zve32f.

## Target profile ladder

Each profile is a superset of the one below it. Q100/Q300/Q500 exist
today (`rtl/profiles.toml`); the columns list what each should gain.
Area figures are estimates in ECP5 LUT4s.

| Profile | Class | CPU additions | SoC | Area |
|---|---|---|---|---|
| Q100 | M0/M0+ | none | GPIO, UART, timer, watchdog | ~4K |
| Q100S | M23 | U-mode, Smepmp, stack limit | as Q100 | ~5K |
| Q300 | M3/M4 | branch prediction, Zbb, low power, bus timeout 1024, 3 HPM counters | + SPI, I2C, 2 timers, 2-ch DMA | ~7K |
| Q500 | M4F | + 4 KB I-cache, 128-entry BHT, 6 HPM counters | + 2 SPI, 2 I2C, 4 timers, 4-ch DMA, CRC | ~12K |
| Q700 | M7 | + 8 KB I/D caches, 256-entry BHT, 29 HPM counters | full peripheral set | ~18K |
| Q900 | M33 | Q500 + U-mode, Smepmp, stack limit, IOPMP | + secure boot | ~15K |
| Q1100 | M55 | Q900 + Zve32f (VLEN 128), 8 KB I/D caches | + IOPMP | ~25K |
| Q1300 | M85 | Q1100 + VLEN 256, 256-entry BHT, larger caches | full | ~35K |

Q100 fits an ECP5-25K, Q500/Q900 an ECP5-45K, Q700 and up need the 85F or
larger parts.

## CPU core

### Branch prediction

**Goal.** Cut the taken-branch penalty. Today the front end always
fetches sequentially: JAL redirects from ID (1 cycle), taken conditional
branches and every JALR (including returns) redirect from EX (2 cycles).
With 20% branches (50% taken), 5% JAL and 3% JALR this is a CPI of about
1.31.

**Approach**, in three options behind `G_BRANCH_PRED` (and
`G_BHT_ENTRIES`, 0 = static):

| Option | Contents | Predict in | Est. CPI | Cost (LUT4 / FF) |
|---|---|---|---|---|
| A | BTFNT (backward taken, forward not taken; sign bit `instr(31)`), 4-entry return address stack | ID | ~1.14 | ~30-40 / ~140 |
| B | A with a 128-entry 2-bit bimodal BHT (LUT RAM, read in ID, updated from EX) instead of BTFNT | ID | ~1.08 | ~60-80 / ~160 |
| C | 256-entry BHT, 32-entry BTB (tag + target, LUT RAM; BRAM from 64 entries), RAS | IF | ~1.04 | ~200-250 / ~200 |

Start with A; it gets most of the benefit, mainly because the RAS turns
returns (the bulk of JALRs) into 1-cycle ID redirects. Gshare or a
tournament predictor gains about 0.016 CPI over bimodal; not worth it.

**Details.**

- ID-stage prediction reuses the existing `pc_target_id` adder
  (`if_id.pc + imm`): a predicted-taken branch redirects like JAL.
- RAS rules (ISA manual table 2.1): push PC+4 (or PC+2) on JAL/JALR with
  rd in {x1, x5}; pop on JALR with rs1 in {x1, x5} and rd not equal to
  rs1; both link registers means pop then push. A popped return redirects
  in ID; EX still verifies the JALR target.
- Add `predicted_taken` to `id_ex_t`. Mispredict in EX when
  `branch and (predicted_taken xor branch_taken)`; recover to the
  branch's PC+2/4 (predicted taken, not taken) or `pc_branch`.
- Redirect priority becomes trap > MRET > mispredict > JALR >
  predicted taken / RAS pop > JAL in ID; `branch_taken` in the flush and
  `pc_src` logic is replaced by `mispredict`.
- New `rtl/bpu.vhd` (~200 lines for A, ~350 for B, ~600 for C, which also
  reworks fetch and puts the BTB lookup on the IF critical path). Sketch:

```vhdl
entity quartz_bpu is
    generic (G_DYNAMIC : boolean := false; G_BHT_SIZE : natural := 128;
             G_RAS_DEPTH : natural := 4);
    port (clk, rst : in std_logic;
          -- ID: prediction
          id_pc : in word_t; id_is_branch, id_imm_sign : in std_logic;
          id_is_call, id_is_return : in std_logic; id_link_addr : in word_t;
          predict_taken : out std_logic; ras_target : out word_t;
          ras_valid : out std_logic;
          -- EX: update
          ex_valid : in std_logic; ex_pc : in word_t;
          ex_taken, ex_mispredict : in std_logic);
end entity;
```

### Zbb bit manipulation

Ratified, compiler-supported, cheap: CLZ, CTZ, CPOP, REV8, ORC.B,
MIN/MAX[U], ANDN/ORN/XNOR, ROL/ROR/RORI, SEXT.B/H, ZEXT.H. About 30 new
decode entries and a wider ALU mux behind `G_ZBB`; add `_zbb` to the
profile `-march` and difftest it against QEMU. Covers the bit-twiddling
part of the Cortex-M DSP gap (CLZ, popcount). Packed SIMD (P extension)
using the ECP5 MULT18X18D 2x16 multiply-accumulate is a later option that
needs custom compiler support.

### Hardware performance counters

`mhpmcounter3-31`/`mhpmevent3-31` with a parameterized count
(`G_HPM_COUNTERS`, 0-29); unimplemented counters read zero. Events: stall
cycles by cause (load-use, bus, MUL/DIV/FPU), branch mispredicts, cache
misses once caches exist. The equivalent of the Cortex-M DWT counters.
Low effort; extend `mcountinhibit` to the new bits.

### Caches

`G_ICACHE_SIZE_KB` and `G_DCACHE_SIZE_KB` (0 = none, up to 16).
Direct-mapped, 16-byte lines (four AXI4-Lite beats, so no burst bus is
needed), tag and data in block RAM (4 KB is about 4 DP16KD). The I-cache
replaces the prefetch buffer as the main fetch-latency fix; every fetch
currently goes to the bus. The D-cache is write-through with no dirty
state; DMA coherence is by software (invalidate on a fence or a DMA
invalidate input). FENCE.I must invalidate the I-cache (it is a no-op
today).

### U-mode

M+U privilege for task isolation (the basis of the FreeRTOS MPU port and
of the M33-class story). About 500 lines behind `G_U_MODE`: writable
`mstatus.MPP`, a current-privilege register, CSR privilege checks
(illegal on M-only CSRs from U), ECALL from U (cause 8), MRET to MPP, PMP
enforcement of unlocked entries and default-deny for U-mode accesses,
`misa.U`.

### Smepmp (enhanced PMP)

The `mseccfg` CSR with MML (machine-mode lockdown: PMP rules also
constrain M-mode, and M cannot execute U regions), MMWP (deny unmatched
M-mode accesses) and RLB (rule-locking bypass for boot). About 100 lines
on top of `pmp.vhd` and the CSR block, behind `G_EPMP`. Needs U-mode to
be meaningful. Together with U-mode and IOPMP this is the
RISC-V counterpart of TrustZone-M (no SAU/IDAU, secure-gateway
instructions or banked registers needed).

### Stack-limit checking

No RISC-V standard exists; add a custom CSR pair (`mstklim`, `ustklim`)
behind `G_STACK_LIMIT` and trap when a write to x2 (SP) goes below the
limit, before the stack overflows into other memory. Equivalent to Cortex-M33
MSPLIM/PSPLIM; about 50 lines. Pick the CSR addresses from the custom
range and define the trap cause.

### Zve32f vector extension (long term)

Embedded vector subset (32-bit elements, single-precision float),
`G_VECTOR` and `G_VLEN` (64/128/256). Start with chained execution, one
element per cycle through the existing ALU/FPU, VLEN 64, with no wide
datapath; widen later. The vector register file is block-RAM backed
(VLEN 128: 32 x 128 bits). Map multiply-accumulate onto MULT18X18D
blocks. Validate with GCC/LLVM auto-vectorized FIR, FFT and matrix
kernels and a small TinyML demo. Very high effort.

### Debug module memory and FP access

The debug module only supports Access Register for GPRs and a subset of
CSRs. GDB through OpenOCD also needs memory access (System Bus Access, or
a program buffer with Access Register `postexec`) and FP register access
(regno `0x1020-0x103F`). Add before writing the OpenOCD target config.
The profiles also need a way to enable `G_DEBUG` (the ECP5 top hardwires
it off).

## Low-power modes

Today WFI only stalls the pipeline; every flip-flop still sees the clock.

**Steps** (1-3 are useful on ECP5; 4-7 mainly matter for ASIC):

1. **PMCR CSR** (vendor CSR `0x7C1`, next to the simulation-halt CSR
   `0x7C0`), behind `G_LOW_POWER`. Bits: 0 SLEEPDEEP, 1 SLEEPONEXIT,
   2 SEVONPEND, 3 SLP_PERIPH_EN (reset 1), 7:4 WAKEUP_CAUSE (RO),
   15:8 WIC_ENABLE, 31 SLEEP_STATUS (RO). Split into PMCR/PMSR at
   `0x7C2` if it grows.
2. **SLEEPONEXIT**: in the WFI process, set `wfi_active` on `mret_exec`
   when the bit is set, so interrupt-driven code sleeps between handlers
   without returning to the main loop.
3. **Clock enables**: a `cpu_clk_en` output and register clock enables on
   the pipeline, register files and CSRs during sleep; per-peripheral
   enables in the SoC. ECP5 has no BUFGCE, so use register CE (expect a
   20-30% datapath power cut; the clock tree still toggles). For ASIC, a
   latch-based ICG cell (`quartz_icg.vhd`, bypassed when `G_FPGA`).
4. **PMU** (`quartz_pmu.vhd`, ~200 lines) on an always-on clock: states
   RUN, SLEEP, DEEP_SLEEP_ENTRY, DEEP_SLEEP, PLL_WAIT, WAKING. Ports:
   `sleep_req`/`sleep_deep`/`sleep_ack`, `wic_wakeup`, `cpu_clk_en`,
   `periph_clk_en`, `pll_enable`, `pll_locked`, `cpu_rst_req`,
   `vreg_enable`, `pmu_state`. On ECP5, drive the EHXPLLL power-down /
   clock-enable inputs and wait for LOCK (~100 us).
5. **WIC** (`quartz_wic.vhd`, ~80 lines): synchronizers (reuse
   `irq_sync`) on the interrupt lines, wake pin and RTC alarm, an enable
   mask, OR into `wic_wakeup`.
6. **RTC** (`quartz_rtc.vhd`, ~120 lines): always-on counter with
   compare/alarm, registers CNT/CMP/CTRL/PRESCALE at offsets 0-0xC; 64-bit
   or split counter for long periods; a 2-flop synchronizer suffices for
   reads at 32 kHz. ECP5 OSCG (~2.4 MHz / DIV, +/-50%) works as an
   always-on clock but not as a timebase; accurate time needs a
   32.768 kHz crystal.
7. **Deep-sleep integration** in the ECP5 top: PMU, PLL control, OSCG,
   RTC; test the wake sequence.

ASIC-only follow-ons: power domains (always-on: RTC/WIC/PMU; switchable
peripheral and CPU domains), isolation cells, UPF, retention flops for
the PC and key CSRs, staged power switches, level shifters if voltages
differ.

**Open questions.**

- SEVONPEND without a WFE instruction: should a masked pending interrupt
  wake WFI?
- Should `mtime` keep running in deep sleep (always-on domain, slower
  rate) or freeze?
- Expose a read-only worst-case wake-latency CSR?
- Vendor CSR `0x7C1` or wait for a standard sleep-control CSR?

## SoC and peripherals

Factor the peripherals out of the board top into a reusable
`quartz_soc_top.vhd` whose generics (`G_GPIO_WIDTH`, `G_UART_COUNT`,
`G_SPI_COUNT`, `G_I2C_COUNT`, `G_TIMER_COUNT`, `G_DMA_CHANNELS`,
`G_WATCHDOG`, `G_RTC`, `G_CRC`, `G_IOPMP`) the profiles drive; board tops
then only do clocks, reset and pins. Register maps follow RISC-V platform
specs where they exist (CLINT, CLIC, debug), otherwise STM32/GD32
conventions.

| Peripheral | Effort | Notes |
|---|---|---|
| GPIO | ~200 lines | Today only a 7-bit output register in the ECP5 top. Per-pin direction, input, open drain, rise/fall/level interrupts |
| UART | ~250 lines | TX/RX, 16-deep FIFOs, baud divider, parity/stop options, interrupts, overrun/framing flags |
| Timer/PWM | ~400 lines | 32-bit counter, prescaler, up/down/center modes, 2-4 capture/compare channels, PWM, one-pulse. `mtime` is not a general-purpose timer |
| Watchdog | ~100 lines | Window mode, write-once enable, independent or prescaled clock |
| SPI master | ~300 lines | CPOL/CPHA, clock divider, 8/16/32-bit frames, FIFOs, chip selects |
| I2C master | ~400 lines | 100/400 kHz, clock stretching, repeated start, 7-bit addresses |
| DMA | ~800 lines | 2-4 channels, mem/peripheral, priorities, circular mode, completion interrupt; needs a second AXI4-Lite master and arbitration on the data bus. `common` has DMA building blocks to evaluate |
| IOPMP | High | Per-master access control so DMA cannot bypass PMP; follow the RISC-V IOPMP specification. After DMA |
| CRC | ~150 lines | CRC-32/16/8; low priority |
| Secure boot ROM | Medium | Verify the firmware image hash before jumping |
| ADC | Medium | Generic SPI-ADC bridge; no analog IP |

## Software

| Item | Notes |
|---|---|
| C startup + linker script | `crt0.S`: zero BSS, copy `.data`, enable FP (`mstatus.FS`), call `main`. Generalize `fpga/ecp5/quartz_boot.ld` for RAM, flash and XIP layouts |
| HAL headers, SVD | Register definitions, hand-written first; then an SVD file and generated headers (`svd2header`) |
| FreeRTOS | Adapt an existing RISC-V port: context switch via `mepc`/`mstatus`, tick from `mtimecmp`, CLIC levels as priorities. MPU port after U-mode |
| OpenOCD | Target config (IDCODE `0x10E31913`, memory map); needs debug-module memory access first |
| Zephyr | After FreeRTOS; device tree maps onto the parameterized SoC |
| CoreMark | Report CoreMark/MHz |
| Drivers | Per-peripheral C drivers with a common init/config/read/write/irq API |

## ASIC readiness

- Remove the reliance on signal initial values (`fetch.vhd` and others);
  reset must be the only initialization.
- ICG-based clock gating, power domains and retention as above.

## Decisions and non-goals

- Single issue. Dual issue would need a pipeline redesign; spend the
  effort on caches, prediction, vectors and Fmax instead.
- No double-precision FPU unless an application needs it.
- Crypto accelerators and an on-chip flash controller only on demand
  (software AES/SHA and SPI XIP suffice).
- Security uses standard mechanisms (U-mode, Smepmp, IOPMP); the only
  custom addition is stack-limit checking.
- FreeRTOS before Zephyr.

## References

- RISC-V Privileged Architecture (PMP, Smepmp, counters, U-mode)
- RISC-V Core-Local Interrupt Controller (CLIC) specification
- RISC-V Debug Specification 0.13.2
- RISC-V Bit-Manipulation (Zbb) and Vector (Zve32f) specifications
- RISC-V IOPMP specification
- Lattice ECP5 sysCLOCK PLL (EHXPLLL, OSCG) and sysDSP (MULT18X18D)
  usage guides
