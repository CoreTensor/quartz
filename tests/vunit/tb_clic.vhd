-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz CLIC Unit Testbench
-- VHDL-2008
-- 21 test cases for standalone CLIC verification

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_clic is
end entity tb_clic;

architecture sim of tb_clic is

    constant CLK_PERIOD : time := 10 ns;
    constant NUM_IRQ    : positive := 32;
    constant CTL_BITS   : natural := 4;

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    signal irq_sources : std_logic_vector(NUM_IRQ-1 downto 0) := (others => '0');
    signal addr        : std_logic_vector(14 downto 0) := (others => '0');
    signal rdata       : std_logic_vector(31 downto 0);
    signal wdata       : std_logic_vector(31 downto 0) := (others => '0');
    signal we          : std_logic := '0';
    signal be          : std_logic_vector(3 downto 0) := "0000";
    signal re          : std_logic := '0';

    signal irq_valid   : std_logic;
    signal irq_id      : clic_id_t;
    signal irq_level   : clic_level_t;
    signal irq_shv     : std_logic;
    signal irq_wake    : std_logic;

    signal mil_in      : clic_level_t := (others => '0');
    signal thresh_in   : clic_level_t := (others => '0');
    signal mie_in      : std_logic := '1';

    signal test_num    : natural := 0;

    ---------------------------------------------------------------------------
    -- Helper procedures
    ---------------------------------------------------------------------------
    procedure wait_clk(signal c : in std_logic; n : positive := 1) is
    begin
        for i in 1 to n loop
            wait until rising_edge(c);
        end loop;
    end procedure;

    -- Per-interrupt register address: base 0x1000 + 4*id + byte_offset
    function int_addr(id : natural; byte_off : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(16#1000# + 4*id + byte_off, 15));
    end function;

begin

    clk <= not clk after CLK_PERIOD / 2;

    ---------------------------------------------------------------------------
    -- DUT
    ---------------------------------------------------------------------------
    dut : entity work.clic
        generic map (
            G_NUM_INTERRUPTS => NUM_IRQ,
            G_CLICINTCTLBITS => CTL_BITS
        )
        port map (
            clk         => clk,
            rst         => rst,
            irq_sources => irq_sources,
            addr        => addr,
            rdata       => rdata,
            wdata       => wdata,
            we          => we,
            be          => be,
            re          => re,
            irq_valid   => irq_valid,
            irq_id      => irq_id,
            irq_level   => irq_level,
            irq_shv     => irq_shv,
            irq_wake    => irq_wake,
            mil_in      => mil_in,
            thresh_in   => thresh_in,
            mie_in      => mie_in
        );

    ---------------------------------------------------------------------------
    -- Stimulus
    ---------------------------------------------------------------------------
    stim : process

        -- Write a 32-bit word
        procedure clic_write(a : std_logic_vector(14 downto 0);
                             d : std_logic_vector(31 downto 0);
                             b : std_logic_vector(3 downto 0) := "1111") is
        begin
            wait until rising_edge(clk);
            addr  <= a;
            wdata <= d;
            we    <= '1';
            be    <= b;
            wait until rising_edge(clk);
            we    <= '0';
            be    <= "0000";
        end procedure;

        -- Write a single byte (at byte offset within word)
        procedure clic_write_byte(a : std_logic_vector(14 downto 0);
                                  val : std_logic_vector(7 downto 0)) is
            variable byte_off : natural;
            variable d : std_logic_vector(31 downto 0) := (others => '0');
            variable b : std_logic_vector(3 downto 0) := "0000";
        begin
            byte_off := to_integer(unsigned(a(1 downto 0)));
            d(byte_off*8+7 downto byte_off*8) := val;
            b(byte_off) := '1';
            clic_write(a, d, b);
        end procedure;

        -- Read and check (combinational read, just set addr and check rdata)
        procedure clic_read(a : std_logic_vector(14 downto 0);
                            expected : std_logic_vector(31 downto 0);
                            mask : std_logic_vector(31 downto 0) := x"FFFFFFFF") is
        begin
            wait until rising_edge(clk);
            addr <= a;
            re   <= '1';
            wait until rising_edge(clk);
            re   <= '0';
            -- Check on same cycle (combinational read)
            wait for 1 ns;
            assert (rdata and mask) = (expected and mask)
                report "READ FAIL @ 0x" & to_hstring("0" & a)
                    & ": got 0x" & to_hstring(rdata)
                    & " expected 0x" & to_hstring(expected)
                severity failure;
        end procedure;

        -- Read a single byte from per-interrupt register
        -- Data is at the byte lane matching addr[1:0]
        procedure clic_read_byte(a : std_logic_vector(14 downto 0);
                                 expected : std_logic_vector(7 downto 0)) is
            variable mask32  : std_logic_vector(31 downto 0) := (others => '0');
            variable exp32   : std_logic_vector(31 downto 0) := (others => '0');
            variable byte_off : natural range 0 to 3;
        begin
            byte_off := to_integer(unsigned(a(1 downto 0)));
            mask32(byte_off*8+7 downto byte_off*8) := x"FF";
            exp32(byte_off*8+7 downto byte_off*8)  := expected;
            clic_read(a, exp32, mask32);
        end procedure;

    begin
        -- Reset
        rst <= '1';
        wait_clk(clk, 5);
        rst <= '0';
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 1: Reset state
        -----------------------------------------------------------------------
        test_num <= 1;
        report "Test 1: Reset state" severity note;
        -- irq_valid should be 0
        assert irq_valid = '0' report "T1: irq_valid not 0 after reset" severity failure;
        -- cliccfg should be 0
        clic_read(std_logic_vector(to_unsigned(0, 15)), x"00000000");
        -- ip/ie should be 0
        clic_read_byte(int_addr(0, 0), x"00");
        clic_read_byte(int_addr(0, 1), x"00");

        -----------------------------------------------------------------------
        -- Test 2: clicinfo read-only
        -----------------------------------------------------------------------
        test_num <= 2;
        report "Test 2: clicinfo read-only" severity note;
        -- NUM_IRQ=32 -> bits[12:0]=32, CTL_BITS=4 -> bits[24:21]=4
        -- Expected: 0x00800020
        clic_read(std_logic_vector(to_unsigned(4, 15)), x"00800020");
        -- Write attempt should be ignored (no write path for clicinfo)
        clic_write(std_logic_vector(to_unsigned(4, 15)), x"FFFFFFFF");
        clic_read(std_logic_vector(to_unsigned(4, 15)), x"00800020");

        -----------------------------------------------------------------------
        -- Test 3: Write/read clicintip byte (edge-triggered so sw write sticks)
        -----------------------------------------------------------------------
        test_num <= 3;
        report "Test 3: Write/read clicintip" severity note;
        -- Set edge-triggered positive so ip is not overridden by gateway
        clic_write_byte(int_addr(5, 2), x"02");  -- trig=01 (edge pos)
        clic_write_byte(int_addr(5, 0), x"01");
        clic_read_byte(int_addr(5, 0), x"01");
        clic_write_byte(int_addr(5, 0), x"00");
        clic_read_byte(int_addr(5, 0), x"00");
        -- Reset attr
        clic_write_byte(int_addr(5, 2), x"00");

        -----------------------------------------------------------------------
        -- Test 4: Write/read clicintie byte
        -----------------------------------------------------------------------
        test_num <= 4;
        report "Test 4: Write/read clicintie" severity note;
        clic_write_byte(int_addr(3, 1), x"01");
        clic_read_byte(int_addr(3, 1), x"01");
        clic_write_byte(int_addr(3, 1), x"00");
        clic_read_byte(int_addr(3, 1), x"00");

        -----------------------------------------------------------------------
        -- Test 5: Write/read clicintattr (mode bits hardwired 11)
        -----------------------------------------------------------------------
        test_num <= 5;
        report "Test 5: Write/read clicintattr" severity note;
        -- Write shv=1, trig=01 (edge+pos), try to clear mode bits
        clic_write_byte(int_addr(2, 2), x"03");  -- shv=1, trig=01
        clic_read_byte(int_addr(2, 2), x"C3");   -- mode=11 hardwired
        -- Try writing mode bits to 00 — should still read 11
        clic_write_byte(int_addr(2, 2), x"07");  -- shv=1, trig=11
        clic_read_byte(int_addr(2, 2), x"C7");
        -- Clear back
        clic_write_byte(int_addr(2, 2), x"00");
        clic_read_byte(int_addr(2, 2), x"C0");

        -----------------------------------------------------------------------
        -- Test 6: Write/read clicintctl (low bits read-as-1)
        -----------------------------------------------------------------------
        test_num <= 6;
        report "Test 6: Write/read clicintctl" severity note;
        -- CTL_BITS=4, so top 4 bits writable, low 4 read-as-1
        clic_write_byte(int_addr(1, 3), x"A0");   -- write 0xA0
        clic_read_byte(int_addr(1, 3), x"AF");    -- low nibble forced to F
        clic_write_byte(int_addr(1, 3), x"F0");
        clic_read_byte(int_addr(1, 3), x"FF");
        clic_write_byte(int_addr(1, 3), x"00");
        clic_read_byte(int_addr(1, 3), x"0F");    -- low bits stay 1

        -----------------------------------------------------------------------
        -- Test 7: cliccfg.nlbits WARL clamp
        -----------------------------------------------------------------------
        test_num <= 7;
        report "Test 7: cliccfg nlbits WARL" severity note;
        -- Write nlbits=3 (valid, <= CTL_BITS=4)
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000006", "0001");  -- nlbits=3 in bits[4:1]
        clic_read(std_logic_vector(to_unsigned(0, 15)), x"00000006", x"0000001E");
        -- Write nlbits=8 (> CTL_BITS=4, should clamp to 4)
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000010", "0001");  -- nlbits=8
        clic_read(std_logic_vector(to_unsigned(0, 15)), x"00000008", x"0000001E");  -- clamped to 4
        -- Reset nlbits to 0
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000000", "0001");

        -----------------------------------------------------------------------
        -- Test 8: Level-triggered positive
        -----------------------------------------------------------------------
        test_num <= 8;
        report "Test 8: Level-triggered positive" severity note;
        -- attr default = level+pos (trig=00)
        -- Set ie and ctl for interrupt 10
        clic_write_byte(int_addr(10, 1), x"01");  -- ie=1
        clic_write_byte(int_addr(10, 3), x"F0");  -- ctl=0xF0 (high priority)
        wait_clk(clk, 3);  -- Let sync chain settle
        -- Assert source
        irq_sources(10) <= '1';
        wait_clk(clk, 5);  -- 2 sync + 1 gateway + 1 reg + 1 settle
        assert irq_valid = '1' report "T8: irq_valid not 1" severity failure;
        assert irq_id = to_unsigned(10, 12) report "T8: wrong irq_id" severity failure;
        -- Deassert: ip should follow
        irq_sources(10) <= '0';
        wait_clk(clk, 5);
        assert irq_valid = '0' report "T8: irq_valid not 0 after deassert" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(10, 1), x"00");
        clic_write_byte(int_addr(10, 3), x"00");

        -----------------------------------------------------------------------
        -- Test 9: Level-triggered negative
        -----------------------------------------------------------------------
        test_num <= 9;
        report "Test 9: Level-triggered negative" severity note;
        clic_write_byte(int_addr(11, 2), x"04");  -- trig=10 (level neg)
        clic_write_byte(int_addr(11, 1), x"01");  -- ie=1
        clic_write_byte(int_addr(11, 3), x"F0");  -- ctl high
        -- Source=0 → ip should be 1 (active low)
        irq_sources(11) <= '0';
        wait_clk(clk, 4);
        assert irq_valid = '1' report "T9: irq_valid not 1 (neg level, src=0)" severity failure;
        -- Source=1 → ip should be 0
        irq_sources(11) <= '1';
        wait_clk(clk, 5);
        assert irq_valid = '0' report "T9: irq_valid not 0 (neg level, src=1)" severity failure;
        -- Cleanup
        irq_sources(11) <= '0';
        clic_write_byte(int_addr(11, 1), x"00");
        clic_write_byte(int_addr(11, 2), x"00");
        clic_write_byte(int_addr(11, 3), x"00");
        wait_clk(clk, 4);

        -----------------------------------------------------------------------
        -- Test 10: Edge-triggered positive
        -----------------------------------------------------------------------
        test_num <= 10;
        report "Test 10: Edge-triggered positive" severity note;
        clic_write_byte(int_addr(12, 2), x"02");  -- trig=01 (edge pos)
        clic_write_byte(int_addr(12, 1), x"01");  -- ie=1
        clic_write_byte(int_addr(12, 3), x"F0");  -- ctl high
        wait_clk(clk, 4);
        -- Rising edge
        irq_sources(12) <= '1';
        wait_clk(clk, 5);
        assert irq_valid = '1' report "T10: irq_valid not 1 after rising edge" severity failure;
        -- ip should stay even after source deasserts (edge-triggered)
        irq_sources(12) <= '0';
        wait_clk(clk, 4);
        assert irq_valid = '1' report "T10: irq_valid not 1 (ip should latch)" severity failure;
        -- Software clear ip
        clic_write_byte(int_addr(12, 0), x"00");
        wait_clk(clk, 2);
        assert irq_valid = '0' report "T10: irq_valid not 0 after sw clear" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(12, 1), x"00");
        clic_write_byte(int_addr(12, 2), x"00");
        clic_write_byte(int_addr(12, 3), x"00");

        -----------------------------------------------------------------------
        -- Test 11: Edge-triggered negative
        -----------------------------------------------------------------------
        test_num <= 11;
        report "Test 11: Edge-triggered negative" severity note;
        clic_write_byte(int_addr(13, 2), x"06");  -- trig=11 (edge neg)
        clic_write_byte(int_addr(13, 1), x"01");
        clic_write_byte(int_addr(13, 3), x"F0");
        -- Start with source high
        irq_sources(13) <= '1';
        wait_clk(clk, 4);
        -- Falling edge
        irq_sources(13) <= '0';
        wait_clk(clk, 5);
        assert irq_valid = '1' report "T11: irq_valid not 1 after falling edge" severity failure;
        -- Software clear
        clic_write_byte(int_addr(13, 0), x"00");
        wait_clk(clk, 2);
        assert irq_valid = '0' report "T11: irq_valid not 0 after sw clear" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(13, 1), x"00");
        clic_write_byte(int_addr(13, 2), x"00");
        clic_write_byte(int_addr(13, 3), x"00");

        -----------------------------------------------------------------------
        -- Test 12: Priority arbitration (same level, higher priority wins)
        -----------------------------------------------------------------------
        test_num <= 12;
        report "Test 12: Priority arbitration" severity note;
        -- Use edge-triggered mode so sw-written ip latches (level-trig gateway overwrites ip)
        -- Set nlbits=2: top 2 of 4 writable bits = level, next 2 = priority
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000004", "0001");  -- nlbits=2
        -- IRQ 20: ctl=0xD0 → bits[7:6]=11 → level=0xFF, pri = full ctl = 0xDF
        -- IRQ 21: ctl=0xE0 → bits[7:6]=11 → level=0xFF, pri = full ctl = 0xEF
        -- 21 wins (higher ctl = higher priority)
        clic_write_byte(int_addr(20, 2), x"02");   -- edge-triggered pos
        clic_write_byte(int_addr(20, 1), x"01");   -- ie=1
        clic_write_byte(int_addr(20, 3), x"D0");   -- ctl=0xD0
        clic_write_byte(int_addr(21, 2), x"02");   -- edge-triggered pos
        clic_write_byte(int_addr(21, 1), x"01");   -- ie=1
        clic_write_byte(int_addr(21, 3), x"E0");   -- ctl=0xE0
        -- Set both pending (edge-trig: ip latches)
        clic_write_byte(int_addr(20, 0), x"01");
        clic_write_byte(int_addr(21, 0), x"01");
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T12: irq_valid not 1" severity failure;
        assert irq_id = to_unsigned(21, 12) report "T12: expected IRQ 21 (higher pri)" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(20, 0), x"00");
        clic_write_byte(int_addr(20, 1), x"00");
        clic_write_byte(int_addr(20, 2), x"00");
        clic_write_byte(int_addr(20, 3), x"00");
        clic_write_byte(int_addr(21, 0), x"00");
        clic_write_byte(int_addr(21, 1), x"00");
        clic_write_byte(int_addr(21, 2), x"00");
        clic_write_byte(int_addr(21, 3), x"00");
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000000", "0001");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 13: Level arbitration (higher level wins)
        -----------------------------------------------------------------------
        test_num <= 13;
        report "Test 13: Level arbitration" severity note;
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000008", "0001");  -- nlbits=4
        -- nlbits=4 = all CTL_BITS → all writable bits are level, no priority discrimination
        -- IRQ 4: ctl=0x80 → level = 0x8F
        -- IRQ 5: ctl=0xF0 → level = 0xFF
        clic_write_byte(int_addr(4, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(4, 1), x"01");
        clic_write_byte(int_addr(4, 3), x"80");
        clic_write_byte(int_addr(5, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(5, 1), x"01");
        clic_write_byte(int_addr(5, 3), x"F0");
        clic_write_byte(int_addr(4, 0), x"01");
        clic_write_byte(int_addr(5, 0), x"01");
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T13: irq_valid not 1" severity failure;
        assert irq_id = to_unsigned(5, 12) report "T13: expected IRQ 5 (higher level)" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(4, 0), x"00");
        clic_write_byte(int_addr(4, 1), x"00");
        clic_write_byte(int_addr(4, 2), x"00");
        clic_write_byte(int_addr(4, 3), x"00");
        clic_write_byte(int_addr(5, 0), x"00");
        clic_write_byte(int_addr(5, 1), x"00");
        clic_write_byte(int_addr(5, 2), x"00");
        clic_write_byte(int_addr(5, 3), x"00");
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000000", "0001");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 14: Lowest-ID tiebreak
        -----------------------------------------------------------------------
        test_num <= 14;
        report "Test 14: Lowest-ID tiebreak" severity note;
        -- Same ctl = same level + priority → lowest ID wins
        clic_write_byte(int_addr(6, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(6, 1), x"01");
        clic_write_byte(int_addr(6, 3), x"F0");
        clic_write_byte(int_addr(7, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(7, 1), x"01");
        clic_write_byte(int_addr(7, 3), x"F0");
        clic_write_byte(int_addr(6, 0), x"01");
        clic_write_byte(int_addr(7, 0), x"01");
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T14: irq_valid not 1" severity failure;
        assert irq_id = to_unsigned(6, 12) report "T14: expected IRQ 6 (lower ID)" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(6, 0), x"00");
        clic_write_byte(int_addr(6, 1), x"00");
        clic_write_byte(int_addr(6, 2), x"00");
        clic_write_byte(int_addr(6, 3), x"00");
        clic_write_byte(int_addr(7, 0), x"00");
        clic_write_byte(int_addr(7, 1), x"00");
        clic_write_byte(int_addr(7, 2), x"00");
        clic_write_byte(int_addr(7, 3), x"00");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 15: Threshold masking
        -----------------------------------------------------------------------
        test_num <= 15;
        report "Test 15: Threshold masking" severity note;
        clic_write_byte(int_addr(8, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(8, 1), x"01");
        clic_write_byte(int_addr(8, 3), x"80");
        clic_write_byte(int_addr(8, 0), x"01");  -- ip latches (edge-trig)
        -- Set nlbits=4 so level = 0x8F
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000008", "0001");
        wait_clk(clk, 2);
        -- thresh_in=0 → should fire
        thresh_in <= x"00";
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T15: irq_valid not 1 (thresh=0)" severity failure;
        -- Set threshold above level (0x8F)
        -- 3 cycles: stage 1 registers threshold_r, stage 2 tree + registered output
        thresh_in <= x"FF";
        wait_clk(clk, 3);
        assert irq_valid = '0' report "T15: irq_valid not 0 (thresh=FF)" severity failure;
        -- Cleanup
        thresh_in <= x"00";
        clic_write_byte(int_addr(8, 0), x"00");
        clic_write_byte(int_addr(8, 1), x"00");
        clic_write_byte(int_addr(8, 2), x"00");
        clic_write_byte(int_addr(8, 3), x"00");
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000000", "0001");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 16: mil masking
        -----------------------------------------------------------------------
        test_num <= 16;
        report "Test 16: mil masking" severity note;
        clic_write_byte(int_addr(9, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(9, 1), x"01");
        clic_write_byte(int_addr(9, 3), x"80");
        clic_write_byte(int_addr(9, 0), x"01");  -- ip latches
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000008", "0001");  -- nlbits=4
        wait_clk(clk, 2);
        -- mil=0 → should fire (level=0x8F > 0)
        mil_in <= x"00";
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T16: irq_valid not 1 (mil=0)" severity failure;
        -- mil=0xFF → level 0x8F NOT > 0xFF → suppressed
        -- 3 cycles: stage 1 registers threshold_r, stage 2 tree + registered output
        mil_in <= x"FF";
        wait_clk(clk, 3);
        assert irq_valid = '0' report "T16: irq_valid not 0 (mil=FF)" severity failure;
        -- Cleanup
        mil_in <= x"00";
        clic_write_byte(int_addr(9, 0), x"00");
        clic_write_byte(int_addr(9, 1), x"00");
        clic_write_byte(int_addr(9, 2), x"00");
        clic_write_byte(int_addr(9, 3), x"00");
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000000", "0001");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 17: MIE gating
        -----------------------------------------------------------------------
        test_num <= 17;
        report "Test 17: MIE gating" severity note;
        clic_write_byte(int_addr(14, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(14, 1), x"01");
        clic_write_byte(int_addr(14, 3), x"F0");
        clic_write_byte(int_addr(14, 0), x"01");  -- ip latches
        wait_clk(clk, 2);
        mie_in <= '1';
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T17: irq_valid not 1 (mie=1)" severity failure;
        mie_in <= '0';
        wait_clk(clk, 2);
        assert irq_valid = '0' report "T17: irq_valid not 0 (mie=0)" severity failure;
        -- Cleanup
        mie_in <= '1';
        clic_write_byte(int_addr(14, 0), x"00");
        clic_write_byte(int_addr(14, 1), x"00");
        clic_write_byte(int_addr(14, 2), x"00");
        clic_write_byte(int_addr(14, 3), x"00");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 18: nlbits=0 → all interrupts level 255
        -----------------------------------------------------------------------
        test_num <= 18;
        report "Test 18: nlbits=0 (all level 255)" severity note;
        -- nlbits already 0 (reset above)
        -- Two interrupts with different ctl, both should have level=255
        -- Higher ctl value wins on priority
        clic_write_byte(int_addr(15, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(15, 1), x"01");
        clic_write_byte(int_addr(15, 3), x"20");  -- ctl=0x20 → level=255, pri=0x2F
        clic_write_byte(int_addr(16, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(16, 1), x"01");
        clic_write_byte(int_addr(16, 3), x"A0");  -- ctl=0xA0 → level=255, pri=0xAF
        clic_write_byte(int_addr(15, 0), x"01");
        clic_write_byte(int_addr(16, 0), x"01");
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T18: irq_valid not 1" severity failure;
        assert irq_id = to_unsigned(16, 12)
            report "T18: expected IRQ 16 (higher pri at same level)"
            severity failure;
        -- Cleanup
        clic_write_byte(int_addr(15, 0), x"00");
        clic_write_byte(int_addr(15, 1), x"00");
        clic_write_byte(int_addr(15, 2), x"00");
        clic_write_byte(int_addr(15, 3), x"00");
        clic_write_byte(int_addr(16, 0), x"00");
        clic_write_byte(int_addr(16, 1), x"00");
        clic_write_byte(int_addr(16, 2), x"00");
        clic_write_byte(int_addr(16, 3), x"00");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 19: nlbits=max (all bits are level)
        -----------------------------------------------------------------------
        test_num <= 19;
        report "Test 19: nlbits=max" severity note;
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000008", "0001");  -- nlbits=4 (=CTL_BITS)
        -- All writable bits are level → no priority discrimination
        -- Same ctl → same level → lowest ID wins
        clic_write_byte(int_addr(17, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(17, 1), x"01");
        clic_write_byte(int_addr(17, 3), x"F0");
        clic_write_byte(int_addr(18, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(18, 1), x"01");
        clic_write_byte(int_addr(18, 3), x"F0");
        clic_write_byte(int_addr(17, 0), x"01");
        clic_write_byte(int_addr(18, 0), x"01");
        wait_clk(clk, 2);
        assert irq_id = to_unsigned(17, 12) report "T19: expected IRQ 17 (lowest ID)" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(17, 0), x"00");
        clic_write_byte(int_addr(17, 1), x"00");
        clic_write_byte(int_addr(17, 2), x"00");
        clic_write_byte(int_addr(17, 3), x"00");
        clic_write_byte(int_addr(18, 0), x"00");
        clic_write_byte(int_addr(18, 1), x"00");
        clic_write_byte(int_addr(18, 2), x"00");
        clic_write_byte(int_addr(18, 3), x"00");
        clic_write(std_logic_vector(to_unsigned(0, 15)), x"00000000", "0001");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 20: SHV flag
        -----------------------------------------------------------------------
        test_num <= 20;
        report "Test 20: SHV flag" severity note;
        -- shv=1 + edge-triggered pos (trig=01): attr byte = 0000_0011 = 0x03
        clic_write_byte(int_addr(19, 2), x"03");  -- shv=1, trig=01 (edge pos)
        clic_write_byte(int_addr(19, 1), x"01");
        clic_write_byte(int_addr(19, 3), x"F0");
        clic_write_byte(int_addr(19, 0), x"01");  -- ip latches
        wait_clk(clk, 2);
        assert irq_shv = '1' report "T20: irq_shv not 1" severity failure;
        -- Now clear shv but keep edge-triggered
        clic_write_byte(int_addr(19, 2), x"02");  -- shv=0, trig=01
        wait_clk(clk, 2);
        assert irq_shv = '0' report "T20: irq_shv not 0" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(19, 0), x"00");
        clic_write_byte(int_addr(19, 1), x"00");
        clic_write_byte(int_addr(19, 2), x"00");
        clic_write_byte(int_addr(19, 3), x"00");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Test 21: WFI wake (irq_valid=1 regardless of mie for WFI)
        -- Note: In our implementation, irq_valid IS gated by mie_in.
        -- WFI wake is handled by cpu_top using the combinational best_valid
        -- signal or a separate wake port. For this unit test, we verify that
        -- the arbiter correctly identifies a qualifying interrupt even with
        -- mie_in=0 — the best_valid/best_id are still computed correctly.
        -- The mie gating is only on the registered output.
        -----------------------------------------------------------------------
        test_num <= 21;
        report "Test 21: WFI wake (irq_wake independent of mie)" severity note;
        clic_write_byte(int_addr(22, 2), x"02");  -- edge-triggered pos
        clic_write_byte(int_addr(22, 1), x"01");
        clic_write_byte(int_addr(22, 3), x"F0");
        clic_write_byte(int_addr(22, 0), x"01");  -- ip latches
        mie_in <= '0';
        wait_clk(clk, 2);
        -- irq_valid_r should be 0 (mie gated)
        assert irq_valid = '0' report "T21: irq_valid should be 0 (mie=0)" severity failure;
        -- irq_wake should be 1 (combinational, not MIE-gated)
        assert irq_wake = '1' report "T21: irq_wake should be 1 (mie=0)" severity failure;
        -- Re-enable mie to confirm interrupt still there
        mie_in <= '1';
        wait_clk(clk, 2);
        assert irq_valid = '1' report "T21: irq_valid not 1 after mie re-enable" severity failure;
        -- Cleanup
        clic_write_byte(int_addr(22, 0), x"00");
        clic_write_byte(int_addr(22, 1), x"00");
        clic_write_byte(int_addr(22, 2), x"00");
        clic_write_byte(int_addr(22, 3), x"00");
        wait_clk(clk, 2);

        -----------------------------------------------------------------------
        -- Done
        -----------------------------------------------------------------------
        report "All 21 CLIC tests PASSED" severity note;
        std.env.stop(0);
    end process stim;

end architecture sim;
