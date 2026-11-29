-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I ID/EX Pipeline Register
-- VHDL-2008
-- Widest pipeline register: carries all decode signals
-- Priority: rst > flush > stall > normal

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_id_ex_reg is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        stall : in  std_logic;
        flush : in  std_logic;
        d     : in  id_ex_t;
        q     : out id_ex_t
    );
end entity quartz_id_ex_reg;

architecture rtl of quartz_id_ex_reg is
    signal r : id_ex_t := ID_EX_INIT;
begin

    q <= r;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or flush = '1' then
                r <= ID_EX_INIT;
            elsif stall = '0' then
                r <= d;
            end if;
        end if;
    end process;

end architecture rtl;
