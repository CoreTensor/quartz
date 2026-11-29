-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I IF/ID Pipeline Register
-- VHDL-2008
-- Priority: rst > flush > stall > normal

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_if_id_reg is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        stall : in  std_logic;
        flush : in  std_logic;
        d     : in  if_id_t;
        q     : out if_id_t
    );
end entity quartz_if_id_reg;

architecture rtl of quartz_if_id_reg is
    signal r : if_id_t := IF_ID_INIT;
begin

    q <= r;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or flush = '1' then
                r <= IF_ID_INIT;
            elsif stall = '0' then
                r <= d;
            end if;
        end if;
    end process;

end architecture rtl;
