-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz CLIC (Core-Local Interrupt Controller)
-- VHDL-2008
-- RISC-V CLIC spec v0.9, M-mode subset.
-- Per-interrupt level/priority, SHV, edge/level trigger, preemption support.
--
-- All interrupt sources are same-clock-domain (no CDC synchronizer needed).
-- Arbiter outputs are combinational for minimal latency (prevents double-trap
-- on mret when interrupt source clears during CLINT comparison pipeline).
--
-- Register Map (15-bit offset from base):
--   0x0000:             cliccfg        R/W (nlbits in [4:1])
--   0x0004:             clicinfo       RO
--   0x1000+4*i+0:       clicintip[i]   R/W byte (bit 0)
--   0x1000+4*i+1:       clicintie[i]   R/W byte (bit 0)
--   0x1000+4*i+2:       clicintattr[i] R/W byte (shv=bit0, trig=bits2:1, mode=bits7:6 hardwired 11)
--   0x1000+4*i+3:       clicintctl[i]  R/W byte (top G_CLICINTCTLBITS writable, rest read-as-1)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.safe_numeric_pkg.all;

entity clic is
    generic (
        G_NUM_INTERRUPTS  : positive := 32;
        G_CLICINTCTLBITS  : natural range 0 to 8 := 4
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;
        irq_sources : in  std_logic_vector(G_NUM_INTERRUPTS-1 downto 0);

        -- Register bus
        addr        : in  std_logic_vector(14 downto 0);
        rdata       : out std_logic_vector(31 downto 0);
        wdata       : in  std_logic_vector(31 downto 0);
        we          : in  std_logic;
        be          : in  std_logic_vector(3 downto 0);
        re          : in  std_logic;

        -- Outputs to CSR/pipeline
        irq_valid   : out std_logic;
        irq_id      : out clic_id_t;
        irq_level   : out clic_level_t;
        irq_shv     : out std_logic;
        irq_wake    : out std_logic;  -- MIE-independent, for WFI wake

        -- Inputs from CSR
        mil_in      : in  clic_level_t;
        thresh_in   : in  clic_level_t;
        mie_in      : in  std_logic
    );
end entity clic;

