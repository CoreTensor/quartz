-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32F Floating-Point Unit
-- VHDL-2008
-- IEEE 754 single-precision FPU with flush-to-zero subnormals
-- Supports FADD/FSUB/FMUL/FDIV/FSQRT/FMA, sign-inject, min/max,
-- compare, classify, and int<->float conversions.
-- DSP inference: single signed(25) x signed(25) for mantissa multiply.
-- Canonical NaN = 0x7FC00000.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;
use work.safe_numeric_pkg.all;

entity quartz_fpu is
    port (
        clk     : in  std_logic;
        rst     : in  std_logic;
        start   : in  std_logic;
        op      : in  fpu_op_t;
        a       : in  word_t;                         -- rs1 (IEEE 754 single)
        b       : in  word_t;                         -- rs2
        c       : in  word_t;                         -- rs3 (for FMA only)
        rm      : in  std_logic_vector(2 downto 0);   -- rounding mode
        result  : out word_t;
        flags   : out std_logic_vector(4 downto 0);   -- NV(4) DZ(3) OF(2) UF(1) NX(0)
        busy    : out std_logic;
        consume : in  std_logic
    );
end entity quartz_fpu;

architecture rtl of quartz_fpu is

    -- Rounding mode constants
    constant RM_RNE : std_logic_vector(2 downto 0) := "000";
    constant RM_RTZ : std_logic_vector(2 downto 0) := "001";
    constant RM_RDN : std_logic_vector(2 downto 0) := "010";
    constant RM_RUP : std_logic_vector(2 downto 0) := "011";
    constant RM_RMM : std_logic_vector(2 downto 0) := "100";

    -- Flag bit positions
    constant FLAG_NV : natural := 4;
    constant FLAG_DZ : natural := 3;
    constant FLAG_OF : natural := 2;
    constant FLAG_UF : natural := 1;
    constant FLAG_NX : natural := 0;

    -- IEEE 754 special constants
    constant CANONICAL_NAN : word_t := x"7FC00000";
    constant POS_INF       : word_t := x"7F800000";
    constant NEG_INF       : word_t := x"FF800000";
    constant POS_ZERO      : word_t := x"00000000";
    constant NEG_ZERO      : word_t := x"80000000";

    -- Bias for single precision
    constant BIAS : integer := 127;

    -- FSM states
    type state_t is (
        IDLE,
        -- Add/Sub path
        ADD_ALIGN, ADD_ADD, ADD_NORM, ADD_ROUND,
        -- Mul path
        MUL_NORM, MUL_ROUND,
        -- Div path
        DIV_ITER, DIV_NORM, DIV_ROUND,
        -- Sqrt path
        SQRT_ITER, SQRT_NORM, SQRT_ROUND,
        -- FMA path
        FMA_ADD, FMA_NORM, FMA_ROUND,
        -- Done
        DONE
    );
    signal state : state_t := IDLE;

    -- Operation register
    signal op_reg : fpu_op_t := FPU_NOP;
    signal rm_reg : std_logic_vector(2 downto 0) := "000";

    -- Unpacked floating-point fields
    signal a_sign : std_logic := '0';
    signal a_exp  : signed(9 downto 0) := (others => '0');  -- extended exponent
    signal a_man  : unsigned(23 downto 0) := (others => '0');  -- 1.mantissa (24 bits)
    signal a_zero : std_logic := '0';
    signal a_inf  : std_logic := '0';
    signal a_nan  : std_logic := '0';
    signal a_snan : std_logic := '0';

    signal b_sign : std_logic := '0';
    signal b_exp  : signed(9 downto 0) := (others => '0');
    signal b_man  : unsigned(23 downto 0) := (others => '0');
    signal b_zero : std_logic := '0';
    signal b_inf  : std_logic := '0';
    signal b_nan  : std_logic := '0';
    signal b_snan : std_logic := '0';

    signal c_sign : std_logic := '0';
    signal c_exp  : signed(9 downto 0) := (others => '0');
    signal c_man  : unsigned(23 downto 0) := (others => '0');
    signal c_zero : std_logic := '0';
    signal c_inf  : std_logic := '0';
    signal c_nan  : std_logic := '0';
    signal c_snan : std_logic := '0';

    -- Result registers
    signal res_sign : std_logic := '0';
    signal res_exp  : signed(9 downto 0) := (others => '0');
    signal res_man  : unsigned(47 downto 0) := (others => '0');  -- wide for FMA
    signal res_flags : std_logic_vector(4 downto 0) := (others => '0');
    signal result_reg : word_t := (others => '0');

    -- Add/sub working registers
    signal add_man_a : unsigned(26 downto 0) := (others => '0');  -- 1.man + guard + round + sticky
    signal add_man_b : unsigned(26 downto 0) := (others => '0');
    signal add_man_r : unsigned(27 downto 0) := (others => '0');  -- +1 bit for carry

    -- Multiply DSP: signed(25) x signed(25) = signed(49)
    signal mul_a_ext : signed(24 downto 0) := (others => '0');
    signal mul_b_ext : signed(24 downto 0) := (others => '0');
    signal mul_prod  : signed(49 downto 0) := (others => '0');

    -- Division working registers
    signal div_rem   : unsigned(24 downto 0) := (others => '0');
    signal div_quot  : unsigned(24 downto 0) := (others => '0');
    signal div_dvsr  : unsigned(23 downto 0) := (others => '0');
    signal div_count : unsigned(4 downto 0) := (others => '0');

    -- Square root working registers
    signal sqrt_rem   : unsigned(27 downto 0) := (others => '0');
    signal sqrt_root  : unsigned(24 downto 0) := (others => '0');
    signal sqrt_bit   : unsigned(25 downto 0) := (others => '0');
    signal sqrt_man_in : unsigned(25 downto 0) := (others => '0');
    signal sqrt_count : unsigned(4 downto 0) := (others => '0');

    -- FMA working register
    signal fma_prod_sign : std_logic := '0';

    -- Shift amount for alignment
    signal shift_amt : signed(9 downto 0) := (others => '0');

    -- Helper: unpack IEEE 754 single to sign, exponent, mantissa, flags
    procedure unpack_fp(
        val      : in  word_t;
        s        : out std_logic;
        exp_out  : out signed(9 downto 0);
        man_out  : out unsigned(23 downto 0);
        is_zero  : out std_logic;
        is_inf   : out std_logic;
        is_nan   : out std_logic;
        is_snan  : out std_logic
    ) is
        variable raw_exp : unsigned(7 downto 0);
        variable raw_man : unsigned(22 downto 0);
    begin
        s := val(31);
        raw_exp := unsigned(val(30 downto 23));
        raw_man := unsigned(val(22 downto 0));

        if raw_exp = x"00" then
            -- Zero or subnormal; flush subnormals to zero
            exp_out := to_signed(0, 10);
            man_out := (others => '0');
            is_zero := '1';
            is_inf  := '0';
            is_nan  := '0';
            is_snan := '0';
        elsif raw_exp = x"FF" then
            exp_out := to_signed(255 - BIAS, 10);
            if raw_man = 0 then
                -- Infinity
                man_out := (others => '0');
                is_zero := '0';
                is_inf  := '1';
                is_nan  := '0';
                is_snan := '0';
            else
                -- NaN
                man_out := '1' & raw_man;
                is_zero := '0';
                is_inf  := '0';
                is_nan  := '1';
                -- Signaling NaN: bit 22 = 0
                if raw_man(22) = '0' then
                    is_snan := '1';
                else
                    is_snan := '0';
                end if;
            end if;
        else
            -- Normal number
            exp_out := resize(signed('0' & std_logic_vector(raw_exp)), 10) - to_signed(BIAS, 10);
            man_out := '1' & raw_man;  -- implicit leading 1
            is_zero := '0';
            is_inf  := '0';
            is_nan  := '0';
            is_snan := '0';
        end if;
    end procedure;

    -- Helper: pack sign, exponent, mantissa (already rounded, 23-bit fraction) to IEEE 754
    function pack_fp(
        s   : std_logic;
        exp_val : signed(9 downto 0);
        man_val : unsigned(22 downto 0)
    ) return word_t is
        variable biased_exp : signed(9 downto 0);
    begin
        biased_exp := exp_val + to_signed(BIAS, 10);
        return s & std_logic_vector(biased_exp(7 downto 0)) & std_logic_vector(man_val);
    end function;

    -- Helper: round the 27-bit add result (24 + guard + round + sticky) and pack
    -- Returns (packed_word, flags)
    procedure round_and_pack(
        sign_in  : in  std_logic;
        exp_in   : in  signed(9 downto 0);
        man_in   : in  unsigned(25 downto 0);  -- 24 integer bits + guard + round (sticky separate)
        sticky   : in  std_logic;
        rm_in    : in  std_logic_vector(2 downto 0);
        flags_in : in  std_logic_vector(4 downto 0);
        res_out  : out word_t;
        flags_out: out std_logic_vector(4 downto 0)
    ) is
        variable guard_bit  : std_logic;
        variable round_bit  : std_logic;
        variable sticky_bit : std_logic;
        variable frac       : unsigned(22 downto 0);
        variable round_up   : std_logic;
        variable man_round  : unsigned(24 downto 0);
        variable exp_adj    : signed(9 downto 0);
        variable fl         : std_logic_vector(4 downto 0);
    begin
        fl := flags_in;
        exp_adj := exp_in;

        -- Extract guard, round, sticky
        guard_bit  := man_in(1);
        round_bit  := man_in(0);
        sticky_bit := sticky;

        -- Determine rounding
        round_up := '0';
        case rm_in is
            when RM_RNE =>
                -- Round to nearest, ties to even
                if guard_bit = '1' then
                    if round_bit = '1' or sticky_bit = '1' then
                        round_up := '1';
                    elsif man_in(2) = '1' then
                        -- Tie: round to even (round up if LSB of result is odd)
                        round_up := '1';
                    end if;
                end if;
            when RM_RTZ =>
                round_up := '0';
            when RM_RDN =>
                if sign_in = '1' and (guard_bit = '1' or round_bit = '1' or sticky_bit = '1') then
                    round_up := '1';
                end if;
            when RM_RUP =>
                if sign_in = '0' and (guard_bit = '1' or round_bit = '1' or sticky_bit = '1') then
                    round_up := '1';
                end if;
            when RM_RMM =>
                -- Round to nearest, ties to max magnitude
                if guard_bit = '1' then
                    round_up := '1';
                end if;
            when others =>
                round_up := '0';
        end case;

        -- Apply rounding to mantissa bits [25:2]
        man_round := ('0' & man_in(25 downto 2)) + (x"000000" & round_up);

        -- Check for rounding overflow
        if man_round(24) = '1' then
            man_round := '0' & man_round(24 downto 1);
            exp_adj := exp_adj + 1;
        end if;

        frac := man_round(22 downto 0);

        -- Inexact flag
        if guard_bit = '1' or round_bit = '1' or sticky_bit = '1' then
            fl(FLAG_NX) := '1';
        end if;

        -- Overflow check
        if exp_adj > to_signed(127, 10) then
            fl(FLAG_OF) := '1';
            fl(FLAG_NX) := '1';
            -- Return signed infinity
            res_out := sign_in & "11111111" & "00000000000000000000000";
            flags_out := fl;
            return;
        end if;

        -- Underflow check (exponent < -126 after rounding means subnormal -> flush to zero)
        if exp_adj < to_signed(-126, 10) then
            fl(FLAG_UF) := '1';
            fl(FLAG_NX) := '1';
            -- Flush to zero
            res_out := sign_in & "00000000" & "00000000000000000000000";
            flags_out := fl;
            return;
        end if;

        res_out := pack_fp(sign_in, exp_adj, frac);
        flags_out := fl;
    end procedure;

    -- Helper: count leading zeros in a 48-bit value, return 0..48
    function clz48(val : unsigned(47 downto 0)) return unsigned is
        variable cnt : unsigned(5 downto 0);
    begin
        cnt := (others => '0');
        for i in 47 downto 0 loop
            if val(i) = '1' then
                return to_unsigned(47 - i, 6);
            end if;
        end loop;
        return to_unsigned(48, 6);
    end function;

    -- Helper: count leading zeros in a 28-bit value, return 0..28
    function clz28(val : unsigned(27 downto 0)) return unsigned is
        variable cnt : unsigned(4 downto 0);
    begin
        for i in 27 downto 0 loop
            if val(i) = '1' then
                return to_unsigned(27 - i, 5);
            end if;
        end loop;
        return to_unsigned(28, 5);
    end function;

    -- Signals for combinational DSP multiply
    signal dsp_mul_result : signed(49 downto 0);

