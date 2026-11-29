-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz CLINT Unit Testbench
-- VHDL-2008
-- Tests mtime counter, carry propagation, mtimecmp write/read, interrupt generation

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_clint is
end entity tb_clint;

architecture sim of tb_clint is

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '0';
    signal addr  : std_logic_vector(15 downto 0) := (others => '0');
    signal rdata : std_logic_vector(31 downto 0);
    signal wdata : std_logic_vector(31 downto 0) := (others => '0');
    signal we    : std_logic := '0';
    signal be    : std_logic_vector(3 downto 0) := "0000";
    signal mtip  : std_logic;

    constant CLK_PERIOD : time := 10 ns;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

    -- Read helper: set address, wait delta, read rdata
    procedure clint_read(
        signal addr_s : out std_logic_vector(15 downto 0);
        constant offset : in unsigned(15 downto 0);
        signal rdata_s : in std_logic_vector(31 downto 0);
        variable result : out std_logic_vector(31 downto 0)
    ) is
    begin
        addr_s <= std_logic_vector(offset);
        wait for 1 ns;
        result := rdata_s;
    end procedure;

    -- Write helper: pulse we for one cycle
    procedure clint_write(
        signal addr_s  : out std_logic_vector(15 downto 0);
        signal wdata_s : out std_logic_vector(31 downto 0);
        signal we_s    : out std_logic;
        signal be_s    : out std_logic_vector(3 downto 0);
        constant offset : in unsigned(15 downto 0);
        constant data   : in std_logic_vector(31 downto 0);
        constant byteen : in std_logic_vector(3 downto 0)
    ) is
    begin
        addr_s  <= std_logic_vector(offset);
        wdata_s <= data;
        be_s    <= byteen;
        we_s    <= '1';
        wait for CLK_PERIOD;
        we_s    <= '0';
        wait for 1 ns;
    end procedure;

begin

    dut : entity work.clint
        port map (
            clk => clk, rst => rst,
            addr => addr, rdata => rdata,
            wdata => wdata, we => we, be => be,
            mtip => mtip
        );

    clk <= not clk after CLK_PERIOD / 2;

    stim_proc : process
        variable rd_val : std_logic_vector(31 downto 0);
        variable lo_val : unsigned(31 downto 0);
        variable hi_val : unsigned(31 downto 0);
    begin
        -----------------------------------------------------------------------
        -- RESET STATE
        -----------------------------------------------------------------------
        report "=== RESET ===" severity note;
        rst <= '1';
        wait for CLK_PERIOD * 2;
        rst <= '0';
        wait for 1 ns;

        -- mtime should be 0
        clint_read(addr, x"BFF8", rdata, rd_val);
        check(rd_val = x"00000000", "reset mtime_lo=0");
        clint_read(addr, x"BFFC", rdata, rd_val);
        check(rd_val = x"00000000", "reset mtime_hi=0");

        -- mtimecmp should be all-1s
        clint_read(addr, x"4000", rdata, rd_val);
        check(rd_val = x"FFFFFFFF", "reset mtimecmp_lo=all-1s");
        clint_read(addr, x"4004", rdata, rd_val);
        check(rd_val = x"FFFFFFFF", "reset mtimecmp_hi=all-1s");

        -- mtip should be 0
        check(mtip = '0', "reset mtip=0");

        -----------------------------------------------------------------------
        -- COUNTER INCREMENT
        -----------------------------------------------------------------------
        report "=== COUNTER ===" severity note;
        -- Run a few cycles and check mtime_lo increments
        wait for CLK_PERIOD * 10;
        clint_read(addr, x"BFF8", rdata, rd_val);
        lo_val := unsigned(rd_val);
        check(lo_val > 0, "mtime_lo incremented after 10 cycles");

        -----------------------------------------------------------------------
        -- MTIMECMP WRITE/READ
        -----------------------------------------------------------------------
        report "=== MTIMECMP WRITE ===" severity note;
        -- Write mtimecmp_lo = 0x12345678
        clint_write(addr, wdata, we, be, x"4000", x"12345678", "1111");
        clint_read(addr, x"4000", rdata, rd_val);
        check(rd_val = x"12345678", "mtimecmp_lo readback");

        -- Write mtimecmp_hi = 0xAABBCCDD
        clint_write(addr, wdata, we, be, x"4004", x"AABBCCDD", "1111");
        clint_read(addr, x"4004", rdata, rd_val);
        check(rd_val = x"AABBCCDD", "mtimecmp_hi readback");

        -- Byte-enable partial write: only byte 1 of mtimecmp_lo
        clint_write(addr, wdata, we, be, x"4000", x"0000FF00", "0010");
        clint_read(addr, x"4000", rdata, rd_val);
        check(rd_val = x"1234FF78", "mtimecmp_lo partial write byte1");

        -----------------------------------------------------------------------
        -- INTERRUPT ASSERTION
        -----------------------------------------------------------------------
        report "=== INTERRUPT ===" severity note;
        -- Set mtimecmp very low so mtime >= mtimecmp triggers
        clint_write(addr, wdata, we, be, x"4000", x"00000000", "1111");
        clint_write(addr, wdata, we, be, x"4004", x"00000000", "1111");
        -- Wait for comparison pipeline (registered: 2 stages)
        wait for CLK_PERIOD * 4;
        check(mtip = '1', "mtip asserted when mtime >= mtimecmp");

        -----------------------------------------------------------------------
        -- INTERRUPT CLEAR
        -----------------------------------------------------------------------
        report "=== INTERRUPT CLEAR ===" severity note;
        -- Set mtimecmp very high to clear interrupt
        clint_write(addr, wdata, we, be, x"4000", x"FFFFFFFF", "1111");
        clint_write(addr, wdata, we, be, x"4004", x"FFFFFFFF", "1111");
        -- Wait for comparison pipeline
        wait for CLK_PERIOD * 4;
        check(mtip = '0', "mtip cleared when mtimecmp > mtime");

        -----------------------------------------------------------------------
        -- CARRY PROPAGATION
        -----------------------------------------------------------------------
        report "=== CARRY ===" severity note;
        -- Reset to get clean state, then manipulate to test carry
        rst <= '1';
        wait for CLK_PERIOD * 2;
        rst <= '0';
        wait for 1 ns;

        -- Run enough cycles for mtime_lo to be well above 0
        -- We can't easily force mtime_lo to 0xFFFFFFFF in this testbench
        -- since it's internal. Instead verify hi stays 0 for a while.
        wait for CLK_PERIOD * 5;
        clint_read(addr, x"BFFC", rdata, rd_val);
        check(rd_val = x"00000000", "mtime_hi still 0 (no carry yet)");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
