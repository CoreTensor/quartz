-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz AXI4-Lite Master Bridge Testbench
-- VHDL-2008
-- Tests: read, write, error mapping, back-to-back, read-only mode

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;

entity tb_axil_master is
end entity tb_axil_master;

architecture sim of tb_axil_master is

    constant CLK_PERIOD : time := 10 ns;

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '1';

    -- Pipeline side
    signal addr  : std_logic_vector(31 downto 0) := (others => '0');
    signal wdata : std_logic_vector(31 downto 0) := (others => '0');
    signal rdata : std_logic_vector(31 downto 0);
    signal we    : std_logic := '0';
    signal be    : std_logic_vector(3 downto 0) := "1111";
    signal re    : std_logic := '0';
    signal stall : std_logic;
    signal error : std_logic;

    -- AXI side
    signal m_out : axi4lite_master_out_t;
    signal m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- Read-only DUT
    signal ro_addr  : std_logic_vector(31 downto 0) := (others => '0');
    signal ro_wdata : std_logic_vector(31 downto 0) := (others => '0');
    signal ro_rdata : std_logic_vector(31 downto 0);
    signal ro_we    : std_logic := '0';
    signal ro_be    : std_logic_vector(3 downto 0) := "1111";
    signal ro_re    : std_logic := '0';
    signal ro_stall : std_logic;
    signal ro_error : std_logic;
    signal ro_m_out : axi4lite_master_out_t;
    signal ro_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- Timeout DUT (G_BUS_TIMEOUT=16)
    signal to_addr  : std_logic_vector(31 downto 0) := (others => '0');
    signal to_wdata : std_logic_vector(31 downto 0) := (others => '0');
    signal to_rdata : std_logic_vector(31 downto 0);
    signal to_we    : std_logic := '0';
    signal to_be    : std_logic_vector(3 downto 0) := "1111";
    signal to_re    : std_logic := '0';
    signal to_stall : std_logic;
    signal to_error : std_logic;
    signal to_m_out : axi4lite_master_out_t;
    signal to_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    signal test_pass_count : integer := 0;

