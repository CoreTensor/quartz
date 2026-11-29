-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Fetch Stage Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_fetch is
end entity tb_fetch;

architecture sim of tb_fetch is

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal stall     : std_logic := '0';
    signal flush     : std_logic := '0';
    signal pc_src    : std_logic := '0';
    signal pc_target : word_t := (others => '0');
    signal ibus_addr     : word_t;
    signal ibus_rdata    : std_logic_vector(31 downto 0) := x"AABBCCDD";
    signal pc_out        : word_t;
    signal instr_out     : std_logic_vector(31 downto 0);
    signal is_compressed : std_logic;
    signal fetch_stall   : std_logic;

    constant CLK_PERIOD : time := 10 ns;
    constant NOP : std_logic_vector(31 downto 0) := x"00000013";
    constant RESET_PC : word_t := x"80000000";

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_fetch
        generic map (G_RESET_PC => RESET_PC)
        port map (
            clk => clk, rst => rst, stall => stall, flush => flush,
            pc_src => pc_src, pc_target => pc_target,
            ibus_addr => ibus_addr, ibus_rdata => ibus_rdata,
            pc_out => pc_out, instr_out => instr_out,
            is_compressed => is_compressed, fetch_stall => fetch_stall
        );

    clk <= not clk after CLK_PERIOD / 2;

    stim_proc : process
    begin
        -- Reset
        report "=== RESET ===" severity note;
        rst <= '1'; wait for CLK_PERIOD;
        wait for 1 ns;
        check(pc_out = RESET_PC, "reset PC");

        -- Release reset, PC increments
        report "=== PC INCREMENT ===" severity note;
        rst <= '0'; wait for CLK_PERIOD;
        wait for 1 ns;
        check(pc_out = x"80000004", "PC+4 after reset");
        wait for CLK_PERIOD; wait for 1 ns;
        check(pc_out = x"80000008", "PC+4 again");

        -- Stall holds PC
        report "=== STALL ===" severity note;
        stall <= '1'; wait for CLK_PERIOD; wait for 1 ns;
        check(pc_out = x"80000008", "stall holds PC");
        wait for CLK_PERIOD; wait for 1 ns;
        check(pc_out = x"80000008", "stall still holds");
        stall <= '0';

        -- PC resumes
        wait for CLK_PERIOD; wait for 1 ns;
        check(pc_out = x"8000000C", "PC resumes after stall");

        -- Redirect
        report "=== REDIRECT ===" severity note;
        pc_src <= '1'; pc_target <= x"80002000";
        wait for CLK_PERIOD; wait for 1 ns;
        check(pc_out = x"80002000", "redirect to target");
        pc_src <= '0';
        wait for CLK_PERIOD; wait for 1 ns;
        check(pc_out = x"80002004", "PC+4 after redirect");

        -- Flush outputs NOP
        report "=== FLUSH ===" severity note;
        flush <= '1';
        wait for 1 ns;
        check(instr_out = NOP, "flush outputs NOP");
        flush <= '0';
        wait for 1 ns;
        check(instr_out = x"AABBCCDD", "normal instruction after flush");

        -- ibus_addr matches PC
        report "=== IBUS_ADDR ===" severity note;
        check(ibus_addr = pc_out, "ibus_addr matches PC");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
