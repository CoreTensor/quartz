-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz AXI4-Lite Bus Decoder Testbench
-- VHDL-2008
-- Tests: multi-slave routing, DECERR, interleaved R/W

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;

entity tb_bus_decode is
end entity tb_bus_decode;

architecture sim of tb_bus_decode is

    constant CLK_PERIOD : time := 10 ns;
    constant NUM_REGIONS : positive := 3;

    -- Region 0: SRAM  0x80000000, mask=0xFFFF0000
    -- Region 1: CLINT 0x02000000, mask=0xFFFF0000
    -- Region 2: GPIO  0xA0000000, mask=0xFFFFF000
    constant REGIONS : bus_region_array_t(0 to NUM_REGIONS - 1) := (
        0 => (base => x"80000000", mask => x"FFFF0000"),
        1 => (base => x"02000000", mask => x"FFFF0000"),
        2 => (base => x"A0000000", mask => x"FFFFF000")
    );

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    -- Upstream (master side)
    signal s_in  : axi4lite_master_out_t := AXIL_MASTER_OUT_INIT;
    signal s_out : axi4lite_slave_out_t;

    -- Downstream (slave side)
    signal m_out : axi4lite_master_out_array_t(0 to NUM_REGIONS - 1);
    signal m_in  : axi4lite_slave_out_array_t(0 to NUM_REGIONS - 1) :=
        (others => AXIL_SLAVE_OUT_INIT);

    signal test_pass_count : integer := 0;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.bus_decode
        generic map (
            G_NUM_REGIONS => NUM_REGIONS,
            G_REGIONS     => REGIONS
        )
        port map (
            clk   => clk,
            rst   => rst,
            s_in  => s_in,
            s_out => s_out,
            m_out => m_out,
            m_in  => m_in
        );

    stim : process
    begin
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 1: Read routed to region 0 (SRAM)
        -----------------------------------------------------------------------
        report "Test 1: Read to SRAM region" severity note;
        s_in.araddr  <= x"80001234";
        s_in.arvalid <= '1';
        s_in.rready  <= '1';

        -- Slave 0 accepts
        m_in(0).arready <= '1';
        wait until rising_edge(clk);  -- ST_IDLE -> ST_RD_ADDR
        wait for 1 ns;  -- let combinational outputs settle

        -- Check forwarded to slave 0 (in ST_RD_ADDR)
        assert m_out(0).arvalid = '1'
            report "FAIL: arvalid not forwarded to slave 0" severity failure;

        wait until rising_edge(clk);  -- ST_RD_ADDR -> ST_READ
        s_in.arvalid <= '0';
        m_in(0).arready <= '0';

        -- Slave 0 responds
        m_in(0).rvalid <= '1';
        m_in(0).rdata  <= x"AABBCCDD";
        m_in(0).rresp  <= AXIL_RESP_OKAY;
        wait for 1 ns;  -- delta: combinational output settles

        -- Check while ST_READ and rvalid active (crossbar is transparent)
        assert s_out.rvalid = '1'
            report "FAIL: rvalid not forwarded from slave 0" severity failure;
        assert s_out.rdata = x"AABBCCDD"
            report "FAIL: rdata not forwarded from slave 0" severity failure;

        wait until rising_edge(clk);  -- state -> IDLE
        m_in(0).rvalid <= '0';
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);
        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 2: Write routed to region 1 (CLINT)
        -----------------------------------------------------------------------
        report "Test 2: Write to CLINT region" severity note;
        s_in.awaddr  <= x"02004000";
        s_in.awvalid <= '1';
        s_in.wdata   <= x"11223344";
        s_in.wstrb   <= "1111";
        s_in.wvalid  <= '1';
        s_in.bready  <= '1';

        m_in(1).awready <= '1';
        m_in(1).wready  <= '1';
        wait until rising_edge(clk);  -- ST_IDLE -> ST_WR_ADDR
        wait until rising_edge(clk);  -- ST_WR_ADDR -> ST_WRITE
        s_in.awvalid <= '0';
        s_in.wvalid  <= '0';
        m_in(1).awready <= '0';
        m_in(1).wready  <= '0';

        -- Slave 1 responds
        m_in(1).bvalid <= '1';
        m_in(1).bresp  <= AXIL_RESP_OKAY;
        wait for 1 ns;

        assert s_out.bvalid = '1'
            report "FAIL: bvalid not forwarded from slave 1" severity failure;
        assert s_out.bresp = AXIL_RESP_OKAY
            report "FAIL: bresp not forwarded from slave 1" severity failure;

        wait until rising_edge(clk);
        m_in(1).bvalid <= '0';
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);
        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 3: Read routed to region 2 (GPIO)
        -----------------------------------------------------------------------
        report "Test 3: Read to GPIO region" severity note;
        s_in.araddr  <= x"A0000030";
        s_in.arvalid <= '1';
        s_in.rready  <= '1';

        m_in(2).arready <= '1';
        wait until rising_edge(clk);  -- ST_IDLE -> ST_RD_ADDR
        wait until rising_edge(clk);  -- ST_RD_ADDR -> ST_READ
        s_in.arvalid <= '0';
        m_in(2).arready <= '0';

        m_in(2).rvalid <= '1';
        m_in(2).rdata  <= x"000000FF";
        m_in(2).rresp  <= AXIL_RESP_OKAY;
        wait for 1 ns;

        assert s_out.rvalid = '1'
            report "FAIL: rvalid not forwarded from slave 2" severity failure;
        assert s_out.rdata = x"000000FF"
            report "FAIL: rdata not forwarded from slave 2" severity failure;

        wait until rising_edge(clk);
        m_in(2).rvalid <= '0';
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);
        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 4: DECERR for unmapped read
        -- (Same cycle count as before: ST_IDLE -> ST_DECERR_R accepts AR
        --  and returns DECERR simultaneously)
        -----------------------------------------------------------------------
        report "Test 4: DECERR for unmapped read" severity note;
        s_in.araddr  <= x"F0000000";
        s_in.arvalid <= '1';
        s_in.rready  <= '1';
        wait until rising_edge(clk);
        -- State now ST_DECERR_R; arready + DECERR response combinationally active
        s_in.arvalid <= '0';
        wait for 1 ns;
        assert s_out.rvalid = '1'
            report "FAIL: DECERR rvalid should be 1" severity failure;
        assert s_out.rresp = AXIL_RESP_DECERR
            report "FAIL: should get DECERR response" severity failure;
        wait until rising_edge(clk);  -- rready='1' clears state to IDLE
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 5: DECERR for unmapped write
        -----------------------------------------------------------------------
        report "Test 5: DECERR for unmapped write" severity note;
        s_in.awaddr  <= x"F0000000";
        s_in.awvalid <= '1';
        s_in.wdata   <= x"DEADBEEF";
        s_in.wstrb   <= "1111";
        s_in.wvalid  <= '1';
        s_in.bready  <= '1';
        wait until rising_edge(clk);
        -- State now ST_DECERR_B; awready/wready + DECERR response active
        s_in.awvalid <= '0';
        s_in.wvalid  <= '0';
        wait for 1 ns;
        assert s_out.bvalid = '1'
            report "FAIL: DECERR bvalid should be 1" severity failure;
        assert s_out.bresp = AXIL_RESP_DECERR
            report "FAIL: should get DECERR write response" severity failure;
        wait until rising_edge(clk);  -- bready='1' clears state to IDLE
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 6: Read then write (interleaved)
        -----------------------------------------------------------------------
        report "Test 6: Read then write interleaved" severity note;
        -- Read from SRAM
        s_in.araddr  <= x"80000000";
        s_in.arvalid <= '1';
        s_in.rready  <= '1';
        m_in(0).arready <= '1';
        wait until rising_edge(clk);  -- ST_IDLE -> ST_RD_ADDR
        wait until rising_edge(clk);  -- ST_RD_ADDR -> ST_READ
        s_in.arvalid <= '0';
        m_in(0).arready <= '0';

        m_in(0).rvalid <= '1';
        m_in(0).rdata  <= x"11111111";
        m_in(0).rresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);  -- state -> IDLE
        m_in(0).rvalid <= '0';
        wait until rising_edge(clk);  -- settle

        -- Immediately write to CLINT
        s_in.awaddr  <= x"02000000";
        s_in.awvalid <= '1';
        s_in.wdata   <= x"22222222";
        s_in.wstrb   <= "1111";
        s_in.wvalid  <= '1';
        s_in.bready  <= '1';
        m_in(1).awready <= '1';
        m_in(1).wready  <= '1';
        wait until rising_edge(clk);  -- ST_IDLE -> ST_WR_ADDR
        wait until rising_edge(clk);  -- ST_WR_ADDR -> ST_WRITE
        s_in.awvalid <= '0';
        s_in.wvalid  <= '0';
        m_in(1).awready <= '0';
        m_in(1).wready  <= '0';

        m_in(1).bvalid <= '1';
        m_in(1).bresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);  -- state -> IDLE
        m_in(1).bvalid <= '0';
        test_pass_count <= test_pass_count + 1;

        -----------------------------------------------------------------------
        -- Done
        -----------------------------------------------------------------------
        wait for CLK_PERIOD * 2;
        report "ALL " & integer'image(test_pass_count) & " TESTS PASSED: tb_bus_decode"
            severity note;
        std.env.stop(0);
    end process;

end architecture sim;
