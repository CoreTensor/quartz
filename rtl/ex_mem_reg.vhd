-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I EX/MEM Pipeline Register
-- VHDL-2008
-- Priority: rst > flush > stall > normal

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_ex_mem_reg is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        stall : in  std_logic;
        flush : in  std_logic;
        d     : in  ex_mem_t;
        q     : out ex_mem_t
    );
end entity quartz_ex_mem_reg;

architecture rtl of quartz_ex_mem_reg is
    signal r : ex_mem_t := EX_MEM_INIT;
begin

    q <= r;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or flush = '1' then
                r <= EX_MEM_INIT;
            elsif stall = '0' then
                r <= d;
            end if;
        end if;
    end process;

end architecture rtl;
