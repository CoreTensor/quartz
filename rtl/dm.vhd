-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz Debug Module (DM)
-- VHDL-2008
-- RISC-V Debug Spec v0.13.2: DMI slave, register map, abstract command engine
-- Single-hart, no system bus access, no program buffer

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_dm is
    generic (
        G_ABITS : natural := 7
    );
    port (
        clk : in  std_logic;
        rst : in  std_logic;

        -- DMI bus (from DTM, sys_clk domain)
        dmi_req_valid  : in  std_logic;
        dmi_req_addr   : in  std_logic_vector(G_ABITS-1 downto 0);
        dmi_req_data   : in  word_t;
        dmi_req_op     : in  std_logic_vector(1 downto 0);
        dmi_req_ready  : out std_logic;

        dmi_resp_valid : out std_logic;
        dmi_resp_data  : out word_t;
        dmi_resp_op    : out std_logic_vector(1 downto 0);
        dmi_resp_ready : in  std_logic;

        -- Hart control
        halt_req      : out std_logic;
        resume_req    : out std_logic;
        hart_halted   : in  std_logic;
        hart_running  : in  std_logic;
        hart_resumeack: in  std_logic;
        hart_havereset: in  std_logic;
        ack_havereset : out std_logic;
        ndm_reset     : out std_logic;

        -- GPR debug port
        dbg_gpr_addr  : out reg_addr_t;
        dbg_gpr_wdata : out word_t;
        dbg_gpr_we    : out std_logic;
        dbg_gpr_rdata : in  word_t;

        -- CSR debug port
        dbg_csr_addr  : out csr_addr_t;
        dbg_csr_wdata : out word_t;
        dbg_csr_we    : out std_logic;
        dbg_csr_rdata : in  word_t
    );
end entity quartz_dm;

