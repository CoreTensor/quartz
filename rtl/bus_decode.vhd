-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz AXI4-Lite Bus Decoder (1:N Address Demux)
-- VHDL-2008
-- Routes AXI4-Lite transactions to one of N slaves based on address.
-- Match: (addr AND region.mask) = region.base
-- No match: generates DECERR response internally.
-- Single outstanding transaction.
-- Address match is pipelined: +1 cycle latency vs combinational decode.

library ieee;
use ieee.std_logic_1164.all;

use work.axi4lite_pkg.all;

entity bus_decode is
    generic (
        G_NUM_REGIONS : positive;
        G_REGIONS     : bus_region_array_t
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- Upstream slave port (from master / axil_master)
        s_in  : in  axi4lite_master_out_t;
        s_out : out axi4lite_slave_out_t;

        -- Downstream master ports (to slaves)
        m_out : out axi4lite_master_out_array_t(0 to G_NUM_REGIONS - 1);
        m_in  : in  axi4lite_slave_out_array_t(0 to G_NUM_REGIONS - 1)
    );
end entity bus_decode;

architecture rtl of bus_decode is

    type state_t is (ST_IDLE, ST_RD_ADDR, ST_WR_ADDR,
                     ST_READ, ST_WRITE, ST_DECERR_R, ST_DECERR_B);
    signal state   : state_t := ST_IDLE;
    signal sel_r   : natural range 0 to G_NUM_REGIONS - 1 := 0;

    -- Registered request fields (latched in ST_IDLE)
    signal addr_r  : std_logic_vector(31 downto 0) := (others => '0');
    signal prot_r  : std_logic_vector(2 downto 0) := (others => '0');
    signal wdata_r : std_logic_vector(31 downto 0) := (others => '0');
    signal wstrb_r : std_logic_vector(3 downto 0) := (others => '0');

    -- Address match: returns slave index (0..N-1) or -1 if no match
    function match_addr(addr : std_logic_vector(31 downto 0))
        return integer is
    begin
        for i in G_REGIONS'range loop
            if (addr and G_REGIONS(i).mask) = G_REGIONS(i).base then
                return i - G_REGIONS'low;
            end if;
        end loop;
        return -1;
    end function;

begin

    -- Combinational output process: routes using registered sel_r only
    -- (match_addr is NOT called here — it runs in the registered process)
    process(all)
    begin
        -- Default: nothing driven to slaves
        for i in 0 to G_NUM_REGIONS - 1 loop
            m_out(i) <= AXIL_MASTER_OUT_INIT;
        end loop;

        -- Default: nothing back to master
        s_out <= AXIL_SLAVE_OUT_INIT;

        case state is
            when ST_IDLE =>
                -- No slave routing; match_addr runs in registered process
                null;

            when ST_RD_ADDR =>
                -- Present registered AR to selected slave
                m_out(sel_r).araddr  <= addr_r;
                m_out(sel_r).arvalid <= '1';
                m_out(sel_r).arprot  <= prot_r;
                -- Pass slave's arready back to upstream
                s_out.arready <= m_in(sel_r).arready;

            when ST_WR_ADDR =>
                -- Present registered AW+W to selected slave
                m_out(sel_r).awaddr  <= addr_r;
                m_out(sel_r).awvalid <= '1';
                m_out(sel_r).awprot  <= prot_r;
                m_out(sel_r).wdata   <= wdata_r;
                m_out(sel_r).wstrb   <= wstrb_r;
                m_out(sel_r).wvalid  <= '1';
                -- Pass slave's ready back to upstream
                s_out.awready <= m_in(sel_r).awready;
                s_out.wready  <= m_in(sel_r).wready;

            when ST_READ =>
                -- Forward R channel from selected slave
                m_out(sel_r).rready <= s_in.rready;
                s_out.rdata  <= m_in(sel_r).rdata;
                s_out.rresp  <= m_in(sel_r).rresp;
                s_out.rvalid <= m_in(sel_r).rvalid;

            when ST_WRITE =>
                -- Forward B channel from selected slave
                m_out(sel_r).bready <= s_in.bready;
                s_out.bresp  <= m_in(sel_r).bresp;
                s_out.bvalid <= m_in(sel_r).bvalid;

            when ST_DECERR_R =>
                -- Accept AR and return DECERR read response simultaneously
                s_out.arready <= '1';
                s_out.rdata   <= (others => '0');
                s_out.rresp   <= AXIL_RESP_DECERR;
                s_out.rvalid  <= '1';

            when ST_DECERR_B =>
                -- Accept AW+W and return DECERR write response simultaneously
                s_out.awready <= '1';
                s_out.wready  <= '1';
                s_out.bresp   <= AXIL_RESP_DECERR;
                s_out.bvalid  <= '1';
        end case;
    end process;

    -- State machine (registered)
    process(clk)
        variable rd_sel : integer;
        variable wr_sel : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state   <= ST_IDLE;
                sel_r   <= 0;
                addr_r  <= (others => '0');
                prot_r  <= (others => '0');
                wdata_r <= (others => '0');
                wstrb_r <= (others => '0');
            else
                case state is
                    when ST_IDLE =>
                        if s_in.arvalid = '1' then
                            rd_sel := match_addr(s_in.araddr);
                            addr_r <= s_in.araddr;
                            prot_r <= s_in.arprot;
                            if rd_sel >= 0 then
                                sel_r <= rd_sel;
                                state <= ST_RD_ADDR;
                            else
                                state <= ST_DECERR_R;
                            end if;
                        elsif s_in.awvalid = '1' and s_in.wvalid = '1' then
                            wr_sel := match_addr(s_in.awaddr);
                            addr_r  <= s_in.awaddr;
                            prot_r  <= s_in.awprot;
                            wdata_r <= s_in.wdata;
                            wstrb_r <= s_in.wstrb;
                            if wr_sel >= 0 then
                                sel_r <= wr_sel;
                                state <= ST_WR_ADDR;
                            else
                                state <= ST_DECERR_B;
                            end if;
                        end if;

                    when ST_RD_ADDR =>
                        if m_in(sel_r).arready = '1' then
                            state <= ST_READ;
                        end if;

                    when ST_WR_ADDR =>
                        if m_in(sel_r).awready = '1'
                           and m_in(sel_r).wready = '1' then
                            state <= ST_WRITE;
                        end if;

                    when ST_READ =>
                        if m_in(sel_r).rvalid = '1' and s_in.rready = '1' then
                            state <= ST_IDLE;
                        end if;

                    when ST_WRITE =>
                        if m_in(sel_r).bvalid = '1' and s_in.bready = '1' then
                            state <= ST_IDLE;
                        end if;

                    when ST_DECERR_R =>
                        if s_in.rready = '1' then
                            state <= ST_IDLE;
                        end if;

                    when ST_DECERR_B =>
                        if s_in.bready = '1' then
                            state <= ST_IDLE;
                        end if;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
