-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz Instruction Prefetch Buffer
-- VHDL-2008
-- One-entry buffer plus one speculative (PC+4) bus request, between the
-- fetch PC logic and the instruction bus
-- Amortizes PMP check cost and hides memory latency (flash XIP / AXI4-Lite)
-- On branch/flush: invalidate the entry and any in-flight response, refetch
-- from new PC
-- On buffer miss: pass-through to ibus (transparent)
--
-- ibus_stall from AXI4-Lite master bridge indicates bus response not yet ready.
-- ibus_addr_r tracks what address was issued to bus.
-- pass_valid: bus response ready AND matches current fetch_pc.
-- On miss (!buf_hit, !pass_valid): stall until bus response arrives.
-- On buf_hit: serve from buffer, speculatively send fetch_pc+4 to bus.
-- On pass_valid: serve via pass-through, capture into buf, send fetch_pc+4.
-- Sequential code achieves 1 IPC after initial cold miss.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_prefetch is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- Pipeline control
        stall : in  std_logic;   -- pipeline stall (front_stall)
        flush : in  std_logic;   -- branch/trap redirect

        -- Upstream: fetch PC
        fetch_pc  : in  word_t;  -- current PC from fetch stage

        -- Downstream: instruction bus
        ibus_addr  : out word_t;
        ibus_rdata : in  std_logic_vector(31 downto 0);

        -- Bus stall (from AXI4-Lite master, '1' = response not ready)
        ibus_stall : in  std_logic := '0';

        -- Output to IF/ID (buffered or pass-through)
        prefetch_rdata : out std_logic_vector(31 downto 0);
        prefetch_valid : out std_logic;  -- '1' = serving from buffer (0-stall)

        -- Prefetch stall (must be added to front_stall by cpu_top)
        prefetch_stall : out std_logic
    );
end entity quartz_prefetch;

architecture rtl of quartz_prefetch is

    type buf_entry_t is record
        pc    : word_t;
        instr : std_logic_vector(31 downto 0);
        valid : std_logic;
    end record buf_entry_t;

    constant BUF_ENTRY_ZERO : buf_entry_t := (
        pc    => (others => '0'),
        instr => x"00000013",
        valid => '0'
    );

    signal buf : buf_entry_t := BUF_ENTRY_ZERO;

    -- Hit detection: buffer contains instruction for current fetch_pc
    signal buf_hit : std_logic;

    -- Tracks what address was issued to bus (for pass-through validity)
    signal ibus_addr_r : word_t := (others => '1');
    signal pass_valid  : std_logic := '0';

begin

    -- Buffer hit: stored entry matches current requested PC
    buf_hit <= '1' when buf.valid = '1' and buf.pc = fetch_pc else '0';

    -- Output mux: buffer hit -> serve from buffer, else pass-through ibus
    prefetch_rdata <= buf.instr when buf_hit = '1' else ibus_rdata;

    -- Bus response matches current request AND bus is not stalled
    pass_valid <= '1' when ibus_addr_r = fetch_pc
                           and ibus_stall = '0'
                           and buf_hit = '0'
                           and rst = '0'
                 else '0';

    -- Stall: neither buffer nor pass-through has the data
    prefetch_stall <= '1' when buf_hit = '0'
                                and pass_valid = '0'
                                and rst = '0'
                      else '0';

    -- Output: prefer buffer, fall back to bus pass-through
    prefetch_valid <= buf_hit or pass_valid;

    -- ibus address: speculate fetch_pc+4 when serving data,
    -- otherwise demand-fetch fetch_pc
    ibus_addr <= std_logic_vector(unsigned(fetch_pc) + 4)
                     when (buf_hit = '1' or pass_valid = '1')
                          and stall = '0' and flush = '0'
                 else fetch_pc;

    process(clk)
    begin
        if rising_edge(clk) then
            -- Track what address bus is processing
            -- Only update when bus accepts new address (not stalled)
            if rst = '1' or flush = '1' then
                ibus_addr_r <= (others => '1');
            elsif ibus_stall = '0' then
                ibus_addr_r <= ibus_addr;
            end if;

            -- Buffer update
            if rst = '1' or flush = '1' then
                buf <= BUF_ENTRY_ZERO;
            elsif stall = '0' and pass_valid = '1' then
                -- Consuming via pass-through: capture into buf
                -- (buf_hit serves from buf without overwriting it,
                --  preserving data for same-word RVC re-reads)
                buf.pc    <= fetch_pc;
                buf.instr <= ibus_rdata;
                buf.valid <= '1';
            end if;
        end if;
    end process;

end architecture rtl;
