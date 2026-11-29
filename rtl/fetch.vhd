-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Fetch Stage
-- VHDL-2008
-- PC register + instruction bus interface (AXI4-Lite via axil_master)
-- G_RVC=true: handles mixed 16/32-bit instruction alignment with residual buffer

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_fetch is
    generic (
        G_RESET_PC : word_t := x"80000000";
        G_RVC      : boolean := false
    );
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;

        -- Control inputs
        stall     : in  std_logic;
        flush     : in  std_logic;
        pc_src    : in  std_logic;  -- 0=PC+N, 1=redirect
        pc_target : in  word_t;

        -- Instruction bus
        ibus_addr  : out word_t;
        ibus_rdata : in  std_logic_vector(31 downto 0);

        -- Data validity (from prefetch: '0' during bus miss)
        data_valid : in  std_logic := '1';

        -- Output to IF/ID
        pc_out        : out word_t;
        instr_out     : out std_logic_vector(31 downto 0);
        is_compressed : out std_logic;
        fetch_stall   : out std_logic
    );
end entity quartz_fetch;

architecture rtl of quartz_fetch is

    constant PC_INCREMENT : unsigned(31 downto 0) := to_unsigned(4, 32);
    constant NOP_INSTR    : std_logic_vector(31 downto 0) := x"00000013";  -- addi x0,x0,0

    signal pc_reg : word_t := G_RESET_PC;

    -- RVC alignment signals
    signal residual_r    : std_logic_vector(15 downto 0) := (others => '0');
    signal have_residual : std_logic := '0';
    signal fetch_stall_i : std_logic;

    -- RVC expander
    signal rvc_in16     : std_logic_vector(15 downto 0);
    signal rvc_out32    : std_logic_vector(31 downto 0);
    signal rvc_illegal  : std_logic;

    -- Instruction selection
    signal raw_instr    : std_logic_vector(31 downto 0);
    signal is_comp_i    : std_logic;
    signal pc_inc       : unsigned(31 downto 0) := (others => '0');