begin

    clk <= not clk after CLK_PERIOD / 2;

    -- DUT: Read/Write master
    dut_rw : entity work.axil_master
        generic map (G_READ_ONLY => false)
        port map (
            clk => clk, rst => rst,
            addr => addr, wdata => wdata, rdata => rdata,
            we => we, be => be, re => re,
            stall => stall, error => error,
            m_out => m_out, m_in => m_in
        );

    -- DUT: Read-only master
    dut_ro : entity work.axil_master
        generic map (G_READ_ONLY => true)
        port map (
            clk => clk, rst => rst,
            addr => ro_addr, wdata => ro_wdata, rdata => ro_rdata,
            we => ro_we, be => ro_be, re => ro_re,
            stall => ro_stall, error => ro_error,
            m_out => ro_m_out, m_in => ro_m_in
        );

    -- DUT: Timeout master (G_BUS_TIMEOUT=16)
    dut_timeout : entity work.axil_master
        generic map (G_READ_ONLY => false, G_BUS_TIMEOUT => 16)
        port map (
            clk => clk, rst => rst,
            addr => to_addr, wdata => to_wdata, rdata => to_rdata,
            we => to_we, be => to_be, re => to_re,
            stall => to_stall, error => to_error,
            m_out => to_m_out, m_in => to_m_in
        );

    stim : process
    begin
        -- Reset
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 1: Simple read
        -----------------------------------------------------------------------
        report "Test 1: Simple read" severity note;
        addr <= x"80001000";
        re <= '1';
        wait until rising_edge(clk);
        re <= '0';
        -- Should be in RD_ADDR, arvalid='1'
        assert stall = '1' report "FAIL: stall should be 1 during read" severity failure;
        assert m_out.arvalid = '1' report "FAIL: arvalid should be 1" severity failure;
        assert m_out.araddr = x"80001000" report "FAIL: araddr mismatch" severity failure;

        -- Slave accepts AR
        m_in.arready <= '1';
        wait until rising_edge(clk);
        m_in.arready <= '0';
        -- Now in RD_RESP
        assert stall = '1' report "FAIL: stall should be 1 waiting for rdata" severity failure;

        -- Slave returns data
        m_in.rvalid <= '1';
        m_in.rdata  <= x"DEADBEEF";
        m_in.rresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);
        m_in.rvalid <= '0';
        -- Stall drops, data available
        wait for 1 ns;
        assert stall = '0' report "FAIL: stall should be 0 after read complete" severity failure;
        assert rdata = x"DEADBEEF" report "FAIL: rdata mismatch" severity failure;
        assert error = '0' report "FAIL: error should be 0 for OKAY resp" severity failure;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 2: Simple write
        -----------------------------------------------------------------------
        report "Test 2: Simple write" severity note;
        addr  <= x"02000004";
        wdata <= x"12345678";
        be    <= "0011";
        we    <= '1';
        wait until rising_edge(clk);
        we <= '0';
        -- Should be in WR_ADDR
        assert stall = '1' report "FAIL: stall should be 1 during write" severity failure;
        assert m_out.awvalid = '1' report "FAIL: awvalid should be 1" severity failure;
        assert m_out.wvalid = '1' report "FAIL: wvalid should be 1" severity failure;
        assert m_out.awaddr = x"02000004" report "FAIL: awaddr mismatch" severity failure;
        assert m_out.wdata = x"12345678" report "FAIL: wdata mismatch" severity failure;
        assert m_out.wstrb = "0011" report "FAIL: wstrb mismatch" severity failure;

        -- Slave accepts AW+W simultaneously
        m_in.awready <= '1';
        m_in.wready  <= '1';
        wait until rising_edge(clk);
        m_in.awready <= '0';
        m_in.wready  <= '0';
        -- Now in WR_RESP

        -- Slave returns write response
        m_in.bvalid <= '1';
        m_in.bresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);
        m_in.bvalid <= '0';
        wait for 1 ns;
        assert stall = '0' report "FAIL: stall should be 0 after write complete" severity failure;
        assert error = '0' report "FAIL: error should be 0" severity failure;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 3: Read with SLVERR
        -----------------------------------------------------------------------
        report "Test 3: Read with SLVERR" severity note;
        addr <= x"FFFFFFFF";
        re <= '1';
        wait until rising_edge(clk);
        re <= '0';

        m_in.arready <= '1';
        wait until rising_edge(clk);
        m_in.arready <= '0';

        m_in.rvalid <= '1';
        m_in.rdata  <= x"00000000";
        m_in.rresp  <= AXIL_RESP_SLVERR;
        wait until rising_edge(clk);
        m_in.rvalid <= '0';
        wait for 1 ns;
        assert error = '1' report "FAIL: error should be 1 for SLVERR" severity failure;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 4: Back-to-back reads
        -----------------------------------------------------------------------
        report "Test 4: Back-to-back reads" severity note;
        for i in 0 to 2 loop
            addr <= std_logic_vector(to_unsigned(i * 4, 32));
            re <= '1';
            wait until rising_edge(clk);
            re <= '0';
            m_in.arready <= '1';
            wait until rising_edge(clk);
            m_in.arready <= '0';
            m_in.rvalid <= '1';
            m_in.rdata  <= std_logic_vector(to_unsigned(i * 100, 32));
            m_in.rresp  <= AXIL_RESP_OKAY;
            wait until rising_edge(clk);
            m_in.rvalid <= '0';
            wait for 1 ns;
            assert rdata = std_logic_vector(to_unsigned(i * 100, 32))
                report "FAIL: b2b read " & integer'image(i) severity failure;
        end loop;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 5: Read-only mode ignores writes
        -----------------------------------------------------------------------
        report "Test 5: Read-only mode ignores writes" severity note;
        ro_addr  <= x"80000000";
        ro_wdata <= x"AAAABBBB";
        ro_we    <= '1';
        wait until rising_edge(clk);
        ro_we <= '0';
        wait for 1 ns;
        assert ro_stall = '0' report "FAIL: RO master should not stall on write" severity failure;
        assert ro_m_out.awvalid = '0' report "FAIL: RO master awvalid should be 0" severity failure;
        test_pass_count <= test_pass_count + 1;

        -- Read-only mode read works normally
        ro_addr <= x"80000000";
        ro_re   <= '1';
        wait until rising_edge(clk);
        ro_re <= '0';
        assert ro_stall = '1' report "FAIL: RO master should stall on read" severity failure;
        assert ro_m_out.arvalid = '1' report "FAIL: RO master arvalid should be 1" severity failure;
        ro_m_in.arready <= '1';
        wait until rising_edge(clk);
        ro_m_in.arready <= '0';
        ro_m_in.rvalid <= '1';
        ro_m_in.rdata  <= x"CAFEBABE";
        ro_m_in.rresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);
        ro_m_in.rvalid <= '0';
        wait for 1 ns;
        assert ro_rdata = x"CAFEBABE" report "FAIL: RO read data mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 6: Write with split AW/W acceptance
        -----------------------------------------------------------------------
        report "Test 6: Split AW/W acceptance" severity note;
        addr  <= x"A0000030";
        wdata <= x"000000FF";
        be    <= "0001";
        we    <= '1';
        wait until rising_edge(clk);
        we <= '0';

        -- Slave accepts AW first, not W
        m_in.awready <= '1';
        m_in.wready  <= '0';
        wait until rising_edge(clk);
        m_in.awready <= '0';
        -- Now only W pending
        assert stall = '1' report "FAIL: stall during split write" severity failure;

        -- Slave accepts W
        m_in.wready <= '1';
        wait until rising_edge(clk);
        m_in.wready <= '0';
        -- Now in WR_RESP

        m_in.bvalid <= '1';
        m_in.bresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);
        m_in.bvalid <= '0';
        wait for 1 ns;
        assert stall = '0' report "FAIL: stall should clear after split write" severity failure;
        test_pass_count <= test_pass_count + 1;

        -----------------------------------------------------------------------
        -- Test 7: Read timeout — slave accepts AR but never sends rvalid
        -----------------------------------------------------------------------
        report "Test 7: Read timeout" severity note;
        to_addr <= x"DEAD0000";
        to_re <= '1';
        wait until rising_edge(clk);
        to_re <= '0';
        assert to_stall = '1' report "FAIL T7: stall should be 1" severity failure;

        -- Slave accepts AR immediately
        to_m_in.arready <= '1';
        wait until rising_edge(clk);
        to_m_in.arready <= '0';
        -- Now in RD_RESP, but slave never sends rvalid

        -- Wait for timeout (16 cycles from transaction start)
        for i in 0 to 20 loop
            wait until rising_edge(clk);
            if to_stall = '0' then
                exit;
            end if;
        end loop;
        wait for 1 ns;
        assert to_stall = '0' report "FAIL T7: stall should drop after timeout" severity failure;
        assert to_error = '1' report "FAIL T7: error should be 1 after timeout" severity failure;
        assert to_rdata = x"00000000" report "FAIL T7: rdata should be zero after timeout" severity failure;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 8: Write timeout — slave accepts AW+W but never sends bvalid
        -----------------------------------------------------------------------
        report "Test 8: Write timeout" severity note;
        to_addr  <= x"DEAD0004";
        to_wdata <= x"AABBCCDD";
        to_we <= '1';
        wait until rising_edge(clk);
        to_we <= '0';
        assert to_stall = '1' report "FAIL T8: stall should be 1" severity failure;

        -- Slave accepts AW+W immediately
        to_m_in.awready <= '1';
        to_m_in.wready  <= '1';
        wait until rising_edge(clk);
        to_m_in.awready <= '0';
        to_m_in.wready  <= '0';
        -- Now in WR_RESP, but slave never sends bvalid

        for i in 0 to 20 loop
            wait until rising_edge(clk);
            if to_stall = '0' then
                exit;
            end if;
        end loop;
        wait for 1 ns;
        assert to_stall = '0' report "FAIL T8: stall should drop after timeout" severity failure;
        assert to_error = '1' report "FAIL T8: error should be 1 after timeout" severity failure;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 9: Normal read completes before timeout (no false fire)
        -----------------------------------------------------------------------
        report "Test 9: Normal read before timeout" severity note;
        to_addr <= x"80002000";
        to_re <= '1';
        wait until rising_edge(clk);
        to_re <= '0';

        -- Slave accepts AR
        to_m_in.arready <= '1';
        wait until rising_edge(clk);
        to_m_in.arready <= '0';

        -- Slave responds after 3 cycles (well before timeout=16)
        wait until rising_edge(clk);
        wait until rising_edge(clk);
        to_m_in.rvalid <= '1';
        to_m_in.rdata  <= x"12345678";
        to_m_in.rresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);
        to_m_in.rvalid <= '0';
        wait for 1 ns;
        assert to_stall = '0' report "FAIL T9: stall should be 0" severity failure;
        assert to_error = '0' report "FAIL T9: error should be 0 (no timeout)" severity failure;
        assert to_rdata = x"12345678" report "FAIL T9: rdata mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;

        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Test 10: Timeout=0 means no timeout (dut_rw has G_BUS_TIMEOUT=0)
        -----------------------------------------------------------------------
        report "Test 10: No timeout when G_BUS_TIMEOUT=0" severity note;
        addr <= x"DEAD0000";
        re <= '1';
        wait until rising_edge(clk);
        re <= '0';

        -- Slave accepts AR
        m_in.arready <= '1';
        wait until rising_edge(clk);
        m_in.arready <= '0';
        -- Never send rvalid — wait 100 cycles and verify stall stays high

        for i in 0 to 99 loop
            wait until rising_edge(clk);
            assert stall = '1'
                report "FAIL T10: stall dropped at cycle " & integer'image(i)
                severity failure;
        end loop;
        assert error = '0' report "FAIL T10: error should be 0 (no timeout)" severity failure;
        test_pass_count <= test_pass_count + 1;

        -- Clean up: send rvalid to unstall dut_rw
        m_in.rvalid <= '1';
        m_in.rdata  <= x"00000000";
        m_in.rresp  <= AXIL_RESP_OKAY;
        wait until rising_edge(clk);
        m_in.rvalid <= '0';
        wait until rising_edge(clk);

        -----------------------------------------------------------------------
        -- Done
        -----------------------------------------------------------------------
        wait for CLK_PERIOD * 2;
        report "ALL " & integer'image(test_pass_count) & " TESTS PASSED: tb_axil_master"
            severity note;
        std.env.stop(0);
    end process;

end architecture sim;