architecture rtl of clic is

    -- Per-interrupt registers
    signal ip   : std_logic_vector(G_NUM_INTERRUPTS-1 downto 0) := (others => '0');
    signal ie   : std_logic_vector(G_NUM_INTERRUPTS-1 downto 0) := (others => '0');

    -- attr: bit 0 = shv, bits 2:1 = trig (00=level+pos, 01=edge+pos, 10=level+neg, 11=edge+neg)
    -- bits 7:6 = mode (hardwired 11 = M-mode)
    type attr_array_t is array (0 to G_NUM_INTERRUPTS-1) of std_logic_vector(7 downto 0);
    signal attr : attr_array_t := (others => x"C0");  -- mode=11, trig=00, shv=0

    -- ctl: 8-bit, only top G_CLICINTCTLBITS writable, lower bits read-as-1
    type ctl_array_t is array (0 to G_NUM_INTERRUPTS-1) of std_logic_vector(7 downto 0);

    function ctl_init return ctl_array_t is
        variable r : ctl_array_t;
        variable mask : std_logic_vector(7 downto 0);
    begin
        -- Lower (8-G_CLICINTCTLBITS) bits read as 1
        mask := (others => '0');
        if G_CLICINTCTLBITS < 8 then
            for b in 0 to 7 - G_CLICINTCTLBITS loop
                mask(b) := '1';
            end loop;
        end if;
        for i in r'range loop
            r(i) := mask;
        end loop;
        return r;
    end function;

    signal ctl : ctl_array_t := ctl_init;

    -- cliccfg: nlbits in bits [4:1], nmbits hardwired 0
    signal nlbits : natural range 0 to 8 := 0;

    -- Edge detection (samples irq_sources directly, no CDC needed)
    signal irq_prev : std_logic_vector(G_NUM_INTERRUPTS-1 downto 0) := (others => '0');

    -- Effective pending bits for arbiter (combinational)
    -- Level-triggered: follows irq_sources directly (zero latency)
    -- Edge-triggered: uses registered ip (set on edge, cleared by software)
    signal ip_eff : std_logic_vector(G_NUM_INTERRUPTS-1 downto 0);

    ---------------------------------------------------------------------------
    -- Arbiter pipeline stage 1: pre-computed per-interrupt values (registered)
    -- Removes effective_level computation and threshold from critical path
    ---------------------------------------------------------------------------
    type level_array_t is array (0 to G_NUM_INTERRUPTS-1) of unsigned(7 downto 0);
    signal eff_level_r  : level_array_t := (others => (others => '0'));
    signal threshold_r  : unsigned(7 downto 0) := (others => '0');

    ---------------------------------------------------------------------------
    -- Tree arbiter: flattened candidate fields (avoids GHDL synthesis bug
    -- where process with record-array variable + plain signal outputs
    -- corrupts the scalar outputs)
    ---------------------------------------------------------------------------
    -- Each candidate is 23 bits: valid(1) + id(5) + level(8) + pri(8) + shv(1)
    -- Packed as: [22]=valid, [21:17]=id, [16:9]=level, [8:1]=pri, [0]=shv
    constant CAND_W : positive := 23;
    subtype cand_bits_t is std_logic_vector(CAND_W-1 downto 0);
    constant CAND_NONE_BITS : cand_bits_t := (others => '0');

    -- Pick the higher-priority candidate using flattened bit vectors
    function pick_winner(a, b : cand_bits_t) return cand_bits_t is
        variable a_valid : std_logic;
        variable b_valid : std_logic;
        variable a_level : unsigned(7 downto 0);
        variable b_level : unsigned(7 downto 0);
        variable a_pri   : unsigned(7 downto 0);
        variable b_pri   : unsigned(7 downto 0);
        variable a_id    : unsigned(4 downto 0);
        variable b_id    : unsigned(4 downto 0);
    begin
        a_valid := a(22); b_valid := b(22);
        a_id    := unsigned(a(21 downto 17)); b_id    := unsigned(b(21 downto 17));
        a_level := unsigned(a(16 downto 9));  b_level := unsigned(b(16 downto 9));
        a_pri   := unsigned(a(8 downto 1));   b_pri   := unsigned(b(8 downto 1));

        if a_valid = '0' then return b; end if;
        if b_valid = '0' then return a; end if;
        if a_level > b_level then return a; end if;
        if b_level > a_level then return b; end if;
        if a_pri > b_pri then return a; end if;
        if b_pri > a_pri then return b; end if;
        if a_id <= b_id then return a; else return b; end if;
    end function;

    -- Arbiter outputs (combinational tree from stage 1 regs)
    signal best_valid : std_logic := '0';
    signal best_id    : unsigned(4 downto 0) := (others => '0');
    signal best_level : unsigned(7 downto 0) := (others => '0');
    signal best_shv   : std_logic := '0';

    -- Address decode
    signal offset : unsigned(14 downto 0) := (others => '0');

    -- clicinfo constant
    -- [12:0] = num_interrupts, [24:21] = clicintctlbits, [30:25] = version (=0)
    function make_clicinfo return std_logic_vector is
        variable v : std_logic_vector(31 downto 0) := (others => '0');
    begin
        v(12 downto 0) := std_logic_vector(to_unsigned(G_NUM_INTERRUPTS, 13));
        v(24 downto 21) := std_logic_vector(to_unsigned(G_CLICINTCTLBITS, 4));
        return v;
    end function;
    constant CLICINFO_VAL : std_logic_vector(31 downto 0) := make_clicinfo;

    -- Compute effective 8-bit level from ctl and nlbits
    function effective_level(ctl_val : std_logic_vector(7 downto 0);
                             nl : natural range 0 to 8) return unsigned is
        variable lvl : std_logic_vector(7 downto 0);
    begin
        if nl = 0 then
            -- All interrupts at level 255
            return to_unsigned(255, 8);
        else
            -- Top nl bits of ctl are the level, left-justified, rest filled with 1
            lvl := (others => '1');
            for b in 0 to 7 loop
                if b >= 8 - nl then
                    lvl(b) := ctl_val(b);
                end if;
            end loop;
            return unsigned(lvl);
        end if;
    end function;

    -- ctl read-back mask: lower (8-G_CLICINTCTLBITS) bits forced to 1
    function ctl_readback(ctl_val : std_logic_vector(7 downto 0)) return std_logic_vector is
        variable r : std_logic_vector(7 downto 0);
    begin
        r := ctl_val;
        if G_CLICINTCTLBITS < 8 then
            for b in 0 to 7 - G_CLICINTCTLBITS loop
                r(b) := '1';
            end loop;
        end if;
        return r;
    end function;

