-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz Debug Module Unit Testbench
-- VHDL-2008
-- Tests DM register map + abstract command engine

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_dm is
end entity tb_dm;

architecture sim of tb_dm is

    constant CLK_PERIOD : time := 10 ns;

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    -- DMI bus
    signal dmi_req_valid  : std_logic := '0';
    signal dmi_req_addr   : std_logic_vector(6 downto 0) := (others => '0');
    signal dmi_req_data   : word_t := (others => '0');
    signal dmi_req_op     : std_logic_vector(1 downto 0) := "00";
    signal dmi_req_ready  : std_logic;

    signal dmi_resp_valid : std_logic;
    signal dmi_resp_data  : word_t;
    signal dmi_resp_op    : std_logic_vector(1 downto 0);
    signal dmi_resp_ready : std_logic := '0';

    -- Hart signals
    signal halt_req       : std_logic;
    signal resume_req     : std_logic;
    signal hart_halted    : std_logic := '0';
    signal hart_running   : std_logic := '1';
    signal hart_resumeack : std_logic := '0';
    signal hart_havereset : std_logic := '0';
    signal ack_havereset  : std_logic;
    signal ndm_reset      : std_logic;

    -- GPR debug port
    signal dbg_gpr_addr   : reg_addr_t;
    signal dbg_gpr_wdata  : word_t;
    signal dbg_gpr_we     : std_logic;
    signal dbg_gpr_rdata  : word_t := x"AABBCCDD";

    -- CSR debug port
    signal dbg_csr_addr   : csr_addr_t;
    signal dbg_csr_wdata  : word_t;
    signal dbg_csr_we     : std_logic;
    signal dbg_csr_rdata  : word_t := x"11223344";

    -- Test tracking
    signal test_pass_count : integer := 0;

    -- DMI address constants
    constant DMI_DATA0      : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#04#, 7));
    constant DMI_DMCONTROL  : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#10#, 7));
    constant DMI_DMSTATUS   : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#11#, 7));
    constant DMI_ABSTRACTCS : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#16#, 7));
    constant DMI_COMMAND    : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#17#, 7));
    constant DMI_HALTSUM0   : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#40#, 7));

    ---------------------------------------------------------------------------
    -- DMI transaction procedures
    ---------------------------------------------------------------------------
    procedure dmi_write(signal clk_s : in std_logic;
                        signal req_valid : out std_logic;
                        signal req_addr  : out std_logic_vector(6 downto 0);
                        signal req_data  : out word_t;
                        signal req_op    : out std_logic_vector(1 downto 0);
                        signal req_ready : in std_logic;
                        signal resp_valid: in std_logic;
                        signal resp_ready: out std_logic;
                        constant addr : std_logic_vector(6 downto 0);
                        constant data : word_t) is
    begin
        wait until rising_edge(clk_s);
        req_valid <= '1';
        req_addr  <= addr;
        req_data  <= data;
        req_op    <= "10";  -- write
        wait until rising_edge(clk_s) and req_ready = '1';
        req_valid <= '0';
        -- Wait for response
        resp_ready <= '1';
        wait until rising_edge(clk_s) and resp_valid = '1';
        resp_ready <= '0';
        wait until rising_edge(clk_s);
    end procedure;

    procedure dmi_read(signal clk_s : in std_logic;
                       signal req_valid : out std_logic;
                       signal req_addr  : out std_logic_vector(6 downto 0);
                       signal req_data  : out word_t;
                       signal req_op    : out std_logic_vector(1 downto 0);
                       signal req_ready : in std_logic;
                       signal resp_valid: in std_logic;
                       signal resp_data : in word_t;
                       signal resp_ready: out std_logic;
                       constant addr : std_logic_vector(6 downto 0);
                       variable result : out word_t) is
    begin
        wait until rising_edge(clk_s);
        req_valid <= '1';
        req_addr  <= addr;
        req_data  <= (others => '0');
        req_op    <= "01";  -- read
        wait until rising_edge(clk_s) and req_ready = '1';
        req_valid <= '0';
        -- Wait for response
        resp_ready <= '1';
        wait until rising_edge(clk_s) and resp_valid = '1';
        result := resp_data;
        resp_ready <= '0';
        wait until rising_edge(clk_s);
    end procedure;

