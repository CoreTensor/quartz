-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz AXI4-Lite Master Bridge
-- VHDL-2008
-- Converts simple stall-based bus (addr/wdata/rdata/we/be/re) to AXI4-Lite.
-- G_READ_ONLY=true: write channels optimized away (for instruction bus).
-- Single outstanding transaction. stall='1' while transaction in flight.

library ieee;
use ieee.std_logic_1164.all;

use work.axi4lite_pkg.all;

entity axil_master is
    generic (
        G_READ_ONLY   : boolean := false;
        G_BUS_TIMEOUT : natural := 0   -- 0 = no timeout (no counter synthesized)
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- Simple bus interface (pipeline side)
        addr  : in  std_logic_vector(31 downto 0);
        wdata : in  std_logic_vector(31 downto 0);
        rdata : out std_logic_vector(31 downto 0);
        we    : in  std_logic;
        be    : in  std_logic_vector(3 downto 0);
        re    : in  std_logic;
        stall : out std_logic;
        error : out std_logic;

        -- AXI4-Lite master port
        m_out : out axi4lite_master_out_t;
        m_in  : in  axi4lite_slave_out_t
    );
end entity axil_master;

architecture rtl of axil_master is

    type state_t is (ST_IDLE, ST_RD_ADDR, ST_RD_RESP, ST_WR_ADDR, ST_WR_RESP);
    signal state : state_t := ST_IDLE;

    signal rdata_r  : std_logic_vector(31 downto 0) := (others => '0');
    signal error_r  : std_logic := '0';
    signal aw_done  : std_logic := '0';
    signal w_done   : std_logic := '0';

    -- Bus timeout counter (only synthesized when G_BUS_TIMEOUT > 0)
    signal timeout_cnt : natural range 0 to G_BUS_TIMEOUT := 0;
    signal timeout_fire : std_logic := '0';

begin

    -- Combinational pass-through when read response active, else registered
    -- (prefetch uses rdata combinationally when stall drops)
    rdata <= m_in.rdata when state = ST_RD_RESP and m_in.rvalid = '1' else rdata_r;
    error <= '1' when timeout_fire = '1'
             else '1' when state = ST_RD_RESP and m_in.rvalid = '1' and m_in.rresp /= AXIL_RESP_OKAY
             else '1' when state = ST_WR_RESP and m_in.bvalid = '1' and m_in.bresp /= AXIL_RESP_OKAY
             else error_r;

    process(clk)
    begin
        if rising_edge(clk) then
            timeout_fire <= '0';

            if rst = '1' then
                state   <= ST_IDLE;
                rdata_r <= (others => '0');
                error_r <= '0';
                aw_done <= '0';
                w_done  <= '0';
                timeout_cnt <= 0;
            else
                -- Timeout counter: decrement while in non-IDLE states
                if G_BUS_TIMEOUT > 0 and state /= ST_IDLE and timeout_cnt > 0 then
                    timeout_cnt <= timeout_cnt - 1;
                end if;

                -- Timeout fire: counter expired while transaction in flight
                if G_BUS_TIMEOUT > 0 and state /= ST_IDLE and timeout_cnt = 0 then
                    timeout_fire <= '1';
                    rdata_r      <= (others => '0');
                    error_r      <= '1';
                    state        <= ST_IDLE;
                    aw_done      <= '0';
                    w_done       <= '0';
                else
                    case state is
                        when ST_IDLE =>
                            if re = '1' then
                                error_r <= '0';
                                timeout_cnt <= G_BUS_TIMEOUT;
                                -- Skip RD_ADDR if slave accepts immediately
                                if m_in.arready = '1' then
                                    state <= ST_RD_RESP;
                                else
                                    state <= ST_RD_ADDR;
                                end if;
                            elsif we = '1' and not G_READ_ONLY then
                                error_r <= '0';
                                timeout_cnt <= G_BUS_TIMEOUT;
                                aw_done <= '0';
                                w_done  <= '0';
                                -- Skip WR_ADDR if slave accepts both immediately
                                if m_in.awready = '1' and m_in.wready = '1' then
                                    state <= ST_WR_RESP;
                                else
                                    state <= ST_WR_ADDR;
                                    if m_in.awready = '1' then aw_done <= '1'; end if;
                                    if m_in.wready = '1' then w_done <= '1'; end if;
                                end if;
                            end if;

                        when ST_RD_ADDR =>
                            if m_in.arready = '1' then
                                state <= ST_RD_RESP;
                            end if;

                        when ST_RD_RESP =>
                            if m_in.rvalid = '1' then
                                rdata_r <= m_in.rdata;
                                error_r <= '0' when m_in.rresp = AXIL_RESP_OKAY else '1';
                                state   <= ST_IDLE;
                            end if;

                        when ST_WR_ADDR =>
                            if m_in.awready = '1' then
                                aw_done <= '1';
                            end if;
                            if m_in.wready = '1' then
                                w_done <= '1';
                            end if;
                            if (aw_done = '1' or m_in.awready = '1')
                               and (w_done = '1' or m_in.wready = '1') then
                                state <= ST_WR_RESP;
                            end if;

                        when ST_WR_RESP =>
                            if m_in.bvalid = '1' then
                                error_r <= '0' when m_in.bresp = AXIL_RESP_OKAY else '1';
                                state   <= ST_IDLE;
                            end if;
                    end case;
                end if;
            end if;
        end if;
    end process;

    -- AXI4-Lite output signals (active in specific states)
    process(all)
    begin
        m_out <= AXIL_MASTER_OUT_INIT;

        case state is
            when ST_IDLE =>
                -- Latch address on transition (combinational look-ahead)
                if re = '1' then
                    m_out.araddr  <= addr;
                    m_out.arvalid <= '1';
                elsif we = '1' and not G_READ_ONLY then
                    m_out.awaddr  <= addr;
                    m_out.awvalid <= '1';
                    m_out.wdata   <= wdata;
                    m_out.wstrb   <= be;
                    m_out.wvalid  <= '1';
                end if;

            when ST_RD_ADDR =>
                m_out.araddr  <= addr;
                m_out.arvalid <= '1';

            when ST_RD_RESP =>
                m_out.rready <= '1';

            when ST_WR_ADDR =>
                m_out.awaddr  <= addr;
                m_out.awvalid <= '1' when aw_done = '0' else '0';
                m_out.wdata   <= wdata;
                m_out.wstrb   <= be;
                m_out.wvalid  <= '1' when w_done = '0' else '0';

            when ST_WR_RESP =>
                m_out.bready <= '1';
        end case;
    end process;

    -- Stall: active whenever not idle, OR idle with a new request
    -- Timeout fire forces stall low (returning to IDLE with error)
    stall <= '0' when timeout_fire = '1'
             else '0' when state = ST_IDLE and re = '0' and (we = '0' or G_READ_ONLY)
             else '0' when state = ST_RD_RESP and m_in.rvalid = '1'
             else '0' when state = ST_WR_RESP and m_in.bvalid = '1'
             else '1' when state /= ST_IDLE
             else '1';

end architecture rtl;
