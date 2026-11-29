-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Hazard Detection Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_hazard is
end entity tb_hazard;

architecture sim of tb_hazard is

    signal id_rs1       : reg_addr_t := (others => '0');
    signal id_rs2       : reg_addr_t := (others => '0');
    signal ex_rd        : reg_addr_t := (others => '0');
    signal ex_reg_write : std_logic := '0';
    signal ex_mem_read  : std_logic := '0';
    signal stall        : std_logic;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_hazard
        port map (
            id_rs1 => id_rs1, id_rs2 => id_rs2,
            ex_rd => ex_rd, ex_reg_write => ex_reg_write,
            ex_mem_read => ex_mem_read, stall => stall
        );

    stim_proc : process
    begin
        wait for 10 ns;

        -- No hazard: no load
        report "=== NO HAZARD ===" severity note;
        ex_mem_read <= '0'; ex_reg_write <= '1'; ex_rd <= to_unsigned(5, 5);
        id_rs1 <= to_unsigned(5, 5); id_rs2 <= to_unsigned(0, 5);
        wait for 1 ns;
        check(stall = '0', "no hazard: not a load");

        -- Load-use hazard: rs1 match
        report "=== LOAD-USE HAZARD ===" severity note;
        ex_mem_read <= '1'; ex_reg_write <= '1'; ex_rd <= to_unsigned(5, 5);
        id_rs1 <= to_unsigned(5, 5); id_rs2 <= to_unsigned(0, 5);
        wait for 1 ns;
        check(stall = '1', "load-use: rs1 match");

        -- Load-use hazard: rs2 match
        id_rs1 <= to_unsigned(0, 5); id_rs2 <= to_unsigned(5, 5);
        wait for 1 ns;
        check(stall = '1', "load-use: rs2 match");

        -- Load-use hazard: both match
        id_rs1 <= to_unsigned(5, 5); id_rs2 <= to_unsigned(5, 5);
        wait for 1 ns;
        check(stall = '1', "load-use: both match");

        -- No hazard: x0 destination
        report "=== X0 NO HAZARD ===" severity note;
        ex_rd <= to_unsigned(0, 5);
        id_rs1 <= to_unsigned(0, 5); id_rs2 <= to_unsigned(0, 5);
        wait for 1 ns;
        check(stall = '0', "x0 dest: no hazard");

        -- No hazard: different registers
        report "=== DIFFERENT REGS ===" severity note;
        ex_rd <= to_unsigned(5, 5);
        id_rs1 <= to_unsigned(6, 5); id_rs2 <= to_unsigned(7, 5);
        wait for 1 ns;
        check(stall = '0', "different regs: no hazard");

        -- No hazard: reg_write=0
        report "=== REG_WRITE=0 ===" severity note;
        ex_reg_write <= '0'; ex_rd <= to_unsigned(5, 5);
        id_rs1 <= to_unsigned(5, 5);
        wait for 1 ns;
        check(stall = '0', "reg_write=0: no hazard");

        -- No hazard: mem_read=0
        report "=== MEM_READ=0 ===" severity note;
        ex_reg_write <= '1'; ex_mem_read <= '0';
        id_rs1 <= to_unsigned(5, 5);
        wait for 1 ns;
        check(stall = '0', "mem_read=0: no hazard (ALU, not load)");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