begin

    clk <= not clk after CLK_PERIOD / 2;

    u_dm : entity work.quartz_dm
        generic map (G_ABITS => 7)
        port map (
            clk => clk,
            rst => rst,
            dmi_req_valid  => dmi_req_valid,
            dmi_req_addr   => dmi_req_addr,
            dmi_req_data   => dmi_req_data,
            dmi_req_op     => dmi_req_op,
            dmi_req_ready  => dmi_req_ready,
            dmi_resp_valid => dmi_resp_valid,
            dmi_resp_data  => dmi_resp_data,
            dmi_resp_op    => dmi_resp_op,
            dmi_resp_ready => dmi_resp_ready,
            halt_req       => halt_req,
            resume_req     => resume_req,
            hart_halted    => hart_halted,
            hart_running   => hart_running,
            hart_resumeack => hart_resumeack,
            hart_havereset => hart_havereset,
            ack_havereset  => ack_havereset,
            ndm_reset      => ndm_reset,
            dbg_gpr_addr   => dbg_gpr_addr,
            dbg_gpr_wdata  => dbg_gpr_wdata,
            dbg_gpr_we     => dbg_gpr_we,
            dbg_gpr_rdata  => dbg_gpr_rdata,
            dbg_csr_addr   => dbg_csr_addr,
            dbg_csr_wdata  => dbg_csr_wdata,
            dbg_csr_we     => dbg_csr_we,
            dbg_csr_rdata  => dbg_csr_rdata
        );

    ---------------------------------------------------------------------------
    -- Test process
    ---------------------------------------------------------------------------
    process
        variable rdata : word_t;
    begin
        rst <= '1';
        wait for CLK_PERIOD * 5;
        rst <= '0';
        wait for CLK_PERIOD * 2;

        -----------------------------------------------------------------------
        -- Test 1: dmcontrol write/read dmactive
        -----------------------------------------------------------------------
        report "TEST 1: dmcontrol dmactive" severity note;
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_DMCONTROL, x"00000001");  -- dmactive=1

        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_DMCONTROL, rdata);
        assert rdata(0) = '1'
            report "dmactive not set" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 1: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 2: dmstatus version=2, running
        -----------------------------------------------------------------------
        report "TEST 2: dmstatus" severity note;
        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_DMSTATUS, rdata);
        report "dmstatus = 0x" & to_hstring(rdata) severity note;
        assert rdata(3 downto 0) = "0010"
            report "dmstatus version wrong" severity failure;
        assert rdata(10) = '1'  -- anyrunning
            report "dmstatus.anyrunning not set" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 2: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 3: Halt/resume protocol
        -----------------------------------------------------------------------
        report "TEST 3: halt/resume" severity note;
        -- Set haltreq
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_DMCONTROL, x"80000001");  -- haltreq=1, dmactive=1

        -- Simulate hart halted
        hart_halted  <= '1';
        hart_running <= '0';
        wait for CLK_PERIOD * 2;

        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_DMSTATUS, rdata);
        assert rdata(9) = '1'  -- allhalted
            report "dmstatus.allhalted not set" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 3: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 4: Abstract cmd GPR read
        -----------------------------------------------------------------------
        report "TEST 4: GPR read" severity note;
        -- Read x1 (regno = 0x1001)
        -- command: cmdtype=0, aarsize=2(32bit), transfer=1, write=0, regno=0x1001
        -- [31:24]=0x00, [22:20]=010, [17]=1, [16]=0, [15:0]=0x1001
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_COMMAND, x"00221001");  -- Access Register, aarsize=2, transfer=1

        wait for CLK_PERIOD * 5;

        -- Read data0
        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_DATA0, rdata);
        report "data0 = 0x" & to_hstring(rdata) severity note;
        -- Should be dbg_gpr_rdata = 0xAABBCCDD
        assert rdata = x"AABBCCDD"
            report "GPR read data mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 4: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 5: Abstract cmd GPR write
        -----------------------------------------------------------------------
        report "TEST 5: GPR write" severity note;
        -- Write data0
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_DATA0, x"DEADBEEF");

        -- Command: write x5 (regno=0x1005)
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_COMMAND, x"00231005");  -- transfer=1, write=1

        wait for CLK_PERIOD * 5;

        -- Check abstractcs: cmderr should be 0 (no error)
        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_ABSTRACTCS, rdata);
        assert rdata(10 downto 8) = "000"
            report "cmderr set after GPR write: " & to_hstring(rdata) severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 5: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 6: Abstract cmd CSR read
        -----------------------------------------------------------------------
        report "TEST 6: CSR read" severity note;
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_COMMAND, x"00220300");  -- regno=0x0300 (mstatus)

        wait for CLK_PERIOD * 5;

        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_DATA0, rdata);
        report "CSR data0 = 0x" & to_hstring(rdata) severity note;
        assert rdata = x"11223344"
            report "CSR read data mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 6: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 7: Error: cmd while not halted
        -----------------------------------------------------------------------
        report "TEST 7: Error when not halted" severity note;
        -- First clear cmderr
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_ABSTRACTCS, x"00000700");  -- W1C cmderr

        -- Simulate hart running again
        hart_halted  <= '0';
        hart_running <= '1';
        wait for CLK_PERIOD * 2;

        -- Cmd while not halted
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_COMMAND, x"00221001");

        wait for CLK_PERIOD * 5;

        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_ABSTRACTCS, rdata);
        assert rdata(10 downto 8) = "100"
            report "Expected cmderr=4 (halt/resume), got: " & to_hstring(rdata(10 downto 8))
            severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 7: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 8: cmderr sticky + W1C
        -----------------------------------------------------------------------
        report "TEST 8: cmderr sticky + W1C" severity note;
        -- cmderr should still be set
        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_ABSTRACTCS, rdata);
        assert rdata(10 downto 8) /= "000"
            report "cmderr not sticky" severity failure;

        -- Clear via W1C
        dmi_write(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                  dmi_req_ready, dmi_resp_valid, dmi_resp_ready,
                  DMI_ABSTRACTCS, x"00000700");

        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_ABSTRACTCS, rdata);
        assert rdata(10 downto 8) = "000"
            report "cmderr not cleared by W1C" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 8: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 9: haltsum0
        -----------------------------------------------------------------------
        report "TEST 9: haltsum0" severity note;
        hart_halted <= '1';
        wait for CLK_PERIOD * 2;
        dmi_read(clk, dmi_req_valid, dmi_req_addr, dmi_req_data, dmi_req_op,
                 dmi_req_ready, dmi_resp_valid, dmi_resp_data, dmi_resp_ready,
                 DMI_HALTSUM0, rdata);
        assert rdata(0) = '1'
            report "haltsum0 bit 0 not set" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 9: PASSED" severity note;

        -----------------------------------------------------------------------
        report "ALL DM TESTS PASSED (" & integer'image(test_pass_count + 1) & "/9)"
            severity note;
        std.env.stop(0);
    end process;

end architecture sim;
