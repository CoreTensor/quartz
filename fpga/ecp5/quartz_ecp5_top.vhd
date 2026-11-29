-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I on ECP5-5G Evaluation Board
-- VHDL-2008
--
-- Proves the Quartz RV32I CPU executes real code on real hardware.
-- PLL (12 MHz -> 24 MHz) is added by Yosys synthesis script (quartz_pll_top.v)
-- because GHDL's Yosys plugin cannot synthesize ECP5 PLL hard macros.
--
-- Board: Lattice ECP5-5G-EVN (LFE5UM5G-85F-8CABGA381)
-- Config: Quartz RV32I CPU, 4KB BRAM, GPIO, CLINT timer, CLIC
--
-- LED Debug Map (active-low):
--   LED7 (D12):        Heartbeat (~0.75 Hz blink, proves PLL + fabric alive)
--   LED6..0 (D11..D5): GPIO[6:0] — 7-bit test status code
--
-- Memory Map:
--   0x80000000 - 0x80001FFF: 8KB BRAM (boot ROM + read/write data)
--   0xA0000030:              GPIO output register (7 bits)
--   0x02000000 area:         CLINT (mtime, mtimecmp)
--   0x02010000 area:         CLIC (external, bus-addressable)
--   0xF0000000 area:         Hang slave (accepts handshake, never responds)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;
use work.quartz_pkg.all;

entity quartz_ecp5_top is
    generic (
        G_RVC             : boolean  := true;
        G_FPU             : boolean  := true;
        G_ATOMICS         : boolean  := true;
        G_CLIC            : boolean  := true;
        G_CLIC_INTERRUPTS : positive := 16;
        G_PMP_ENTRIES     : natural  := 4;
        G_PREFETCH        : boolean  := true;
        G_TRIGGERS        : natural  := 2;
        G_BUS_TIMEOUT     : natural  := 1024
    );
    port (
        sys_clk  : in  std_logic;                      -- 24 MHz from PLL
        pll_lock : in  std_logic;                      -- PLL lock indicator
        led_o    : out std_logic_vector(7 downto 0)    -- Active-low LEDs
    );
end entity quartz_ecp5_top;

