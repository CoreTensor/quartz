-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz JTAG Debug Transport Module (DTM)
-- VHDL-2008
-- IEEE 1149.1 TAP controller + RISC-V Debug Spec v0.13.2 DTM
-- CDC handshake: toggle-based req/ack between TCK and sys_clk domains

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_dtm is
    generic (
        G_IDCODE_VALUE : std_logic_vector(31 downto 0) := x"10E31913";
        G_ABITS        : natural := 7
    );
    port (
        -- JTAG pins
        tck     : in  std_logic;
        tms     : in  std_logic;
        tdi     : in  std_logic;
        tdo     : out std_logic;
        trst_n  : in  std_logic;

        -- System clock domain
        sys_clk : in  std_logic;
        sys_rst : in  std_logic;

        -- DMI interface (sys_clk domain)
        dmi_req_valid : out std_logic;
        dmi_req_addr  : out std_logic_vector(G_ABITS-1 downto 0);
        dmi_req_data  : out word_t;
        dmi_req_op    : out std_logic_vector(1 downto 0);
        dmi_req_ready : in  std_logic;

        dmi_resp_valid : in  std_logic;
        dmi_resp_data  : in  word_t;
        dmi_resp_op    : in  std_logic_vector(1 downto 0);
        dmi_resp_ready : out std_logic
    );
end entity quartz_dtm;

architecture rtl of quartz_dtm is

    ---------------------------------------------------------------------------
    -- TAP FSM states (IEEE 1149.1)
    ---------------------------------------------------------------------------
    type tap_state_t is (
        TLR, RTI,
        SELECT_DR, CAPTURE_DR, SHIFT_DR, EXIT1_DR, PAUSE_DR, EXIT2_DR, UPDATE_DR,
        SELECT_IR, CAPTURE_IR, SHIFT_IR, EXIT1_IR, PAUSE_IR, EXIT2_IR, UPDATE_IR
    );
    signal tap_state : tap_state_t := TLR;

    ---------------------------------------------------------------------------
    -- IR register (5-bit)
    ---------------------------------------------------------------------------
    constant IR_BITS : natural := 5;
    constant IR_BYPASS : std_logic_vector(IR_BITS-1 downto 0) := "11111";
    constant IR_IDCODE : std_logic_vector(IR_BITS-1 downto 0) := "00001";
    constant IR_DTMCS  : std_logic_vector(IR_BITS-1 downto 0) := "10000";
    constant IR_DMI    : std_logic_vector(IR_BITS-1 downto 0) := "10001";

    signal ir_shift : std_logic_vector(IR_BITS-1 downto 0) := IR_IDCODE;
    signal ir_reg   : std_logic_vector(IR_BITS-1 downto 0) := IR_IDCODE;

    ---------------------------------------------------------------------------
    -- DR shift registers
    ---------------------------------------------------------------------------
    signal bypass_reg : std_logic := '0';
    signal idcode_reg : std_logic_vector(31 downto 0) := G_IDCODE_VALUE;

    -- DTMCS fields
    constant DTMCS_VERSION : std_logic_vector(3 downto 0) := "0001";
    constant DTMCS_ABITS   : std_logic_vector(5 downto 0) :=
        std_logic_vector(to_unsigned(G_ABITS, 6));
    constant DTMCS_IDLE    : std_logic_vector(2 downto 0) := "001";

    signal dtmcs_shift  : std_logic_vector(31 downto 0) := (others => '0');
    signal dmistat      : std_logic_vector(1 downto 0) := "00";
    signal dmihardreset : std_logic := '0';
    signal dmireset     : std_logic := '0';

    -- DMI register: addr[abits-1:0] & data[31:0] & op[1:0]
    constant DMI_BITS : natural := G_ABITS + 32 + 2;
    signal dmi_shift  : std_logic_vector(DMI_BITS-1 downto 0) := (others => '0');

    ---------------------------------------------------------------------------
    -- CDC: TCK -> sys_clk (toggle handshake)
    ---------------------------------------------------------------------------
    -- TCK domain
    signal tck_req_toggle   : std_logic := '0';
    signal tck_ack_sync     : std_logic_vector(2 downto 0) := "000";
    signal tck_busy         : std_logic := '0';
    signal tck_resp_data    : std_logic_vector(31 downto 0) := (others => '0');
    signal tck_resp_op      : std_logic_vector(1 downto 0) := "00";
    signal tck_req_addr     : std_logic_vector(G_ABITS-1 downto 0) := (others => '0');
    signal tck_req_data_r   : std_logic_vector(31 downto 0) := (others => '0');
    signal tck_req_op_r     : std_logic_vector(1 downto 0) := "00";

    -- sys_clk domain
    signal sys_req_sync     : std_logic_vector(2 downto 0) := "000";
    signal sys_ack_toggle   : std_logic := '0';
    signal sys_req_pending  : std_logic := '0';
    signal sys_resp_done    : std_logic := '0';

    -- Latched request in sys_clk domain
    signal sys_req_addr     : std_logic_vector(G_ABITS-1 downto 0) := (others => '0');
    signal sys_req_data     : std_logic_vector(31 downto 0) := (others => '0');
    signal sys_req_op       : std_logic_vector(1 downto 0) := "00";

    -- Response capture in sys_clk domain
    signal sys_resp_data_r  : std_logic_vector(31 downto 0) := (others => '0');
    signal sys_resp_op_r    : std_logic_vector(1 downto 0) := "00";

    -- Response CDC: sys_clk -> TCK
    signal sys_resp_toggle  : std_logic := '0';
    signal tck_resp_sync    : std_logic_vector(2 downto 0) := "000";
    signal tck_resp_pending : std_logic := '0';

    -- DMI state in sys_clk
    type dmi_state_t is (DMI_IDLE, DMI_REQ, DMI_WAIT_RESP, DMI_ACK);
    signal dmi_state : dmi_state_t := DMI_IDLE;

    -- TDO mux
    signal tdo_out : std_logic := '0';
    signal tdo_en  : std_logic := '0';

