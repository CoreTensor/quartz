-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Writeback Stage
-- VHDL-2008
-- Combinational mux: mem_read ? mem_data : alu_result
-- Optional FP writeback (G_FPU generic)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_writeback is
    generic (
        G_FPU : boolean := false
    );
    port (
        alu_result_in : in  word_t;
        mem_data_in   : in  word_t;
        rd_in         : in  reg_addr_t;
        mem_to_reg    : in  std_logic;  -- 1=load, 0=alu
        reg_write_in  : in  std_logic;

        reg_write     : out std_logic;
        reg_addr      : out reg_addr_t;
        reg_data      : out word_t;

        -- FP writeback (active when G_FPU)
        fp_reg_write_in : in  std_logic := '0';
        fp_result_in    : in  word_t := (others => '0');

        fp_reg_write    : out std_logic;
        fp_reg_addr     : out reg_addr_t;
        fp_reg_data     : out word_t
    );
end entity quartz_writeback;

architecture rtl of quartz_writeback is
begin

    reg_write <= reg_write_in;
    reg_addr  <= rd_in;
    reg_data  <= mem_data_in when mem_to_reg = '1' else alu_result_in;

    -- FP writeback mux: FLW (mem_to_reg + fp_reg_write) or FP compute
    fp_reg_write <= fp_reg_write_in when G_FPU else '0';
    fp_reg_addr  <= rd_in;
    fp_reg_data  <= mem_data_in when (G_FPU and mem_to_reg = '1') else
                    fp_result_in when G_FPU else (others => '0');

end architecture rtl;
