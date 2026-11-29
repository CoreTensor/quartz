-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz Trigger Module
-- VHDL-2008
-- RISC-V Debug Spec v0.13.2: address-match triggers (type=2, mcontrol)
-- Generic: G_TRIGGERS = 0/2/4

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_triggers is
    generic (
        G_TRIGGERS : natural := 0  -- 0, 2, or 4
    );
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;

        -- Debug mode status (for dmode gating)
        debug_mode : in  std_logic;

        -- CSR interface
        tselect_we : in  std_logic;
        tselect_wd : in  word_t;
        tselect_rd : out word_t;

        tdata1_we  : in  std_logic;
        tdata1_wd  : in  word_t;
        tdata1_rd  : out word_t;

        tdata2_we  : in  std_logic;
        tdata2_wd  : in  word_t;
        tdata2_rd  : out word_t;

        tdata3_rd  : out word_t;

        -- Match inputs
        if_pc         : in  word_t;   -- EX stage PC (id_ex.pc)
        ex_mem_addr   : in  word_t;   -- Memory address from EX stage
        ex_mem_load   : in  std_logic;
        ex_mem_store  : in  std_logic;

        -- Match outputs
        trigger_hit        : out std_logic;
        trigger_action_dbg : out std_logic  -- 1 = action is enter debug mode
    );
end entity quartz_triggers;

architecture rtl of quartz_triggers is

