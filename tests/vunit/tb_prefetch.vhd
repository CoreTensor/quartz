-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz Prefetch Buffer Unit Tests (zero-stall path)
-- VHDL-2008
-- Tests with registered memory model (1-cycle read latency like axil_master).
-- ibus_stall left at default '0'; latency comes from registered ibus_rdata.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_prefetch is
end entity tb_prefetch;

architecture sim of tb_prefetch is

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '1';
    signal stall : std_logic := '0';
    signal flush : std_logic := '0';

    signal fetch_pc       : word_t := x"80000000";
    signal ibus_addr      : word_t;
    signal ibus_rdata     : std_logic_vector(31 downto 0) := x"00000013";
    signal prefetch_rdata : std_logic_vector(31 downto 0);
    signal prefetch_valid : std_logic;
    signal prefetch_stall : std_logic;

    constant CLK_PERIOD : time := 10 ns;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

    -- Simple memory model: instruction = address XOR 0xDEAD0000
    function mem_read(addr : std_logic_vector(31 downto 0))
        return std_logic_vector is
    begin
        return addr xor x"DEAD0000";
    end function;

    procedure tick is
    begin
        wait until rising_edge(clk);
        wait for 1 ns;
    end procedure;

begin

    dut : entity work.quartz_prefetch
        port map (
            clk            => clk,
            rst            => rst,
            stall          => stall,
            flush          => flush,
            fetch_pc       => fetch_pc,
            ibus_addr      => ibus_addr,
            ibus_rdata     => ibus_rdata,
            prefetch_rdata => prefetch_rdata,
            prefetch_valid => prefetch_valid,
            prefetch_stall => prefetch_stall
        );

    clk <= not clk after CLK_PERIOD / 2;

    -- Registered memory model: 1-cycle read latency (matches axil_master behavior)
    -- ibus_rdata reflects the previous cycle's ibus_addr, not the current one.
    process(clk)
    begin
        if rising_edge(clk) then
            ibus_rdata <= mem_read(ibus_addr);
        end if;
    end process;

    stim_proc : process
    begin
        -- Reset
        rst <= '1';
        wait for CLK_PERIOD * 3;
        rst <= '0';

        -----------------------------------------------------------------------
        -- TEST 1: Cold start — pass_valid after address tracking settles
        -----------------------------------------------------------------------
        report "=== TEST 1: Cold start ===" severity note;

        fetch_pc <= x"80000000";
        tick;  -- ibus_addr_r captures fetch_pc, BRAM registers addr
        tick;  -- ibus_rdata = mem_read(fetch_pc), pass_valid fires
        check(prefetch_stall = '0', "cold start: no stall");
        check(prefetch_rdata = mem_read(x"80000000"),
              "cold start: correct data");

        -----------------------------------------------------------------------
        -- TEST 2: Sequential access — 1 IPC via speculation
        -- pass_valid → ibus_addr = fetch_pc+4 (speculation).
        -- BRAM registers it, next cycle ibus_rdata = mem_read(fetch_pc+4).
        -- On advance: ibus_addr_r = fetch_pc+4 → pass_valid again.
        -----------------------------------------------------------------------
        report "=== TEST 2: Sequential ===" severity note;

        tick;
        fetch_pc <= x"80000004";
        tick;
        check(prefetch_stall = '0', "sequential+4: no stall");
        check(prefetch_rdata = mem_read(x"80000004"),
              "sequential+4: correct data");

        tick;
        fetch_pc <= x"80000008";
        tick;
        check(prefetch_stall = '0', "sequential+8: no stall");
        check(prefetch_rdata = mem_read(x"80000008"),
              "sequential+8: correct data");

        -----------------------------------------------------------------------
        -- TEST 3: Flush invalidates buffer
        -----------------------------------------------------------------------
        report "=== TEST 3: Flush ===" severity note;

        flush <= '1';
        tick;
        flush <= '0';

        fetch_pc <= x"80002000";
        tick;  -- demand fetch new address
        tick;  -- BRAM response ready
        check(prefetch_stall = '0', "flush: no stall after refetch");
        check(prefetch_rdata = mem_read(x"80002000"),
              "flush: correct data for new PC");

        -----------------------------------------------------------------------
        -- TEST 4: Stall holds state
        -----------------------------------------------------------------------
        report "=== TEST 4: Stall ===" severity note;

        stall <= '1';
        tick;
        tick;
        -- During stall, output should remain stable
        check(prefetch_rdata = mem_read(x"80002000"),
              "stall: data stable");
        stall <= '0';
        tick;

        -----------------------------------------------------------------------
        -- TEST 5: Flush during stall
        -----------------------------------------------------------------------
        report "=== TEST 5: Flush during stall ===" severity note;

        stall <= '1';
        tick;
        flush <= '1';
        tick;
        flush <= '0';
        stall <= '0';
        tick;

        fetch_pc <= x"80003000";
        tick;
        tick;
        check(prefetch_stall = '0', "flush+stall: no stall after refetch");
        check(prefetch_rdata = mem_read(x"80003000"),
              "flush+stall: correct data after flush");

        report "=== ALL PREFETCH TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