architecture rtl of quartz_ecp5_top is

    -- Reset
    signal rst       : std_logic := '1';
    signal rst_sync  : std_logic_vector(1 downto 0) := "00";
    signal rst_cnt   : unsigned(4 downto 0) := (others => '0');

    -- BRAM AXI slave read-pending signals (signals, not variables, to match
    -- synchronous BRAM read latency — variable would respond 1 cycle too early)
    signal ibus_rd_pend      : boolean := false;
    signal dbus_bram_rd_pend : boolean := false;
    signal dbus_bram_rd_done : boolean := false;

    ---------------------------------------------------------------------------
    -- AXI4-Lite bus signals
    ---------------------------------------------------------------------------
    -- Instruction bus (CPU master → BRAM port A)
    signal ibus_m_out : axi4lite_master_out_t;
    signal ibus_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- Data bus (CPU master → bus_decode)
    signal dbus_m_out : axi4lite_master_out_t;
    signal dbus_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- Bus decode downstream: 5 regions (BRAM, GPIO, CLINT, CLIC, Hang)
    constant NUM_DBUS_REGIONS : positive := 5;
    constant DBUS_REGIONS : bus_region_array_t(0 to NUM_DBUS_REGIONS - 1) := (
        0 => (base => x"80000000", mask => x"FFFF0000"),  -- BRAM
        1 => (base => x"A0000000", mask => x"FFFF0000"),  -- GPIO
        2 => (base => x"02000000", mask => x"FFFF0000"),  -- CLINT
        3 => (base => x"02010000", mask => x"FFFF0000"),  -- CLIC
        4 => (base => x"F0000000", mask => x"FFFF0000")   -- Hang slave (timeout test)
    );
    signal dbus_dec_m_out : axi4lite_master_out_array_t(0 to NUM_DBUS_REGIONS - 1);
    signal dbus_dec_m_in  : axi4lite_slave_out_array_t(0 to NUM_DBUS_REGIONS - 1) :=
        (others => AXIL_SLAVE_OUT_INIT);

    -- BRAM raw interface (from boot_rom entity)
    signal bram_addr_a  : std_logic_vector(31 downto 0);
    signal bram_rdata_a : std_logic_vector(31 downto 0);
    signal bram_addr_b  : std_logic_vector(31 downto 0);
    signal bram_wdata_b : std_logic_vector(31 downto 0);
    signal bram_rdata_b : std_logic_vector(31 downto 0);
    signal bram_we_b    : std_logic;
    signal bram_be_b    : std_logic_vector(3 downto 0);

    -- CLINT regbus
    signal clint_addr  : std_logic_vector(15 downto 0);
    signal clint_wdata : std_logic_vector(31 downto 0);
    signal clint_be    : std_logic_vector(3 downto 0);
    signal clint_wen   : std_logic;
    signal clint_ren   : std_logic;
    signal clint_rdata : std_logic_vector(31 downto 0);

    -- CLIC regbus
    signal clic_rb_addr  : std_logic_vector(15 downto 0);
    signal clic_rb_wdata : std_logic_vector(31 downto 0);
    signal clic_rb_be    : std_logic_vector(3 downto 0);
    signal clic_rb_wen   : std_logic;
    signal clic_rb_ren   : std_logic;
    signal clic_rb_rdata : std_logic_vector(31 downto 0);

    -- Timer interrupt
    signal mtip : std_logic := '0';

    -- CLIC sideband
    signal clic_irq_valid  : std_logic := '0';
    signal clic_irq_id     : clic_id_t := (others => '0');
    signal clic_irq_level  : clic_level_t := (others => '0');
    signal clic_irq_shv    : std_logic := '0';
    signal clic_irq_wake   : std_logic := '0';
    signal clic_mil        : clic_level_t := (others => '0');
    signal clic_thresh     : clic_level_t := (others => '0');
    signal clic_mie        : std_logic := '0';
    signal clic_irq_sources : std_logic_vector(G_CLIC_INTERRUPTS-1 downto 0) := (others => '0');

    -- GPIO
    signal gpio_out : std_logic_vector(7 downto 0) := (others => '0');

    -- Debug (unused on FPGA but required by CPU entity)
    signal dbg_gpr_addr : unsigned(4 downto 0) := (others => '0');
    signal dbg_gpr_data : std_logic_vector(31 downto 0);

    -- Heartbeat
    signal heartbeat_cnt : unsigned(23 downto 0) := (others => '0');