begin

    gen_no_triggers : if G_TRIGGERS = 0 generate
        tselect_rd      <= (others => '0');
        tdata1_rd       <= (others => '0');
        tdata2_rd       <= (others => '0');
        tdata3_rd       <= (others => '0');
        trigger_hit     <= '0';
        trigger_action_dbg <= '0';
    end generate;

    gen_triggers : if G_TRIGGERS > 0 generate

        -- tdata1 (mcontrol) fields we store per trigger
        type trig_rec_t is record
            dmode   : std_logic;                       -- bit 27
            hit     : std_logic;                       -- bit 20
            sizelo  : std_logic_vector(1 downto 0);    -- bits 17:16
            action  : std_logic_vector(3 downto 0);    -- bits 15:12
            m       : std_logic;                       -- bit 6
            execute : std_logic;                       -- bit 2
            store   : std_logic;                       -- bit 1
            load    : std_logic;                       -- bit 0
        end record trig_rec_t;

        constant TRIG_ZERO : trig_rec_t := (
            dmode => '0', hit => '0', sizelo => "00",
            action => "0000", m => '0',
            execute => '0', store => '0', load => '0'
        );

        type trig_array_t is array (0 to G_TRIGGERS-1) of trig_rec_t;
        type tdata2_array_t is array (0 to G_TRIGGERS-1) of word_t;

        signal trigs   : trig_array_t := (others => TRIG_ZERO);
        signal tdata2s : tdata2_array_t := (others => (others => '0'));
        signal tselect_reg : natural range 0 to G_TRIGGERS-1 := 0;

        -- Per-trigger match signals
        signal trig_match  : std_logic_vector(G_TRIGGERS-1 downto 0);
        signal trig_is_dbg : std_logic_vector(G_TRIGGERS-1 downto 0);

        -- Build tdata1 word from record
        function build_tdata1(t : trig_rec_t) return word_t is
            variable v : word_t := (others => '0');
        begin
            v(31 downto 28) := "0010";  -- type = 2 (mcontrol)
            v(27)           := t.dmode;
            v(20)           := t.hit;
            v(17 downto 16) := t.sizelo;
            v(15 downto 12) := t.action;
            v(6)            := t.m;
            v(2)            := t.execute;
            v(1)            := t.store;
            v(0)            := t.load;
            return v;
        end function;

    begin

        -----------------------------------------------------------------------
        -- CSR read
        -----------------------------------------------------------------------
        tselect_rd <= std_logic_vector(to_unsigned(tselect_reg, 32));
        tdata1_rd  <= build_tdata1(trigs(tselect_reg));
        tdata2_rd  <= tdata2s(tselect_reg);
        tdata3_rd  <= (others => '0');  -- not implemented

        -----------------------------------------------------------------------
        -- CSR write
        -----------------------------------------------------------------------
        process(clk)
            variable sel : natural range 0 to G_TRIGGERS-1;
            variable act : std_logic_vector(3 downto 0);
        begin
            if rising_edge(clk) then
                if rst = '1' then
                    tselect_reg <= 0;
                    for i in 0 to G_TRIGGERS-1 loop
                        trigs(i)   <= TRIG_ZERO;
                        tdata2s(i) <= (others => '0');
                    end loop;
                else
                    sel := tselect_reg;

                    if tselect_we = '1' then
                        if to_integer(unsigned(tselect_wd)) < G_TRIGGERS then
                            tselect_reg <= to_integer(unsigned(tselect_wd));
                        end if;
                    end if;

                    if tdata1_we = '1' then
                        -- dmode gating: if dmode=1 and not in debug mode, ignore write
                        if trigs(sel).dmode = '0' or debug_mode = '1' then
                            trigs(sel).dmode   <= tdata1_wd(27);
                            trigs(sel).hit     <= tdata1_wd(20);
                            trigs(sel).sizelo  <= tdata1_wd(17 downto 16);
                            -- WARL action: only 0 and 1 supported
                            act := tdata1_wd(15 downto 12);
                            if act = "0000" or act = "0001" then
                                trigs(sel).action <= act;
                            else
                                trigs(sel).action <= "0000";
                            end if;
                            trigs(sel).m       <= tdata1_wd(6);
                            trigs(sel).execute <= tdata1_wd(2);
                            trigs(sel).store   <= tdata1_wd(1);
                            trigs(sel).load    <= tdata1_wd(0);
                        end if;
                    end if;

                    if tdata2_we = '1' then
                        if trigs(sel).dmode = '0' or debug_mode = '1' then
                            tdata2s(sel) <= tdata2_wd;
                        end if;
                    end if;
                end if;
            end if;
        end process;

        -----------------------------------------------------------------------
        -- Match logic (combinational)
        -----------------------------------------------------------------------
        gen_match : for i in 0 to G_TRIGGERS-1 generate
            process(all)
                variable exec_match  : std_logic;
                variable load_match  : std_logic;
                variable store_match : std_logic;
            begin
                exec_match  := '0';
                load_match  := '0';
                store_match := '0';

                -- Execute match: PC comparison
                if trigs(i).execute = '1' and trigs(i).m = '1' then
                    if if_pc = tdata2s(i) then
                        exec_match := '1';
                    end if;
                end if;

                -- Load match: memory address comparison
                if trigs(i).load = '1' and trigs(i).m = '1' and ex_mem_load = '1' then
                    if ex_mem_addr = tdata2s(i) then
                        load_match := '1';
                    end if;
                end if;

                -- Store match: memory address comparison
                if trigs(i).store = '1' and trigs(i).m = '1' and ex_mem_store = '1' then
                    if ex_mem_addr = tdata2s(i) then
                        store_match := '1';
                    end if;
                end if;

                trig_match(i)  <= exec_match or load_match or store_match;
                trig_is_dbg(i) <= '1' when trigs(i).action = "0001" else '0';
            end process;
        end generate;

        -----------------------------------------------------------------------
        -- Output: OR-reduce across all triggers
        -----------------------------------------------------------------------
        process(all)
            variable any_hit : std_logic;
            variable any_dbg : std_logic;
        begin
            any_hit := '0';
            any_dbg := '0';
            for i in 0 to G_TRIGGERS-1 loop
                if trig_match(i) = '1' then
                    any_hit := '1';
                    if trig_is_dbg(i) = '1' then
                        any_dbg := '1';
                    end if;
                end if;
            end loop;
            trigger_hit        <= any_hit;
            trigger_action_dbg <= any_dbg;
        end process;

    end generate;

end architecture rtl;
