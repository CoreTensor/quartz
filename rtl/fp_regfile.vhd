-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32F Floating-Point Register File (Synchronous Read)
-- VHDL-2008
-- 32x32-bit, 3R/1W, write-first via bypass, f0 is a normal register

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.safe_numeric_pkg.all;

entity quartz_fp_regfile is
    port (
        clk       : in  std_logic;
        rd_en     : in  std_logic;

        -- Read port A (rs1)
        rd_addr_a : in  reg_addr_t;
        rd_data_a : out word_t;

        -- Read port B (rs2)
        rd_addr_b : in  reg_addr_t;
        rd_data_b : out word_t;

        -- Read port C (rs3, for FMA)
        rd_addr_c : in  reg_addr_t;
        rd_data_c : out word_t;

        -- Write port
        wr_en     : in  std_logic;
        wr_addr   : in  reg_addr_t;
        wr_data   : in  word_t
    );
end entity quartz_fp_regfile;

architecture rtl of quartz_fp_regfile is

    -- Signal-based array for ECP5 BRAM inference (GHDL variable-based RAMs
    -- trigger Yosys MEMORY_LIBMAP assertion: missing port.clk_enable).
    -- Write-first semantics achieved via registered bypass mux.
    signal regs : fpr_array_t := (others => (others => '0'));

    signal rd_data_a_reg : word_t := (others => '0');
    signal rd_data_b_reg : word_t := (others => '0');
    signal rd_data_c_reg : word_t := (others => '0');

begin

    -- No x0 bypass: f0 is a regular writable register (unlike GPR x0)
    rd_data_a <= rd_data_a_reg;
    rd_data_b <= rd_data_b_reg;
    rd_data_c <= rd_data_c_reg;

    -- Single clocked process: synchronous read/write with write-first bypass.
    -- The array uses signal assignment (read-before-write for BRAM inference).
    -- Write-first: if reading and writing the same address in the same cycle,
    -- the bypass forwards wr_data to the read output register.
    process(clk)
    begin
        if rising_edge(clk) then
            if wr_en = '1' then
                regs(safe_to_nat(wr_addr)) <= wr_data;
            end if;

            if rd_en = '1' then
                -- Default: read from array (old value)
                rd_data_a_reg <= regs(safe_to_nat(rd_addr_a));
                rd_data_b_reg <= regs(safe_to_nat(rd_addr_b));
                rd_data_c_reg <= regs(safe_to_nat(rd_addr_c));

                -- Write-first bypass: forward new write data
                if wr_en = '1' then
                    if rd_addr_a = wr_addr then
                        rd_data_a_reg <= wr_data;
                    end if;
                    if rd_addr_b = wr_addr then
                        rd_data_b_reg <= wr_data;
                    end if;
                    if rd_addr_c = wr_addr then
                        rd_data_c_reg <= wr_data;
                    end if;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