begin

    ---------------------------------------------------------------------------
    -- Reset synchronizer: hold reset until PLL lock + 16-cycle delay
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            rst_sync <= rst_sync(0) & pll_lock;

            if rst_sync(1) = '0' then
                rst_cnt <= (others => '0');
                rst <= '1';
            elsif rst_cnt(4) = '0' then
                rst_cnt <= rst_cnt + 1;
                rst <= '1';
            else
                rst <= '0';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Heartbeat counter (~0.75 Hz blink at 24 MHz)
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            heartbeat_cnt <= heartbeat_cnt + 1;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- AXI4-Lite ibus slave: wraps BRAM port A (read-only, 1-cycle latency)
    -- AR: ready when idle. R: 1 cycle after AR (matches synchronous BRAM).
    -- ibus_rd_pend is a SIGNAL (not variable) so rvalid is delayed 1 cycle,
    -- aligning with the synchronous BRAM read that also takes 1 cycle.
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            ibus_m_in <= AXIL_SLAVE_OUT_INIT;

            if rst = '1' then
                ibus_rd_pend <= false;
            else
                -- Accept AR only when not pending
                if not ibus_rd_pend then
                    ibus_m_in.arready <= '1';
                end if;

                -- AR handshake: start read (BRAM addr is combinational)
                if ibus_m_out.arvalid = '1' and not ibus_rd_pend then
                    ibus_rd_pend <= true;
                end if;

                -- R channel: BRAM data ready 1 cycle after AR
                if ibus_rd_pend then
                    ibus_m_in.rvalid <= '1';
                    ibus_m_in.rresp  <= AXIL_RESP_OKAY;
                    ibus_m_in.rdata  <= bram_rdata_a;
                    if ibus_m_out.rready = '1' then
                        ibus_rd_pend <= false;
                    end if;
                end if;
            end if;
        end if;
    end process;

    -- BRAM port A address: driven from AXI4-Lite AR channel
    bram_addr_a <= ibus_m_out.araddr;

    ---------------------------------------------------------------------------
    -- AXI4-Lite dbus BRAM slave: wraps BRAM port B (read/write)
    -- Read: 2-cycle latency (registered addr → BRAM sync read → response).
    -- Write: 1-cycle acceptance (B response immediate, BRAM commits next cycle).
    -- dbus_bram_rd_pend/rd_done are SIGNALS to match synchronous BRAM timing.
    ---------------------------------------------------------------------------
    process(sys_clk)
        variable wr_pending : boolean := false;
    begin
        if rising_edge(sys_clk) then
            dbus_dec_m_in(0) <= AXIL_SLAVE_OUT_INIT;
            dbus_dec_m_in(0).awready <= '1';
            dbus_dec_m_in(0).wready  <= '1';

            -- Defaults: no BRAM write
            bram_we_b    <= '0';
            bram_wdata_b <= (others => '0');
            bram_be_b    <= (others => '0');
            bram_addr_b  <= (others => '0');

            if rst = '1' then
                dbus_bram_rd_pend <= false;
                dbus_bram_rd_done <= false;
                wr_pending := false;
            else
                -- Accept AR only when not reading
                if not dbus_bram_rd_pend and not dbus_bram_rd_done then
                    dbus_dec_m_in(0).arready <= '1';
                end if;

                -- B handshake clears write pending
                if wr_pending and dbus_dec_m_out(0).bready = '1' then
                    wr_pending := false;
                end if;

                -- AR handshake: present address to BRAM (registered)
                if dbus_dec_m_out(0).arvalid = '1'
                   and not dbus_bram_rd_pend and not dbus_bram_rd_done then
                    dbus_bram_rd_pend <= true;
                    bram_addr_b <= dbus_dec_m_out(0).araddr;
                end if;

                -- 1 cycle after AR: BRAM has latched addr, data ready next cycle
                if dbus_bram_rd_pend then
                    dbus_bram_rd_pend <= false;
                    dbus_bram_rd_done <= true;
                end if;

                -- AW+W handshake: drive BRAM write
                if dbus_dec_m_out(0).awvalid = '1' and dbus_dec_m_out(0).wvalid = '1'
                   and not wr_pending then
                    wr_pending := true;
                    bram_addr_b  <= dbus_dec_m_out(0).awaddr;
                    bram_wdata_b <= dbus_dec_m_out(0).wdata;
                    bram_be_b    <= dbus_dec_m_out(0).wstrb;
                    bram_we_b    <= '1';
                end if;

                -- R channel: BRAM data ready 2 cycles after AR
                if dbus_bram_rd_done then
                    dbus_dec_m_in(0).rvalid <= '1';
                    dbus_dec_m_in(0).rresp  <= AXIL_RESP_OKAY;
                    dbus_dec_m_in(0).rdata  <= bram_rdata_b;
                    if dbus_dec_m_out(0).rready = '1' then
                        dbus_bram_rd_done <= false;
                    end if;
                end if;

                -- B channel
                if wr_pending then
                    dbus_dec_m_in(0).bvalid <= '1';
                    dbus_dec_m_in(0).bresp  <= AXIL_RESP_OKAY;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- AXI4-Lite GPIO slave: single 8-bit register at offset 0x30
    ---------------------------------------------------------------------------
    process(sys_clk)
        variable rd_pending : boolean := false;
        variable wr_pending : boolean := false;
    begin
        if rising_edge(sys_clk) then
            dbus_dec_m_in(1) <= AXIL_SLAVE_OUT_INIT;
            dbus_dec_m_in(1).arready <= '1';
            dbus_dec_m_in(1).awready <= '1';
            dbus_dec_m_in(1).wready  <= '1';

            if rst = '1' then
                rd_pending := false;
                wr_pending := false;
                gpio_out <= (others => '0');
            else
                if rd_pending and dbus_dec_m_out(1).rready = '1' then
                    rd_pending := false;
                end if;

                if wr_pending and dbus_dec_m_out(1).bready = '1' then
                    wr_pending := false;
                end if;

                -- AR handshake
                if dbus_dec_m_out(1).arvalid = '1' and not rd_pending then
                    rd_pending := true;
                end if;

                -- AW+W handshake: write GPIO register
                if dbus_dec_m_out(1).awvalid = '1' and dbus_dec_m_out(1).wvalid = '1'
                   and not wr_pending then
                    wr_pending := true;
                    if dbus_dec_m_out(1).awaddr(7 downto 0) = x"30"
                       and dbus_dec_m_out(1).wstrb(0) = '1' then
                        gpio_out <= dbus_dec_m_out(1).wdata(7 downto 0);
                    end if;
                end if;

                -- Drive R channel
                if rd_pending then
                    dbus_dec_m_in(1).rvalid <= '1';
                    dbus_dec_m_in(1).rresp  <= AXIL_RESP_OKAY;
                    dbus_dec_m_in(1).rdata  <= x"000000" & gpio_out;
                end if;

                -- Drive B channel
                if wr_pending then
                    dbus_dec_m_in(1).bvalid <= '1';
                    dbus_dec_m_in(1).bresp  <= AXIL_RESP_OKAY;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Bus decode: dbus 1:4 address demux
    ---------------------------------------------------------------------------
    u_dbus_decode : entity work.bus_decode
        generic map (
            G_NUM_REGIONS => NUM_DBUS_REGIONS,
            G_REGIONS     => DBUS_REGIONS
        )
        port map (
            clk   => sys_clk,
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
            clk        => sys_clk,
            rst        => rst,
            s_axil_in  => dbus_dec_m_out(2),
            s_axil_out => dbus_dec_m_in(2),
            reg_addr   => clint_addr,
            reg_wdata  => clint_wdata,
            reg_be     => clint_be,
            reg_wen    => clint_wen,
            reg_ren    => clint_ren,
            reg_rdata  => clint_rdata
        );

    u_clint : entity work.clint
        port map (
            clk   => sys_clk,
            rst   => rst,
            addr  => clint_addr,
            rdata => clint_rdata,
            wdata => clint_wdata,
            we    => clint_wen,
            be    => clint_be,
            mtip  => mtip
        );

    ---------------------------------------------------------------------------
    -- Dual-port BRAM (generated by gen_boot_rom.py)
    ---------------------------------------------------------------------------
    u_bram : entity work.quartz_boot_rom
        port map (
            clk     => sys_clk,
            addr_a  => bram_addr_a,
            rdata_a => bram_rdata_a,
            addr_b  => bram_addr_b,
            wdata_b => bram_wdata_b,
            rdata_b => bram_rdata_b,
            we_b    => bram_we_b,
            be_b    => bram_be_b
        );

    ---------------------------------------------------------------------------
    -- Quartz CPU
    ---------------------------------------------------------------------------
    u_cpu : entity work.quartz_cpu_top
        generic map (
            G_RESET_PC        => x"80000000",
            G_PMP_ENTRIES     => G_PMP_ENTRIES,
            G_PREFETCH        => G_PREFETCH,
            G_DEBUG           => false,
            G_TRIGGERS        => G_TRIGGERS,
            G_RVC             => G_RVC,
            G_FPU             => G_FPU,
            G_ATOMICS         => G_ATOMICS,
            G_CLIC            => G_CLIC,
            G_CLIC_INTERRUPTS => G_CLIC_INTERRUPTS,
            G_BUS_TIMEOUT     => G_BUS_TIMEOUT
        )
        port map (
            clk        => sys_clk,
            rst        => rst,
            m_ibus_out => ibus_m_out,
            m_ibus_in  => ibus_m_in,
            m_dbus_out => dbus_m_out,
            m_dbus_in  => dbus_m_in,
            mtip_in    => mtip,
            -- CLIC sideband
            clic_irq_valid_in => clic_irq_valid,
            clic_irq_id_in    => clic_irq_id,
            clic_irq_level_in => clic_irq_level,
            clic_irq_shv_in   => clic_irq_shv,
            clic_irq_wake_in  => clic_irq_wake,
            clic_mil_out      => clic_mil,
            clic_thresh_out   => clic_thresh,
            clic_mie_out      => clic_mie,
            pc_out       => open,
            halted       => open,
            instr_out    => open,
            dbg_gpr_addr => dbg_gpr_addr,
            dbg_gpr_data => dbg_gpr_data
        );

    ---------------------------------------------------------------------------
    -- CLIC: axil_to_regbus → CLIC (when G_CLIC=true)
    ---------------------------------------------------------------------------
    gen_clic : if G_CLIC generate

        -- Combine interrupt sources: slot 7 = mtip
        clic_irq_sources(7) <= mtip;

        u_clic_adapter : entity work.axil_to_regbus
            generic map (G_ADDR_WIDTH => 16)
            port map (
                clk        => sys_clk,
                rst        => rst,
                s_axil_in  => dbus_dec_m_out(3),
                s_axil_out => dbus_dec_m_in(3),
                reg_addr   => clic_rb_addr,
                reg_wdata  => clic_rb_wdata,
                reg_be     => clic_rb_be,
                reg_wen    => clic_rb_wen,
                reg_ren    => clic_rb_ren,
                reg_rdata  => clic_rb_rdata
            );

        u_clic : entity work.clic
            generic map (
                G_NUM_INTERRUPTS => G_CLIC_INTERRUPTS,
                G_CLICINTCTLBITS => 4
            )
            port map (
                clk         => sys_clk,
                rst         => rst,
                irq_sources => clic_irq_sources,
                addr        => clic_rb_addr(14 downto 0),
                rdata       => clic_rb_rdata,
                wdata       => clic_rb_wdata,
                we          => clic_rb_wen,
                be          => clic_rb_be,
                re          => clic_rb_ren,
                irq_valid   => clic_irq_valid,
                irq_id      => clic_irq_id,
                irq_level   => clic_irq_level,
                irq_shv     => clic_irq_shv,
                irq_wake    => clic_irq_wake,
                mil_in      => clic_mil,
                thresh_in   => clic_thresh,
                mie_in      => clic_mie
            );

    end generate gen_clic;

    gen_no_clic : if not G_CLIC generate
        -- Stub: immediately accept and return DECERR for any access
        process(sys_clk)
            variable rd_pend : boolean := false;
            variable wr_pend : boolean := false;
        begin
            if rising_edge(sys_clk) then
                dbus_dec_m_in(3) <= AXIL_SLAVE_OUT_INIT;
                dbus_dec_m_in(3).arready <= '1';
                dbus_dec_m_in(3).awready <= '1';
                dbus_dec_m_in(3).wready  <= '1';

                if rst = '1' then
                    rd_pend := false;
                    wr_pend := false;
                else
                    if rd_pend and dbus_dec_m_out(3).rready = '1' then
                        rd_pend := false;
                    end if;
                    if wr_pend and dbus_dec_m_out(3).bready = '1' then
                        wr_pend := false;
                    end if;

                    if dbus_dec_m_out(3).arvalid = '1' and not rd_pend then
                        rd_pend := true;
                    end if;
                    if dbus_dec_m_out(3).awvalid = '1' and dbus_dec_m_out(3).wvalid = '1'
                       and not wr_pend then
                        wr_pend := true;
                    end if;

                    if rd_pend then
                        dbus_dec_m_in(3).rvalid <= '1';
                        dbus_dec_m_in(3).rdata  <= (others => '0');
                        dbus_dec_m_in(3).rresp  <= AXIL_RESP_DECERR;
                    end if;
                    if wr_pend then
                        dbus_dec_m_in(3).bvalid <= '1';
                        dbus_dec_m_in(3).bresp  <= AXIL_RESP_DECERR;
                    end if;
                end if;
            end if;
        end process;
    end generate gen_no_clic;

    ---------------------------------------------------------------------------
    -- Hang slave at 0xF0000000: accepts AXI handshake, never responds.
    -- Used to exercise bus timeout on real hardware.
    -- Accepts AR (arready='1') but never asserts rvalid.
    -- Accepts AW+W (awready='1', wready='1') but never asserts bvalid.
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            dbus_dec_m_in(4) <= AXIL_SLAVE_OUT_INIT;
            -- Always accept address/data phase — then go silent
            dbus_dec_m_in(4).arready <= '1';
            dbus_dec_m_in(4).awready <= '1';
            dbus_dec_m_in(4).wready  <= '1';
            -- rvalid, bvalid never asserted → timeout fires
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- LED Output (active-low: '0' = LED ON)
    --   LED7: Heartbeat (~0.75 Hz blink)
    --   LED6..0: GPIO[6:0] — 7-bit test status code
    ---------------------------------------------------------------------------
    led_o(7) <= not heartbeat_cnt(23);
    led_o(6 downto 0) <= not gpio_out(6 downto 0);

end architecture rtl;