begin

    ---------------------------------------------------------------------------
    -- No-RVC path: original simple logic
    ---------------------------------------------------------------------------
    gen_no_rvc : if not G_RVC generate

        -- PC update
        process(clk)
        begin
            if rising_edge(clk) then
                if rst = '1' then
                    pc_reg <= G_RESET_PC;
                elsif pc_src = '1' then
                    pc_reg <= pc_target;
                elsif stall = '0' then
                    pc_reg <= std_logic_vector(unsigned(pc_reg) + PC_INCREMENT);
                end if;
            end if;
        end process;

        -- Bus address: current PC (axil_master handles latency)
        ibus_addr <= pc_reg;

        instr_out     <= NOP_INSTR when flush = '1' else ibus_rdata;
        pc_out        <= pc_reg;
        is_compressed <= '0';
        fetch_stall   <= '0';

    end generate gen_no_rvc;

    ---------------------------------------------------------------------------
    -- RVC path: halfword alignment + 16->32 expansion
    ---------------------------------------------------------------------------
    gen_rvc : if G_RVC generate

        -- RVC expander instance
        rvc_exp : entity work.quartz_rvc_expand
            port map (
                instr16 => rvc_in16,
                instr32 => rvc_out32,
                illegal => rvc_illegal
            );

        -------------------------------------------------------------------
        -- fetch_stall: halfword-aligned PC with 32-bit instr straddling
        -- word boundary. Need 1 extra cycle to get next word.
        -- NOTE: Does NOT check pc_src/flush (combinational pipeline
        -- signals) to avoid a synthesis loop: fetch_stall -> front_stall
        -- -> jal_in_id -> pc_src/flush -> fetch_stall. On redirects the
        -- extra stall cycle is harmless (flush discards the instruction).
        -------------------------------------------------------------------
        fetch_stall_i <= '1' when pc_reg(1) = '1'
                                  and have_residual = '0'
                                  and data_valid = '1'
                                  and ibus_rdata(17 downto 16) = "11"
                         else '0';
        fetch_stall <= fetch_stall_i;

        -------------------------------------------------------------------
        -- Instruction alignment + expansion (combinational)
        -------------------------------------------------------------------
        process(all)
            variable halfword : std_logic_vector(15 downto 0);
        begin
            -- Defaults
            raw_instr  <= NOP_INSTR;
            is_comp_i  <= '0';
            rvc_in16   <= (others => '0');
            pc_inc     <= to_unsigned(4, 32);

            if flush = '1' then
                raw_instr <= NOP_INSTR;
                is_comp_i <= '0';

            elsif pc_reg(1) = '0' and have_residual = '0' then
                -- Word-aligned PC, no residual
                if ibus_rdata(1 downto 0) /= "11" then
                    -- Compressed: expand low halfword
                    rvc_in16  <= ibus_rdata(15 downto 0);
                    raw_instr <= rvc_out32;
                    is_comp_i <= '1';
                    pc_inc    <= to_unsigned(2, 32);
                else
                    -- 32-bit instruction: use full word
                    raw_instr <= ibus_rdata;
                    is_comp_i <= '0';
                    pc_inc    <= to_unsigned(4, 32);
                end if;

            elsif pc_reg(1) = '1' and have_residual = '1' then
                -- Halfword-aligned, have residual from previous fetch
                if residual_r(1 downto 0) /= "11" then
                    -- Residual is compressed
                    rvc_in16  <= residual_r;
                    raw_instr <= rvc_out32;
                    is_comp_i <= '1';
                    pc_inc    <= to_unsigned(2, 32);
                else
                    -- Residual is start of 32-bit: straddle
                    -- Complete instruction: {ibus_low, residual}
                    raw_instr <= ibus_rdata(15 downto 0) & residual_r;
                    is_comp_i <= '0';
                    pc_inc    <= to_unsigned(4, 32);
                end if;

            elsif pc_reg(1) = '1' and have_residual = '0' then
                -- Redirect to halfword-aligned PC, no residual yet
                -- Use high half of ibus_rdata (fetched at pc & ~3)
                halfword := ibus_rdata(31 downto 16);
                if halfword(1 downto 0) /= "11" then
                    -- Compressed at high halfword
                    rvc_in16  <= halfword;
                    raw_instr <= rvc_out32;
                    is_comp_i <= '1';
                    pc_inc    <= to_unsigned(2, 32);
                else
                    -- 32-bit starting at high halfword -- stall
                    -- During stall cycle, output NOP
                    raw_instr <= NOP_INSTR;
                    is_comp_i <= '0';
                    pc_inc    <= to_unsigned(4, 32);
                end if;
            end if;
        end process;

        -------------------------------------------------------------------
        -- ibus_addr: always word-aligned
        -------------------------------------------------------------------
        process(all)
            variable word_addr : word_t;
        begin
            word_addr := pc_reg(31 downto 2) & "00";
            if have_residual = '1' and residual_r(1 downto 0) = "11" then
                -- Straddling: need next word
                ibus_addr <= std_logic_vector(unsigned(word_addr) + 4);
            else
                -- Normal: fetch word containing PC
                ibus_addr <= word_addr;
            end if;
        end process;

        -------------------------------------------------------------------
        -- PC update + residual buffer
        -------------------------------------------------------------------
        process(clk)
        begin
            if rising_edge(clk) then
                if rst = '1' then
                    pc_reg        <= G_RESET_PC;
                    residual_r    <= (others => '0');
                    have_residual <= '0';

                elsif pc_src = '1' then
                    -- Redirect: clear residual, load new PC
                    pc_reg        <= pc_target;
                    have_residual <= '0';
                    residual_r    <= (others => '0');

                elsif flush = '1' then
                    -- Flush without redirect (e.g. jal-in-id)
                    have_residual <= '0';
                    residual_r    <= (others => '0');

                elsif fetch_stall_i = '1' then
                    -- Stall cycle for straddling redirect:
                    -- Save high halfword as residual, DON'T advance PC
                    residual_r    <= ibus_rdata(31 downto 16);
                    have_residual <= '1';

                elsif stall = '0' then
                    -- Normal advance
                    pc_reg <= std_logic_vector(unsigned(pc_reg) + pc_inc);

                    if pc_reg(1) = '0' and have_residual = '0' then
                        if ibus_rdata(1 downto 0) /= "11" then
                            -- Consumed low compressed: save high half
                            residual_r    <= ibus_rdata(31 downto 16);
                            have_residual <= '1';
                        else
                            -- Consumed full 32-bit word: no residual
                            have_residual <= '0';
                        end if;

                    elsif pc_reg(1) = '1' and have_residual = '1' then
                        if residual_r(1 downto 0) /= "11" then
                            -- Consumed compressed residual: clear it
                            -- PC is now word-aligned again
                            have_residual <= '0';
                        else
                            -- Consumed straddling 32-bit: save high half of new word
                            residual_r    <= ibus_rdata(31 downto 16);
                            have_residual <= '1';
                        end if;
                    end if;
                end if;
            end if;
        end process;

        -------------------------------------------------------------------
        -- Outputs
        -------------------------------------------------------------------
        instr_out     <= raw_instr;
        pc_out        <= pc_reg;
        is_compressed <= is_comp_i when flush = '0' else '0';

    end generate gen_rvc;

end architecture rtl;
