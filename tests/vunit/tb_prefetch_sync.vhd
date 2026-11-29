-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz Prefetch Buffer Unit Tests (ibus_stall latency path)
-- VHDL-2008
-- Tests ibus_stall modeling a 1-cycle AXI4-Lite read latency

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_prefetch_sync is
end entity tb_prefetch_sync;

architecture sim of tb_prefetch_sync is

    signal clk   : std_logic := '0';
    signal rst    : std_logic := '1';
    signal stall  : std_logic := '0';
    signal flush  : std_logic := '0';

    signal fetch_pc       : word_t := x"80000000";
    signal ibus_addr      : word_t;
    signal ibus_rdata     : std_logic_vector(31 downto 0) := x"00000013";
    signal ibus_stall     : std_logic := '0';
    signal prefetch_rdata : std_logic_vector(31 downto 0);
    signal prefetch_valid : std_logic;
    signal prefetch_stall : std_logic;

    constant CLK_PERIOD : time := 10 ns;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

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
            ibus_stall     => ibus_stall,
            prefetch_rdata => prefetch_rdata,
            prefetch_valid => prefetch_valid,
            prefetch_stall => prefetch_stall
        );

    clk <= not clk after CLK_PERIOD / 2;

    -- AXI4-Lite slave model with 1-cycle read latency:
    -- Captures address on AR handshake, provides rdata + clears stall next cycle.
    -- Models axil_master behavior: stall='1' while transaction in flight.
    process(clk)
        variable pending   : boolean := false;
        variable pending_addr : word_t := (others => '0');
    begin
        if rising_edge(clk) then
            if rst = '1' then
                pending    := false;
                ibus_rdata <= x"00000013";
                ibus_stall <= '0';
            else
                if pending then
                    -- Response cycle: data ready, stall clears
                    ibus_rdata <= mem_read(pending_addr);
                    ibus_stall <= '0';
                    pending    := false;
                else
                    -- Accept new request: stall for 1 cycle
                    -- (ibus_addr changes → new request implied)
                    pending      := true;
                    pending_addr := ibus_addr;
                    ibus_stall   <= '1';
                end if;
            end if;
        end if;
    end process;

    stim_proc : process
    begin
        rst <= '1';
        wait for CLK_PERIOD * 3;
        rst <= '0';

        -----------------------------------------------------------------------
        -- TEST 1: Cold miss — prefetch stalls while ibus pending
        -- After reset: ibus_addr = fetch_pc (demand). 1 cycle stall for
        -- address acceptance, 1 cycle for data. prefetch_stall clears
        -- when ibus_stall='0' and ibus_addr_r matches fetch_pc.
        -----------------------------------------------------------------------
        report "=== TEST 1: Cold miss ===" severity note;

        fetch_pc <= x"80000000";
        -- Need several ticks for: prefetch addr→slave accept→data ready→pass_valid
        tick;  -- ibus_addr issued, slave captures
        tick;  -- slave provides data, ibus_stall='0', ibus_addr_r updates
        tick;  -- pass_valid: ibus_addr_r=fetch_pc, stall='0'
        check(prefetch_stall = '0', "cold: stall cleared");
        check(prefetch_rdata = mem_read(x"80000000"),
              "cold: correct data via pass-through");

        -----------------------------------------------------------------------
        -- TEST 2: Sequential access — 1 IPC via speculation
        -- On pass_valid: ibus_addr = fetch_pc+4 (speculation).
        -- If slave responds in time, next fetch_pc sees pass_valid.
        -----------------------------------------------------------------------
        report "=== TEST 2: Sequential ===" severity note;

        -- Pipeline consumes 0x80000000, advances to 0x80000004
        -- Speculation already issued fetch_pc+4
        tick;
        fetch_pc <= x"80000004";
        tick;  -- allow speculation to resolve
        tick;
        check(prefetch_stall = '0', "seq+4: no stall");
        check(prefetch_rdata = mem_read(x"80000004"),
              "seq+4: correct data");

        -----------------------------------------------------------------------
        -- TEST 3: Flush clears state
        -----------------------------------------------------------------------
        report "=== TEST 3: Flush ===" severity note;

        flush <= '1';
        tick;
        flush <= '0';

        fetch_pc <= x"A0000000";
        tick;  -- demand fetch new PC
        tick;  -- data ready
        tick;  -- pass_valid
        check(prefetch_stall = '0', "flush: stall cleared");
        check(prefetch_rdata = mem_read(x"A0000000"),
              "flush: correct data");

        -----------------------------------------------------------------------
        -- TEST 4: External stall holds state
        -----------------------------------------------------------------------
        report "=== TEST 4: External stall ===" severity note;

        stall <= '1';
        tick;
        tick;
        -- Data should remain available
        check(prefetch_rdata = mem_read(x"A0000000"),
              "stall: data stable");
        stall <= '0';
        tick;

        -----------------------------------------------------------------------
        -- TEST 5: Non-sequential redirect (miss after sequential)
        -----------------------------------------------------------------------
        report "=== TEST 5: Redirect ===" severity note;

        fetch_pc <= x"C0001000";
        -- Miss: buffer has old data, need new fetch
        tick;
        tick;
        tick;
        check(prefetch_stall = '0', "redirect: stall cleared");
        check(prefetch_rdata = mem_read(x"C0001000"),
              "redirect: correct data");

        report "=== ALL SYNC PREFETCH TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
