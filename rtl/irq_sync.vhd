-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz IRQ Synchronizer
-- VHDL-2008
-- Multi-stage flip-flop synchronizer for asynchronous interrupt inputs.
-- Generic width and number of stages (default 2).

library ieee;
use ieee.std_logic_1164.all;

entity irq_sync is
    generic (
        G_WIDTH  : positive := 1;
        G_STAGES : positive := 2
    );
    port (
        clk     : in  std_logic;
        rst     : in  std_logic;
        irq_in  : in  std_logic_vector(G_WIDTH-1 downto 0);
        irq_out : out std_logic_vector(G_WIDTH-1 downto 0)
    );
end entity irq_sync;

architecture rtl of irq_sync is

    type sync_array_t is array (0 to G_STAGES-1) of
        std_logic_vector(G_WIDTH-1 downto 0);
    signal sync_chain : sync_array_t := (others => (others => '0'));

begin

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                sync_chain <= (others => (others => '0'));
            else
                sync_chain(0) <= irq_in;
                for i in 1 to G_STAGES-1 loop
                    sync_chain(i) <= sync_chain(i-1);
                end loop;
            end if;
        end if;
    end process;

    irq_out <= sync_chain(G_STAGES-1);

end architecture rtl;
