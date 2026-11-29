-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz Trigger Module Unit Testbench
-- VHDL-2008
-- Tests address-match trigger logic and CSR interface

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_triggers is
end entity tb_triggers;

architecture sim of tb_triggers is

    constant CLK_PERIOD : time := 10 ns;

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';

    signal debug_mode : std_logic := '0';

    signal tselect_we : std_logic := '0';
    signal tselect_wd : word_t := (others => '0');
    signal tselect_rd : word_t;

    signal tdata1_we  : std_logic := '0';
    signal tdata1_wd  : word_t := (others => '0');
    signal tdata1_rd  : word_t;

    signal tdata2_we  : std_logic := '0';
    signal tdata2_wd  : word_t := (others => '0');
    signal tdata2_rd  : word_t;

    signal tdata3_rd  : word_t;

    signal if_pc       : word_t := (others => '0');
    signal ex_mem_addr : word_t := (others => '0');
    signal ex_mem_load : std_logic := '0';
    signal ex_mem_store: std_logic := '0';

    signal trigger_hit        : std_logic;
    signal trigger_action_dbg : std_logic;

    signal test_pass_count : integer := 0;

begin

    clk <= not clk after CLK_PERIOD / 2;

    -- DUT with 2 triggers
    u_trig : entity work.quartz_triggers
        generic map (G_TRIGGERS => 2)
        port map (
            clk        => clk,
            rst        => rst,
            debug_mode => debug_mode,
            tselect_we => tselect_we,
            tselect_wd => tselect_wd,
            tselect_rd => tselect_rd,
            tdata1_we  => tdata1_we,
            tdata1_wd  => tdata1_wd,
            tdata1_rd  => tdata1_rd,
            tdata2_we  => tdata2_we,
            tdata2_wd  => tdata2_wd,
            tdata2_rd  => tdata2_rd,
            tdata3_rd  => tdata3_rd,
            if_pc      => if_pc,
            ex_mem_addr => ex_mem_addr,
            ex_mem_load  => ex_mem_load,
            ex_mem_store => ex_mem_store,
            trigger_hit        => trigger_hit,
            trigger_action_dbg => trigger_action_dbg
        );

    process
    begin
        rst <= '1';
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait for CLK_PERIOD * 2;

        -----------------------------------------------------------------------
        -- Test 1: tselect write/read (clamped to 0-1)
        -----------------------------------------------------------------------
        report "TEST 1: tselect write/read" severity note;
        tselect_we <= '1'; tselect_wd <= x"00000001";
        wait for CLK_PERIOD;
        tselect_we <= '0';
        wait for CLK_PERIOD;
        assert tselect_rd = x"00000001"
            report "tselect not 1" severity failure;

        -- Out of range: should stay at previous value
        tselect_we <= '1'; tselect_wd <= x"00000005";
        wait for CLK_PERIOD;
        tselect_we <= '0';
        wait for CLK_PERIOD;
        assert tselect_rd = x"00000001"
            report "tselect accepted out-of-range" severity failure;

        -- Back to 0
        tselect_we <= '1'; tselect_wd <= x"00000000";
        wait for CLK_PERIOD;
        tselect_we <= '0';
        wait for CLK_PERIOD;
        test_pass_count <= test_pass_count + 1;
        report "TEST 1: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 2: tdata1 WARL
        -----------------------------------------------------------------------
        report "TEST 2: tdata1 WARL" severity note;
        -- Write all ones
        tdata1_we <= '1'; tdata1_wd <= x"FFFFFFFF";
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        wait for CLK_PERIOD;
        -- Check type=2 (bits 31:28)
        assert tdata1_rd(31 downto 28) = "0010"
            report "tdata1 type not 2: " & to_hstring(tdata1_rd) severity failure;
        -- action should be 0 or 1 (WARL). All ones → only 0001 valid, but F maps to 0000
        -- action bits 15:12: input was 1111, WARL only 0/1 → forced to 0
        assert tdata1_rd(15 downto 12) = "0000"
            report "tdata1 action not WARL-clamped" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 2: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 3: tdata2 full write/read
        -- (Clear dmode first — test 2 set it via all-ones WARL)
        -----------------------------------------------------------------------
        report "TEST 3: tdata2 write/read" severity note;
        debug_mode <= '1';  -- enable writes through dmode gate
        tdata1_we <= '1';
        tdata1_wd <= (others => '0');  -- clear dmode
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        wait for CLK_PERIOD;
        -- Now write tdata2
        tdata2_we <= '1'; tdata2_wd <= x"80001000";
        wait for CLK_PERIOD;
        tdata2_we <= '0';
        debug_mode <= '0';
        wait for CLK_PERIOD;
        assert tdata2_rd = x"80001000"
            report "tdata2 mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 3: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 4: Execute match
        -----------------------------------------------------------------------
        report "TEST 4: Execute match" severity note;
        -- Configure trigger 0: execute=1, m=1, action=1 (debug)
        tdata1_we <= '1';
        tdata1_wd <= (27 => '0',   -- dmode=0
                      15 downto 12 => "0001",  -- action=1
                      6 => '1',    -- m=1
                      2 => '1',    -- execute=1
                      others => '0');
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        tdata2_we <= '1'; tdata2_wd <= x"80001000";
        wait for CLK_PERIOD;
        tdata2_we <= '0';
        wait for CLK_PERIOD;

        -- Drive matching PC
        if_pc <= x"80001000";
        wait for 1 ns;
        assert trigger_hit = '1'
            report "Execute trigger did not fire" severity failure;
        assert trigger_action_dbg = '1'
            report "trigger_action_dbg not set" severity failure;

        -- Drive non-matching PC
        if_pc <= x"80002000";
        wait for 1 ns;
        assert trigger_hit = '0'
            report "Trigger fired on wrong PC" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 4: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 5: Load match
        -----------------------------------------------------------------------
        report "TEST 5: Load match" severity note;
        -- Reconfigure: load=1, m=1
        tdata1_we <= '1';
        tdata1_wd <= (6 => '1', 0 => '1',
                      15 downto 12 => "0001",
                      others => '0');
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        wait for CLK_PERIOD;

        if_pc <= (others => '0');
        ex_mem_addr <= x"80001000";
        ex_mem_load <= '1';
        wait for 1 ns;
        assert trigger_hit = '1'
            report "Load trigger did not fire" severity failure;
        ex_mem_load <= '0';
        wait for 1 ns;
        assert trigger_hit = '0'
            report "Trigger fired without load" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 5: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 6: Store match
        -----------------------------------------------------------------------
        report "TEST 6: Store match" severity note;
        tdata1_we <= '1';
        tdata1_wd <= (6 => '1', 1 => '1',
                      15 downto 12 => "0001",
                      others => '0');
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        wait for CLK_PERIOD;

        ex_mem_addr <= x"80001000";
        ex_mem_store <= '1';
        wait for 1 ns;
        assert trigger_hit = '1'
            report "Store trigger did not fire" severity failure;
        ex_mem_store <= '0';
        wait for 0 ns;
        test_pass_count <= test_pass_count + 1;
        report "TEST 6: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 7: action=0 → trigger_action_dbg=0
        -----------------------------------------------------------------------
        report "TEST 7: action=0" severity note;
        tdata1_we <= '1';
        tdata1_wd <= (6 => '1', 2 => '1',  -- execute, m
                      15 downto 12 => "0000",  -- action=0
                      others => '0');
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        wait for CLK_PERIOD;
        if_pc <= x"80001000";
        wait for 1 ns;
        assert trigger_hit = '1'
            report "Trigger not hit" severity failure;
        assert trigger_action_dbg = '0'
            report "action_dbg set for action=0" severity failure;
        if_pc <= (others => '0');
        test_pass_count <= test_pass_count + 1;
        report "TEST 7: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 8: dmode gating
        -----------------------------------------------------------------------
        report "TEST 8: dmode gating" severity note;
        -- Set dmode=1 (in debug mode)
        debug_mode <= '1';
        tdata1_we <= '1';
        tdata1_wd <= (27 => '1',  -- dmode=1
                      6 => '1', 2 => '1',
                      15 downto 12 => "0001",
                      others => '0');
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        wait for CLK_PERIOD;
        assert tdata1_rd(27) = '1'
            report "dmode not set in debug mode" severity failure;

        -- Now try to write with debug_mode=0 → should be blocked
        debug_mode <= '0';
        tdata1_we <= '1';
        tdata1_wd <= (others => '0');  -- try to clear everything
        wait for CLK_PERIOD;
        tdata1_we <= '0';
        wait for CLK_PERIOD;
        assert tdata1_rd(27) = '1'
            report "dmode write not blocked outside debug mode" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 8: PASSED" severity note;

        -----------------------------------------------------------------------
        report "ALL TRIGGER TESTS PASSED (" & integer'image(test_pass_count + 1) & "/8)"
            severity note;
        std.env.stop(0);
    end process;

end architecture sim;