begin

    offset <= unsigned(addr);

    ---------------------------------------------------------------------------
    -- Effective pending bits (combinational)
    -- Level-triggered: follows irq_sources directly (no registered delay)
    -- Edge-triggered: uses registered ip (set on edge, cleared by software)
    ---------------------------------------------------------------------------
    process(all)
    begin
        for i in 0 to G_NUM_INTERRUPTS-1 loop
            case attr(i)(2 downto 1) is
                when "00" =>
                    ip_eff(i) <= irq_sources(i);        -- level positive
                when "10" =>
                    ip_eff(i) <= not irq_sources(i);    -- level negative
                when others =>
                    ip_eff(i) <= ip(i);                  -- edge: registered
            end case;
        end loop;
    end process;

    ---------------------------------------------------------------------------
    -- Priority arbiter: O(log N) binary tree reduction
    -- Inputs: pre-registered eff_level_r, threshold_r (from stage 1)
    -- Output: combinational best_valid/best_id/best_level/best_shv
    -- Tree depth: ceil(log2(N)) levels of pairwise comparison
    -- Pad to 32 entries; unused slots are CAND_NONE (optimized away)
    --
    -- Uses flattened std_logic_vector candidates (not records) to avoid
    -- GHDL synthesis bug where record-array variables + scalar outputs
    -- corrupt the output signals.
    ---------------------------------------------------------------------------
    process(all)
        constant PAD : positive := 32;
        type cand_array_t is array (0 to PAD-1) of cand_bits_t;
        variable c : cand_array_t;
        variable winner : cand_bits_t;
    begin
        -- Build leaf candidates: qualified = ip_eff AND ie AND (level > threshold)
        -- Note: bounds check MUST be a separate if to avoid out-of-range
        -- array access when G_NUM_INTERRUPTS < 32 (VHDL and is not short-circuit)
        for i in 0 to PAD-1 loop
            if i < G_NUM_INTERRUPTS then
                if ip_eff(i) = '1' and ie(i) = '1'
                   and eff_level_r(i) > threshold_r then
                    c(i) := '1'                                      -- [22] valid
                           & std_logic_vector(to_unsigned(i, 5))     -- [21:17] id
                           & std_logic_vector(eff_level_r(i))        -- [16:9] level
                           & ctl(i)                                  -- [8:1] pri
                           & attr(i)(0);                             -- [0] shv
                else
                    c(i) := CAND_NONE_BITS;
                end if;
            else
                c(i) := CAND_NONE_BITS;
            end if;
        end loop;

        -- Tree reduction: 32→16→8→4→2→1  (5 levels)
        for j in 0 to 15 loop
            c(j) := pick_winner(c(2*j), c(2*j+1));
        end loop;
        for j in 0 to 7 loop
            c(j) := pick_winner(c(2*j), c(2*j+1));
        end loop;
        for j in 0 to 3 loop
            c(j) := pick_winner(c(2*j), c(2*j+1));
        end loop;
        for j in 0 to 1 loop
            c(j) := pick_winner(c(2*j), c(2*j+1));
        end loop;
        c(0) := pick_winner(c(0), c(1));

        -- Extract winner fields
        winner := c(0);
        best_valid <= winner(22);
        best_id    <= unsigned(winner(21 downto 17));
        best_level <= unsigned(winner(16 downto 9));
        best_shv   <= winner(0);
    end process;

    ---------------------------------------------------------------------------
    -- Combinational outputs (zero latency from source change to irq_valid)
    ---------------------------------------------------------------------------
    irq_valid <= best_valid and mie_in;
    irq_id    <= resize(best_id, 12);
    irq_level <= best_level;
    irq_shv   <= best_shv;
    irq_wake  <= best_valid;  -- Not MIE-gated (for WFI wake)

    ---------------------------------------------------------------------------
    -- Main clocked process
    ---------------------------------------------------------------------------
    process(clk)
        variable int_idx   : natural;
        variable byte_off  : natural range 0 to 3;
        variable wr_byte   : std_logic_vector(7 downto 0);
        variable trig_bits : std_logic_vector(1 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                ip       <= (others => '0');
                ie       <= (others => '0');
                attr     <= (others => x"C0");
                ctl      <= ctl_init;
                nlbits   <= 0;
                irq_prev <= (others => '0');
                eff_level_r <= (others => (others => '0'));
                threshold_r <= (others => '0');
            else
                -----------------------------------------------------------
                -- Arbiter stage 1: pre-compute effective levels + threshold
                -- (removes level computation + threshold compare from
                --  critical path of the tree arbiter)
                -----------------------------------------------------------
                for i in 0 to G_NUM_INTERRUPTS-1 loop
                    eff_level_r(i) <= effective_level(ctl(i), nlbits);
                end loop;
                if mil_in >= thresh_in then
                    threshold_r <= mil_in;
                else
                    threshold_r <= thresh_in;
                end if;

                -- Edge detection: capture previous source values
                irq_prev <= irq_sources;

                -----------------------------------------------------------
                -- Pending bit update (edge-triggered only)
                -- Level-triggered ip is handled combinationally via ip_eff
                -----------------------------------------------------------
                for i in 0 to G_NUM_INTERRUPTS-1 loop
                    trig_bits := attr(i)(2 downto 1);
                    case trig_bits is
                        when "01" =>
                            -- Edge-triggered positive: set on rising edge
                            if irq_sources(i) = '1' and irq_prev(i) = '0' then
                                ip(i) <= '1';
                            end if;
                        when "11" =>
                            -- Edge-triggered negative: set on falling edge
                            if irq_sources(i) = '0' and irq_prev(i) = '1' then
                                ip(i) <= '1';
                            end if;
                        when others =>
                            null;  -- level-triggered: ip_eff handles combinationally
                    end case;
                end loop;

                -----------------------------------------------------------
                -- Register writes
                -----------------------------------------------------------
                if we = '1' then
                    if offset = 0 then
                        -- cliccfg: nlbits in [4:1]
                        if be(0) = '1' then
                            int_idx := safe_to_nat(unsigned(wdata(4 downto 1)));
                            -- WARL: clamp to G_CLICINTCTLBITS
                            if int_idx > G_CLICINTCTLBITS then
                                nlbits <= G_CLICINTCTLBITS;
                            else
                                nlbits <= int_idx;
                            end if;
                        end if;
                    elsif offset >= x"1000" then
                        -- Per-interrupt registers: 0x1000 + 4*i + byte_off
                        int_idx  := safe_to_nat(offset - x"1000") / 4;
                        byte_off := safe_to_nat(offset(1 downto 0));

                        if int_idx < G_NUM_INTERRUPTS then
                            -- Determine which byte is being written
                            wr_byte := wdata(byte_off*8+7 downto byte_off*8);

                            case byte_off is
                                when 0 =>
                                    -- clicintip: only bit 0 writable
                                    if be(byte_off) = '1' then
                                        ip(int_idx) <= wr_byte(0);
                                    end if;
                                when 1 =>
                                    -- clicintie: only bit 0 writable
                                    if be(byte_off) = '1' then
                                        ie(int_idx) <= wr_byte(0);
                                    end if;
                                when 2 =>
                                    -- clicintattr: shv=bit0, trig=bits2:1, mode=bits7:6 hardwired
                                    if be(byte_off) = '1' then
                                        attr(int_idx)(0) <= wr_byte(0);            -- shv
                                        attr(int_idx)(2 downto 1) <= wr_byte(2 downto 1);  -- trig
                                        -- bits 7:6 hardwired to 11 (M-mode)
                                    end if;
                                when 3 =>
                                    -- clicintctl: top G_CLICINTCTLBITS writable
                                    if be(byte_off) = '1' then
                                        if G_CLICINTCTLBITS > 0 then
                                            ctl(int_idx)(7 downto 8-G_CLICINTCTLBITS)
                                                <= wr_byte(7 downto 8-G_CLICINTCTLBITS);
                                        end if;
                                        -- Lower bits stay as 1 (read-as-1)
                                    end if;
                            end case;
                        end if;
                    end if;
                end if;

            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Read mux (combinational)
    -- Data placed at byte lane matching addr[1:0] for correct LB/LBU extraction
    ---------------------------------------------------------------------------
    process(all)
        variable rd_idx      : natural;
        variable rd_byte_off : natural range 0 to 3;
        variable rd_byte     : std_logic_vector(7 downto 0);
    begin
        rdata <= (others => '0');

        -- Use addr (std_logic_vector) for comparisons to avoid
        -- NUMERIC_STD metavalue warnings at delta 0
        if addr = "000" & x"000" then
            -- cliccfg (word read, byte 0)
            rdata(4 downto 1) <= std_logic_vector(to_unsigned(nlbits, 4));
        elsif addr = "000" & x"004" then
            -- clicinfo (read-only, word read)
            rdata <= CLICINFO_VAL;
        elsif addr(12) = '1' then
            -- Per-interrupt region: offset >= 0x1000
            rd_idx     := safe_to_nat(unsigned(addr) - x"1000") / 4;
            rd_byte_off := safe_to_nat(unsigned(addr(1 downto 0)));

            if rd_idx < G_NUM_INTERRUPTS then
                -- Build the byte value
                rd_byte := (others => '0');
                case rd_byte_off is
                    when 0 =>
                        rd_byte(0) := ip_eff(rd_idx);
                    when 1 =>
                        rd_byte(0) := ie(rd_idx);
                    when 2 =>
                        rd_byte := attr(rd_idx);
                    when 3 =>
                        rd_byte := ctl_readback(ctl(rd_idx));
                end case;
                -- Place byte at correct lane for CPU byte-lane extraction
                rdata(rd_byte_off*8+7 downto rd_byte_off*8) <= rd_byte;
            end if;
        end if;
    end process;

end architecture rtl;
