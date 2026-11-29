-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Core Types Package
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package quartz_pkg is

    -- Core data types (32-bit XLEN)
    subtype word_t is std_logic_vector(31 downto 0);
    subtype byte_t is std_logic_vector(7 downto 0);

    -- Register file
    subtype reg_addr_t is unsigned(4 downto 0);  -- 0-31 registers

    -- Memory access size encoding (funct3 for load/store)
    subtype mem_size_t is std_logic_vector(2 downto 0);

    -- Exception code (internal pipeline encoding)
    subtype exc_code_t is std_logic_vector(3 downto 0);

    -- CSR types
    subtype csr_addr_t is std_logic_vector(11 downto 0);

    -- CLIC types
    subtype clic_id_t is unsigned(11 downto 0);
    subtype clic_level_t is unsigned(7 downto 0);

    -- GPR array
    type gpr_array_t is array (0 to 31) of word_t;

    -- FPR array (floating-point register file)
    type fpr_array_t is array (0 to 31) of word_t;

    -- Exception causes (RV32I, machine mode only)
    -- Values match RISC-V mcause codes directly (no remapping needed)
    constant EXC_NONE              : exc_code_t := "1111";  -- sentinel, not a spec code
    constant EXC_INST_MISALIGN     : exc_code_t := "0000";  -- mcause 0
    constant EXC_INST_ACCESS_FAULT : exc_code_t := "0001";  -- mcause 1
    constant EXC_ILLEGAL_INSTR     : exc_code_t := "0010";  -- mcause 2
    constant EXC_BREAKPOINT        : exc_code_t := "0011";  -- mcause 3
    constant EXC_LOAD_MISALIGN     : exc_code_t := "0100";  -- mcause 4
    constant EXC_LOAD_ACCESS_FAULT : exc_code_t := "0101";  -- mcause 5
    constant EXC_STORE_MISALIGN    : exc_code_t := "0110";  -- mcause 6
    constant EXC_STORE_ACCESS_FAULT: exc_code_t := "0111";  -- mcause 7
    constant EXC_ECALL_MMODE       : exc_code_t := "1011";  -- mcause 11

    ---------------------------------------------------------------------------
    -- PMP (Physical Memory Protection) types
    ---------------------------------------------------------------------------
    -- Address matching mode (pmpcfg.A field)
    constant PMP_OFF   : std_logic_vector(1 downto 0) := "00";
    constant PMP_TOR   : std_logic_vector(1 downto 0) := "01";
    constant PMP_NA4   : std_logic_vector(1 downto 0) := "10";
    constant PMP_NAPOT : std_logic_vector(1 downto 0) := "11";

    -- PMP configuration record (one per entry, maps to 8-bit pmpcfg byte)
    type pmp_cfg_t is record
        L : std_logic;                          -- bit 7: Lock
        A : std_logic_vector(1 downto 0);       -- bits 4:3: Address matching mode
        X : std_logic;                          -- bit 2: Execute
        W : std_logic;                          -- bit 1: Write
        R : std_logic;                          -- bit 0: Read
    end record pmp_cfg_t;

    constant PMP_CFG_ZERO : pmp_cfg_t := (L => '0', A => PMP_OFF, X => '0', W => '0', R => '0');

    -- Pre-decoded PMP region: {lower, upper} as 30-bit word-addresses
    -- Runtime check: match = (lower <= addr[31:2]) AND (addr[31:2] < upper)
    type pmp_region_t is record
        lower : unsigned(29 downto 0);
        upper : unsigned(29 downto 0);
        cfg   : pmp_cfg_t;
    end record pmp_region_t;

    constant PMP_REGION_ZERO : pmp_region_t := (
        lower => (others => '0'),
        upper => (others => '0'),
        cfg   => PMP_CFG_ZERO
    );

    type pmp_region_array_t is array (natural range <>) of pmp_region_t;

    -- Access type for PMP check
    type pmp_access_t is (PMP_ACC_READ, PMP_ACC_WRITE, PMP_ACC_EXEC);

    ---------------------------------------------------------------------------
    -- Debug Module types (RISC-V Debug Spec v0.13.2)
    ---------------------------------------------------------------------------
    type debug_state_t is (DBG_RUNNING, DBG_HALTING, DBG_HALTED, DBG_RESUMING);

    -- Debug halt cause (dcsr.cause encoding)
    constant DBG_CAUSE_EBREAK  : std_logic_vector(2 downto 0) := "001";
    constant DBG_CAUSE_TRIGGER : std_logic_vector(2 downto 0) := "010";
    constant DBG_CAUSE_HALTREQ : std_logic_vector(2 downto 0) := "011";
    constant DBG_CAUSE_STEP    : std_logic_vector(2 downto 0) := "100";

    -- Debug CSR addresses
    constant CSR_TSELECT   : csr_addr_t := x"7A0";
    constant CSR_TDATA1    : csr_addr_t := x"7A1";
    constant CSR_TDATA2    : csr_addr_t := x"7A2";
    constant CSR_TDATA3    : csr_addr_t := x"7A3";
    constant CSR_DCSR      : csr_addr_t := x"7B0";
    constant CSR_DPC       : csr_addr_t := x"7B1";
    constant CSR_DSCRATCH0 : csr_addr_t := x"7B2";

end package quartz_pkg;
