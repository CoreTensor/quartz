-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I ID/EX Pipeline Register Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_id_ex_reg is
end entity tb_id_ex_reg;

architecture sim of tb_id_ex_reg is

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '0';
    signal stall : std_logic := '0';
    signal flush : std_logic := '0';
    signal d     : id_ex_t := ID_EX_INIT;
    signal q     : id_ex_t;

    constant CLK_PERIOD : time := 10 ns;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_id_ex_reg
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
        d.pc <= x"80001234"; d.reg_write <= '1'; d.alu_op <= ALU_ADD;
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"00000000", "rst clears PC");
        check(q.reg_write = '0', "rst clears reg_write");
        check(q.alu_op = ALU_NOP, "rst clears alu_op");
        check(q.exc = EXC_NONE, "rst clears exc");
        rst <= '0';

        -- NORMAL PASS-THROUGH
        report "=== NORMAL ===" severity note;
        d <= ID_EX_INIT;
        d.pc <= x"80000100"; d.rs1_val <= x"11111111"; d.rs2_val <= x"22222222";
        d.imm <= x"00000010"; d.rd <= to_unsigned(5, 5);
        d.alu_op <= ALU_ADD; d.reg_write <= '1'; d.mem_read <= '1';
        d.branch <= '0'; d.jump <= '0';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"80000100", "PC passes");
        check(q.rs1_val = x"11111111", "rs1_val passes");
        check(q.rs2_val = x"22222222", "rs2_val passes");
        check(q.imm = x"00000010", "imm passes");
        check(q.rd = to_unsigned(5, 5), "rd passes");
        check(q.alu_op = ALU_ADD, "alu_op passes");
        check(q.reg_write = '1', "reg_write passes");
        check(q.mem_read = '1', "mem_read passes");

        -- STALL
        report "=== STALL ===" severity note;
        stall <= '1'; d.pc <= x"AAAAAAAA"; d.alu_op <= ALU_SUB;
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"80000100", "stall holds PC");
        check(q.alu_op = ALU_ADD, "stall holds alu_op");
        stall <= '0';

        -- FLUSH
        report "=== FLUSH ===" severity note;
        flush <= '1';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.pc = x"00000000", "flush clears PC");
        check(q.reg_write = '0', "flush clears reg_write");
        check(q.mem_read = '0', "flush clears mem_read");
        check(q.alu_op = ALU_NOP, "flush clears alu_op");
        flush <= '0';

        -- FLUSH > STALL
        report "=== PRIORITY ===" severity note;
        d.pc <= x"BBBBBBBB"; d.reg_write <= '1';
        wait for CLK_PERIOD; wait for 1 ns;
        stall <= '1'; flush <= '1';
        wait for CLK_PERIOD; wait for 1 ns;
        check(q.reg_write = '0', "flush beats stall");
        flush <= '0'; stall <= '0';

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
