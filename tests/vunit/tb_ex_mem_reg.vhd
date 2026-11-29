-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I EX/MEM Pipeline Register Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_ex_mem_reg is
end entity tb_ex_mem_reg;

architecture sim of tb_ex_mem_reg is

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '0';
    signal stall : std_logic := '0';
    signal flush : std_logic := '0';
    signal d     : ex_mem_t := EX_MEM_INIT;
    signal q     : ex_mem_t;

    constant CLK_PERIOD : time := 10 ns;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_ex_mem_reg
        port map (
            clk => clk, rst => rst, stall => stall, flush => flush,
            d => d, q => q
        );

    clk <= not clk after CLK_PERIOD / 2;

    stim_proc : process
    begin
        -- RESET
        report "=== RESET ===" severity note;
        rst <= '1';
        d.pc <= x"80001234"; d.alu_result <= x"DEADBEEF";
        d.reg_write <= '1'; d.mem_write <= '1';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"00000000", "rst clears PC");
        check(q.alu_result = x"00000000", "rst clears alu_result");
        check(q.reg_write = '0', "rst clears reg_write");
        check(q.mem_write = '0', "rst clears mem_write");
        rst <= '0';

        -- NORMAL
        report "=== NORMAL ===" severity note;
        d <= (
            pc => x"80000200", alu_result => x"12345678",
            rs2_val => x"AABBCCDD", rd => to_unsigned(10, 5),
            reg_write => '1', mem_read => '1', mem_write => '0',
            mem_size => "001", mem_sign_ext => '1', exc => EXC_NONE,
            is_compressed => '0',
            fp_reg_write => '0', fp_result => (others => '0'),
            amo_op => AMO_NONE
        );
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"80000200", "PC passes");
        check(q.alu_result = x"12345678", "alu_result passes");
        check(q.rs2_val = x"AABBCCDD", "rs2_val passes");
        check(q.rd = to_unsigned(10, 5), "rd passes");
        check(q.reg_write = '1', "reg_write passes");
        check(q.mem_read = '1', "mem_read passes");
        check(q.mem_size = "001", "mem_size passes");
        check(q.mem_sign_ext = '1', "mem_sign_ext passes");

        -- STALL
        report "=== STALL ===" severity note;
        stall <= '1'; d.pc <= x"FFFFFFFF"; d.alu_result <= x"FFFFFFFF";
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"80000200", "stall holds PC");
        check(q.alu_result = x"12345678", "stall holds alu_result");
        stall <= '0';

        -- FLUSH
        report "=== FLUSH ===" severity note;
        flush <= '1';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.reg_write = '0', "flush clears reg_write");
        check(q.mem_read = '0', "flush clears mem_read");
        check(q.mem_write = '0', "flush clears mem_write");
        check(q.exc = EXC_NONE, "flush clears exc");
        flush <= '0';

        -- EXCEPTION PROPAGATION
        report "=== EXCEPTION ===" severity note;
        d <= EX_MEM_INIT;
        d.exc <= EXC_STORE_MISALIGN;
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.exc = EXC_STORE_MISALIGN, "exc propagates");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
