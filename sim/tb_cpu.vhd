-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I CPU System Testbench
-- VHDL-2008
-- Loads hex file, runs CPU simulation with difftest register dump
-- AXI4-Lite bus topology:
--   ibus: cpu → axil slave (async SRAM read)
--   dbus: cpu → bus_decode → SRAM / axil_to_regbus→CLINT / axil_to_regbus→CLIC

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

use work.axi4lite_pkg.all;
use work.quartz_pkg.all;

entity tb_cpu_quartz is
    generic (
        HEX_FILE          : string  := "tests/isa/slli.hex";
        MAX_CYCLES        : natural := 10000;
        CLIC_INTS         : positive := 32;
        G_PMP_ENTRIES     : natural := 4;
        G_PREFETCH        : boolean := true;
        G_RVC             : boolean := true;
        G_FPU             : boolean := true;
        G_ATOMICS         : boolean := true;
        G_CLIC            : boolean := true;
        G_CLIC_INTERRUPTS : positive := 32;
        G_TRIGGERS        : natural := 0
    );
end entity tb_cpu_quartz;

architecture sim of tb_cpu_quartz is

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    constant CLK_PERIOD : time := 10 ns;

    ---------------------------------------------------------------------------
    -- AXI4-Lite bus signals
    ---------------------------------------------------------------------------
    -- Instruction bus
    signal ibus_m_out : axi4lite_master_out_t;
    signal ibus_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- Data bus (cpu master → bus_decode)
    signal dbus_m_out : axi4lite_master_out_t;
    signal dbus_m_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- Bus decode downstream ports (3 regions: SRAM, CLINT, CLIC)
    constant NUM_DBUS_REGIONS : positive := 3;
    constant DBUS_REGIONS : bus_region_array_t(0 to NUM_DBUS_REGIONS - 1) := (
        0 => (base => x"80000000", mask => x"FFFF0000"),  -- SRAM
        1 => (base => x"02000000", mask => x"FFFF0000"),  -- CLINT
        2 => (base => x"02010000", mask => x"FFFF0000")   -- CLIC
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
    signal clint_rdata : std_logic_vector(31 downto 0);

    -- CLIC regbus
    signal clic_rb_addr  : std_logic_vector(15 downto 0);
    signal clic_rb_wdata : std_logic_vector(31 downto 0);
    signal clic_rb_be    : std_logic_vector(3 downto 0);
    signal clic_rb_wen   : std_logic;
    signal clic_rb_ren   : std_logic;
    signal clic_rb_rdata : std_logic_vector(31 downto 0);

    -- Debug
    signal pc_out       : std_logic_vector(31 downto 0) := (others => '0');
    signal halted       : std_logic := '0';
    signal instr_out    : std_logic_vector(31 downto 0) := x"00000013";
    signal dbg_gpr_addr : unsigned(4 downto 0) := (others => '0');
    signal dbg_gpr_data : std_logic_vector(31 downto 0);

    -- Timer interrupt
    signal mtip_out : std_logic := '0';

    -- CLIC sideband signals
    signal clic_irq_valid  : std_logic := '0';
    signal clic_irq_id     : clic_id_t := (others => '0');
    signal clic_irq_level  : clic_level_t := (others => '0');
    signal clic_irq_shv    : std_logic := '0';
    signal clic_irq_wake   : std_logic := '0';
    signal clic_mil        : clic_level_t := (others => '0');
    signal clic_thresh     : clic_level_t := (others => '0');
    signal clic_mie        : std_logic := '0';

    -- CLIC interrupt sources
    signal clic_irq_sources : std_logic_vector(G_CLIC_INTERRUPTS-1 downto 0) := (others => '0');

    ---------------------------------------------------------------------------
    -- Memory: 64KB byte-addressable SRAM at 0x80000000
    ---------------------------------------------------------------------------
    constant MEM_SIZE : integer := 65536;  -- 64KB
    type mem_array_t is array (0 to MEM_SIZE-1) of std_logic_vector(7 downto 0);

    constant NOP_BYTE0 : std_logic_vector(7 downto 0) := x"13";
    constant NOP_BYTE1 : std_logic_vector(7 downto 0) := x"00";

    signal mem        : mem_array_t := (others => NOP_BYTE0);
    signal mem_init   : mem_array_t := (others => NOP_BYTE0);
    signal mem_loaded : std_logic := '0';
    signal mem_initialized : std_logic := '0';

begin

    -- Clock generation
    clk <= not clk after CLK_PERIOD / 2;

    ---------------------------------------------------------------------------
    -- AXI4-Lite ibus slave: 1-cycle read latency
    -- AR: always ready. R: registered (1 cycle after AR handshake).
    ---------------------------------------------------------------------------
    process(clk)
        variable rd_pending : boolean := false;
        variable rd_addr    : integer := 0;
    begin
        if rising_edge(clk) then
            -- Default outputs
            ibus_m_in <= AXIL_SLAVE_OUT_INIT;
            ibus_m_in.arready <= '1';

            if rst = '1' then
                rd_pending := false;
            else
                -- R handshake clears pending
                if rd_pending and ibus_m_out.rready = '1' then
                    rd_pending := false;
                end if;

                -- AR handshake captures address (same cycle OK via variable)
                if ibus_m_out.arvalid = '1' and not rd_pending then
                    rd_pending := true;
                    rd_addr := to_integer(unsigned(ibus_m_out.araddr(15 downto 0)));
                end if;

                -- Drive R channel
                if rd_pending then
                    ibus_m_in.rvalid <= '1';
                    ibus_m_in.rresp  <= AXIL_RESP_OKAY;
                    if rd_addr + 3 < MEM_SIZE and mem_initialized = '1' then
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
            -- Defaults
            dbus_dec_m_in(0) <= AXIL_SLAVE_OUT_INIT;
            dbus_dec_m_in(0).arready <= '1';
            dbus_dec_m_in(0).awready <= '1';
            dbus_dec_m_in(0).wready  <= '1';

            -- One-time memory initialization from hex loader
            if mem_initialized = '0' and mem_loaded = '1' then
                mem <= mem_init;
                mem_initialized <= '1';
            end if;

            if rst = '1' then
                rd_pending := false;
                wr_pending := false;
            else
                -- R handshake clears read pending
                if rd_pending and dbus_dec_m_out(0).rready = '1' then
                    rd_pending := false;
                end if;

                -- B handshake clears write pending
                if wr_pending and dbus_dec_m_out(0).bready = '1' then
                    wr_pending := false;
                end if;

                -- AR handshake
                if dbus_dec_m_out(0).arvalid = '1' and not rd_pending then
                    rd_pending := true;
                    rd_addr := to_integer(unsigned(dbus_dec_m_out(0).araddr(15 downto 0)));
                end if;

                -- AW+W handshake (accept both together)
                if dbus_dec_m_out(0).awvalid = '1' and dbus_dec_m_out(0).wvalid = '1'
                   and not wr_pending then
                    wr_pending := true;
                    wr_addr := to_integer(unsigned(dbus_dec_m_out(0).awaddr(15 downto 0)));

                    -- Perform write to memory
                    if wr_addr + 3 < MEM_SIZE and mem_initialized = '1' then
                        for i in 0 to 3 loop
                            if dbus_dec_m_out(0).wstrb(i) = '1' then
                                mem(wr_addr + i) <= dbus_dec_m_out(0).wdata(i*8+7 downto i*8);
                            end if;
                        end loop;
                    end if;
                end if;

                -- Drive R channel
                if rd_pending then
                    dbus_dec_m_in(0).rvalid <= '1';
                    dbus_dec_m_in(0).rresp  <= AXIL_RESP_OKAY;
                    if rd_addr + 3 < MEM_SIZE and mem_initialized = '1' then
                        dbus_dec_m_in(0).rdata <= mem(rd_addr+3) & mem(rd_addr+2)
                                                & mem(rd_addr+1) & mem(rd_addr);
                    else
                        dbus_dec_m_in(0).rdata <= (others => '0');
                    end if;
                end if;

                -- Drive B channel
                if wr_pending then
                    dbus_dec_m_in(0).bvalid <= '1';
                    dbus_dec_m_in(0).bresp  <= AXIL_RESP_OKAY;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Bus decode: dbus 1:3 address demux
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
    -- CLIC: axil_to_regbus → CLIC (when G_CLIC=true)
    ---------------------------------------------------------------------------
    gen_clic : if G_CLIC generate

        -- Combine interrupt sources: slot 7 = mtip
        clic_irq_sources(7) <= mtip_out;

        u_clic_adapter : entity work.axil_to_regbus
            generic map (G_ADDR_WIDTH => 16)
            port map (
                clk        => clk,
                rst        => rst,
                s_axil_in  => dbus_dec_m_out(2),
                s_axil_out => dbus_dec_m_in(2),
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
                clk         => clk,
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
        process(clk)
            variable rd_pend : boolean := false;
            variable wr_pend : boolean := false;
        begin
            if rising_edge(clk) then
                dbus_dec_m_in(2) <= AXIL_SLAVE_OUT_INIT;
                dbus_dec_m_in(2).arready <= '1';
                dbus_dec_m_in(2).awready <= '1';
                dbus_dec_m_in(2).wready  <= '1';

                if rst = '1' then
                    rd_pend := false;
                    wr_pend := false;
                else
                    if rd_pend and dbus_dec_m_out(2).rready = '1' then
                        rd_pend := false;
                    end if;
                    if wr_pend and dbus_dec_m_out(2).bready = '1' then
                        wr_pend := false;
                    end if;

                    if dbus_dec_m_out(2).arvalid = '1' and not rd_pend then
                        rd_pend := true;
                    end if;
                    if dbus_dec_m_out(2).awvalid = '1' and dbus_dec_m_out(2).wvalid = '1'
                       and not wr_pend then
                        wr_pend := true;
                    end if;

                    if rd_pend then
                        dbus_dec_m_in(2).rvalid <= '1';
                        dbus_dec_m_in(2).rdata  <= (others => '0');
                        dbus_dec_m_in(2).rresp  <= AXIL_RESP_DECERR;
                    end if;
                    if wr_pend then
                        dbus_dec_m_in(2).bvalid <= '1';
                        dbus_dec_m_in(2).bresp  <= AXIL_RESP_DECERR;
                    end if;
                end if;
            end if;
        end process;
    end generate gen_no_clic;

    ---------------------------------------------------------------------------
    -- Hex file loader
    ---------------------------------------------------------------------------
    hex_loader : process
        file mem_file : text;
        variable line_buf : line;
        variable hex_char : character;
        variable hex_val  : std_logic_vector(31 downto 0);
        variable addr     : integer := 0;
        variable file_status : file_open_status;
        variable nibble   : integer;
        variable mem_copy : mem_array_t := (others => NOP_BYTE0);
    begin
        -- Initialize with NOP pattern
        for i in 0 to MEM_SIZE/4 - 1 loop
            mem_copy(i*4 + 0) := NOP_BYTE0;
            mem_copy(i*4 + 1) := NOP_BYTE1;
            mem_copy(i*4 + 2) := NOP_BYTE1;
            mem_copy(i*4 + 3) := NOP_BYTE1;
        end loop;

        file_open(file_status, mem_file, HEX_FILE, read_mode);
        if file_status /= open_ok then
            report "WARNING: Could not open hex file: " & HEX_FILE severity warning;
            wait;
        end if;

        while not endfile(mem_file) and addr < MEM_SIZE/4 loop
            readline(mem_file, line_buf);
            if line_buf'length >= 8 then
                hex_val := (others => '0');
                for idx in 0 to 7 loop
                    read(line_buf, hex_char);
                    case hex_char is
                        when '0' => nibble := 0;
                        when '1' => nibble := 1;
                        when '2' => nibble := 2;
                        when '3' => nibble := 3;
                        when '4' => nibble := 4;
                        when '5' => nibble := 5;
                        when '6' => nibble := 6;
                        when '7' => nibble := 7;
                        when '8' => nibble := 8;
                        when '9' => nibble := 9;
                        when 'a' | 'A' => nibble := 10;
                        when 'b' | 'B' => nibble := 11;
                        when 'c' | 'C' => nibble := 12;
                        when 'd' | 'D' => nibble := 13;
                        when 'e' | 'E' => nibble := 14;
                        when 'f' | 'F' => nibble := 15;
                        when others => nibble := 0;
                    end case;
                    hex_val((7-idx)*4+3 downto (7-idx)*4) :=
                        std_logic_vector(to_unsigned(nibble, 4));
                end loop;
                -- Store little-endian
                mem_copy(addr*4 + 0) := hex_val(7 downto 0);
                mem_copy(addr*4 + 1) := hex_val(15 downto 8);
                mem_copy(addr*4 + 2) := hex_val(23 downto 16);
                mem_copy(addr*4 + 3) := hex_val(31 downto 24);
                addr := addr + 1;
            end if;
        end loop;

        file_close(mem_file);
        report "Loaded " & integer'image(addr) & " instructions from " & HEX_FILE severity note;

        mem_init <= mem_copy;
        mem_loaded <= '1';
        wait;
    end process hex_loader;

    ---------------------------------------------------------------------------
    -- CPU instance
    ---------------------------------------------------------------------------
    dut : entity work.quartz_cpu_top
        generic map (
            G_RESET_PC        => x"80000000",
            G_PMP_ENTRIES     => G_PMP_ENTRIES,
            G_PREFETCH        => G_PREFETCH,
            G_RVC             => G_RVC,
            G_FPU             => G_FPU,
            G_ATOMICS         => G_ATOMICS,
            G_CLIC            => G_CLIC,
            G_CLIC_INTERRUPTS => G_CLIC_INTERRUPTS,
            G_TRIGGERS        => G_TRIGGERS
        )
        port map (
            clk        => clk,
            rst        => rst,
            m_ibus_out => ibus_m_out,
            m_ibus_in  => ibus_m_in,
            m_dbus_out => dbus_m_out,
            m_dbus_in  => dbus_m_in,
            mtip_in    => mtip_out,
            -- CLIC sideband
            clic_irq_valid_in => clic_irq_valid,
            clic_irq_id_in    => clic_irq_id,
            clic_irq_level_in => clic_irq_level,
            clic_irq_shv_in   => clic_irq_shv,
            clic_irq_wake_in  => clic_irq_wake,
            clic_mil_out      => clic_mil,
            clic_thresh_out   => clic_thresh,
            clic_mie_out      => clic_mie,
            pc_out     => pc_out,
            halted     => halted,
            instr_out  => instr_out,
            dbg_gpr_addr => dbg_gpr_addr,
            dbg_gpr_data => dbg_gpr_data
        );

    ---------------------------------------------------------------------------
    -- Stimulus process
    ---------------------------------------------------------------------------
    stim_proc : process
        variable cycle_count : integer := 0;
        variable captured_pc : std_logic_vector(31 downto 0) := (others => '0');
        variable halt_seen   : boolean := false;
        variable post_halt_cycles : integer := 0;
    begin
        -- rst starts as '1' from signal declaration.
        -- Wait for hex loader to finish, then wait for mem init (1 clock).
        wait until mem_loaded = '1';
        wait until rising_edge(clk) and mem_initialized = '1';

        -- Hold reset for a few more cycles after memory is ready
        rst <= '1';
        wait for CLK_PERIOD * 5;
        rst <= '0';

        -- Run simulation
        while cycle_count < MAX_CYCLES loop
            wait for CLK_PERIOD;
            cycle_count := cycle_count + 1;
            wait for 0 ns;

            if halted = '1' and not halt_seen then
                report "HALTED at cycle " & integer'image(cycle_count) severity note;
                captured_pc := pc_out;
                halt_seen := true;
                post_halt_cycles := 0;
            end if;

            if halt_seen then
                post_halt_cycles := post_halt_cycles + 1;
                if post_halt_cycles >= 4 then
                    exit;
                end if;
            end if;
        end loop;

        if not halt_seen then
            report "TIMEOUT after " & integer'image(MAX_CYCLES) & " cycles"
                severity warning;
        end if;

        -- Dump register state for difftest comparison.
        -- Regfile uses synchronous read: addr captured at rising_edge,
        -- data available after that edge's delta cycles.
        -- Use rising_edge waits for reliable timing.
        report "DIFTEST_START" severity note;
        for i in 0 to 31 loop
            dbg_gpr_addr <= to_unsigned(i, 5);
            wait until rising_edge(clk);  -- addr captured, read fires
            wait for 0 ns;  -- delta: rd_data_a_reg updates
            wait for 0 ns;  -- delta: rd_data_a concurrent assignment
            wait for 0 ns;  -- delta: rf_rs1_data / dbg_gpr_data propagation
            report "x" & integer'image(i) & " = 0x" & to_hstring(dbg_gpr_data) severity note;
        end loop;
        report "pc = 0x" & to_hstring(captured_pc) severity note;
        report "DIFTEST_END" severity note;

        report "Simulation finished after " & integer'image(cycle_count) & " cycles"
            severity note;
        std.env.stop(0);
    end process;

end architecture sim;
