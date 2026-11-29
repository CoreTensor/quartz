-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz JTAG Integration Testbench
-- VHDL-2008
-- Full JTAG chain: DTM + DM + CPU with debug + triggers

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;
use work.quartz_pkg.all;

entity tb_jtag is
end entity tb_jtag;

architecture sim of tb_jtag is

    constant CLK_PERIOD : time := 10 ns;
    constant TCK_PERIOD : time := 100 ns;
    constant IDCODE_VAL : std_logic_vector(31 downto 0) := x"10E31913";

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    -- JTAG signals
    signal tck     : std_logic := '0';
    signal tms     : std_logic := '1';
    signal tdi     : std_logic := '0';
    signal tdo     : std_logic;
    signal trst_n  : std_logic := '1';

    -- AXI4-Lite bus signals
    signal ibus_m_out : axi4lite_master_out_t;
    signal ibus_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;
    signal dbus_m_out : axi4lite_master_out_t;
    signal dbus_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- Bus decode downstream (2 regions: SRAM, CLINT)
    constant NUM_DBUS_REGIONS : positive := 2;
    constant DBUS_REGIONS : bus_region_array_t(0 to NUM_DBUS_REGIONS - 1) := (
        0 => (base => x"80000000", mask => x"FFFF0000"),  -- SRAM
        1 => (base => x"02000000", mask => x"FFFF0000")   -- CLINT
    );
    signal dbus_dec_m_out : axi4lite_master_out_array_t(0 to NUM_DBUS_REGIONS - 1);
    signal dbus_dec_m_in  : axi4lite_slave_out_array_t(0 to NUM_DBUS_REGIONS - 1) :=
        (others => AXIL_SLAVE_OUT_INIT);

    -- CLINT regbus
    signal clint_addr  : std_logic_vector(15 downto 0);
    signal clint_wdata : std_logic_vector(31 downto 0);
    signal clint_be    : std_logic_vector(3 downto 0);
    signal clint_wen   : std_logic;
    signal clint_ren   : std_logic;
    signal clint_rdata : word_t;

    signal ndm_reset  : std_logic;

    -- CPU status
    signal pc_out     : word_t;
    signal halted     : std_logic;
    signal instr_out  : std_logic_vector(31 downto 0);
    signal dbg_gpr_addr : reg_addr_t := (others => '0');
    signal dbg_gpr_data : word_t;

    -- Timer
    signal mtip_out   : std_logic := '0';

    -- Memory
    constant MEM_SIZE : integer := 4096;
    constant MEM_BASE : unsigned(31 downto 0) := x"80000000";
    type mem_array_t is array (0 to MEM_SIZE-1) of std_logic_vector(7 downto 0);

    -- Initialize memory with NOP fill + test program (avoids multi-driver issue)
    function init_mem return mem_array_t is
        variable m : mem_array_t := (others => x"00");
    begin
        -- NOP fill
        for i in 0 to MEM_SIZE/4 - 1 loop
            m(i*4+0) := x"13";
            m(i*4+1) := x"00";
            m(i*4+2) := x"00";
            m(i*4+3) := x"00";
        end loop;
        -- addi x1, x0, 0x11
        m(0) := x"93"; m(1) := x"00"; m(2) := x"10"; m(3) := x"01";
        -- addi x2, x0, 0x22
        m(4) := x"13"; m(5) := x"01"; m(6) := x"20"; m(7) := x"02";
        -- addi x3, x0, 0x33
        m(8) := x"93"; m(9) := x"01"; m(10) := x"30"; m(11) := x"03";
        -- j . (PC-relative jump to self)
        m(12) := x"6F"; m(13) := x"00"; m(14) := x"00"; m(15) := x"00";
        return m;
    end function;

    signal mem : mem_array_t := init_mem;

    signal test_pass_count : integer := 0;

    ---------------------------------------------------------------------------
    -- JTAG procedures
    ---------------------------------------------------------------------------
    procedure jtag_tick(signal tck_s : inout std_logic) is
    begin
        tck_s <= '0'; wait for TCK_PERIOD / 2;
        tck_s <= '1'; wait for TCK_PERIOD / 2;
    end procedure;

    procedure jtag_reset(signal tck_s : inOut std_logic;
                         signal tms_s : out std_logic) is
    begin
        tms_s <= '1';
        for i in 0 to 5 loop
            jtag_tick(tck_s);
        end loop;
        tms_s <= '0'; jtag_tick(tck_s);
    end procedure;

    procedure shift_ir(signal tck_s : inOut std_logic;
                       signal tms_s : out std_logic;
                       signal tdi_s : out std_logic;
                       constant ir_val : std_logic_vector(4 downto 0)) is
    begin
        tms_s <= '1'; jtag_tick(tck_s);
        tms_s <= '1'; jtag_tick(tck_s);
        tms_s <= '0'; jtag_tick(tck_s);
        tms_s <= '0'; jtag_tick(tck_s);
        for i in 0 to 3 loop
            tdi_s <= ir_val(i);
            tms_s <= '0';
            jtag_tick(tck_s);
        end loop;
        tdi_s <= ir_val(4);
        tms_s <= '1'; jtag_tick(tck_s);
        tms_s <= '1'; jtag_tick(tck_s);
        tms_s <= '0'; jtag_tick(tck_s);
    end procedure;

    procedure shift_dr_41(signal tck_s : inOut std_logic;
                          signal tms_s : out std_logic;
                          signal tdi_s : out std_logic;
                          signal tdo_s : in std_logic;
                          constant din : std_logic_vector(40 downto 0);
                          variable dout: out std_logic_vector(40 downto 0)) is
    begin
        tms_s <= '1'; jtag_tick(tck_s);  -- SELECT_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- CAPTURE_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- enter SHIFT_DR
        for i in 0 to 39 loop
            dout(i) := tdo_s;
            tdi_s <= din(i);
            tms_s <= '0';
            jtag_tick(tck_s);
        end loop;
        dout(40) := tdo_s;
        tdi_s <= din(40);
        tms_s <= '1'; jtag_tick(tck_s);  -- EXIT1_DR
        tms_s <= '1'; jtag_tick(tck_s);  -- UPDATE_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- RTI
    end procedure;

    procedure shift_dr_32(signal tck_s : inOut std_logic;
                          signal tms_s : out std_logic;
                          signal tdi_s : out std_logic;
                          signal tdo_s : in std_logic;
                          constant din : std_logic_vector(31 downto 0);
                          variable dout: out std_logic_vector(31 downto 0)) is
    begin
        tms_s <= '1'; jtag_tick(tck_s);  -- SELECT_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- CAPTURE_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- enter SHIFT_DR
        for i in 0 to 30 loop
            dout(i) := tdo_s;
            tdi_s <= din(i);
            tms_s <= '0';
            jtag_tick(tck_s);
        end loop;
        dout(31) := tdo_s;
        tdi_s <= din(31);
        tms_s <= '1'; jtag_tick(tck_s);  -- EXIT1_DR
        tms_s <= '1'; jtag_tick(tck_s);  -- UPDATE_DR
        tms_s <= '0'; jtag_tick(tck_s);  -- RTI
    end procedure;

    -- High-level DMI write
    procedure dmi_write_jtag(
        signal tck_s : inOut std_logic;
        signal tms_s : out std_logic;
        signal tdi_s : out std_logic;
        signal tdo_s : in std_logic;
        constant addr : std_logic_vector(6 downto 0);
        constant data : word_t) is
        variable din41, dout41 : std_logic_vector(40 downto 0);
    begin
        din41 := addr & data & "10";  -- op=write
        shift_dr_41(tck_s, tms_s, tdi_s, tdo_s, din41, dout41);
        -- Idle TCK cycles in RTI for CDC synchronizer propagation
        for i in 0 to 9 loop
            jtag_tick(tck_s);
        end loop;
    end procedure;

    -- High-level DMI read
    procedure dmi_read_jtag(
        signal tck_s : inOut std_logic;
        signal tms_s : out std_logic;
        signal tdi_s : out std_logic;
        signal tdo_s : in std_logic;
        constant addr : std_logic_vector(6 downto 0);
        variable result : out word_t) is
        variable din41, dout41 : std_logic_vector(40 downto 0);
    begin
        -- Issue read
        din41 := addr & x"00000000" & "01";
        shift_dr_41(tck_s, tms_s, tdi_s, tdo_s, din41, dout41);
        -- Idle TCK cycles in RTI for CDC synchronizer propagation
        for i in 0 to 9 loop
            jtag_tick(tck_s);
        end loop;
        -- Capture response with NOP
        din41 := (others => '0');
        shift_dr_41(tck_s, tms_s, tdi_s, tdo_s, din41, dout41);
        result := dout41(33 downto 2);
    end procedure;

    -- DMI addresses
    constant DMI_DATA0      : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#04#, 7));
    constant DMI_DMCONTROL  : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#10#, 7));
    constant DMI_DMSTATUS   : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#11#, 7));
    constant DMI_ABSTRACTCS : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#16#, 7));
    constant DMI_COMMAND    : std_logic_vector(6 downto 0) := std_logic_vector(to_unsigned(16#17#, 7));

begin

    clk <= not clk after CLK_PERIOD / 2;

    ---------------------------------------------------------------------------
    -- AXI4-Lite ibus slave: 1-cycle read latency
    ---------------------------------------------------------------------------
    process(clk)
        variable rd_pending : boolean := false;
        variable rd_addr    : integer := 0;
    begin
        if rising_edge(clk) then
            ibus_m_in <= AXIL_SLAVE_OUT_INIT;
            ibus_m_in.arready <= '1';

            if rst = '1' then
                rd_pending := false;
            else
                if rd_pending and ibus_m_out.rready = '1' then
                    rd_pending := false;
                end if;
                if ibus_m_out.arvalid = '1' and not rd_pending then
                    rd_pending := true;
                    rd_addr := to_integer(unsigned(ibus_m_out.araddr(11 downto 0)));
                end if;
                if rd_pending then
                    ibus_m_in.rvalid <= '1';
                    ibus_m_in.rresp  <= AXIL_RESP_OKAY;
                    if rd_addr + 3 < MEM_SIZE then
                        ibus_m_in.rdata <= mem(rd_addr+3) & mem(rd_addr+2)
                                         & mem(rd_addr+1) & mem(rd_addr);
                    else
                        ibus_m_in.rdata <= x"00000013";
                    end if;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- AXI4-Lite dbus SRAM slave: 1-cycle read, 1-cycle write
    ---------------------------------------------------------------------------
    process(clk)
        variable rd_pending : boolean := false;
        variable rd_addr    : integer := 0;
        variable wr_pending : boolean := false;
        variable wr_addr    : integer := 0;
    begin
        if rising_edge(clk) then
            dbus_dec_m_in(0) <= AXIL_SLAVE_OUT_INIT;
            dbus_dec_m_in(0).arready <= '1';
            dbus_dec_m_in(0).awready <= '1';
            dbus_dec_m_in(0).wready  <= '1';

            if rst = '1' then
                rd_pending := false;
                wr_pending := false;
            else
                if rd_pending and dbus_dec_m_out(0).rready = '1' then
                    rd_pending := false;
                end if;
                if wr_pending and dbus_dec_m_out(0).bready = '1' then
                    wr_pending := false;
                end if;
                if dbus_dec_m_out(0).arvalid = '1' and not rd_pending then
                    rd_pending := true;
                    rd_addr := to_integer(unsigned(dbus_dec_m_out(0).araddr(11 downto 0)));
                end if;
                if dbus_dec_m_out(0).awvalid = '1' and dbus_dec_m_out(0).wvalid = '1'
                   and not wr_pending then
                    wr_pending := true;
                    wr_addr := to_integer(unsigned(dbus_dec_m_out(0).awaddr(11 downto 0)));
                    if wr_addr + 3 < MEM_SIZE then
                        for i in 0 to 3 loop
                            if dbus_dec_m_out(0).wstrb(i) = '1' then
                                mem(wr_addr + i) <= dbus_dec_m_out(0).wdata(i*8+7 downto i*8);
                            end if;
                        end loop;
                    end if;
                end if;
                if rd_pending then
                    dbus_dec_m_in(0).rvalid <= '1';
                    dbus_dec_m_in(0).rresp  <= AXIL_RESP_OKAY;
                    if rd_addr + 3 < MEM_SIZE then
                        dbus_dec_m_in(0).rdata <= mem(rd_addr+3) & mem(rd_addr+2)
                                                & mem(rd_addr+1) & mem(rd_addr);
                    else
                        dbus_dec_m_in(0).rdata <= (others => '0');
                    end if;
                end if;
                if wr_pending then
                    dbus_dec_m_in(0).bvalid <= '1';
                    dbus_dec_m_in(0).bresp  <= AXIL_RESP_OKAY;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Bus decode: dbus 1:2 address demux
    ---------------------------------------------------------------------------
    u_dbus_decode : entity work.bus_decode
        generic map (
            G_NUM_REGIONS => NUM_DBUS_REGIONS,
            G_REGIONS     => DBUS_REGIONS
        )
        port map (
            clk   => clk,
            rst   => rst,
            s_in  => dbus_m_out,
            s_out => dbus_m_in,
            m_out => dbus_dec_m_out,
            m_in  => dbus_dec_m_in
        );

    ---------------------------------------------------------------------------
    -- CLINT: axil_to_regbus → CLINT
    ---------------------------------------------------------------------------
    u_clint_adapter : entity work.axil_to_regbus
        generic map (G_ADDR_WIDTH => 16)
        port map (
            clk        => clk,
            rst        => rst,
            s_axil_in  => dbus_dec_m_out(1),
            s_axil_out => dbus_dec_m_in(1),
            reg_addr   => clint_addr,
            reg_wdata  => clint_wdata,
            reg_be     => clint_be,
            reg_wen    => clint_wen,
            reg_ren    => clint_ren,
            reg_rdata  => clint_rdata
        );

    u_clint : entity work.clint
        port map (
            clk   => clk,
            rst   => rst,
            addr  => clint_addr,
            rdata => clint_rdata,
            wdata => clint_wdata,
            we    => clint_wen,
            be    => clint_be,
            mtip  => mtip_out
        );

    ---------------------------------------------------------------------------
    -- CPU instance with debug enabled
    ---------------------------------------------------------------------------
    u_cpu : entity work.quartz_cpu_top
        generic map (
            G_RESET_PC    => x"80000000",
            G_DEBUG       => true,
            G_TRIGGERS    => 2
        )
        port map (
            clk         => clk,
            rst         => rst,
            m_ibus_out  => ibus_m_out,
            m_ibus_in   => ibus_m_in,
            m_dbus_out  => dbus_m_out,
            m_dbus_in   => dbus_m_in,
            mtip_in     => mtip_out,
            pc_out      => pc_out,
            halted      => halted,
            instr_out   => instr_out,
            dbg_gpr_addr => dbg_gpr_addr,
            dbg_gpr_data => dbg_gpr_data,
            jtag_tck    => tck,
            jtag_tms    => tms,
            jtag_tdi    => tdi,
            jtag_tdo    => tdo,
            jtag_trst_n => trst_n,
            ndm_reset_o => ndm_reset
        );

    ---------------------------------------------------------------------------
    -- Test process
    ---------------------------------------------------------------------------
    process
        variable rdata32 : std_logic_vector(31 downto 0);
        variable rdata41 : std_logic_vector(40 downto 0);
        variable din41   : std_logic_vector(40 downto 0);
        variable poll_count : integer;
    begin
        -- Reset
        rst <= '1';
        wait for CLK_PERIOD * 10;
        rst <= '0';

        -- Wait for CPU to reach the infinite loop at PC=0x8000000C
        wait for CLK_PERIOD * 50;

        -----------------------------------------------------------------------
        -- Test 1: TAP reset + IDCODE
        -----------------------------------------------------------------------
        report "TEST 1: TAP reset + IDCODE" severity note;
        jtag_reset(tck, tms);

        shift_ir(tck, tms, tdi, "00001");  -- IDCODE
        rdata32 := (others => '0');
        shift_dr_32(tck, tms, tdi, tdo, (31 downto 0 => '0'), rdata32);
        report "IDCODE = 0x" & to_hstring(rdata32) severity note;
        assert rdata32 = IDCODE_VAL
            report "IDCODE mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 1: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 2: DTMCS
        -----------------------------------------------------------------------
        report "TEST 2: DTMCS" severity note;
        shift_ir(tck, tms, tdi, "10000");
        rdata32 := (others => '0');
        shift_dr_32(tck, tms, tdi, tdo, (31 downto 0 => '0'), rdata32);
        assert rdata32(3 downto 0) = "0001"
            report "DTMCS version wrong" severity failure;
        assert rdata32(9 downto 4) = "000111"
            report "DTMCS abits wrong" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 2: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 3: Select DMI + dmactive
        -----------------------------------------------------------------------
        report "TEST 3: DMI dmactive" severity note;
        shift_ir(tck, tms, tdi, "10001");  -- DMI

        -- dmcontrol: dmactive=1
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DMCONTROL, x"00000001");

        -- Read dmstatus: verify running
        dmi_read_jtag(tck, tms, tdi, tdo, DMI_DMSTATUS, rdata32);
        report "dmstatus = 0x" & to_hstring(rdata32) severity note;
        assert rdata32(3 downto 0) = "0010"
            report "dmstatus version != 2" severity failure;
        assert rdata32(10) = '1'
            report "anyrunning not set" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 3: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 4: Halt CPU
        -----------------------------------------------------------------------
        report "TEST 4: Halt CPU" severity note;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DMCONTROL, x"80000001");  -- haltreq=1

        -- Poll for halt
        poll_count := 0;
        loop
            dmi_read_jtag(tck, tms, tdi, tdo, DMI_DMSTATUS, rdata32);
            exit when rdata32(9) = '1';  -- allhalted
            poll_count := poll_count + 1;
            assert poll_count < 50
                report "Halt timeout" severity failure;
        end loop;
        report "CPU halted after " & integer'image(poll_count) & " polls" severity note;

        -- Clear haltreq
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DMCONTROL, x"00000001");

        test_pass_count <= test_pass_count + 1;
        report "TEST 4: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 5: Read GPR x1 → should be 0x11
        -----------------------------------------------------------------------
        report "TEST 5: Read GPR x1" severity note;
        -- command: aarsize=2, transfer=1, write=0, regno=0x1001
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_COMMAND, x"00221001");
        wait for CLK_PERIOD * 10;

        -- Check abstractcs for errors
        dmi_read_jtag(tck, tms, tdi, tdo, DMI_ABSTRACTCS, rdata32);
        assert rdata32(10 downto 8) = "000"
            report "cmderr after GPR read: " & to_hstring(rdata32) severity failure;

        dmi_read_jtag(tck, tms, tdi, tdo, DMI_DATA0, rdata32);
        report "x1 = 0x" & to_hstring(rdata32) severity note;
        assert rdata32 = x"00000011"
            report "x1 mismatch: expected 0x11, got 0x" & to_hstring(rdata32) severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 5: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 6: Read GPR x2 → should be 0x22
        -----------------------------------------------------------------------
        report "TEST 6: Read GPR x2" severity note;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_COMMAND, x"00221002");
        wait for CLK_PERIOD * 10;
        dmi_read_jtag(tck, tms, tdi, tdo, DMI_DATA0, rdata32);
        report "x2 = 0x" & to_hstring(rdata32) severity note;
        assert rdata32 = x"00000022"
            report "x2 mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 6: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 7: Write GPR x5 = 0xDEADBEEF, read back
        -----------------------------------------------------------------------
        report "TEST 7: Write/read GPR x5" severity note;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DATA0, x"DEADBEEF");
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_COMMAND, x"00231005");  -- write x5
        wait for CLK_PERIOD * 10;

        -- Read back
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_COMMAND, x"00221005");  -- read x5
        wait for CLK_PERIOD * 10;
        dmi_read_jtag(tck, tms, tdi, tdo, DMI_DATA0, rdata32);
        report "x5 = 0x" & to_hstring(rdata32) severity note;
        assert rdata32 = x"DEADBEEF"
            report "x5 write/read mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 7: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 8: Read CSR mscratch (0x340)
        -----------------------------------------------------------------------
        report "TEST 8: Read CSR mscratch" severity note;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_COMMAND, x"00220340");
        wait for CLK_PERIOD * 10;
        dmi_read_jtag(tck, tms, tdi, tdo, DMI_ABSTRACTCS, rdata32);
        assert rdata32(10 downto 8) = "000"
            report "cmderr after CSR read" severity failure;
        dmi_read_jtag(tck, tms, tdi, tdo, DMI_DATA0, rdata32);
        report "mscratch = 0x" & to_hstring(rdata32) severity note;
        test_pass_count <= test_pass_count + 1;
        report "TEST 8: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 9: Write CSR mscratch, read back
        -----------------------------------------------------------------------
        report "TEST 9: Write/read CSR mscratch" severity note;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DATA0, x"12345678");
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_COMMAND, x"00230340");  -- write mscratch
        wait for CLK_PERIOD * 10;

        dmi_write_jtag(tck, tms, tdi, tdo, DMI_COMMAND, x"00220340");  -- read mscratch
        wait for CLK_PERIOD * 10;
        dmi_read_jtag(tck, tms, tdi, tdo, DMI_DATA0, rdata32);
        report "mscratch = 0x" & to_hstring(rdata32) severity note;
        assert rdata32 = x"12345678"
            report "mscratch write/read mismatch" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 9: PASSED" severity note;

        -----------------------------------------------------------------------
        -- Test 10: Resume
        -----------------------------------------------------------------------
        report "TEST 10: Resume" severity note;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DMCONTROL, x"40000001");  -- resumereq=1
        wait for CLK_PERIOD * 20;

        dmi_read_jtag(tck, tms, tdi, tdo, DMI_DMSTATUS, rdata32);
        assert rdata32(10) = '1'
            report "not running after resume" severity failure;
        test_pass_count <= test_pass_count + 1;
        report "TEST 10: PASSED" severity note;

        -- Let CPU run a bit then re-halt for remaining tests
        wait for CLK_PERIOD * 20;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DMCONTROL, x"80000001");  -- haltreq
        poll_count := 0;
        loop
            dmi_read_jtag(tck, tms, tdi, tdo, DMI_DMSTATUS, rdata32);
            exit when rdata32(9) = '1';
            poll_count := poll_count + 1;
            assert poll_count < 50
                report "Re-halt timeout" severity failure;
        end loop;
        dmi_write_jtag(tck, tms, tdi, tdo, DMI_DMCONTROL, x"00000001");

        -----------------------------------------------------------------------
        -- Done
        -----------------------------------------------------------------------
        report "ALL JTAG INTEGRATION TESTS PASSED (" &
            integer'image(test_pass_count + 1) & "/10)" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
