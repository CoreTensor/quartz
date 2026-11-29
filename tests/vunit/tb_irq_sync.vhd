-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz IRQ Synchronizer Unit Testbench
-- VHDL-2008
-- Tests reset state, 2-cycle propagation, multi-bit, deassert propagation

library ieee;
use ieee.std_logic_1164.all;

entity tb_irq_sync is
end entity tb_irq_sync;

architecture sim of tb_irq_sync is

    constant WIDTH : positive := 4;

    signal clk     : std_logic := '0';
    signal rst     : std_logic := '0';
    signal irq_in  : std_logic_vector(WIDTH-1 downto 0) := (others => '0');
    signal irq_out : std_logic_vector(WIDTH-1 downto 0);

    constant CLK_PERIOD : time := 10 ns;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.irq_sync
        generic map (G_WIDTH => WIDTH, G_STAGES => 2)
        port map (
            clk => clk, rst => rst,
            irq_in => irq_in, irq_out => irq_out
        );

    clk <= not clk after CLK_PERIOD / 2;

    stim_proc : process
    begin
        -----------------------------------------------------------------------
        -- RESET STATE
        -----------------------------------------------------------------------
        report "=== RESET ===" severity note;
        rst <= '1';
        wait for CLK_PERIOD * 2;
        rst <= '0';
        wait for 1 ns;
        check(irq_out = "0000", "reset: irq_out=0");

        -----------------------------------------------------------------------
        -- 2-CYCLE PROPAGATION DELAY
        -----------------------------------------------------------------------
        report "=== PROPAGATION ===" severity note;
        irq_in <= "0001";

        -- After 1 clock: in stage 0 only, not yet at output
        wait for CLK_PERIOD;
        wait for 1 ns;
        check(irq_out = "0000", "1 cycle: not yet propagated");

        -- After 2 clocks: propagated through both stages
        wait for CLK_PERIOD;
        wait for 1 ns;
        check(irq_out = "0001", "2 cycles: propagated to output");

        -----------------------------------------------------------------------
        -- MULTI-BIT
        -----------------------------------------------------------------------
        report "=== MULTI-BIT ===" severity note;
        irq_in <= "1010";
        wait for CLK_PERIOD * 2;
        wait for 1 ns;
        check(irq_out = "1010", "multi-bit: 1010 propagated");

        irq_in <= "1111";
        wait for CLK_PERIOD * 2;
        wait for 1 ns;
        check(irq_out = "1111", "multi-bit: 1111 propagated");

        -----------------------------------------------------------------------
        -- DEASSERT PROPAGATION
        -----------------------------------------------------------------------
        report "=== DEASSERT ===" severity note;
        irq_in <= "0000";

        -- After 1 clock: still asserted at output
        wait for CLK_PERIOD;
        wait for 1 ns;
        check(irq_out = "1111", "deassert 1 cycle: still asserted");

        -- After 2 clocks: deasserted
        wait for CLK_PERIOD;
        wait for 1 ns;
        check(irq_out = "0000", "deassert 2 cycles: cleared");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
