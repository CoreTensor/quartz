-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz CLINT (Core-Local Interruptor)
-- VHDL-2008
-- Split 32-bit counters to break 64-bit carry chains for better Fmax.
-- Registered comparison intermediates for timing closure.
--
-- Memory Map (offset from CLINT base 0x02000000):
--   0xBFF8: mtime_lo  (read-only, 32-bit lower mtime)
--   0xBFFC: mtime_hi  (read-only, 32-bit upper mtime)
--   0x4000: mtimecmp_lo (read/write, byte-enable)
--   0x4004: mtimecmp_hi (read/write, byte-enable)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity clint is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        addr  : in  std_logic_vector(15 downto 0);  -- CLINT region offset
        rdata : out std_logic_vector(31 downto 0);
        wdata : in  std_logic_vector(31 downto 0);
        we    : in  std_logic;
        be    : in  std_logic_vector(3 downto 0);
        mtip  : out std_logic
    );
end entity clint;

architecture rtl of clint is

    -- Split mtime into two 32-bit halves with carry register
    signal mtime_lo   : unsigned(31 downto 0) := (others => '0');
    signal mtime_hi   : unsigned(31 downto 0) := (others => '0');
    signal carry_reg  : std_logic := '0';

    -- Split mtimecmp into two 32-bit halves
    signal mtimecmp_lo : unsigned(31 downto 0) := (others => '1');
    signal mtimecmp_hi : unsigned(31 downto 0) := (others => '1');

    -- Registered comparison intermediates
    signal hi_gt : std_logic := '0';
    signal hi_eq : std_logic := '0';
    signal lo_ge : std_logic := '0';

    -- Internal mtip register (initialized to avoid time-0 metavalue)
    signal mtip_r : std_logic := '0';

begin

    mtip <= mtip_r;

    ---------------------------------------------------------------------------
    -- mtime counter: split 32-bit increment with registered carry
    ---------------------------------------------------------------------------
    process(clk)
        variable lo_next : unsigned(32 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                mtime_lo  <= (others => '0');
                mtime_hi  <= (others => '0');
                carry_reg <= '0';
            else
                -- Low word increment
                lo_next := ('0' & mtime_lo) + 1;
                mtime_lo  <= lo_next(31 downto 0);
                carry_reg <= lo_next(32);

                -- High word: add registered carry from previous cycle
                if carry_reg = '1' then
                    mtime_hi <= mtime_hi + 1;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- mtimecmp writes (byte-enable)
    ---------------------------------------------------------------------------
    process(clk)
        variable offset : unsigned(15 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                mtimecmp_lo <= (others => '1');
                mtimecmp_hi <= (others => '1');
            elsif we = '1' then
                offset := unsigned(addr);
                if offset = x"4000" then
                    for i in 0 to 3 loop
                        if be(i) = '1' then
                            mtimecmp_lo(i*8+7 downto i*8) <=
                                unsigned(wdata(i*8+7 downto i*8));
                        end if;
                    end loop;
                elsif offset = x"4004" then
                    for i in 0 to 3 loop
                        if be(i) = '1' then
                            mtimecmp_hi(i*8+7 downto i*8) <=
                                unsigned(wdata(i*8+7 downto i*8));
                        end if;
                    end loop;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Registered comparison: mtime >= mtimecmp (split into 32-bit compares)
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                hi_gt <= '0';
                hi_eq <= '0';
                lo_ge <= '0';
                mtip_r  <= '0';
            else
                -- Stage 1: 32-bit comparison intermediates
                if mtime_hi > mtimecmp_hi then
                    hi_gt <= '1';
                else
                    hi_gt <= '0';
                end if;

                if mtime_hi = mtimecmp_hi then
                    hi_eq <= '1';
                else
                    hi_eq <= '0';
                end if;

                if mtime_lo >= mtimecmp_lo then
                    lo_ge <= '1';
                else
                    lo_ge <= '0';
                end if;

                -- Stage 2: combine registered intermediates
                mtip_r <= hi_gt or (hi_eq and lo_ge);
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Read mux (combinational)
    ---------------------------------------------------------------------------
    process(all)
    begin
        rdata <= (others => '0');
        if addr = x"BFF8" then
            rdata <= std_logic_vector(mtime_lo);
        elsif addr = x"BFFC" then
            rdata <= std_logic_vector(mtime_hi);
        elsif addr = x"4000" then
            rdata <= std_logic_vector(mtimecmp_lo);
        elsif addr = x"4004" then
            rdata <= std_logic_vector(mtimecmp_hi);
        end if;
    end process;

end architecture rtl;
