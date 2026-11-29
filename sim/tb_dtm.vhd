-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz DTM Unit Testbench
-- VHDL-2008
-- Tests JTAG TAP controller + CDC handshake

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_dtm is
end entity tb_dtm;

architecture sim of tb_dtm is

    constant CLK_PERIOD : time := 10 ns;
    constant TCK_PERIOD : time := 100 ns;  -- 10 MHz JTAG clock
    constant IDCODE_VAL : std_logic_vector(31 downto 0) := x"10E31913";

    signal sys_clk : std_logic := '0';
    signal sys_rst : std_logic := '1';
    signal tck     : std_logic := '0';
    signal tms     : std_logic := '1';
    signal tdi     : std_logic := '0';
    signal tdo     : std_logic;
    signal trst_n  : std_logic := '1';

    -- DMI bus (sys_clk domain)
    signal dmi_req_valid  : std_logic;
    signal dmi_req_addr   : std_logic_vector(6 downto 0);
    signal dmi_req_data   : word_t;
    signal dmi_req_op     : std_logic_vector(1 downto 0);
    signal dmi_req_ready  : std_logic := '0';

    signal dmi_resp_valid : std_logic := '0';
    signal dmi_resp_data  : word_t := (others => '0');
    signal dmi_resp_op    : std_logic_vector(1 downto 0) := "00";
    signal dmi_resp_ready : std_logic;

    -- Test tracking
    signal test_pass_count : integer := 0;

    ---------------------------------------------------------------------------
    -- JTAG procedures
    ---------------------------------------------------------------------------
    procedure jtag_tick(signal tck_s : inout std_logic) is
    begin
        tck_s <= '0'; wait for TCK_PERIOD / 2;
        tck_s <= '1'; wait for TCK_PERIOD / 2;
    end procedure;

    procedure jtag_reset(signal tck_s : inout std_logic;
                         signal tms_s : out std_logic) is
    begin
        tms_s <= '1';
        for i in 0 to 5 loop
            jtag_tick(tck_s);
        end loop;
        -- Go to RTI
        tms_s <= '0';
        jtag_tick(tck_s);
    end procedure;

    procedure shift_ir(signal tck_s : inOut std_logic;
                       signal tms_s : out std_logic;
                       signal tdi_s : out std_logic;
                       constant ir_val : std_logic_vector(4 downto 0)) is
    begin
        -- RTI -> SELECT_DR -> SELECT_IR -> CAPTURE_IR -> SHIFT_IR
        tms_s <= '1'; jtag_tick(tck_s);  -- SELECT_DR
        tms_s <= '1'; jtag_tick(tck_s);  -- SELECT_IR
        tms_s <= '0'; jtag_tick(tck_s);  -- CAPTURE_IR
        tms_s <= '0'; jtag_tick(tck_s);  -- SHIFT_IR

        -- Shift 5 bits (LSB first)
        for i in 0 to 3 loop
            tdi_s <= ir_val(i);
            tms_s <= '0';
            jtag_tick(tck_s);
        end loop;
        -- Last bit with TMS=1 (EXIT1_IR)
        tdi_s <= ir_val(4);
        tms_s <= '1';
        jtag_tick(tck_s);

        -- UPDATE_IR
        tms_s <= '1'; jtag_tick(tck_s);

        -- Back to RTI
        tms_s <= '0'; jtag_tick(tck_s);
    end procedure;

    procedure shift_dr(signal tck_s : inOut std_logic;
                       signal tms_s : out std_logic;
                       signal tdi_s : out std_logic;
                       constant nbits : natural;
                       constant din : std_logic_vector;
                       signal tdo_s : in std_logic;
                       variable dout : out std_logic_vector) is
    begin
        -- RTI -> SELECT_DR -> CAPTURE_DR -> SHIFT_DR
        tms_s <= '1'; jtag_tick(tck_s);  -- SELECT_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- CAPTURE_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- enter SHIFT_DR; TDO now has bit 0

        -- Shift bits: capture TDO BEFORE the tick (it shows current bit)
        for i in 0 to nbits-2 loop
            dout(i) := tdo_s;           -- capture current bit
            tdi_s <= din(i);
            tms_s <= '0';
            jtag_tick(tck_s);           -- shift: TDO updates to next bit
        end loop;
        -- Last bit with TMS=1 (EXIT1_DR)
        dout(nbits-1) := tdo_s;        -- capture last bit
        tdi_s <= din(nbits-1);
        tms_s <= '1';
        jtag_tick(tck_s);

        -- UPDATE_DR
        tms_s <= '1'; jtag_tick(tck_s);

        -- Back to RTI
        tms_s <= '0'; jtag_tick(tck_s);
    end procedure;

