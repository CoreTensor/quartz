-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Writeback Stage Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_writeback is
end entity tb_writeback;

architecture sim of tb_writeback is

    signal alu_result_in : word_t := (others => '0');
    signal mem_data_in   : word_t := (others => '0');
    signal rd_in         : reg_addr_t := (others => '0');
    signal mem_to_reg    : std_logic := '0';
    signal reg_write_in  : std_logic := '0';

    signal reg_write     : std_logic;
    signal reg_addr      : reg_addr_t;
    signal reg_data      : word_t;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_writeback
        port map (
            alu_result_in => alu_result_in,
            mem_data_in => mem_data_in,
            rd_in => rd_in,
            mem_to_reg => mem_to_reg,
            reg_write_in => reg_write_in,
            reg_write => reg_write,
            reg_addr => reg_addr,
            reg_data => reg_data
        );

    stim_proc : process
    begin
        wait for 10 ns;

        -- ALU result path (mem_to_reg=0)
        report "=== ALU PATH ===" severity note;
        alu_result_in <= x"12345678"; mem_data_in <= x"AABBCCDD";
        rd_in <= to_unsigned(10, 5); mem_to_reg <= '0'; reg_write_in <= '1';
        wait for 1 ns;
        check(reg_data = x"12345678", "ALU result selected");
        check(reg_write = '1', "reg_write passes through");
        check(reg_addr = to_unsigned(10, 5), "rd passes through");

        -- Memory data path (mem_to_reg=1)
        report "=== MEM PATH ===" severity note;
        mem_to_reg <= '1';
        wait for 1 ns;
        check(reg_data = x"AABBCCDD", "mem_data selected");

        -- reg_write=0
        report "=== REG_WRITE=0 ===" severity note;
        reg_write_in <= '0';
        wait for 1 ns;
        check(reg_write = '0', "reg_write=0 passes through");

        -- x0 destination
        report "=== X0 DEST ===" severity note;
        rd_in <= to_unsigned(0, 5); reg_write_in <= '1'; mem_to_reg <= '0';
        alu_result_in <= x"DEADBEEF";
        wait for 1 ns;
        check(reg_addr = to_unsigned(0, 5), "x0 addr passes (guard elsewhere)");

        -- Various patterns
        report "=== PATTERNS ===" severity note;
        alu_result_in <= x"FFFFFFFF"; mem_data_in <= x"00000000";
        mem_to_reg <= '0'; wait for 1 ns;
        check(reg_data = x"FFFFFFFF", "all-ones ALU");
        mem_to_reg <= '1'; wait for 1 ns;
        check(reg_data = x"00000000", "all-zeros mem");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