architecture rtl of quartz_dm is

    ---------------------------------------------------------------------------
    -- DMI address constants
    ---------------------------------------------------------------------------
    constant DMI_DATA0       : std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#04#, G_ABITS));
    constant DMI_DMCONTROL   : std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#10#, G_ABITS));
    constant DMI_DMSTATUS    : std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#11#, G_ABITS));
    constant DMI_HARTINFO    : std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#12#, G_ABITS));
    constant DMI_ABSTRACTCS  : std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#16#, G_ABITS));
    constant DMI_COMMAND     : std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#17#, G_ABITS));
    constant DMI_ABSTRACTAUTO: std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#18#, G_ABITS));
    constant DMI_HALTSUM0    : std_logic_vector(G_ABITS-1 downto 0) := std_logic_vector(to_unsigned(16#40#, G_ABITS));

    -- DMI op codes
    constant DMI_OP_READ  : std_logic_vector(1 downto 0) := "01";
    constant DMI_OP_WRITE : std_logic_vector(1 downto 0) := "10";

    ---------------------------------------------------------------------------
    -- DM registers
    ---------------------------------------------------------------------------
    signal data0_reg      : word_t := (others => '0');
    signal dmactive       : std_logic := '0';
    signal haltreq_r      : std_logic := '0';
    signal resumereq_r    : std_logic := '0';
    signal ackhavereset_r : std_logic := '0';
    signal ndmreset_r     : std_logic := '0';

    -- Abstract command state
    type ac_state_t is (AC_IDLE, AC_GPR_RD, AC_GPR_LATCH, AC_GPR_WR, AC_CSR_RD, AC_CSR_WR, AC_DONE);
    signal ac_state    : ac_state_t := AC_IDLE;
    signal ac_busy     : std_logic := '0';
    signal cmderr      : std_logic_vector(2 downto 0) := "000";

    -- abstractauto
    signal autoexecdata : std_logic := '0';

    -- Command fields (latched)
    signal cmd_cmdtype : std_logic_vector(7 downto 0);
    signal cmd_aarsize : std_logic_vector(2 downto 0);
    signal cmd_transfer: std_logic;
    signal cmd_write   : std_logic;
    signal cmd_regno   : std_logic_vector(15 downto 0);

    -- DMI transaction state
    type dmi_proc_state_t is (DP_IDLE, DP_PROCESS, DP_RESP);
    signal dp_state   : dmi_proc_state_t := DP_IDLE;
    signal dp_addr    : std_logic_vector(G_ABITS-1 downto 0) := (others => '0');
    signal dp_data    : word_t := (others => '0');
    signal dp_op      : std_logic_vector(1 downto 0) := "00";
    signal dp_rdata   : word_t := (others => '0');

    -- Internal command trigger
    signal exec_command : std_logic := '0';
    signal cmd_data     : word_t := (others => '0');

    -- dmstatus construction
    signal dmstatus_val : word_t;

    -- GPR/CSR debug port registers
    signal gpr_addr_r  : reg_addr_t := (others => '0');
    signal gpr_wdata_r : word_t := (others => '0');
    signal gpr_we_r    : std_logic := '0';
    signal csr_addr_r  : csr_addr_t := (others => '0');
    signal csr_wdata_r : word_t := (others => '0');
    signal csr_we_r    : std_logic := '0';

begin

    ---------------------------------------------------------------------------
    -- dmstatus (read-only, single-hart)
    ---------------------------------------------------------------------------
    dmstatus_val <= (
        -- version = 2 (0.13)
        3 downto 0   => "0010",
        -- confstrptrvalid = 0
        4             => '0',
        -- hasresethaltreq = 0
        5             => '0',
        -- authbusy = 0
        6             => '0',
        -- authenticated = 1
        7             => '1',
        -- anyhalted / allhalted
        8             => hart_halted,
        9             => hart_halted,
        -- anyrunning / allrunning
        10            => hart_running,
        11            => hart_running,
        -- anyunavail / allunavail = 0
        12            => '0',
        13            => '0',
        -- anynonexistent / allnonexistent = 0
        14            => '0',
        15            => '0',
        -- anyresumeack / allresumeack
        16            => hart_resumeack,
        17            => hart_resumeack,
        -- anyhavereset / allhavereset
        18            => hart_havereset,
        19            => hart_havereset,
        -- impebreak = 0
        22            => '0',
        others        => '0'
    );

    ---------------------------------------------------------------------------
    -- Outputs
    ---------------------------------------------------------------------------
    halt_req      <= haltreq_r and dmactive;
    resume_req    <= resumereq_r and dmactive;
    ack_havereset <= ackhavereset_r;
    ndm_reset     <= ndmreset_r and dmactive;

    dbg_gpr_addr  <= gpr_addr_r;
    dbg_gpr_wdata <= gpr_wdata_r;
    dbg_gpr_we    <= gpr_we_r;
    dbg_csr_addr  <= csr_addr_r;
    dbg_csr_wdata <= csr_wdata_r;
    dbg_csr_we    <= csr_we_r;

    ---------------------------------------------------------------------------
    -- DMI transaction + register map + abstract command FSM
    ---------------------------------------------------------------------------
    process(clk)
        variable is_gpr : boolean;
        variable is_csr : boolean;
        variable gpr_idx : unsigned(4 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                dp_state      <= DP_IDLE;
                dp_rdata      <= (others => '0');
                data0_reg     <= (others => '0');
                dmactive      <= '0';
                haltreq_r     <= '0';
                resumereq_r   <= '0';
                ackhavereset_r <= '0';
                ndmreset_r    <= '0';
                ac_state      <= AC_IDLE;
                ac_busy       <= '0';
                cmderr        <= "000";
                autoexecdata  <= '0';
                exec_command  <= '0';
                gpr_addr_r    <= (others => '0');
                gpr_wdata_r   <= (others => '0');
                gpr_we_r      <= '0';
                csr_addr_r    <= (others => '0');
                csr_wdata_r   <= (others => '0');
                csr_we_r      <= '0';
            else
                -- Default pulse signals
                exec_command   <= '0';
                gpr_we_r       <= '0';
                csr_we_r       <= '0';
                ackhavereset_r <= '0';
                resumereq_r    <= '0';

                ---------------------------------------------------------------
                -- Abstract command FSM
                ---------------------------------------------------------------
                case ac_state is
                    when AC_IDLE =>
                        if exec_command = '1' then
                            -- Decode command
                            if ac_busy = '1' then
                                -- Busy error
                                if cmderr = "000" then
                                    cmderr <= "001";
                                end if;
                            elsif hart_halted = '0' then
                                -- Not halted error
                                if cmderr = "000" then
                                    cmderr <= "100";
                                end if;
                            elsif cmd_cmdtype /= x"00" then
                                -- Unsupported command type
                                if cmderr = "000" then
                                    cmderr <= "010";
                                end if;
                            elsif cmd_aarsize /= "010" then
                                -- Only 32-bit access
                                if cmderr = "000" then
                                    cmderr <= "010";
                                end if;
                            elsif cmd_transfer = '0' then
                                -- NOP (no transfer) - success
                                null;
                            else
                                -- Valid access register command
                                is_gpr := unsigned(cmd_regno) >= x"1000"
                                          and unsigned(cmd_regno) <= x"101F";
                                is_csr := unsigned(cmd_regno) <= x"0FFF";

                                if is_gpr then
                                    gpr_idx := unsigned(cmd_regno(4 downto 0));
                                    gpr_addr_r <= gpr_idx;
                                    if cmd_write = '1' then
                                        gpr_wdata_r <= data0_reg;
                                        gpr_we_r    <= '1';
                                        ac_state    <= AC_DONE;
                                        ac_busy     <= '1';
                                    else
                                        -- Read: need 1 cycle for sync regfile
                                        ac_state <= AC_GPR_RD;
                                        ac_busy  <= '1';
                                    end if;
                                elsif is_csr then
                                    csr_addr_r <= cmd_regno(11 downto 0);
                                    if cmd_write = '1' then
                                        csr_wdata_r <= data0_reg;
                                        csr_we_r    <= '1';
                                        ac_state    <= AC_DONE;
                                        ac_busy     <= '1';
                                    else
                                        -- CSR read: combinational, latch next cycle
                                        ac_state <= AC_CSR_RD;
                                        ac_busy  <= '1';
                                    end if;
                                else
                                    -- Unsupported regno
                                    if cmderr = "000" then
                                        cmderr <= "010";
                                    end if;
                                end if;
                            end if;
                        end if;

                    when AC_GPR_RD =>
                        -- Sync regfile: address registered this cycle, data available next
                        ac_state <= AC_GPR_LATCH;

                    when AC_GPR_LATCH =>
                        -- Regfile output now valid
                        data0_reg <= dbg_gpr_rdata;
                        ac_state  <= AC_DONE;

                    when AC_GPR_WR =>
                        ac_state <= AC_DONE;

                    when AC_CSR_RD =>
                        -- CSR read data available
                        data0_reg <= dbg_csr_rdata;
                        ac_state  <= AC_DONE;

                    when AC_CSR_WR =>
                        ac_state <= AC_DONE;

                    when AC_DONE =>
                        ac_busy  <= '0';
                        ac_state <= AC_IDLE;
                end case;

                ---------------------------------------------------------------
                -- DMI transaction FSM
                ---------------------------------------------------------------
                case dp_state is
                    when DP_IDLE =>
                        if dmi_req_valid = '1' then
                            dp_addr <= dmi_req_addr;
                            dp_data <= dmi_req_data;
                            dp_op   <= dmi_req_op;
                            dp_state <= DP_PROCESS;
                        end if;

                    when DP_PROCESS =>
                        dp_rdata <= (others => '0');

                        if dp_op = DMI_OP_READ then
                            -- Register reads (if/elsif chain — DMI addrs not locally static)
                            if dp_addr = DMI_DATA0 then
                                dp_rdata <= data0_reg;
                                if autoexecdata = '1' then
                                    exec_command <= '1';
                                end if;
                            elsif dp_addr = DMI_DMCONTROL then
                                dp_rdata <= (31 => haltreq_r,
                                             30 => resumereq_r,
                                             1  => ndmreset_r,
                                             0  => dmactive,
                                             others => '0');
                            elsif dp_addr = DMI_DMSTATUS then
                                dp_rdata <= dmstatus_val;
                            elsif dp_addr = DMI_HARTINFO then
                                dp_rdata <= (20 => '1', 12 => '1', others => '0');
                            elsif dp_addr = DMI_ABSTRACTCS then
                                dp_rdata <= (
                                    12     => ac_busy,
                                    10 downto 8 => cmderr,
                                    0      => '1',
                                    others => '0'
                                );
                            elsif dp_addr = DMI_ABSTRACTAUTO then
                                dp_rdata <= (0 => autoexecdata, others => '0');
                            elsif dp_addr = DMI_HALTSUM0 then
                                dp_rdata <= (0 => hart_halted, others => '0');
                            end if;

                        elsif dp_op = DMI_OP_WRITE then
                            -- Register writes
                            if dp_addr = DMI_DATA0 then
                                data0_reg <= dp_data;
                                if autoexecdata = '1' then
                                    exec_command <= '1';
                                end if;
                            elsif dp_addr = DMI_DMCONTROL then
                                if dp_data(0) = '1' then
                                    dmactive    <= '1';
                                    haltreq_r   <= dp_data(31);
                                    ndmreset_r  <= dp_data(1);
                                    if dp_data(30) = '1' then
                                        resumereq_r <= '1';
                                    end if;
                                    if dp_data(28) = '1' then
                                        ackhavereset_r <= '1';
                                    end if;
                                else
                                    dmactive    <= '0';
                                    haltreq_r   <= '0';
                                    resumereq_r <= '0';
                                    ndmreset_r  <= '0';
                                    cmderr      <= "000";
                                    ac_state    <= AC_IDLE;
                                    ac_busy     <= '0';
                                end if;
                            elsif dp_addr = DMI_ABSTRACTCS then
                                if dp_data(10 downto 8) /= "000" then
                                    cmderr <= cmderr and not dp_data(10 downto 8);
                                end if;
                            elsif dp_addr = DMI_COMMAND then
                                cmd_cmdtype <= dp_data(31 downto 24);
                                cmd_aarsize <= dp_data(22 downto 20);
                                cmd_transfer <= dp_data(17);
                                cmd_write   <= dp_data(16);
                                cmd_regno   <= dp_data(15 downto 0);
                                exec_command <= '1';
                            elsif dp_addr = DMI_ABSTRACTAUTO then
                                autoexecdata <= dp_data(0);
                            end if;
                        end if;

                        dp_state <= DP_RESP;

                    when DP_RESP =>
                        if dmi_resp_ready = '1' then
                            dp_state <= DP_IDLE;
                        end if;
                end case;
            end if;
        end if;
    end process;

    -- DMI bus handshake
    dmi_req_ready  <= '1' when dp_state = DP_IDLE else '0';
    dmi_resp_valid <= '1' when dp_state = DP_RESP else '0';
    dmi_resp_data  <= dp_rdata;
    dmi_resp_op    <= "00";  -- success

end architecture rtl;
