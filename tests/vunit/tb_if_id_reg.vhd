-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I IF/ID Pipeline Register Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_if_id_reg is
end entity tb_if_id_reg;

architecture sim of tb_if_id_reg is

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '0';
    signal stall : std_logic := '0';
    signal flush : std_logic := '0';
    signal d     : if_id_t := IF_ID_INIT;
    signal q     : if_id_t;

    constant CLK_PERIOD : time := 10 ns;
    constant NOP : word_t := x"00000013";

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_if_id_reg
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
        d <= (pc => x"80001234", instr => x"DEADBEEF", exc => EXC_ILLEGAL_INSTR, is_compressed => '0');
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"00000000", "rst clears PC");
        check(q.instr = NOP, "rst inserts NOP");
        check(q.exc = EXC_NONE, "rst clears exc");
        rst <= '0';

        -- NORMAL
        report "=== NORMAL ===" severity note;
        d <= (pc => x"80000000", instr => x"00A00093", exc => EXC_NONE, is_compressed => '0');
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"80000000", "PC passes");
        check(q.instr = x"00A00093", "instr passes");

        -- STALL
        report "=== STALL ===" severity note;
        stall <= '1';
        d <= (pc => x"80002000", instr => x"ABCDEF00", exc => EXC_NONE, is_compressed => '0');
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"80000000", "stall holds PC");
        check(q.instr = x"00A00093", "stall holds instr");
        stall <= '0';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"80002000", "PC after stall release");

        -- FLUSH
        report "=== FLUSH ===" severity note;
        d <= (pc => x"80004000", instr => x"CAFEBABE", exc => EXC_NONE, is_compressed => '0');
        wait for CLK_PERIOD; wait for 1 ns;
        flush <= '1'; wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"00000000", "flush clears PC");
        check(q.instr = NOP, "flush inserts NOP");
        check(q.exc = EXC_NONE, "flush clears exc");
        flush <= '0';

        -- PRIORITY: flush > stall
        report "=== PRIORITY ===" severity note;
        d <= (pc => x"80006000", instr => x"11111111", exc => EXC_NONE, is_compressed => '0');
        wait for CLK_PERIOD; wait for 1 ns;
        stall <= '1'; flush <= '1';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.instr = NOP, "flush beats stall");
        flush <= '0'; stall <= '0';

        -- PRIORITY: rst > flush > stall
        rst <= '1'; stall <= '1'; flush <= '1';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.instr = NOP, "rst highest priority");
        rst <= '0'; stall <= '0'; flush <= '0';

        -- EXCEPTION CODES
        report "=== EXCEPTION CODES ===" severity note;
        d <= (pc => x"80000000", instr => x"00000000", exc => EXC_ILLEGAL_INSTR, is_compressed => '0');
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.exc = EXC_ILLEGAL_INSTR, "ILLEGAL passes");
        d.exc <= EXC_LOAD_MISALIGN;
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.exc = EXC_LOAD_MISALIGN, "LOAD_MISALIGN passes");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
