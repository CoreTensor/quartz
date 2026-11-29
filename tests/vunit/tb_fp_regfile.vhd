-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32F Floating-Point Register File Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_fp_regfile is
end entity tb_fp_regfile;

architecture sim of tb_fp_regfile is

    constant CLK_PERIOD : time := 10 ns;

    signal clk       : std_logic := '0';
    signal rd_en     : std_logic := '0';
    signal rd_addr_a : reg_addr_t := (others => '0');
    signal rd_data_a : word_t;
    signal rd_addr_b : reg_addr_t := (others => '0');
    signal rd_data_b : word_t;
    signal rd_addr_c : reg_addr_t := (others => '0');
    signal rd_data_c : word_t;
    signal wr_en     : std_logic := '0';
    signal wr_addr   : reg_addr_t := (others => '0');
    signal wr_data   : word_t := (others => '0');

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.quartz_fp_regfile
        port map (
            clk       => clk,
            rd_en     => rd_en,
            rd_addr_a => rd_addr_a,
            rd_data_a => rd_data_a,
            rd_addr_b => rd_addr_b,
            rd_data_b => rd_data_b,
            rd_addr_c => rd_addr_c,
            rd_data_c => rd_data_c,
            wr_en     => wr_en,
            wr_addr   => wr_addr,
            wr_data   => wr_data
        );

    stim_proc : process
    begin
        -- Let clock settle
        wait for CLK_PERIOD * 2;
        wait until rising_edge(clk);

        -- ============================================================
        -- Test 1: Initial read — all registers should be zero
        -- ============================================================
        report "=== Test 1: Initial zero ===" severity note;
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);
        rd_addr_b <= to_unsigned(1, 5);
        rd_addr_c <= to_unsigned(31, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"00000000"
            report "FAIL: f0 initial not zero, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"00000000"
            report "FAIL: f1 initial not zero, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"00000000"
            report "FAIL: f31 initial not zero, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 2: f0 is writable (NOT hardwired to zero like x0)
        -- ============================================================
        report "=== Test 2: f0 writable ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(0, 5);
        wr_data <= x"DEADBEEF";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);
        rd_addr_b <= to_unsigned(0, 5);
        rd_addr_c <= to_unsigned(0, 5);
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        -- Write-first bypass: should see new value immediately
        assert rd_data_a = x"DEADBEEF"
            report "FAIL: f0 write-first bypass A, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"DEADBEEF"
            report "FAIL: f0 write-first bypass B, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"DEADBEEF"
            report "FAIL: f0 write-first bypass C, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 3: Read f0 back next cycle (from array, not bypass)
        -- ============================================================
        report "=== Test 3: f0 readback ===" severity note;
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"DEADBEEF"
            report "FAIL: f0 readback, got " & to_hstring(rd_data_a)
            severity failure;

        -- ============================================================
        -- Test 4: Write and read multiple distinct registers
        -- ============================================================
        report "=== Test 4: Write f1, f15, f31 ===" severity note;
        -- Write f1
        wr_en <= '1';
        wr_addr <= to_unsigned(1, 5);
        wr_data <= x"11111111";
        rd_en <= '0';
        wait until rising_edge(clk);
        -- Write f15
        wr_addr <= to_unsigned(15, 5);
        wr_data <= x"FFFFFFFF";
        wait until rising_edge(clk);
        -- Write f31
        wr_addr <= to_unsigned(31, 5);
        wr_data <= x"31313131";
        wait until rising_edge(clk);
        wr_en <= '0';

        -- Read all three back simultaneously
        rd_en <= '1';
        rd_addr_a <= to_unsigned(1, 5);
        rd_addr_b <= to_unsigned(15, 5);
        rd_addr_c <= to_unsigned(31, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"11111111"
            report "FAIL: f1 readback, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"FFFFFFFF"
            report "FAIL: f15 readback, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"31313131"
            report "FAIL: f31 readback, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 5: 3-port simultaneous read of different registers
        -- ============================================================
        report "=== Test 5: 3-port simultaneous read ===" severity note;
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);   -- f0 = DEADBEEF
        rd_addr_b <= to_unsigned(1, 5);   -- f1 = 11111111
        rd_addr_c <= to_unsigned(15, 5);  -- f15 = FFFFFFFF
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"DEADBEEF"
            report "FAIL: 3-port f0, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"11111111"
            report "FAIL: 3-port f1, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"FFFFFFFF"
            report "FAIL: 3-port f15, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 6: Write-first bypass on port A only
        -- ============================================================
        report "=== Test 6: Bypass port A only ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(5, 5);
        wr_data <= x"AABBCCDD";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(5, 5);   -- same as write: bypass
        rd_addr_b <= to_unsigned(1, 5);   -- different: array read
        rd_addr_c <= to_unsigned(15, 5);  -- different: array read
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"AABBCCDD"
            report "FAIL: bypass port A, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"11111111"
            report "FAIL: non-bypass port B, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"FFFFFFFF"
            report "FAIL: non-bypass port C, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 7: Write-first bypass on port B only
        -- ============================================================
        report "=== Test 7: Bypass port B only ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(7, 5);
        wr_data <= x"07070707";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(1, 5);   -- different
        rd_addr_b <= to_unsigned(7, 5);   -- same as write: bypass
        rd_addr_c <= to_unsigned(31, 5);  -- different
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"11111111"
            report "FAIL: non-bypass port A, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"07070707"
            report "FAIL: bypass port B, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"31313131"
            report "FAIL: non-bypass port C, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 8: Write-first bypass on port C only
        -- ============================================================
        report "=== Test 8: Bypass port C only ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(20, 5);
        wr_data <= x"20202020";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);   -- different
        rd_addr_b <= to_unsigned(1, 5);   -- different
        rd_addr_c <= to_unsigned(20, 5);  -- same as write: bypass
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"DEADBEEF"
            report "FAIL: non-bypass port A, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"11111111"
            report "FAIL: non-bypass port B, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"20202020"
            report "FAIL: bypass port C, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 9: Write-first bypass on all 3 ports simultaneously
        -- ============================================================
        report "=== Test 9: Bypass all 3 ports ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(10, 5);
        wr_data <= x"CAFEBABE";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(10, 5);
        rd_addr_b <= to_unsigned(10, 5);
        rd_addr_c <= to_unsigned(10, 5);
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"CAFEBABE"
            report "FAIL: bypass all A, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"CAFEBABE"
            report "FAIL: bypass all B, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"CAFEBABE"
            report "FAIL: bypass all C, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 10: rd_en=0 holds previous output
        -- ============================================================
        report "=== Test 10: rd_en=0 holds output ===" severity note;
        -- First, do a read to establish output
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);  -- DEADBEEF
        rd_addr_b <= to_unsigned(1, 5);  -- 11111111
        rd_addr_c <= to_unsigned(5, 5);  -- AABBCCDD
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"DEADBEEF"
            report "FAIL: hold setup A" severity failure;
        -- Now disable read and change addresses
        rd_en <= '0';
        rd_addr_a <= to_unsigned(31, 5);
        rd_addr_b <= to_unsigned(31, 5);
        rd_addr_c <= to_unsigned(31, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        -- Output should still hold previous values
        assert rd_data_a = x"DEADBEEF"
            report "FAIL: hold A, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"11111111"
            report "FAIL: hold B, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"AABBCCDD"
            report "FAIL: hold C, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 11: Overwrite register and verify new value
        -- ============================================================
        report "=== Test 11: Overwrite f1 ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(1, 5);
        wr_data <= x"22222222";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(1, 5);
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"22222222"
            report "FAIL: overwrite f1 bypass, got " & to_hstring(rd_data_a)
            severity failure;
        -- Read again next cycle from array
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"22222222"
            report "FAIL: overwrite f1 readback, got " & to_hstring(rd_data_a)
            severity failure;

        -- ============================================================
        -- Test 12: Write during rd_en=0 still updates array
        -- ============================================================
        report "=== Test 12: Write with rd_en=0 ===" severity note;
        rd_en <= '0';
        wr_en <= '1';
        wr_addr <= to_unsigned(25, 5);
        wr_data <= x"25252525";
        wait until rising_edge(clk);
        wr_en <= '0';
        -- Now read it back
        rd_en <= '1';
        rd_addr_a <= to_unsigned(25, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"25252525"
            report "FAIL: write during rd_en=0, got " & to_hstring(rd_data_a)
            severity failure;

        -- ============================================================
        -- Test 13: Sequential writes to consecutive registers
        -- ============================================================
        report "=== Test 13: Sequential writes f2-f5 ===" severity note;
        wr_en <= '1';
        rd_en <= '0';
        wr_addr <= to_unsigned(2, 5);
        wr_data <= x"02020202";
        wait until rising_edge(clk);
        wr_addr <= to_unsigned(3, 5);
        wr_data <= x"03030303";
        wait until rising_edge(clk);
        wr_addr <= to_unsigned(4, 5);
        wr_data <= x"04040404";
        wait until rising_edge(clk);
        wr_en <= '0';
        -- Read all back
        rd_en <= '1';
        rd_addr_a <= to_unsigned(2, 5);
        rd_addr_b <= to_unsigned(3, 5);
        rd_addr_c <= to_unsigned(4, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"02020202"
            report "FAIL: f2 readback, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"03030303"
            report "FAIL: f3 readback, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"04040404"
            report "FAIL: f4 readback, got " & to_hstring(rd_data_c)
            severity failure;

        -- ============================================================
        -- Test 14: Write f0=0 to confirm it accepts zero
        -- ============================================================
        report "=== Test 14: f0 accepts zero ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(0, 5);
        wr_data <= x"00000000";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"00000000"
            report "FAIL: f0 write zero, got " & to_hstring(rd_data_a)
            severity failure;

        -- ============================================================
        -- Test 15: Write f0 back to nonzero, confirm no hardwire
        -- ============================================================
        report "=== Test 15: f0 nonzero again ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(0, 5);
        wr_data <= x"F0F0F0F0";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(0, 5);
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"F0F0F0F0"
            report "FAIL: f0 nonzero, got " & to_hstring(rd_data_a)
            severity failure;

        -- ============================================================
        -- Test 16: All-ones pattern
        -- ============================================================
        report "=== Test 16: All-ones pattern ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(16, 5);
        wr_data <= x"FFFFFFFF";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(16, 5);
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"FFFFFFFF"
            report "FAIL: all-ones, got " & to_hstring(rd_data_a)
            severity failure;

        -- ============================================================
        -- Test 17: Walking-one pattern in address
        -- ============================================================
        report "=== Test 17: Registers f8, f16 independence ===" severity note;
        wr_en <= '1';
        rd_en <= '0';
        wr_addr <= to_unsigned(8, 5);
        wr_data <= x"08080808";
        wait until rising_edge(clk);
        wr_addr <= to_unsigned(16, 5);
        wr_data <= x"16161616";
        wait until rising_edge(clk);
        wr_en <= '0';
        rd_en <= '1';
        rd_addr_a <= to_unsigned(8, 5);
        rd_addr_b <= to_unsigned(16, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"08080808"
            report "FAIL: f8 independence, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"16161616"
            report "FAIL: f16 independence, got " & to_hstring(rd_data_b)
            severity failure;

        -- ============================================================
        -- Test 18: Rapid write-then-read different registers
        -- ============================================================
        report "=== Test 18: Rapid write/read ===" severity note;
        wr_en <= '1';
        wr_addr <= to_unsigned(29, 5);
        wr_data <= x"29292929";
        rd_en <= '1';
        rd_addr_a <= to_unsigned(29, 5);  -- bypass
        wait until rising_edge(clk);
        -- Immediately write another register
        wr_addr <= to_unsigned(30, 5);
        wr_data <= x"30303030";
        rd_addr_a <= to_unsigned(30, 5);  -- bypass
        rd_addr_b <= to_unsigned(29, 5);  -- array read (just written)
        wait until rising_edge(clk);
        wr_en <= '0';
        wait for 1 ns;
        assert rd_data_a = x"30303030"
            report "FAIL: rapid f30 bypass, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"29292929"
            report "FAIL: rapid f29 array, got " & to_hstring(rd_data_b)
            severity failure;

        -- ============================================================
        -- Test 19: Write with wr_en=0 does NOT modify register
        -- ============================================================
        report "=== Test 19: wr_en=0 no-write ===" severity note;
        wr_en <= '0';
        wr_addr <= to_unsigned(10, 5);
        wr_data <= x"BAADF00D";  -- should be ignored
        rd_en <= '1';
        rd_addr_a <= to_unsigned(10, 5);
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"CAFEBABE"  -- from Test 9
            report "FAIL: wr_en=0 modified f10, got " & to_hstring(rd_data_a)
            severity failure;

        -- ============================================================
        -- Test 20: FMA-style 3-port read of distinct registers
        -- ============================================================
        report "=== Test 20: FMA 3-port read ===" severity note;
        rd_en <= '1';
        rd_addr_a <= to_unsigned(29, 5);  -- 29292929
        rd_addr_b <= to_unsigned(30, 5);  -- 30303030
        rd_addr_c <= to_unsigned(10, 5);  -- CAFEBABE
        wait until rising_edge(clk);
        wait for 1 ns;
        assert rd_data_a = x"29292929"
            report "FAIL: FMA rs1, got " & to_hstring(rd_data_a)
            severity failure;
        assert rd_data_b = x"30303030"
            report "FAIL: FMA rs2, got " & to_hstring(rd_data_b)
            severity failure;
        assert rd_data_c = x"CAFEBABE"
            report "FAIL: FMA rs3, got " & to_hstring(rd_data_c)
            severity failure;

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