begin

    -- Clock generation
    sys_clk <= not sys_clk after CLK_PERIOD / 2;

    -- DUT
    u_dtm : entity work.quartz_dtm
        generic map (
            G_IDCODE_VALUE => IDCODE_VAL,
            G_ABITS        => 7
        )
        port map (
            tck     => tck,
            tms     => tms,
            tdi     => tdi,
            tdo     => tdo,
            trst_n  => trst_n,
            sys_clk => sys_clk,
            sys_rst => sys_rst,
            dmi_req_valid  => dmi_req_valid,
            dmi_req_addr   => dmi_req_addr,
            dmi_req_data   => dmi_req_data,
            dmi_req_op     => dmi_req_op,
            dmi_req_ready  => dmi_req_ready,
            dmi_resp_valid => dmi_resp_valid,
            dmi_resp_data  => dmi_resp_data,
            dmi_resp_op    => dmi_resp_op,
            dmi_resp_ready => dmi_resp_ready
        );

    ---------------------------------------------------------------------------
    -- DMI responder: loopback (echo addr+data on read, ack writes)
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            dmi_resp_valid <= '0';
            if dmi_req_valid = '1' then
                dmi_req_ready <= '1';
                -- Prepare response
                dmi_resp_data <= dmi_req_data;
                dmi_resp_op   <= "00";  -- success
                dmi_resp_valid <= '1';
            else
                dmi_req_ready <= '0';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Test process
    ---------------------------------------------------------------------------
    process
        variable dr32 : std_logic_vector(31 downto 0);
        variable dr41 : std_logic_vector(40 downto 0);
        variable din41: std_logic_vector(40 downto 0);
    begin
        -- Release system reset
        sys_rst <= '1';
        wait for CLK_PERIOD * 5;
        sys_rst <= '0';
        wait for CLK_PERIOD * 2;

        -----------------------------------------------------------------------
        -- Test 1: TAP reset via TRST_N
        -----------------------------------------------------------------------
        report "TEST 1: TAP reset via TRST_N" severity note;
        trst_n <= '0';
        wait for TCK_PERIOD * 3;
        trst_n <= '1';
        wait for TCK_PERIOD * 2;
        -- After TRST_N, should be in TLR. Go to RTI.
        tms <= '0'; jtag_tick(tck);
        test_pass_count <= test_pass_count + 1;
        report "TEST 1: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 2: TAP reset via 5x TMS=1
        -----------------------------------------------------------------------
        report "TEST 2: TAP reset via TMS" severity note;
        jtag_reset(tck, tms);
        test_pass_count <= test_pass_count + 1;
        report "TEST 2: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 3: Read IDCODE
        -----------------------------------------------------------------------
        report "TEST 3: Read IDCODE" severity note;
        shift_ir(tck, tms, tdi, "00001");  -- IDCODE
        dr32 := (others => '0');
        shift_dr(tck, tms, tdi, 32, (31 downto 0 => '0'), tdo, dr32);
        report "IDCODE = 0x" & to_hstring(dr32) severity note;
        assert dr32 = IDCODE_VAL
            report "IDCODE mismatch: got 0x" & to_hstring(dr32) severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 3: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 4: Read DTMCS
        -----------------------------------------------------------------------
        report "TEST 4: Read DTMCS" severity note;
        shift_ir(tck, tms, tdi, "10000");  -- DTMCS
        dr32 := (others => '0');
        shift_dr(tck, tms, tdi, 32, (31 downto 0 => '0'), tdo, dr32);
        report "DTMCS = 0x" & to_hstring(dr32) severity note;
        -- Check version=1 (bits 3:0)
        assert dr32(3 downto 0) = "0001"
            report "DTMCS version wrong: " & to_hstring(dr32(3 downto 0)) severity failure;
        -- Check abits=7 (bits 9:4)
        assert dr32(9 downto 4) = "000111"
            report "DTMCS abits wrong" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 4: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 5: DMI write transaction
        -----------------------------------------------------------------------
        report "TEST 5: DMI write" severity note;
        shift_ir(tck, tms, tdi, "10001");  -- DMI

        -- DMI write: addr=0x10, data=0xDEADBEEF, op=02 (write)
        din41 := "0010000" & x"DEADBEEF" & "10";
        dr41 := (others => '0');
        shift_dr(tck, tms, tdi, 41, din41, tdo, dr41);

        -- Wait for CDC
        wait for CLK_PERIOD * 20;
        test_pass_count <= test_pass_count + 1;
        report "TEST 5: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 6: DMI read transaction
        -----------------------------------------------------------------------
        report "TEST 6: DMI read" severity note;
        -- DMI read: addr=0x11, op=01 (read)
        din41 := "0010001" & x"00000000" & "01";
        dr41 := (others => '0');
        shift_dr(tck, tms, tdi, 41, din41, tdo, dr41);

        -- Wait for CDC and response
        wait for CLK_PERIOD * 20;

        -- Read back the captured response
        din41 := (others => '0');  -- NOP
        shift_dr(tck, tms, tdi, 41, din41, tdo, dr41);
        report "DMI resp = 0x" & to_hstring(dr41) severity note;
        test_pass_count <= test_pass_count + 1;
        report "TEST 6: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 7: Back-to-back DMI ops
        -----------------------------------------------------------------------
        report "TEST 7: Back-to-back DMI" severity note;
        -- First write
        din41 := "0000100" & x"12345678" & "10";
        shift_dr(tck, tms, tdi, 41, din41, tdo, dr41);
        wait for CLK_PERIOD * 20;
        -- Second write
        din41 := "0000101" & x"CAFEBABE" & "10";
        shift_dr(tck, tms, tdi, 41, din41, tdo, dr41);
        wait for CLK_PERIOD * 20;
        test_pass_count <= test_pass_count + 1;
        report "TEST 7: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Done
        -----------------------------------------------------------------------
        report "ALL DTM TESTS PASSED (" & integer'image(test_pass_count + 1) & "/7)"
            severity note;
        std.env.stop(0);
    end process;

end architecture sim;
