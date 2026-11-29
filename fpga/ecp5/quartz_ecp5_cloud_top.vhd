-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Cloud Synthesis Top — pure VHDL (no Verilog PLL)
-- VHDL-2008
--
-- SuperSynth's default flow only handles VHDL, so this top wraps
-- quartz_ecp5_top without the Verilog PLL wrapper. Runs at raw
-- 12 MHz board clock. Functionally identical for validation.
--
-- Port names match ecp5_evn.lpf constraints: clk_i, led_o[7:0].

library ieee;
use ieee.std_logic_1164.all;

entity quartz_ecp5_cloud_top is
    port (
        clk_i : in  std_logic;
        led_o : out std_logic_vector(7 downto 0)
    );
end entity quartz_ecp5_cloud_top;

architecture rtl of quartz_ecp5_cloud_top is
    signal pll_lock_sync : std_logic_vector(3 downto 0) := "0000";
begin

    -- Fake PLL lock: assert after 16 clock cycles
    process(clk_i)
    begin
        if rising_edge(clk_i) then
            pll_lock_sync <= pll_lock_sync(2 downto 0) & '1';
        end if;
    end process;

    u_core : entity work.quartz_ecp5_top
        generic map (
            G_RVC         => false,
            G_FPU         => false,
            G_ATOMICS     => false,
            G_CLIC        => false,
            G_PMP_ENTRIES => 0,
            G_PREFETCH    => false,
            G_TRIGGERS    => 0
        )
        port map (
            sys_clk  => clk_i,
            pll_lock => pll_lock_sync(3),
            led_o    => led_o
        );

end architecture rtl;