begin

    -- DSP inference: combinational multiply from registered operands
    dsp_mul_result <= mul_a_ext * mul_b_ext;

    -- Busy signal: same pattern as div.vhd
    busy <= '1' when state /= IDLE and state /= DONE else
            start when state = IDLE else '0';

    -- Result output
    result <= result_reg when state = DONE else (others => '0');
    flags  <= res_flags when state = DONE else (others => '0');

    -- Main FSM
    process(clk)
        -- Local variables for IDLE combinational logic
        variable v_a_sign, v_b_sign, v_c_sign : std_logic;
        variable v_a_exp, v_b_exp, v_c_exp : signed(9 downto 0);
        variable v_a_man, v_b_man, v_c_man : unsigned(23 downto 0);
        variable v_a_zero, v_a_inf, v_a_nan, v_a_snan : std_logic;
        variable v_b_zero, v_b_inf, v_b_nan, v_b_snan : std_logic;
        variable v_c_zero, v_c_inf, v_c_nan, v_c_snan : std_logic;
        variable v_flags  : std_logic_vector(4 downto 0);
        variable v_result : word_t;

        -- Variables for add alignment
        variable exp_diff    : signed(9 downto 0);
        variable shift_right_amt : natural;
        variable aligned_man : unsigned(26 downto 0);
        variable sticky_v   : std_logic;

        -- Variables for normalization
        variable lz_count   : unsigned(5 downto 0);
        variable lz_count28 : unsigned(4 downto 0);
        variable norm_man   : unsigned(47 downto 0);
        variable norm_exp   : signed(9 downto 0);

        -- Variables for add result
        variable sum_man    : unsigned(27 downto 0);
        variable sub_man    : unsigned(27 downto 0);
        variable eff_sub    : std_logic;
        variable add_sticky : std_logic;

        -- Variables for rounding
        variable round_man26 : unsigned(25 downto 0);

        -- Division iteration
        variable div_trial : unsigned(24 downto 0);

        -- Square root iteration
        variable sqrt_trial : unsigned(27 downto 0);

        -- FMA variables
        variable fma_add_man_a : unsigned(47 downto 0);
        variable fma_add_man_b : unsigned(47 downto 0);
        variable fma_sum       : unsigned(48 downto 0);
        variable fma_eff_sub   : std_logic;
        variable fma_exp_diff  : signed(9 downto 0);
        variable fma_shift_amt : natural;
        variable fma_sticky    : std_logic;
        variable fma_prod_man  : unsigned(47 downto 0);
        variable fma_prod_exp  : signed(9 downto 0);

        -- FCVT variables
        variable int_val     : signed(31 downto 0);
        variable uint_val    : unsigned(31 downto 0);
        variable conv_exp    : signed(9 downto 0);
        variable conv_man    : unsigned(23 downto 0);
        variable conv_sign   : std_logic;
        variable abs_int     : unsigned(31 downto 0);
        variable shift_needed : integer;
        variable cvt_round_man : unsigned(25 downto 0);
        variable cvt_sticky    : std_logic;
        variable cvt_guard_v   : std_logic;
        variable cvt_rest_v    : std_logic;

        -- Classification result
        variable class_result : word_t;

        -- Helper for overflow saturation
        variable sat_val : signed(32 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state      <= IDLE;
                op_reg     <= FPU_NOP;
                rm_reg     <= "000";
                res_sign   <= '0';
                res_exp    <= (others => '0');
                res_man    <= (others => '0');
                res_flags  <= (others => '0');
                result_reg <= (others => '0');
                a_sign <= '0'; a_exp <= (others => '0'); a_man <= (others => '0');
                a_zero <= '0'; a_inf <= '0'; a_nan <= '0'; a_snan <= '0';
                b_sign <= '0'; b_exp <= (others => '0'); b_man <= (others => '0');
                b_zero <= '0'; b_inf <= '0'; b_nan <= '0'; b_snan <= '0';
                c_sign <= '0'; c_exp <= (others => '0'); c_man <= (others => '0');
                c_zero <= '0'; c_inf <= '0'; c_nan <= '0'; c_snan <= '0';
                add_man_a  <= (others => '0');
                add_man_b  <= (others => '0');
                add_man_r  <= (others => '0');
                mul_a_ext  <= (others => '0');
                mul_b_ext  <= (others => '0');
                div_rem    <= (others => '0');
                div_quot   <= (others => '0');
                div_dvsr   <= (others => '0');
                div_count  <= (others => '0');
                sqrt_rem   <= (others => '0');
                sqrt_root  <= (others => '0');
                sqrt_bit   <= (others => '0');
                sqrt_man_in <= (others => '0');
                sqrt_count <= (others => '0');
                fma_prod_sign <= '0';
                shift_amt  <= (others => '0');
            else
                case state is

                when IDLE =>
                    if start = '1' then
                        -- Unpack all three operands
                        unpack_fp(a, v_a_sign, v_a_exp, v_a_man, v_a_zero, v_a_inf, v_a_nan, v_a_snan);
                        unpack_fp(b, v_b_sign, v_b_exp, v_b_man, v_b_zero, v_b_inf, v_b_nan, v_b_snan);
                        unpack_fp(c, v_c_sign, v_c_exp, v_c_man, v_c_zero, v_c_inf, v_c_nan, v_c_snan);

                        -- Register unpacked values
                        a_sign <= v_a_sign; a_exp <= v_a_exp; a_man <= v_a_man;
                        a_zero <= v_a_zero; a_inf <= v_a_inf; a_nan <= v_a_nan; a_snan <= v_a_snan;
                        b_sign <= v_b_sign; b_exp <= v_b_exp; b_man <= v_b_man;
                        b_zero <= v_b_zero; b_inf <= v_b_inf; b_nan <= v_b_nan; b_snan <= v_b_snan;
                        c_sign <= v_c_sign; c_exp <= v_c_exp; c_man <= v_c_man;
                        c_zero <= v_c_zero; c_inf <= v_c_inf; c_nan <= v_c_nan; c_snan <= v_c_snan;

                        op_reg <= op;
                        rm_reg <= rm;
                        v_flags := (others => '0');

                        -- Check for signaling NaN on any input used
                        if v_a_snan = '1' or v_b_snan = '1' then
                            v_flags(FLAG_NV) := '1';
                        end if;

                        case op is
                        -- =============================================================
                        -- FADD / FSUB
                        -- =============================================================
                        when FPU_ADD | FPU_SUB =>
                            -- For SUB, flip sign of b
                            if op = FPU_SUB then
                                v_b_sign := not v_b_sign;
                            end if;
                            b_sign <= v_b_sign;

                            -- NaN propagation
                            if v_a_nan = '1' or v_b_nan = '1' then
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            -- inf + inf or inf - inf
                            elsif v_a_inf = '1' and v_b_inf = '1' then
                                if v_a_sign = v_b_sign then
                                    result_reg <= v_a_sign & POS_INF(30 downto 0);
                                    res_flags <= v_flags;
                                else
                                    -- inf - inf = NaN
                                    v_flags(FLAG_NV) := '1';
                                    result_reg <= CANONICAL_NAN;
                                    res_flags <= v_flags;
                                end if;
                                state <= DONE;
                            elsif v_a_inf = '1' then
                                result_reg <= v_a_sign & POS_INF(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_b_inf = '1' then
                                result_reg <= v_b_sign & POS_INF(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_zero = '1' and v_b_zero = '1' then
                                -- 0 + 0
                                if v_a_sign = '1' and v_b_sign = '1' then
                                    result_reg <= NEG_ZERO;
                                elsif rm = RM_RDN then
                                    -- -0 when rounding down
                                    if v_a_sign = '1' or v_b_sign = '1' then
                                        result_reg <= NEG_ZERO;
                                    else
                                        result_reg <= POS_ZERO;
                                    end if;
                                else
                                    result_reg <= POS_ZERO;
                                end if;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_zero = '1' then
                                result_reg <= v_b_sign & b(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_b_zero = '1' then
                                result_reg <= a;
                                res_flags <= v_flags;
                                state <= DONE;
                            else
                                -- Normal add/sub: go to alignment phase
                                res_flags <= v_flags;
                                state <= ADD_ALIGN;
                            end if;

                        -- =============================================================
                        -- FMUL
                        -- =============================================================
                        when FPU_MUL =>
                            -- NaN
                            if v_a_nan = '1' or v_b_nan = '1' then
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            -- inf * 0 = NaN
                            elsif (v_a_inf = '1' and v_b_zero = '1') or
                                  (v_a_zero = '1' and v_b_inf = '1') then
                                v_flags(FLAG_NV) := '1';
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            -- inf * x or x * inf
                            elsif v_a_inf = '1' or v_b_inf = '1' then
                                result_reg <= (v_a_sign xor v_b_sign) & POS_INF(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            -- zero
                            elsif v_a_zero = '1' or v_b_zero = '1' then
                                result_reg <= (v_a_sign xor v_b_sign) & POS_ZERO(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            else
                                -- Normal multiply: register operands for DSP
                                res_sign <= v_a_sign xor v_b_sign;
                                res_exp  <= v_a_exp + v_b_exp;
                                mul_a_ext <= signed('0' & std_logic_vector(v_a_man));
                                mul_b_ext <= signed('0' & std_logic_vector(v_b_man));
                                res_flags <= v_flags;
                                state <= MUL_NORM;
                            end if;

                        -- =============================================================
                        -- FDIV
                        -- =============================================================
                        when FPU_DIV =>
                            if v_a_nan = '1' or v_b_nan = '1' then
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_inf = '1' and v_b_inf = '1' then
                                v_flags(FLAG_NV) := '1';
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_inf = '1' then
                                result_reg <= (v_a_sign xor v_b_sign) & POS_INF(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_b_zero = '1' then
                                if v_a_zero = '1' then
                                    -- 0/0 = NaN
                                    v_flags(FLAG_NV) := '1';
                                    result_reg <= CANONICAL_NAN;
                                else
                                    -- x/0 = inf
                                    v_flags(FLAG_DZ) := '1';
                                    result_reg <= (v_a_sign xor v_b_sign) & POS_INF(30 downto 0);
                                end if;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_zero = '1' then
                                result_reg <= (v_a_sign xor v_b_sign) & POS_ZERO(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_b_inf = '1' then
                                -- x / inf = 0
                                result_reg <= (v_a_sign xor v_b_sign) & POS_ZERO(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            else
                                -- Normal division: restoring, 25 iterations for 25-bit quotient
                                -- p_rem starts with dividend, compare-then-shift each cycle
                                res_sign <= v_a_sign xor v_b_sign;
                                res_exp  <= v_a_exp - v_b_exp;
                                div_rem  <= '0' & v_a_man;  -- partial remainder = dividend
                                div_dvsr <= v_b_man;
                                div_quot <= (others => '0');
                                div_count <= to_unsigned(24, 5);
                                res_flags <= v_flags;
                                state <= DIV_ITER;
                            end if;

                        -- =============================================================
                        -- FSQRT
                        -- =============================================================
                        when FPU_SQRT =>
                            -- Only a input
                            if v_a_nan = '1' then
                                result_reg <= CANONICAL_NAN;
                                if v_a_snan = '1' then
                                    v_flags(FLAG_NV) := '1';
                                end if;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_inf = '1' and v_a_sign = '0' then
                                result_reg <= POS_INF;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_zero = '1' then
                                result_reg <= v_a_sign & POS_ZERO(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_sign = '1' then
                                -- sqrt(negative) = NaN
                                v_flags(FLAG_NV) := '1';
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            else
                                -- Normal sqrt using digit-by-digit restoring algorithm
                                -- Consumes 2 radicand bits per iteration, produces 1 root bit
                                -- 25 iterations for 25-bit result (24 + 1 rounding)
                                -- Radicand stored in res_man(47 downto 0), consumed MSB-first
                                res_sign <= '0';
                                res_flags <= v_flags;
                                sqrt_rem  <= (others => '0');
                                sqrt_root <= (others => '0');
                                sqrt_count <= to_unsigned(24, 5);

                                -- Pack radicand into res_man[47:0], MSB-aligned
                                -- Even exp: radicand = 01.m22m21...m0 (pad with zeros)
                                -- Odd exp:  radicand = 1.m22m21...m0_0 (shifted left by 1)
                                -- We need 50 bits (25 iterations * 2 bits) but only have 48
                                -- 25th pair would be zero-padded anyway
                                if v_a_exp(0) = '1' then
                                    -- Odd: mantissa * 2 => "1 m22...m0 0" = 25 bits
                                    -- Pair as: (1,m22), (m21,m20), ..., pad zeros
                                    res_man <= v_a_man(22 downto 0) & '0' & x"000000";
                                    -- First 2 bits fed in will be (1, m22) from IDLE->first SQRT_ITER
                                    -- We handle the leading "1" pair specially:
                                    -- pre-feed first pair into sqrt_rem
                                    sqrt_rem <= (others => '0');
                                    sqrt_rem(1) <= '1';
                                    sqrt_rem(0) <= v_a_man(22);
                                    res_man <= v_a_man(21 downto 0) & '0' & '0' & x"000000";
                                    res_exp <= shift_right(v_a_exp - 1, 1);
                                else
                                    -- Even: mantissa = "01 m22...m0" (leading 0,1)
                                    -- First pair (0,1)
                                    sqrt_rem <= (others => '0');
                                    sqrt_rem(1) <= '0';
                                    sqrt_rem(0) <= '1';
                                    res_man <= v_a_man(22 downto 0) & '0' & x"000000";
                                    res_exp <= shift_right(v_a_exp, 1);
                                end if;
                                state <= SQRT_ITER;
                            end if;

                        -- =============================================================
                        -- FMA variants
                        -- =============================================================
                        when FPU_FMADD | FPU_FMSUB | FPU_FNMADD | FPU_FNMSUB =>
                            -- FMADD:  +(a*b) + c
                            -- FMSUB:  +(a*b) - c
                            -- FNMADD: -(a*b) + c  (note: RISC-V FNMADD = -(a*b)-c)
                            -- FNMSUB: -(a*b) - c  (note: RISC-V FNMSUB = -(a*b)+c)
                            -- Actually per RISC-V spec:
                            -- FMADD:  rs1*rs2 + rs3
                            -- FMSUB:  rs1*rs2 - rs3
                            -- FNMSUB: -(rs1*rs2) + rs3
                            -- FNMADD: -(rs1*rs2) - rs3

                            -- Handle sign adjustments
                            if op = FPU_FMSUB then
                                v_c_sign := not v_c_sign;
                            elsif op = FPU_FNMSUB then
                                v_a_sign := not v_a_sign;
                            elsif op = FPU_FNMADD then
                                v_a_sign := not v_a_sign;
                                v_c_sign := not v_c_sign;
                            end if;
                            a_sign <= v_a_sign;
                            c_sign <= v_c_sign;

                            -- Check for sNaN on rs3 too
                            if v_c_snan = '1' then
                                v_flags(FLAG_NV) := '1';
                            end if;

                            -- NaN propagation
                            if v_a_nan = '1' or v_b_nan = '1' or v_c_nan = '1' then
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            -- inf*0 or 0*inf is NaN
                            elsif (v_a_inf = '1' and v_b_zero = '1') or
                                  (v_a_zero = '1' and v_b_inf = '1') then
                                v_flags(FLAG_NV) := '1';
                                result_reg <= CANONICAL_NAN;
                                res_flags <= v_flags;
                                state <= DONE;
                            -- Product is inf, addend is inf of opposite sign
                            elsif (v_a_inf = '1' or v_b_inf = '1') and v_c_inf = '1' then
                                if (v_a_sign xor v_b_sign) /= v_c_sign then
                                    v_flags(FLAG_NV) := '1';
                                    result_reg <= CANONICAL_NAN;
                                else
                                    result_reg <= v_c_sign & POS_INF(30 downto 0);
                                end if;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_inf = '1' or v_b_inf = '1' then
                                result_reg <= (v_a_sign xor v_b_sign) & POS_INF(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_c_inf = '1' then
                                result_reg <= v_c_sign & POS_INF(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif (v_a_zero = '1' or v_b_zero = '1') and v_c_zero = '1' then
                                -- 0*x + 0
                                if (v_a_sign xor v_b_sign) = v_c_sign then
                                    result_reg <= v_c_sign & POS_ZERO(30 downto 0);
                                elsif rm = RM_RDN then
                                    result_reg <= NEG_ZERO;
                                else
                                    result_reg <= POS_ZERO;
                                end if;
                                res_flags <= v_flags;
                                state <= DONE;
                            elsif v_a_zero = '1' or v_b_zero = '1' then
                                -- 0*x + c = c
                                result_reg <= v_c_sign & c(30 downto 0);
                                res_flags <= v_flags;
                                state <= DONE;
                            else
                                -- Normal FMA: first multiply a*b
                                -- Store raw sum of exponents in res_exp; FMA_ADD adjusts
                                res_flags <= v_flags;
                                fma_prod_sign <= v_a_sign xor v_b_sign;
                                res_exp  <= v_a_exp + v_b_exp;
                                mul_a_ext <= signed('0' & std_logic_vector(v_a_man));
                                mul_b_ext <= signed('0' & std_logic_vector(v_b_man));
                                state <= FMA_ADD;
                            end if;

                        -- =============================================================
                        -- Sign injection
                        -- =============================================================
                        when FPU_SGNJ =>
                            result_reg <= b(31) & a(30 downto 0);
                            res_flags <= (others => '0');
                            state <= DONE;

                        when FPU_SGNJN =>
                            result_reg <= (not b(31)) & a(30 downto 0);
                            res_flags <= (others => '0');
                            state <= DONE;

                        when FPU_SGNJX =>
                            result_reg <= (a(31) xor b(31)) & a(30 downto 0);
                            res_flags <= (others => '0');
                            state <= DONE;

                        -- =============================================================
                        -- FMIN / FMAX
                        -- =============================================================
                        when FPU_MIN | FPU_MAX =>
                            v_flags := (others => '0');
                            if v_a_snan = '1' or v_b_snan = '1' then
                                v_flags(FLAG_NV) := '1';
                            end if;
                            -- If both NaN, return canonical NaN
                            if v_a_nan = '1' and v_b_nan = '1' then
                                result_reg <= CANONICAL_NAN;
                            elsif v_a_nan = '1' then
                                result_reg <= b;
                            elsif v_b_nan = '1' then
                                result_reg <= a;
                            else
                                -- Compare magnitudes; -0 < +0
                                if v_a_sign = '1' and v_b_sign = '0' then
                                    -- a is negative, b is positive
                                    if op = FPU_MIN then
                                        result_reg <= a;
                                    else
                                        result_reg <= b;
                                    end if;
                                elsif v_a_sign = '0' and v_b_sign = '1' then
                                    if op = FPU_MIN then
                                        result_reg <= b;
                                    else
                                        result_reg <= a;
                                    end if;
                                else
                                    -- Same sign: compare magnitude
                                    if v_a_sign = '0' then
                                        -- Positive: smaller magnitude is min
                                        if unsigned(a(30 downto 0)) <= unsigned(b(30 downto 0)) then
                                            if op = FPU_MIN then
                                                result_reg <= a;
                                            else
                                                result_reg <= b;
                                            end if;
                                        else
                                            if op = FPU_MIN then
                                                result_reg <= b;
                                            else
                                                result_reg <= a;
                                            end if;
                                        end if;
                                    else
                                        -- Negative: larger magnitude is min (more negative)
                                        if unsigned(a(30 downto 0)) >= unsigned(b(30 downto 0)) then
                                            if op = FPU_MIN then
                                                result_reg <= a;
                                            else
                                                result_reg <= b;
                                            end if;
                                        else
                                            if op = FPU_MIN then
                                                result_reg <= b;
                                            else
                                                result_reg <= a;
                                            end if;
                                        end if;
                                    end if;
                                end if;
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        -- =============================================================
                        -- Compare: FEQ, FLT, FLE (result is integer 0/1)
                        -- =============================================================
                        when FPU_EQ =>
                            v_flags := (others => '0');
                            if v_a_snan = '1' or v_b_snan = '1' then
                                v_flags(FLAG_NV) := '1';
                            end if;
                            if v_a_nan = '1' or v_b_nan = '1' then
                                result_reg <= (others => '0');
                            elsif v_a_zero = '1' and v_b_zero = '1' then
                                result_reg <= x"00000001";
                            elsif a = b then
                                result_reg <= x"00000001";
                            else
                                result_reg <= (others => '0');
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        when FPU_LT =>
                            v_flags := (others => '0');
                            if v_a_nan = '1' or v_b_nan = '1' then
                                v_flags(FLAG_NV) := '1';
                                result_reg <= (others => '0');
                            elsif v_a_zero = '1' and v_b_zero = '1' then
                                result_reg <= (others => '0');  -- -0 is not < +0
                            elsif v_a_sign = '1' and v_b_sign = '0' then
                                -- Negative < positive (unless both zero, handled above)
                                if v_a_zero = '1' and v_b_zero = '1' then
                                    result_reg <= (others => '0');
                                else
                                    result_reg <= x"00000001";
                                end if;
                            elsif v_a_sign = '0' and v_b_sign = '1' then
                                result_reg <= (others => '0');
                            elsif v_a_sign = '0' then
                                -- Both positive
                                if unsigned(a(30 downto 0)) < unsigned(b(30 downto 0)) then
                                    result_reg <= x"00000001";
                                else
                                    result_reg <= (others => '0');
                                end if;
                            else
                                -- Both negative: larger magnitude is less
                                if unsigned(a(30 downto 0)) > unsigned(b(30 downto 0)) then
                                    result_reg <= x"00000001";
                                else
                                    result_reg <= (others => '0');
                                end if;
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        when FPU_LE =>
                            v_flags := (others => '0');
                            if v_a_nan = '1' or v_b_nan = '1' then
                                v_flags(FLAG_NV) := '1';
                                result_reg <= (others => '0');
                            elsif v_a_zero = '1' and v_b_zero = '1' then
                                result_reg <= x"00000001";  -- -0 <= +0
                            elsif v_a_sign = '1' and v_b_sign = '0' then
                                result_reg <= x"00000001";
                            elsif v_a_sign = '0' and v_b_sign = '1' then
                                result_reg <= (others => '0');
                            elsif v_a_sign = '0' then
                                if unsigned(a(30 downto 0)) <= unsigned(b(30 downto 0)) then
                                    result_reg <= x"00000001";
                                else
                                    result_reg <= (others => '0');
                                end if;
                            else
                                if unsigned(a(30 downto 0)) >= unsigned(b(30 downto 0)) then
                                    result_reg <= x"00000001";
                                else
                                    result_reg <= (others => '0');
                                end if;
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        -- =============================================================
                        -- FCLASS
                        -- =============================================================
                        when FPU_CLASS =>
                            class_result := (others => '0');
                            -- NaN/inf: use unpacked flags (exp=0xFF detection correct)
                            -- Zero/subnormal: use raw a bits (unpack flushes subnormals)
                            if v_a_nan = '1' and v_a_snan = '1' then
                                class_result(8) := '1';  -- sNaN
                            elsif v_a_nan = '1' then
                                class_result(9) := '1';  -- qNaN
                            elsif a(31) = '1' and v_a_inf = '1' then
                                class_result(0) := '1';  -- -inf
                            elsif a(31) = '0' and v_a_inf = '1' then
                                class_result(7) := '1';  -- +inf
                            elsif unsigned(a(30 downto 23)) = 0 and unsigned(a(22 downto 0)) /= 0 then
                                if a(31) = '1' then
                                    class_result(2) := '1';  -- -subnormal
                                else
                                    class_result(5) := '1';  -- +subnormal
                                end if;
                            elsif unsigned(a(30 downto 23)) = 0 then
                                if a(31) = '1' then
                                    class_result(3) := '1';  -- -0
                                else
                                    class_result(4) := '1';  -- +0
                                end if;
                            elsif a(31) = '1' then
                                class_result(1) := '1';  -- -normal
                            else
                                class_result(6) := '1';  -- +normal
                            end if;
                            result_reg <= class_result;
                            res_flags <= (others => '0');
                            state <= DONE;

                        -- =============================================================
                        -- FCVT.W.S (float -> signed int)
                        -- =============================================================
                        when FPU_CVT_W_S =>
                            v_flags := (others => '0');
                            if v_a_nan = '1' then
                                v_flags(FLAG_NV) := '1';
                                result_reg <= x"7FFFFFFF";  -- NaN -> INT_MAX
                            elsif v_a_inf = '1' then
                                v_flags(FLAG_NV) := '1';
                                if v_a_sign = '1' then
                                    result_reg <= x"80000000";
                                else
                                    result_reg <= x"7FFFFFFF";
                                end if;
                            elsif v_a_zero = '1' then
                                result_reg <= (others => '0');
                            else
                                -- Normal conversion
                                -- Mantissa is 1.fraction with exponent v_a_exp
                                -- Integer value = mantissa * 2^(exp-23)
                                conv_exp := v_a_exp;
                                if conv_exp > to_signed(30, 10) then
                                    -- Overflow
                                    v_flags(FLAG_NV) := '1';
                                    if v_a_sign = '1' then
                                        result_reg <= x"80000000";
                                    else
                                        result_reg <= x"7FFFFFFF";
                                    end if;
                                elsif conv_exp < to_signed(-1, 10) then
                                    -- |value| < 0.5 rounds to 0 in RTZ
                                    -- For rounding modes, check if there's fraction
                                    v_flags(FLAG_NX) := '1';
                                    -- Apply rounding
                                    if rm = RM_RDN and v_a_sign = '1' then
                                        result_reg <= x"FFFFFFFF";  -- -1
                                    elsif rm = RM_RUP and v_a_sign = '0' then
                                        -- Check if value > 0
                                        if conv_exp = to_signed(-1, 10) then
                                            result_reg <= x"00000001";
                                        else
                                            result_reg <= (others => '0');
                                        end if;
                                    elsif (rm = RM_RNE or rm = RM_RMM) and conv_exp = to_signed(-1, 10) then
                                        -- 0.5 <= |value| < 1.0
                                        if v_a_sign = '1' then
                                            result_reg <= x"FFFFFFFF";
                                        else
                                            result_reg <= x"00000001";
                                        end if;
                                    else
                                        result_reg <= (others => '0');
                                    end if;
                                else
                                    -- Compute integer from mantissa shifted by exponent
                                    shift_needed := safe_to_nat(unsigned(conv_exp));
                                    if shift_needed >= 23 then
                                        uint_val := resize(v_a_man, 32) sll (shift_needed - 23);
                                        cvt_sticky := '0';
                                    else
                                        uint_val := resize(shift_right(v_a_man, 23 - shift_needed), 32);
                                        -- Check for inexact (truncated bits)
                                        cvt_sticky := '0';
                                        if shift_needed < 23 then
                                            for i in 0 to 22 loop
                                                if i < 23 - shift_needed then
                                                    if v_a_man(i) = '1' then
                                                        cvt_sticky := '1';
                                                    end if;
                                                end if;
                                            end loop;
                                        end if;
                                    end if;

                                    -- Apply rounding for integer conversion
                                    -- Separate guard bit (MSB of fraction) from rest
                                    if shift_needed < 23 then
                                        -- Guard bit is the first truncated bit
                                        cvt_guard_v := v_a_man(22 - shift_needed);
                                        -- Rest sticky: all fraction bits below guard
                                        cvt_rest_v := '0';
                                        for i in 0 to 21 loop
                                            if i < 22 - shift_needed then
                                                if v_a_man(i) = '1' then
                                                    cvt_rest_v := '1';
                                                end if;
                                            end if;
                                        end loop;
                                    else
                                        cvt_guard_v := '0';
                                        cvt_rest_v := '0';
                                    end if;

                                    if cvt_guard_v = '1' or cvt_rest_v = '1' then
                                        v_flags(FLAG_NX) := '1';
                                        if rm = RM_RUP and v_a_sign = '0' then
                                            uint_val := uint_val + 1;
                                        elsif rm = RM_RDN and v_a_sign = '1' then
                                            uint_val := uint_val + 1;
                                        elsif rm = RM_RMM and cvt_guard_v = '1' then
                                            -- Tie to max magnitude: round up if guard=1
                                            uint_val := uint_val + 1;
                                        elsif rm = RM_RNE and cvt_guard_v = '1' then
                                            -- Tie to even: round up if above half, or exact half and odd
                                            if cvt_rest_v = '1' or uint_val(0) = '1' then
                                                uint_val := uint_val + 1;
                                            end if;
                                        end if;
                                    end if;

                                    -- Apply sign
                                    if v_a_sign = '1' then
                                        int_val := -signed(uint_val);
                                        -- Check for overflow
                                        if uint_val > x"80000000" then
                                            v_flags(FLAG_NV) := '1';
                                            result_reg <= x"80000000";
                                        else
                                            result_reg <= std_logic_vector(int_val);
                                        end if;
                                    else
                                        if uint_val(31) = '1' then
                                            v_flags(FLAG_NV) := '1';
                                            result_reg <= x"7FFFFFFF";
                                        else
                                            result_reg <= std_logic_vector(uint_val);
                                        end if;
                                    end if;
                                end if;
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        -- =============================================================
                        -- FCVT.WU.S (float -> unsigned int)
                        -- =============================================================
                        when FPU_CVT_WU_S =>
                            v_flags := (others => '0');
                            if v_a_nan = '1' then
                                v_flags(FLAG_NV) := '1';
                                result_reg <= x"FFFFFFFF";  -- NaN -> UINT_MAX
                            elsif v_a_inf = '1' then
                                v_flags(FLAG_NV) := '1';
                                if v_a_sign = '1' then
                                    result_reg <= (others => '0');
                                else
                                    result_reg <= x"FFFFFFFF";
                                end if;
                            elsif v_a_zero = '1' then
                                result_reg <= (others => '0');
                            elsif v_a_sign = '1' then
                                -- Negative number -> 0 for unsigned
                                -- Check if rounds to 0
                                v_flags(FLAG_NV) := '1';
                                result_reg <= (others => '0');
                            else
                                conv_exp := v_a_exp;
                                if conv_exp > to_signed(31, 10) then
                                    v_flags(FLAG_NV) := '1';
                                    result_reg <= x"FFFFFFFF";
                                elsif conv_exp < to_signed(0, 10) then
                                    v_flags(FLAG_NX) := '1';
                                    result_reg <= (others => '0');
                                else
                                    shift_needed := safe_to_nat(unsigned(conv_exp));
                                    if shift_needed >= 23 then
                                        uint_val := resize(v_a_man, 32) sll (shift_needed - 23);
                                        cvt_sticky := '0';
                                    else
                                        uint_val := resize(shift_right(v_a_man, 23 - shift_needed), 32);
                                        cvt_sticky := '0';
                                        for i in 0 to 22 loop
                                            if i < 23 - shift_needed then
                                                if v_a_man(i) = '1' then
                                                    cvt_sticky := '1';
                                                end if;
                                            end if;
                                        end loop;
                                    end if;
                                    if cvt_sticky = '1' then
                                        v_flags(FLAG_NX) := '1';
                                    end if;
                                    result_reg <= std_logic_vector(uint_val);
                                end if;
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        -- =============================================================
                        -- FCVT.S.W (signed int -> float)
                        -- =============================================================
                        when FPU_CVT_S_W =>
                            v_flags := (others => '0');
                            int_val := signed(a);
                            if int_val = 0 then
                                result_reg <= POS_ZERO;
                            else
                                if int_val < 0 then
                                    conv_sign := '1';
                                    abs_int := unsigned(-int_val);
                                else
                                    conv_sign := '0';
                                    abs_int := unsigned(int_val);
                                end if;
                                -- Find leading 1 position
                                shift_needed := 0;
                                for i in 31 downto 0 loop
                                    if abs_int(i) = '1' then
                                        shift_needed := i;
                                        exit;
                                    end if;
                                end loop;
                                conv_exp := to_signed(shift_needed, 10);
                                -- Shift mantissa so leading 1 is at bit 23
                                if shift_needed >= 25 then
                                    -- Need to right-shift and round
                                    -- shift right by (shift_needed - 25) to get 26 bits with leading 1 at bit 25
                                    cvt_round_man := resize(shift_right(abs_int, shift_needed - 25)(25 downto 0), 26);
                                    cvt_sticky := '0';
                                    for i in 0 to 30 loop
                                        if i < shift_needed - 25 then
                                            if abs_int(i) = '1' then
                                                cvt_sticky := '1';
                                            end if;
                                        end if;
                                    end loop;
                                    round_and_pack(conv_sign, conv_exp, cvt_round_man, cvt_sticky, rm, v_flags, v_result, v_flags);
                                    result_reg <= v_result;
                                elsif shift_needed = 24 then
                                    cvt_round_man := abs_int(24 downto 0) & '0';
                                    round_and_pack(conv_sign, conv_exp, cvt_round_man, '0', rm, v_flags, v_result, v_flags);
                                    result_reg <= v_result;
                                elsif shift_needed = 23 then
                                    result_reg <= pack_fp(conv_sign, conv_exp, abs_int(22 downto 0));
                                else
                                    -- Synthesis-safe: shift leading-1 to bit 23, resize drops it
                                    result_reg <= pack_fp(conv_sign, conv_exp,
                                        resize(shift_left(abs_int, 23 - shift_needed), 23));
                                end if;
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        -- =============================================================
                        -- FCVT.S.WU (unsigned int -> float)
                        -- =============================================================
                        when FPU_CVT_S_WU =>
                            v_flags := (others => '0');
                            uint_val := unsigned(a);
                            if uint_val = 0 then
                                result_reg <= POS_ZERO;
                            else
                                conv_sign := '0';
                                abs_int := uint_val;
                                shift_needed := 0;
                                for i in 31 downto 0 loop
                                    if abs_int(i) = '1' then
                                        shift_needed := i;
                                        exit;
                                    end if;
                                end loop;
                                conv_exp := to_signed(shift_needed, 10);
                                if shift_needed >= 25 then
                                    -- Enough bits for full 26-bit round_and_pack input
                                    -- shift right by (shift_needed - 25) to get 26 bits with leading 1 at bit 25
                                    cvt_round_man := resize(shift_right(abs_int, shift_needed - 25)(25 downto 0), 26);
                                    cvt_sticky := '0';
                                    for i in 0 to 30 loop
                                        if i < shift_needed - 25 then
                                            if abs_int(i) = '1' then
                                                cvt_sticky := '1';
                                            end if;
                                        end if;
                                    end loop;
                                    round_and_pack(conv_sign, conv_exp, cvt_round_man, cvt_sticky, rm, v_flags, v_result, v_flags);
                                    result_reg <= v_result;
                                elsif shift_needed = 24 then
                                    -- 25 significant bits; need guard bit (0) + no round/sticky
                                    cvt_round_man := abs_int(24 downto 0) & '0';
                                    round_and_pack(conv_sign, conv_exp, cvt_round_man, '0', rm, v_flags, v_result, v_flags);
                                    result_reg <= v_result;
                                elsif shift_needed = 23 then
                                    result_reg <= pack_fp(conv_sign, conv_exp, abs_int(22 downto 0));
                                else
                                    -- Synthesis-safe: shift leading-1 to bit 23, resize drops it
                                    result_reg <= pack_fp(conv_sign, conv_exp,
                                        resize(shift_left(abs_int, 23 - shift_needed), 23));
                                end if;
                            end if;
                            res_flags <= v_flags;
                            state <= DONE;

                        -- =============================================================
                        -- FMV.X.W (float bits -> int reg)
                        -- =============================================================
                        when FPU_MV_X_W =>
                            result_reg <= a;
                            res_flags <= (others => '0');
                            state <= DONE;

                        -- =============================================================
                        -- FMV.W.X (int bits -> float reg)
                        -- =============================================================
                        when FPU_MV_W_X =>
                            result_reg <= a;
                            res_flags <= (others => '0');
                            state <= DONE;

                        when others =>
                            null;

                        end case;
                    end if;  -- start='1'

                -- =============================================================
                -- ADD/SUB path: align mantissas
                -- =============================================================
                when ADD_ALIGN =>
                    -- Determine effective operation and align mantissas
                    if a_exp >= b_exp then
                        res_exp  <= a_exp;
                        res_sign <= a_sign;
                        exp_diff := a_exp - b_exp;
                        -- A mantissa: 1.man << 3 (guard, round, sticky positions)
                        add_man_a <= a_man & "000";
                        -- B mantissa: shift right by exp_diff
                        if exp_diff > to_signed(26, 10) then
                            add_man_b <= (others => '0');
                            add_man_b(0) <= '1';  -- sticky
                        else
                            shift_right_amt := safe_to_nat(unsigned(exp_diff));
                            aligned_man := shift_right(b_man & "000", shift_right_amt);
                            -- Compute sticky from shifted-out bits of b_man & "000"
                            -- Lower 3 bits are "000" so only check b_man bits
                            sticky_v := '0';
                            if shift_right_amt > 3 then
                                for i in 0 to 23 loop
                                    if i < shift_right_amt - 3 then
                                        if b_man(i) = '1' then
                                            sticky_v := '1';
                                        end if;
                                    end if;
                                end loop;
                            end if;
                            add_man_b <= aligned_man(26 downto 1) & (aligned_man(0) or sticky_v);
                        end if;
                    else
                        res_exp  <= b_exp;
                        res_sign <= b_sign;
                        exp_diff := b_exp - a_exp;
                        add_man_b <= b_man & "000";
                        if exp_diff > to_signed(26, 10) then
                            add_man_a <= (others => '0');
                            add_man_a(0) <= '1';
                        else
                            shift_right_amt := safe_to_nat(unsigned(exp_diff));
                            aligned_man := shift_right(a_man & "000", shift_right_amt);
                            sticky_v := '0';
                            if shift_right_amt > 3 then
                                for i in 0 to 23 loop
                                    if i < shift_right_amt - 3 then
                                        if a_man(i) = '1' then
                                            sticky_v := '1';
                                        end if;
                                    end if;
                                end loop;
                            end if;
                            add_man_a <= aligned_man(26 downto 1) & (aligned_man(0) or sticky_v);
                        end if;
                    end if;
                    state <= ADD_ADD;

                -- =============================================================
                -- ADD/SUB path: perform addition/subtraction
                -- =============================================================
                when ADD_ADD =>
                    eff_sub := a_sign xor b_sign;
                    if eff_sub = '0' then
                        -- Effective addition
                        add_man_r <= ('0' & add_man_a) + ('0' & add_man_b);
                    else
                        -- Effective subtraction
                        if add_man_a >= add_man_b then
                            add_man_r <= ('0' & add_man_a) - ('0' & add_man_b);
                            -- res_sign already set to larger operand's sign
                        else
                            add_man_r <= ('0' & add_man_b) - ('0' & add_man_a);
                            -- Need to flip sign
                            res_sign <= not res_sign;
                        end if;
                    end if;
                    state <= ADD_NORM;

                -- =============================================================
                -- ADD path: normalize
                -- =============================================================
                when ADD_NORM =>
                    if add_man_r = 0 then
                        -- Result is zero
                        if rm_reg = RM_RDN then
                            result_reg <= NEG_ZERO;
                        else
                            result_reg <= POS_ZERO;
                        end if;
                        state <= DONE;
                    elsif add_man_r(27) = '1' then
                        -- Carry out: shift right by 1
                        -- Sticky absorbs bit 0
                        add_man_r <= '0' & add_man_r(27 downto 2) & (add_man_r(1) or add_man_r(0));
                        res_exp <= res_exp + 1;
                        state <= ADD_ROUND;
                    else
                        -- Count leading zeros and shift left
                        lz_count28 := clz28(add_man_r);
                        if lz_count28 > 1 then
                            -- Need to shift left (lz_count28 - 1) because bit 26 should be the leading 1
                            -- But bit 26 is the implicit 1 position in our 27-bit format
                            -- Leading 1 should be at bit 26 (24 mantissa bits in positions [26:3])
                            add_man_r <= shift_left(add_man_r, safe_to_nat(lz_count28) - 1);
                            res_exp <= res_exp - resize(signed('0' & std_logic_vector(lz_count28)), 10) + 1;
                        end if;
                        state <= ADD_ROUND;
                    end if;

                -- =============================================================
                -- ADD path: round and pack
                -- =============================================================
                when ADD_ROUND =>
                    -- add_man_r[27] should be 0, [26] is implicit 1
                    -- Extract [26:1] as mantissa with guard/round, [0] is sticky
                    round_and_pack(
                        res_sign, res_exp,
                        add_man_r(26 downto 1),
                        add_man_r(0),
                        rm_reg, res_flags,
                        v_result, v_flags
                    );
                    result_reg <= v_result;
                    res_flags  <= v_flags;
                    state <= DONE;

                -- =============================================================
                -- MUL path: normalize (DSP result available)
                -- =============================================================
                when MUL_NORM =>
                    -- dsp_mul_result is 50 bits, product of 24-bit mantissas
                    -- Product is in bits [47:0] (unsigned since we zero-extended)
                    -- Result is 1x.fraction (48 bits) if [47]=1, or 0.1fraction if [47]=0
                    res_man <= unsigned(dsp_mul_result(47 downto 0));
                    if dsp_mul_result(47) = '1' then
                        -- Already normalized (1.xxx...): exponent += 1
                        res_exp <= res_exp + 1;
                    else
                        -- Shift left by 1
                        res_man <= unsigned(dsp_mul_result(46 downto 0)) & '0';
                    end if;
                    state <= MUL_ROUND;

                -- =============================================================
                -- MUL path: round and pack
                -- =============================================================
                when MUL_ROUND =>
                    -- res_man[47] is implicit 1
                    -- We need bits [46:24] as 23-bit fraction
                    -- Bits [23] = guard, [22] = round, [21:0] = sticky
                    sticky_v := '0';
                    for i in 0 to 21 loop
                        if res_man(i) = '1' then
                            sticky_v := '1';
                        end if;
                    end loop;
                    round_and_pack(
                        res_sign, res_exp,
                        res_man(47 downto 24) & res_man(23 downto 22),
                        sticky_v,
                        rm_reg, res_flags,
                        v_result, v_flags
                    );
                    result_reg <= v_result;
                    res_flags  <= v_flags;
                    state <= DONE;

                -- =============================================================
                -- DIV path: restoring division iteration
                -- =============================================================
                when DIV_ITER =>
                    -- FP mantissa restoring division:
                    -- 1) Compare: if p_rem >= divisor, subtract and set quotient bit
                    -- 2) Shift remainder left by 1
                    if div_rem >= ('0' & div_dvsr) then
                        -- Subtract, shift quotient bit in, then shift remainder left
                        div_rem  <= (div_rem - ('0' & div_dvsr)) sll 1;
                        div_quot <= div_quot(23 downto 0) & '1';
                    else
                        -- Just shift remainder left, quotient bit = 0
                        div_rem  <= div_rem sll 1;
                        div_quot <= div_quot(23 downto 0) & '0';
                    end if;

                    if div_count = 0 then
                        state <= DIV_NORM;
                    else
                        div_count <= div_count - 1;
                    end if;

                -- =============================================================
                -- DIV path: normalize
                -- =============================================================
                when DIV_NORM =>
                    -- div_quot has 25 bits of quotient
                    -- Normalize: if bit 24 is 1, we're done; otherwise shift left
                    if div_quot(24) = '1' then
                        -- Quotient is 1.xxxx (24 fractional bits)
                        res_man(47 downto 23) <= div_quot;
                        res_man(22 downto 0) <= (others => '0');
                        -- Sticky from remainder
                        if div_rem /= 0 then
                            res_man(0) <= '1';
                        end if;
                    else
                        -- Shift left by 1
                        res_man(47 downto 23) <= div_quot(23 downto 0) & '0';
                        res_man(22 downto 0) <= (others => '0');
                        if div_rem /= 0 then
                            res_man(0) <= '1';
                        end if;
                        res_exp <= res_exp - 1;
                    end if;
                    state <= DIV_ROUND;

                -- =============================================================
                -- DIV path: round and pack
                -- =============================================================
                when DIV_ROUND =>
                    -- res_man[47] is leading 1
                    sticky_v := '0';
                    for i in 0 to 21 loop
                        if res_man(i) = '1' then
                            sticky_v := '1';
                        end if;
                    end loop;
                    round_and_pack(
                        res_sign, res_exp,
                        res_man(47 downto 24) & res_man(23 downto 22),
                        sticky_v,
                        rm_reg, res_flags,
                        v_result, v_flags
                    );
                    result_reg <= v_result;
                    res_flags  <= v_flags;
                    state <= DONE;

                -- =============================================================
                -- SQRT path: digit-by-digit (non-restoring)
                -- =============================================================
                when SQRT_ITER =>
                    -- Digit-by-digit restoring square root
                    -- sqrt_rem has partial remainder with current 2 radicand bits in [1:0]
                    -- Compare with (sqrt_root & '1')
                    -- After compare: shift left by 2, bring in next 2 radicand bits from res_man

                    -- Compare with (4*P + 1) where P is partial root
                    if sqrt_rem >= ('0' & sqrt_root & "01") then
                        sqrt_trial := sqrt_rem - ('0' & sqrt_root & "01");
                        sqrt_root  <= sqrt_root(23 downto 0) & '1';
                    else
                        sqrt_trial := sqrt_rem;
                        sqrt_root  <= sqrt_root(23 downto 0) & '0';
                    end if;

                    -- Shift remainder left by 2 and bring in next radicand pair from res_man[47:46]
                    sqrt_rem <= sqrt_trial(25 downto 0) & res_man(47 downto 46);

                    -- Shift radicand left by 2 (consume 2 bits)
                    res_man  <= res_man(45 downto 0) & "00";

                    if sqrt_count = 0 then
                        state <= SQRT_NORM;
                    else
                        sqrt_count <= sqrt_count - 1;
                    end if;

                -- =============================================================
                -- SQRT path: normalize
                -- =============================================================
                when SQRT_NORM =>
                    -- sqrt_root has the result
                    if sqrt_root(24) = '1' then
                        res_man(47 downto 23) <= sqrt_root;
                    else
                        res_man(47 downto 23) <= sqrt_root(23 downto 0) & '0';
                    end if;
                    res_man(22 downto 0) <= (others => '0');
                    if sqrt_rem /= 0 then
                        res_man(0) <= '1';
                    end if;
                    state <= SQRT_ROUND;

                -- =============================================================
                -- SQRT path: round and pack
                -- =============================================================
                when SQRT_ROUND =>
                    sticky_v := '0';
                    for i in 0 to 21 loop
                        if res_man(i) = '1' then
                            sticky_v := '1';
                        end if;
                    end loop;
                    round_and_pack(
                        res_sign, res_exp,
                        res_man(47 downto 24) & res_man(23 downto 22),
                        sticky_v,
                        rm_reg, res_flags,
                        v_result, v_flags
                    );
                    result_reg <= v_result;
                    res_flags  <= v_flags;
                    state <= DONE;

                -- =============================================================
                -- FMA path: add product to addend
                -- =============================================================
                when FMA_ADD =>
                    -- DSP multiply result is available (combinational from registered operands)
                    -- Use variables for immediate computation (signals would delay 1 cycle)
                    if dsp_mul_result(47) = '1' then
                        fma_prod_man := unsigned(dsp_mul_result(47 downto 0));
                        fma_prod_exp := res_exp + 1;
                    else
                        fma_prod_man := unsigned(dsp_mul_result(46 downto 0)) & '0';
                        fma_prod_exp := res_exp;
                    end if;

                    -- Now add product (48-bit) to addend c (24-bit, needs alignment)
                    fma_add_man_b := c_man & x"000000";
                    fma_exp_diff := fma_prod_exp - c_exp;

                    if c_zero = '1' then
                        -- No addend, result is just the product
                        res_man  <= fma_prod_man;
                        res_exp  <= fma_prod_exp;
                        res_sign <= fma_prod_sign;
                        state <= FMA_NORM;
                    else
                        fma_eff_sub := fma_prod_sign xor c_sign;

                        if fma_exp_diff >= to_signed(0, 10) then
                            -- Product exponent >= addend exponent
                            res_exp <= fma_prod_exp;
                            fma_add_man_a := fma_prod_man;
                            if fma_exp_diff > to_signed(47, 10) then
                                fma_add_man_b := (0 => '1', others => '0');
                            else
                                fma_shift_amt := safe_to_nat(unsigned(fma_exp_diff));
                                fma_sticky := '0';
                                if fma_shift_amt > 24 then
                                    for i in 0 to 23 loop
                                        if i < fma_shift_amt - 24 then
                                            if c_man(i) = '1' then
                                                fma_sticky := '1';
                                            end if;
                                        end if;
                                    end loop;
                                end if;
                                fma_add_man_b := shift_right(c_man & x"000000", fma_shift_amt);
                                fma_add_man_b(0) := fma_add_man_b(0) or fma_sticky;
                            end if;

                            if fma_eff_sub = '0' then
                                fma_sum := ('0' & fma_add_man_a) + ('0' & fma_add_man_b);
                                res_sign <= fma_prod_sign;
                            else
                                if fma_add_man_a >= fma_add_man_b then
                                    fma_sum := ('0' & fma_add_man_a) - ('0' & fma_add_man_b);
                                    res_sign <= fma_prod_sign;
                                else
                                    fma_sum := ('0' & fma_add_man_b) - ('0' & fma_add_man_a);
                                    res_sign <= c_sign;
                                end if;
                            end if;
                        else
                            -- Addend exponent > product exponent
                            res_exp <= c_exp;
                            fma_add_man_a := c_man & x"000000";
                            fma_exp_diff := c_exp - fma_prod_exp;
                            if fma_exp_diff > to_signed(47, 10) then
                                fma_add_man_b := (0 => '1', others => '0');
                            else
                                fma_shift_amt := safe_to_nat(unsigned(fma_exp_diff));
                                fma_sticky := '0';
                                for i in 0 to 47 loop
                                    if i < fma_shift_amt then
                                        if fma_prod_man(i) = '1' then
                                            fma_sticky := '1';
                                        end if;
                                    end if;
                                end loop;
                                fma_add_man_b := shift_right(fma_prod_man, fma_shift_amt);
                                fma_add_man_b(0) := fma_add_man_b(0) or fma_sticky;
                            end if;

                            if fma_eff_sub = '0' then
                                fma_sum := ('0' & fma_add_man_a) + ('0' & fma_add_man_b);
                                res_sign <= c_sign;
                            else
                                if fma_add_man_a >= fma_add_man_b then
                                    fma_sum := ('0' & fma_add_man_a) - ('0' & fma_add_man_b);
                                    res_sign <= c_sign;
                                else
                                    fma_sum := ('0' & fma_add_man_b) - ('0' & fma_add_man_a);
                                    res_sign <= fma_prod_sign;
                                end if;
                            end if;
                        end if;

                        -- Handle carry
                        if fma_sum(48) = '1' then
                            res_man <= fma_sum(48 downto 1);
                            res_exp <= res_exp + 1;
                        else
                            res_man <= fma_sum(47 downto 0);
                        end if;
                        state <= FMA_NORM;
                    end if;

                -- =============================================================
                -- FMA path: normalize
                -- =============================================================
                when FMA_NORM =>
                    if res_man = 0 then
                        if rm_reg = RM_RDN then
                            result_reg <= NEG_ZERO;
                        else
                            result_reg <= POS_ZERO;
                        end if;
                        state <= DONE;
                    else
                        lz_count := clz48(res_man);
                        if lz_count > 0 then
                            res_man <= shift_left(res_man, safe_to_nat(lz_count));
                            res_exp <= res_exp - resize(signed('0' & std_logic_vector(lz_count)), 10);
                        end if;
                        state <= FMA_ROUND;
                    end if;

                -- =============================================================
                -- FMA path: round and pack
                -- =============================================================
                when FMA_ROUND =>
                    -- res_man[47] is leading 1
                    sticky_v := '0';
                    for i in 0 to 21 loop
                        if res_man(i) = '1' then
                            sticky_v := '1';
                        end if;
                    end loop;
                    round_and_pack(
                        res_sign, res_exp,
                        res_man(47 downto 24) & res_man(23 downto 22),
                        sticky_v,
                        rm_reg, res_flags,
                        v_result, v_flags
                    );
                    result_reg <= v_result;
                    res_flags  <= v_flags;
                    state <= DONE;

                -- =============================================================
                -- DONE: hold result until consumer accepts
                -- =============================================================
                when DONE =>
                    if consume = '1' then
                        state <= IDLE;
                    end if;

                end case;
            end if;
        end if;
    end process;

end architecture rtl;
