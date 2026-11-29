-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Memory Stage Testbench
-- VHDL-2008
-- Tests load alignment, store byte enables, misalignment traps

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_memory is
end entity tb_memory;

architecture sim of tb_memory is

    signal alu_result_in  : word_t := (others => '0');
    signal rs2_val_in     : word_t := (others => '0');
    signal rd_in          : reg_addr_t := (others => '0');
    signal mem_read       : std_logic := '0';
    signal mem_write      : std_logic := '0';
    signal mem_size       : std_logic_vector(2 downto 0) := "010";
    signal mem_sign_ext   : std_logic := '0';
    signal exc_in         : exc_code_t := EXC_NONE;

    signal dbus_addr      : word_t;
    signal dbus_wdata     : word_t;
    signal dbus_we        : std_logic;
    signal dbus_be        : std_logic_vector(3 downto 0);
    signal dbus_rdata     : word_t := (others => '0');
    signal dbus_error     : std_logic := '0';

    signal alu_result_out : word_t;
    signal mem_data_out   : word_t;
    signal rd_out         : reg_addr_t;
    signal exc_out        : exc_code_t;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_memory
        port map (
            alu_result_in => alu_result_in, rs2_val_in => rs2_val_in,
            rd_in => rd_in, mem_read => mem_read, mem_write => mem_write,
            mem_size => mem_size, mem_sign_ext => mem_sign_ext, exc_in => exc_in,
            dbus_addr => dbus_addr, dbus_wdata => dbus_wdata,
            dbus_we => dbus_we, dbus_be => dbus_be, dbus_rdata => dbus_rdata,
            dbus_error => dbus_error,
            alu_result_out => alu_result_out, mem_data_out => mem_data_out,
            rd_out => rd_out, exc_out => exc_out
        );

    stim_proc : process
    begin
        wait for 10 ns;

        -----------------------------------------------------------------------
        -- STORE BYTE ENABLES
        -----------------------------------------------------------------------
        report "=== STORE BYTE ENABLES ===" severity note;

        -- SW at aligned addr
        mem_write <= '1'; mem_read <= '0'; mem_size <= "010";
        alu_result_in <= x"80000000"; rs2_val_in <= x"DEADBEEF";
        exc_in <= EXC_NONE;
        wait for 1 ns;
        check(dbus_be = "1111", "SW be=1111");
        check(dbus_wdata = x"DEADBEEF", "SW wdata");
        check(dbus_we = '1', "SW we");

        -- SH at offset 0
        mem_size <= "001"; alu_result_in <= x"80000000"; rs2_val_in <= x"0000ABCD";
        wait for 1 ns;
        check(dbus_be = "0011", "SH@0 be=0011");
        check(dbus_wdata(15 downto 0) = x"ABCD", "SH@0 wdata low");

        -- SH at offset 2
        alu_result_in <= x"80000002";
        wait for 1 ns;
        check(dbus_be = "1100", "SH@2 be=1100");
        check(dbus_wdata(31 downto 16) = x"ABCD", "SH@2 wdata high");

        -- SB at offset 0,1,2,3
        mem_size <= "000"; rs2_val_in <= x"000000AB";
        alu_result_in <= x"80000000"; wait for 1 ns;
        check(dbus_be = "0001", "SB@0 be=0001");
        alu_result_in <= x"80000001"; wait for 1 ns;
        check(dbus_be = "0010", "SB@1 be=0010");
        alu_result_in <= x"80000002"; wait for 1 ns;
        check(dbus_be = "0100", "SB@2 be=0100");
        alu_result_in <= x"80000003"; wait for 1 ns;
        check(dbus_be = "1000", "SB@3 be=1000");

        mem_write <= '0';

        -----------------------------------------------------------------------
        -- LOAD ALIGNMENT + SIGN EXTENSION
        -----------------------------------------------------------------------
        report "=== LOAD ALIGNMENT ===" severity note;

        mem_read <= '1'; dbus_rdata <= x"AABBCCDD";

        -- LW
        mem_size <= "010"; mem_sign_ext <= '0';
        alu_result_in <= x"80000000";
        wait for 1 ns;
        check(mem_data_out = x"AABBCCDD", "LW full word");

        -- LB at offset 0 (byte=0xDD, sign-ext)
        mem_size <= "000"; mem_sign_ext <= '1';
        alu_result_in <= x"80000000";
        wait for 1 ns;
        check(mem_data_out = x"FFFFFFDD", "LB@0 sign-ext 0xDD");

        -- LBU at offset 0 (byte=0xDD, zero-ext)
        mem_sign_ext <= '0';
        wait for 1 ns;
        check(mem_data_out = x"000000DD", "LBU@0 zero-ext 0xDD");

        -- LB at offset 1 (byte=0xCC)
        mem_sign_ext <= '1'; alu_result_in <= x"80000001";
        wait for 1 ns;
        check(mem_data_out = x"FFFFFFCC", "LB@1 sign-ext 0xCC");

        -- LB at offset 2 (byte=0xBB)
        alu_result_in <= x"80000002";
        wait for 1 ns;
        check(mem_data_out = x"FFFFFFBB", "LB@2 sign-ext 0xBB");

        -- LB at offset 3 (byte=0xAA)
        alu_result_in <= x"80000003";
        wait for 1 ns;
        check(mem_data_out = x"FFFFFFAA", "LB@3 sign-ext 0xAA");

        -- LH at offset 0 (half=0xCCDD, sign-ext)
        mem_size <= "001"; mem_sign_ext <= '1'; alu_result_in <= x"80000000";
        wait for 1 ns;
        check(mem_data_out = x"FFFFCCDD", "LH@0 sign-ext 0xCCDD");

        -- LHU at offset 0 (zero-ext)
        mem_sign_ext <= '0';
        wait for 1 ns;
        check(mem_data_out = x"0000CCDD", "LHU@0 zero-ext");

        -- LH at offset 2 (half=0xAABB)
        mem_sign_ext <= '1'; alu_result_in <= x"80000002";
        wait for 1 ns;
        check(mem_data_out = x"FFFFAABB", "LH@2 sign-ext 0xAABB");

        -- LB positive value (no sign extension of bit 7)
        mem_size <= "000"; mem_sign_ext <= '1'; dbus_rdata <= x"00000055";
        alu_result_in <= x"80000000";
        wait for 1 ns;
        check(mem_data_out = x"00000055", "LB positive (0x55) sign-ext=positive");

        mem_read <= '0';

        -----------------------------------------------------------------------
        -- MISALIGNMENT TRAPS
        -----------------------------------------------------------------------
        report "=== MISALIGNMENT TRAPS ===" severity note;

        -- LH at odd addr
        mem_read <= '1'; mem_size <= "001"; exc_in <= EXC_NONE;
        alu_result_in <= x"80000001";
        wait for 1 ns;
        check(exc_out = EXC_LOAD_MISALIGN, "LH odd addr trap");

        -- LW at non-4-aligned addr
        mem_size <= "010";
        alu_result_in <= x"80000002";
        wait for 1 ns;
        check(exc_out = EXC_LOAD_MISALIGN, "LW non-aligned trap");

        -- LB at any addr (no trap)
        mem_size <= "000";
        alu_result_in <= x"80000003";
        wait for 1 ns;
        check(exc_out = EXC_NONE, "LB no trap at odd addr");

        mem_read <= '0';

        -- SH at odd addr
        mem_write <= '1'; mem_size <= "001";
        alu_result_in <= x"80000001";
        wait for 1 ns;
        check(exc_out = EXC_STORE_MISALIGN, "SH odd addr trap");

        -- SW at non-4-aligned addr
        mem_size <= "010";
        alu_result_in <= x"80000001";
        wait for 1 ns;
        check(exc_out = EXC_STORE_MISALIGN, "SW non-aligned trap");

        -- SB at any addr (no trap)
        mem_size <= "000";
        alu_result_in <= x"80000003";
        wait for 1 ns;
        check(exc_out = EXC_NONE, "SB no trap at odd addr");

        mem_write <= '0';

        -----------------------------------------------------------------------
        -- MISALIGNED STORE SUPPRESSION (dbus_we gated)
        -----------------------------------------------------------------------
        report "=== MISALIGNED STORE SUPPRESSION ===" severity note;

        -- SH at odd addr: dbus_we must be 0
        mem_write <= '1'; mem_read <= '0'; mem_size <= "001";
        alu_result_in <= x"80000001"; rs2_val_in <= x"0000ABCD";
        exc_in <= EXC_NONE;
        wait for 1 ns;
        check(dbus_we = '0', "misaligned SH suppresses dbus_we");
        check(exc_out = EXC_STORE_MISALIGN, "misaligned SH raises trap");

        -- SW at offset 2: dbus_we must be 0
        mem_size <= "010"; alu_result_in <= x"80000002";
        wait for 1 ns;
        check(dbus_we = '0', "misaligned SW suppresses dbus_we");
        check(exc_out = EXC_STORE_MISALIGN, "misaligned SW raises trap");

        -- SW at offset 1: dbus_we must be 0
        alu_result_in <= x"80000001";
        wait for 1 ns;
        check(dbus_we = '0', "misaligned SW@1 suppresses dbus_we");

        -- SB at odd addr: dbus_we must be 1 (bytes never misaligned)
        mem_size <= "000"; alu_result_in <= x"80000003";
        wait for 1 ns;
        check(dbus_we = '1', "aligned SB at odd addr dbus_we=1");
        check(exc_out = EXC_NONE, "SB at odd addr no trap");

        -- SH at even addr: dbus_we must be 1 (aligned)
        mem_size <= "001"; alu_result_in <= x"80000002";
        wait for 1 ns;
        check(dbus_we = '1', "aligned SH dbus_we=1");
        check(exc_out = EXC_NONE, "aligned SH no trap");

        mem_write <= '0';

        -----------------------------------------------------------------------
        -- UPSTREAM EXCEPTION PROPAGATION
        -----------------------------------------------------------------------
        report "=== EXC PROPAGATION ===" severity note;

        exc_in <= EXC_ILLEGAL_INSTR; mem_read <= '0'; mem_write <= '0';
        wait for 1 ns;
        check(exc_out = EXC_ILLEGAL_INSTR, "upstream exc propagates");

        -- Upstream exc suppresses dbus_we
        exc_in <= EXC_ILLEGAL_INSTR; mem_write <= '1'; mem_size <= "010";
        alu_result_in <= x"80000000";
        wait for 1 ns;
        check(dbus_we = '0', "exc suppresses dbus_we");

        -----------------------------------------------------------------------
        -- BUS ERROR: LOAD ACCESS FAULT
        -----------------------------------------------------------------------
        report "=== BUS ERROR LOAD ===" severity note;

        mem_read <= '1'; mem_write <= '0'; mem_size <= "010";
        alu_result_in <= x"80000000"; exc_in <= EXC_NONE;
        dbus_error <= '1';
        wait for 1 ns;
        check(exc_out = EXC_LOAD_ACCESS_FAULT, "dbus_error during load -> LOAD_ACCESS_FAULT");

        -- Bus error during LB (byte load)
        mem_size <= "000"; alu_result_in <= x"90000001";
        wait for 1 ns;
        check(exc_out = EXC_LOAD_ACCESS_FAULT, "dbus_error during LB -> LOAD_ACCESS_FAULT");

        dbus_error <= '0';
        wait for 1 ns;
        check(exc_out = EXC_NONE, "no error when dbus_error=0");

        mem_read <= '0';

        -----------------------------------------------------------------------
        -- BUS ERROR: STORE ACCESS FAULT
        -----------------------------------------------------------------------
        report "=== BUS ERROR STORE ===" severity note;

        mem_write <= '1'; mem_read <= '0'; mem_size <= "010";
        alu_result_in <= x"80000000"; exc_in <= EXC_NONE;
        rs2_val_in <= x"12345678";
        dbus_error <= '1';
        wait for 1 ns;
        check(exc_out = EXC_STORE_ACCESS_FAULT, "dbus_error during store -> STORE_ACCESS_FAULT");
        check(dbus_we = '0', "dbus_error suppresses store dbus_we");

        -- Bus error during SB
        mem_size <= "000"; alu_result_in <= x"90000003";
        wait for 1 ns;
        check(exc_out = EXC_STORE_ACCESS_FAULT, "dbus_error during SB -> STORE_ACCESS_FAULT");
        check(dbus_we = '0', "dbus_error suppresses SB dbus_we");

        dbus_error <= '0';
        mem_write <= '0';

        -----------------------------------------------------------------------
        -- BUS ERROR PRIORITY: misalign > bus error
        -----------------------------------------------------------------------
        report "=== BUS ERROR PRIORITY ===" severity note;

        -- Misaligned LH + bus error: misalign wins
        mem_read <= '1'; mem_size <= "001"; exc_in <= EXC_NONE;
        alu_result_in <= x"80000001"; dbus_error <= '1';
        wait for 1 ns;
        check(exc_out = EXC_LOAD_MISALIGN, "misalign beats bus error on load");

        -- Misaligned SW + bus error: misalign wins
        mem_read <= '0'; mem_write <= '1'; mem_size <= "010";
        alu_result_in <= x"80000001";
        wait for 1 ns;
        check(exc_out = EXC_STORE_MISALIGN, "misalign beats bus error on store");
        check(dbus_we = '0', "misalign+bus_error suppresses dbus_we");

        -- Upstream exc > bus error
        exc_in <= EXC_ILLEGAL_INSTR;
        alu_result_in <= x"80000000"; mem_size <= "010";
        wait for 1 ns;
        check(exc_out = EXC_ILLEGAL_INSTR, "upstream exc beats bus error");

        dbus_error <= '0'; exc_in <= EXC_NONE;
        mem_write <= '0';

        -----------------------------------------------------------------------
        -- PASSTHROUGH
        -----------------------------------------------------------------------
        report "=== PASSTHROUGH ===" severity note;
        exc_in <= EXC_NONE; mem_read <= '0'; mem_write <= '0';
        alu_result_in <= x"12345678"; rd_in <= to_unsigned(10, 5);
        wait for 1 ns;
        check(alu_result_out = x"12345678", "alu_result passes");
        check(rd_out = to_unsigned(10, 5), "rd passes");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