begin

    ---------------------------------------------------------------------------
    -- TAP FSM (TCK domain, async reset via TRST_N)
    ---------------------------------------------------------------------------
    process(tck, trst_n)
    begin
        if trst_n = '0' then
            tap_state <= TLR;
        elsif rising_edge(tck) then
            case tap_state is
                when TLR       => if tms = '0' then tap_state <= RTI;       end if;
                when RTI       => if tms = '1' then tap_state <= SELECT_DR; end if;
                when SELECT_DR => if tms = '1' then tap_state <= SELECT_IR;
                                  else               tap_state <= CAPTURE_DR; end if;
                when CAPTURE_DR => if tms = '1' then tap_state <= EXIT1_DR;
                                   else               tap_state <= SHIFT_DR;  end if;
                when SHIFT_DR  => if tms = '1' then tap_state <= EXIT1_DR;  end if;
                when EXIT1_DR  => if tms = '1' then tap_state <= UPDATE_DR;
                                  else               tap_state <= PAUSE_DR;  end if;
                when PAUSE_DR  => if tms = '1' then tap_state <= EXIT2_DR;  end if;
                when EXIT2_DR  => if tms = '1' then tap_state <= UPDATE_DR;
                                  else               tap_state <= SHIFT_DR;  end if;
                when UPDATE_DR => if tms = '1' then tap_state <= SELECT_DR;
                                  else               tap_state <= RTI;       end if;
                when SELECT_IR => if tms = '1' then tap_state <= TLR;
                                  else               tap_state <= CAPTURE_IR; end if;
                when CAPTURE_IR => if tms = '1' then tap_state <= EXIT1_IR;
                                   else               tap_state <= SHIFT_IR;  end if;
                when SHIFT_IR  => if tms = '1' then tap_state <= EXIT1_IR;  end if;
                when EXIT1_IR  => if tms = '1' then tap_state <= UPDATE_IR;
                                  else               tap_state <= PAUSE_IR;  end if;
                when PAUSE_IR  => if tms = '1' then tap_state <= EXIT2_IR;  end if;
                when EXIT2_IR  => if tms = '1' then tap_state <= UPDATE_IR;
                                  else               tap_state <= SHIFT_IR;  end if;
                when UPDATE_IR => if tms = '1' then tap_state <= SELECT_DR;
                                  else               tap_state <= RTI;       end if;
            end case;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- IR shift/capture/update
    ---------------------------------------------------------------------------
    process(tck, trst_n)
    begin
        if trst_n = '0' then
            ir_shift <= IR_IDCODE;
            ir_reg   <= IR_IDCODE;
        elsif rising_edge(tck) then
            case tap_state is
                when CAPTURE_IR =>
                    ir_shift <= ir_reg;
                when SHIFT_IR =>
                    ir_shift <= tdi & ir_shift(IR_BITS-1 downto 1);
                when UPDATE_IR =>
                    ir_reg <= ir_shift;
                when TLR =>
                    ir_reg <= IR_IDCODE;
                when others => null;
            end case;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- DR shift/capture/update
    ---------------------------------------------------------------------------
    process(tck, trst_n)
        variable dtmcs_val : std_logic_vector(31 downto 0);
    begin
        if trst_n = '0' then
            bypass_reg  <= '0';
            idcode_reg  <= G_IDCODE_VALUE;
            dtmcs_shift <= (others => '0');
            dmi_shift   <= (others => '0');
            dmistat     <= "00";
            tck_req_toggle <= '0';
            tck_busy    <= '0';
            tck_resp_data <= (others => '0');
            tck_resp_op   <= "00";
            tck_req_addr   <= (others => '0');
            tck_req_data_r <= (others => '0');
            tck_req_op_r   <= "00";
        elsif rising_edge(tck) then
            -- Synchronize ack from sys_clk
            tck_ack_sync <= tck_ack_sync(1 downto 0) & sys_ack_toggle;

            -- Synchronize response from sys_clk
            tck_resp_sync <= tck_resp_sync(1 downto 0) & sys_resp_toggle;

            -- Detect response arrival
            if tck_resp_sync(2) /= tck_resp_sync(1) then
                tck_resp_data <= sys_resp_data_r;
                tck_resp_op   <= sys_resp_op_r;
                tck_resp_pending <= '0';
            end if;

            -- Detect ack (request consumed)
            if tck_ack_sync(2) /= tck_ack_sync(1) then
                tck_busy <= '0';
            end if;

            -- dmireset clears dmistat
            if dmireset = '1' then
                dmistat <= "00";
                dmireset <= '0';
            end if;

            -- dmihardreset resets everything
            if dmihardreset = '1' then
                dmistat <= "00";
                tck_busy <= '0';
                tck_req_toggle <= '0';
                dmihardreset <= '0';
            end if;

            case tap_state is
                when CAPTURE_DR =>
                    case ir_reg is
                        when IR_BYPASS =>
                            bypass_reg <= '0';
                        when IR_IDCODE =>
                            idcode_reg <= G_IDCODE_VALUE;
                        when IR_DTMCS =>
                            dtmcs_val := (others => '0');
                            dtmcs_val(3 downto 0)   := DTMCS_VERSION;
                            dtmcs_val(9 downto 4)   := DTMCS_ABITS;
                            dtmcs_val(11 downto 10) := dmistat;
                            dtmcs_val(14 downto 12) := DTMCS_IDLE;
                            dtmcs_shift <= dtmcs_val;
                        when IR_DMI =>
                            -- Capture response into shift register
                            dmi_shift <= (others => '0');
                            dmi_shift(1 downto 0) <= tck_resp_op;
                            dmi_shift(33 downto 2) <= tck_resp_data;
                        when others =>
                            bypass_reg <= '0';
                    end case;

                when SHIFT_DR =>
                    case ir_reg is
                        when IR_BYPASS =>
                            bypass_reg <= tdi;
                        when IR_IDCODE =>
                            idcode_reg <= tdi & idcode_reg(31 downto 1);
                        when IR_DTMCS =>
                            dtmcs_shift <= tdi & dtmcs_shift(31 downto 1);
                        when IR_DMI =>
                            dmi_shift <= tdi & dmi_shift(DMI_BITS-1 downto 1);
                        when others =>
                            bypass_reg <= tdi;
                    end case;

                when UPDATE_DR =>
                    case ir_reg is
                        when IR_DTMCS =>
                            -- Check control bits
                            if dtmcs_shift(17) = '1' then
                                dmihardreset <= '1';
                            end if;
                            if dtmcs_shift(16) = '1' then
                                dmireset <= '1';
                            end if;
                        when IR_DMI =>
                            -- Check if op is READ or WRITE
                            if dmi_shift(1 downto 0) /= "00" then
                                if tck_busy = '1' then
                                    -- Busy: set sticky error
                                    dmistat <= "11";
                                else
                                    -- Latch request and toggle
                                    tck_req_addr   <= dmi_shift(DMI_BITS-1 downto 34);
                                    tck_req_data_r <= dmi_shift(33 downto 2);
                                    tck_req_op_r   <= dmi_shift(1 downto 0);
                                    tck_req_toggle <= not tck_req_toggle;
                                    tck_busy <= '1';
                                    tck_resp_pending <= '1';
                                end if;
                            end if;
                        when others => null;
                    end case;

                when others => null;
            end case;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- TDO output mux (active during SHIFT_DR and SHIFT_IR only)
    ---------------------------------------------------------------------------
    process(all)
    begin
        tdo_out <= '0';
        tdo_en  <= '0';
        case tap_state is
            when SHIFT_DR =>
                tdo_en <= '1';
                case ir_reg is
                    when IR_BYPASS => tdo_out <= bypass_reg;
                    when IR_IDCODE => tdo_out <= idcode_reg(0);
                    when IR_DTMCS  => tdo_out <= dtmcs_shift(0);
                    when IR_DMI    => tdo_out <= dmi_shift(0);
                    when others    => tdo_out <= bypass_reg;
                end case;
            when SHIFT_IR =>
                tdo_en <= '1';
                tdo_out <= ir_shift(0);
            when others => null;
        end case;
    end process;

    tdo <= tdo_out when tdo_en = '1' else '0';

    ---------------------------------------------------------------------------
    -- CDC: sys_clk domain — synchronize request and drive DMI bus
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if sys_rst = '1' then
                sys_req_sync    <= "000";
                sys_ack_toggle  <= '0';
                sys_req_pending <= '0';
                sys_resp_done   <= '0';
                sys_resp_toggle <= '0';
                dmi_state       <= DMI_IDLE;
                sys_req_addr    <= (others => '0');
                sys_req_data    <= (others => '0');
                sys_req_op      <= "00";
                sys_resp_data_r <= (others => '0');
                sys_resp_op_r   <= "00";
            else
                -- Synchronize request toggle
                sys_req_sync <= sys_req_sync(1 downto 0) & tck_req_toggle;

                case dmi_state is
                    when DMI_IDLE =>
                        -- Detect new request (toggle edge)
                        if sys_req_sync(2) /= sys_req_sync(1) then
                            -- Latch request
                            sys_req_addr <= tck_req_addr;
                            sys_req_data <= tck_req_data_r;
                            sys_req_op   <= tck_req_op_r;
                            dmi_state <= DMI_REQ;
                        end if;

                    when DMI_REQ =>
                        -- Present request to DM
                        if dmi_req_ready = '1' then
                            dmi_state <= DMI_WAIT_RESP;
                        end if;

                    when DMI_WAIT_RESP =>
                        -- Wait for DM response
                        if dmi_resp_valid = '1' then
                            sys_resp_data_r <= dmi_resp_data;
                            sys_resp_op_r   <= dmi_resp_op;
                            sys_resp_toggle <= not sys_resp_toggle;
                            dmi_state <= DMI_ACK;
                        end if;

                    when DMI_ACK =>
                        -- Ack back to TCK domain
                        sys_ack_toggle <= not sys_ack_toggle;
                        dmi_state <= DMI_IDLE;
                end case;
            end if;
        end if;
    end process;

    -- DMI request outputs
    dmi_req_valid <= '1' when dmi_state = DMI_REQ else '0';
    dmi_req_addr  <= sys_req_addr;
    dmi_req_data  <= sys_req_data;
    dmi_req_op    <= sys_req_op;

    -- DMI response ready
    dmi_resp_ready <= '1' when dmi_state = DMI_WAIT_RESP else '0';

end architecture rtl;
