-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32F Floating-Point Unit Testbench
-- VHDL-2008
-- Comprehensive unit test with ~170 test vectors covering all FPU operations
-- including OF/UF flags, subnormal flush-to-zero, and all 5 rounding modes

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_fpu is
end entity tb_fpu;

architecture sim of tb_fpu is

    constant CLK_PERIOD : time := 10 ns;

    signal clk     : std_logic := '0';
    signal rst     : std_logic := '1';
    signal start   : std_logic := '0';
    signal op      : fpu_op_t := FPU_NOP;
    signal a       : word_t := (others => '0');
    signal b       : word_t := (others => '0');
    signal c       : word_t := (others => '0');
    signal rm_sig  : std_logic_vector(2 downto 0) := "000";
    signal result  : word_t;
    signal flags   : std_logic_vector(4 downto 0);
    signal busy    : std_logic;
    signal consume : std_logic := '1';

    -- IEEE 754 single-precision constants
    constant FP_POS_ZERO : word_t := x"00000000";  --  0.0
    constant FP_NEG_ZERO : word_t := x"80000000";  -- -0.0
    constant FP_ONE      : word_t := x"3F800000";  --  1.0
    constant FP_TWO      : word_t := x"40000000";  --  2.0
    constant FP_THREE    : word_t := x"40400000";  --  3.0
    constant FP_FOUR     : word_t := x"40800000";  --  4.0
    constant FP_SIX      : word_t := x"40C00000";  --  6.0
    constant FP_SEVEN    : word_t := x"40E00000";  --  7.0
    constant FP_HALF     : word_t := x"3F000000";  --  0.5
    constant FP_ONEHALF  : word_t := x"3FC00000";  --  1.5
    constant FP_NEG_ONE  : word_t := x"BF800000";  -- -1.0
    constant FP_NEG_HALF : word_t := x"BFC00000";  -- -1.5
    constant FP_POS_INF  : word_t := x"7F800000";  -- +inf
    constant FP_NEG_INF  : word_t := x"FF800000";  -- -inf
    constant FP_QNAN     : word_t := x"7FC00000";  -- canonical qNaN
    constant FP_SNAN     : word_t := x"7F800001";  -- signaling NaN
    constant FP_NEG_TWO  : word_t := x"C0000000";  -- -2.0
    constant FP_FIVE     : word_t := x"40A00000";  --  5.0
    constant FP_NINE     : word_t := x"41100000";  --  9.0
    constant FP_TEN      : word_t := x"41200000";  -- 10.0
    constant FP_QUARTER  : word_t := x"3E800000";  --  0.25
    constant FP_TWOHALF  : word_t := x"40200000";  --  2.5
    constant FP_THREEHALF: word_t := x"40600000";  --  3.5
    constant FP_FLT_MAX  : word_t := x"7F7FFFFF";  --  FLT_MAX (~3.4e38)
    constant FP_NEG_FLT_MAX : word_t := x"FF7FFFFF";  -- -FLT_MAX
    constant FP_MIN_NORM : word_t := x"00800000";  --  FLT_MIN (smallest normal)
    constant FP_TINY     : word_t := x"1C800000";  --  2^(-70)
    constant FP_NEG_TINY : word_t := x"9C800000";  -- -2^(-70)
    constant FP_EPS24    : word_t := x"33800000";  --  2^(-24)
    constant FP_NEG_EPS24: word_t := x"B3800000";  -- -2^(-24)
    constant FP_POS_SUBN : word_t := x"00000001";  -- smallest +subnormal
    constant FP_NEG_SUBN : word_t := x"80000001";  -- smallest -subnormal
    constant FP_LRG_SUBN : word_t := x"007FFFFF";  -- largest +subnormal

    -- Rounding modes
    constant RM_RNE : std_logic_vector(2 downto 0) := "000";
    constant RM_RTZ : std_logic_vector(2 downto 0) := "001";
    constant RM_RDN : std_logic_vector(2 downto 0) := "010";
    constant RM_RUP : std_logic_vector(2 downto 0) := "011";
    constant RM_RMM : std_logic_vector(2 downto 0) := "100";

    -- Flag bit positions
    constant FLAG_NV : natural := 4;
    constant FLAG_DZ : natural := 3;
    constant FLAG_NX : natural := 0;

    -- Check procedure: drives inputs, waits for completion, asserts result and flags
    procedure check_fpu(
        signal clk_s     : in  std_logic;
        signal start_s   : out std_logic;
        signal op_s      : out fpu_op_t;
        signal a_s       : out word_t;
        signal b_s       : out word_t;
        signal c_s       : out word_t;
        signal rm_s      : out std_logic_vector(2 downto 0);
        signal result_s  : in  word_t;
        signal flags_s   : in  std_logic_vector(4 downto 0);
        signal busy_s    : in  std_logic;
        test_op       : fpu_op_t;
        test_a        : std_logic_vector(31 downto 0);
        test_b        : std_logic_vector(31 downto 0);
        test_c        : std_logic_vector(31 downto 0);
        test_rm       : std_logic_vector(2 downto 0);
        exp_result    : std_logic_vector(31 downto 0);
        exp_flags     : std_logic_vector(4 downto 0);
        msg           : string
    ) is
    begin
        a_s <= test_a;
        b_s <= test_b;
        c_s <= test_c;
        op_s <= test_op;
        rm_s <= test_rm;
        start_s <= '1';
        wait until rising_edge(clk_s);
        start_s <= '0';
        -- Wait for busy to drop (DONE state)
        wait for 1 ns;
        while busy_s = '1' loop
            wait until rising_edge(clk_s);
            wait for 1 ns;
        end loop;
        -- Result is valid
        assert result_s = exp_result
            report "FAIL result: " & msg & ": expected 0x" & to_hstring(exp_result) &
                   " got 0x" & to_hstring(result_s)
            severity failure;
        assert flags_s = exp_flags
            report "FAIL flags: " & msg & ": expected " & to_hstring("000" & exp_flags) &
                   " got " & to_hstring("000" & flags_s)
            severity failure;
        -- Wait for DONE->IDLE transition
        wait until rising_edge(clk_s);
    end procedure;

    -- Simplified check for ops that don't use c input (pass zero)
    procedure check_fpu2(
        signal clk_s     : in  std_logic;
        signal start_s   : out std_logic;
        signal op_s      : out fpu_op_t;
        signal a_s       : out word_t;
        signal b_s       : out word_t;
        signal c_s       : out word_t;
        signal rm_s      : out std_logic_vector(2 downto 0);
        signal result_s  : in  word_t;
        signal flags_s   : in  std_logic_vector(4 downto 0);
        signal busy_s    : in  std_logic;
        test_op       : fpu_op_t;
        test_a        : std_logic_vector(31 downto 0);
        test_b        : std_logic_vector(31 downto 0);
        test_rm       : std_logic_vector(2 downto 0);
        exp_result    : std_logic_vector(31 downto 0);
        exp_flags     : std_logic_vector(4 downto 0);
        msg           : string
    ) is
    begin
        check_fpu(clk_s, start_s, op_s, a_s, b_s, c_s, rm_s, result_s, flags_s, busy_s,
                  test_op, test_a, test_b, x"00000000", test_rm, exp_result, exp_flags, msg);
    end procedure;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.quartz_fpu
        port map (
            clk     => clk,
            rst     => rst,
            start   => start,
            op      => op,
            a       => a,
            b       => b,
            c       => c,
            rm      => rm_sig,
            result  => result,
            flags   => flags,
            busy    => busy,
            consume => consume
        );

    stim_proc : process
    begin
        -- Reset
        rst <= '1';
        wait for CLK_PERIOD * 2;
        wait until rising_edge(clk);
        rst <= '0';
        wait until rising_edge(clk);

        -- ============================================================
        -- FADD
        -- ============================================================
        report "=== FADD ===" severity note;

        -- 1.0 + 2.0 = 3.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_TWO, RM_RNE, FP_THREE, "00000", "FADD 1+2=3");

        -- 0.0 + 1.0 = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_POS_ZERO, FP_ONE, RM_RNE, FP_ONE, "00000", "FADD 0+1=1");

        -- 1.0 + 0.0 = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_POS_ZERO, RM_RNE, FP_ONE, "00000", "FADD 1+0=1");

        -- inf + 1.0 = inf
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_POS_INF, FP_ONE, RM_RNE, FP_POS_INF, "00000", "FADD inf+1=inf");

        -- 1.0 + inf = inf
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_POS_INF, RM_RNE, FP_POS_INF, "00000", "FADD 1+inf=inf");

        -- inf + inf = inf
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_POS_INF, FP_POS_INF, RM_RNE, FP_POS_INF, "00000", "FADD inf+inf=inf");

        -- inf + (-inf) = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_POS_INF, FP_NEG_INF, RM_RNE, FP_QNAN, "10000", "FADD inf+(-inf)=NaN");

        -- NaN + 1.0 = NaN
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_QNAN, FP_ONE, RM_RNE, FP_QNAN, "00000", "FADD NaN+1=NaN");

        -- sNaN + 1.0 = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_SNAN, FP_ONE, RM_RNE, FP_QNAN, "10000", "FADD sNaN+1=NaN");

        -- +0 + (-0) = +0 (in RNE)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_POS_ZERO, FP_NEG_ZERO, RM_RNE, FP_POS_ZERO, "00000", "FADD +0+(-0)=+0");

        -- ============================================================
        -- FSUB
        -- ============================================================
        report "=== FSUB ===" severity note;

        -- 3.0 - 2.0 = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SUB, FP_THREE, FP_TWO, RM_RNE, FP_ONE, "00000", "FSUB 3-2=1");

        -- 1.0 - 1.0 = +0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SUB, FP_ONE, FP_ONE, RM_RNE, FP_POS_ZERO, "00000", "FSUB 1-1=0");

        -- 2.0 - 3.0 = -1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SUB, FP_TWO, FP_THREE, RM_RNE, FP_NEG_ONE, "00000", "FSUB 2-3=-1");

        -- inf - inf = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SUB, FP_POS_INF, FP_POS_INF, RM_RNE, FP_QNAN, "10000", "FSUB inf-inf=NaN");

        -- ============================================================
        -- FMUL
        -- ============================================================
        report "=== FMUL ===" severity note;

        -- 2.0 * 3.0 = 6.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_TWO, FP_THREE, RM_RNE, FP_SIX, "00000", "FMUL 2*3=6");

        -- 1.0 * 1.0 = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_ONE, FP_ONE, RM_RNE, FP_ONE, "00000", "FMUL 1*1=1");

        -- 0 * inf = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_POS_ZERO, FP_POS_INF, RM_RNE, FP_QNAN, "10000", "FMUL 0*inf=NaN");

        -- inf * 0 = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_POS_INF, FP_POS_ZERO, RM_RNE, FP_QNAN, "10000", "FMUL inf*0=NaN");

        -- inf * 2 = inf
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_POS_INF, FP_TWO, RM_RNE, FP_POS_INF, "00000", "FMUL inf*2=inf");

        -- -1.0 * 2.0 = -2.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_NEG_ONE, FP_TWO, RM_RNE, FP_NEG_TWO, "00000", "FMUL -1*2=-2");

        -- 0 * 0 = 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_POS_ZERO, FP_POS_ZERO, RM_RNE, FP_POS_ZERO, "00000", "FMUL 0*0=0");

        -- NaN * 1 = NaN
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_QNAN, FP_ONE, RM_RNE, FP_QNAN, "00000", "FMUL NaN*1=NaN");

        -- ============================================================
        -- FDIV
        -- ============================================================
        report "=== FDIV ===" severity note;

        -- 6.0 / 3.0 = 2.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_SIX, FP_THREE, RM_RNE, FP_TWO, "00000", "FDIV 6/3=2");

        -- 6.0 / 2.0 = 3.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_SIX, FP_TWO, RM_RNE, FP_THREE, "00000", "FDIV 6/2=3");

        -- 1.0 / 0.0 = +inf (DZ)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_ONE, FP_POS_ZERO, RM_RNE, FP_POS_INF, "01000", "FDIV 1/0=inf");

        -- -1.0 / 0.0 = -inf (DZ)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_NEG_ONE, FP_POS_ZERO, RM_RNE, FP_NEG_INF, "01000", "FDIV -1/0=-inf");

        -- 0.0 / 0.0 = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_POS_ZERO, FP_POS_ZERO, RM_RNE, FP_QNAN, "10000", "FDIV 0/0=NaN");

        -- inf / inf = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_POS_INF, FP_POS_INF, RM_RNE, FP_QNAN, "10000", "FDIV inf/inf=NaN");

        -- 0.0 / 1.0 = 0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_POS_ZERO, FP_ONE, RM_RNE, FP_POS_ZERO, "00000", "FDIV 0/1=0");

        -- 1.0 / inf = 0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_ONE, FP_POS_INF, RM_RNE, FP_POS_ZERO, "00000", "FDIV 1/inf=0");

        -- NaN / 1.0 = NaN
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_QNAN, FP_ONE, RM_RNE, FP_QNAN, "00000", "FDIV NaN/1=NaN");

        -- 1.0 / subnormal = +inf (subnormal flushed to zero, DZ flag)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_ONE, FP_POS_SUBN, RM_RNE, FP_POS_INF, "01000", "FDIV 1/subn=+inf DZ");

        -- ============================================================
        -- FSQRT
        -- ============================================================
        report "=== FSQRT ===" severity note;

        -- sqrt(4.0) = 2.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_FOUR, FP_POS_ZERO, RM_RNE, FP_TWO, "00000", "FSQRT 4=2");

        -- sqrt(1.0) = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_ONE, FP_POS_ZERO, RM_RNE, FP_ONE, "00000", "FSQRT 1=1");

        -- sqrt(0.0) = 0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_POS_ZERO, FP_POS_ZERO, RM_RNE, FP_POS_ZERO, "00000", "FSQRT 0=0");

        -- sqrt(-1.0) = NaN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_NEG_ONE, FP_POS_ZERO, RM_RNE, FP_QNAN, "10000", "FSQRT -1=NaN");

        -- sqrt(+inf) = +inf
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_POS_INF, FP_POS_ZERO, RM_RNE, FP_POS_INF, "00000", "FSQRT inf=inf");

        -- sqrt(NaN) = NaN
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_QNAN, FP_POS_ZERO, RM_RNE, FP_QNAN, "00000", "FSQRT NaN=NaN");

        -- ============================================================
        -- FMADD: (a * b) + c
        -- ============================================================
        report "=== FMADD ===" severity note;

        -- (2.0 * 3.0) + 1.0 = 7.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_TWO, FP_THREE, FP_ONE, RM_RNE, FP_SEVEN, "00000", "FMADD 2*3+1=7");

        -- (1.0 * 1.0) + 0.0 = 1.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_ONE, FP_ONE, FP_POS_ZERO, RM_RNE, FP_ONE, "00000", "FMADD 1*1+0=1");

        -- NaN input
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_QNAN, FP_ONE, FP_ONE, RM_RNE, FP_QNAN, "00000", "FMADD NaN*1+1=NaN");

        -- 0 * inf + 1 = NaN (NV)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_POS_ZERO, FP_POS_INF, FP_ONE, RM_RNE, FP_QNAN, "10000", "FMADD 0*inf+1=NaN");

        -- ============================================================
        -- FMSUB: (a * b) - c
        -- ============================================================
        report "=== FMSUB ===" severity note;

        -- (2.0 * 3.0) - 1.0 = 5.0 (0x40A00000)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMSUB, FP_TWO, FP_THREE, FP_ONE, RM_RNE, x"40A00000", "00000", "FMSUB 2*3-1=5");

        -- ============================================================
        -- FNMADD: -(a * b) - c
        -- ============================================================
        report "=== FNMADD ===" severity note;

        -- -(2.0 * 3.0) - 1.0 = -7.0 (0xC0E00000)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FNMADD, FP_TWO, FP_THREE, FP_ONE, RM_RNE, x"C0E00000", "00000", "FNMADD -(2*3)-1=-7");

        -- ============================================================
        -- FNMSUB: -(a * b) + c
        -- ============================================================
        report "=== FNMSUB ===" severity note;

        -- -(2.0 * 3.0) + 1.0 = -5.0 (0xC0A00000)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FNMSUB, FP_TWO, FP_THREE, FP_ONE, RM_RNE, x"C0A00000", "00000", "FNMSUB -(2*3)+1=-5");

        -- ============================================================
        -- FSGNJ: sign of b, magnitude of a
        -- ============================================================
        report "=== FSGNJ ===" severity note;

        -- sgnj(1.0, -1.0) = -1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJ, FP_ONE, FP_NEG_ONE, RM_RNE, FP_NEG_ONE, "00000", "FSGNJ 1,-1 -> -1");

        -- sgnj(-1.0, 1.0) = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJ, FP_NEG_ONE, FP_ONE, RM_RNE, FP_ONE, "00000", "FSGNJ -1,1 -> 1");

        -- sgnj(2.0, 3.0) = 2.0 (both positive)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJ, FP_TWO, FP_THREE, RM_RNE, FP_TWO, "00000", "FSGNJ 2,3 -> 2");

        -- ============================================================
        -- FSGNJN: negated sign of b, magnitude of a
        -- ============================================================
        report "=== FSGNJN ===" severity note;

        -- sgnjn(1.0, -1.0) = 1.0 (negate -1 sign = positive)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJN, FP_ONE, FP_NEG_ONE, RM_RNE, FP_ONE, "00000", "FSGNJN 1,-1 -> 1");

        -- sgnjn(1.0, 1.0) = -1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJN, FP_ONE, FP_ONE, RM_RNE, FP_NEG_ONE, "00000", "FSGNJN 1,1 -> -1");

        -- ============================================================
        -- FSGNJX: xor signs of a and b
        -- ============================================================
        report "=== FSGNJX ===" severity note;

        -- sgnjx(1.0, -1.0) = -1.0 (0 xor 1 = 1)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJX, FP_ONE, FP_NEG_ONE, RM_RNE, FP_NEG_ONE, "00000", "FSGNJX 1,-1 -> -1");

        -- sgnjx(-1.0, -1.0) = 1.0 (1 xor 1 = 0)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJX, FP_NEG_ONE, FP_NEG_ONE, RM_RNE, FP_ONE, "00000", "FSGNJX -1,-1 -> 1");

        -- sgnjx(1.0, 1.0) = 1.0 (0 xor 0 = 0)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SGNJX, FP_ONE, FP_ONE, RM_RNE, FP_ONE, "00000", "FSGNJX 1,1 -> 1");

        -- ============================================================
        -- FMIN
        -- ============================================================
        report "=== FMIN ===" severity note;

        -- min(1.0, 2.0) = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MIN, FP_ONE, FP_TWO, RM_RNE, FP_ONE, "00000", "FMIN 1,2 -> 1");

        -- min(2.0, 1.0) = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MIN, FP_TWO, FP_ONE, RM_RNE, FP_ONE, "00000", "FMIN 2,1 -> 1");

        -- min(-0.0, +0.0) = -0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MIN, FP_NEG_ZERO, FP_POS_ZERO, RM_RNE, FP_NEG_ZERO, "00000", "FMIN -0,+0 -> -0");

        -- min(+0.0, -0.0) = -0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MIN, FP_POS_ZERO, FP_NEG_ZERO, RM_RNE, FP_NEG_ZERO, "00000", "FMIN +0,-0 -> -0");

        -- min(NaN, 1.0) = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MIN, FP_QNAN, FP_ONE, RM_RNE, FP_ONE, "00000", "FMIN NaN,1 -> 1");

        -- min(1.0, NaN) = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MIN, FP_ONE, FP_QNAN, RM_RNE, FP_ONE, "00000", "FMIN 1,NaN -> 1");

        -- min(sNaN, 1.0) = 1.0 (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MIN, FP_SNAN, FP_ONE, RM_RNE, FP_ONE, "10000", "FMIN sNaN,1 -> 1 NV");

        -- ============================================================
        -- FMAX
        -- ============================================================
        report "=== FMAX ===" severity note;

        -- max(1.0, 2.0) = 2.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MAX, FP_ONE, FP_TWO, RM_RNE, FP_TWO, "00000", "FMAX 1,2 -> 2");

        -- max(-0.0, +0.0) = +0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MAX, FP_NEG_ZERO, FP_POS_ZERO, RM_RNE, FP_POS_ZERO, "00000", "FMAX -0,+0 -> +0");

        -- max(+0.0, -0.0) = +0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MAX, FP_POS_ZERO, FP_NEG_ZERO, RM_RNE, FP_POS_ZERO, "00000", "FMAX +0,-0 -> +0");

        -- max(NaN, 1.0) = 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MAX, FP_QNAN, FP_ONE, RM_RNE, FP_ONE, "00000", "FMAX NaN,1 -> 1");

        -- max(NaN, NaN) = NaN
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MAX, FP_QNAN, FP_QNAN, RM_RNE, FP_QNAN, "00000", "FMAX NaN,NaN -> NaN");

        -- ============================================================
        -- FEQ
        -- ============================================================
        report "=== FEQ ===" severity note;

        -- 1.0 == 1.0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_EQ, FP_ONE, FP_ONE, RM_RNE, x"00000001", "00000", "FEQ 1==1 -> 1");

        -- 1.0 == 2.0 -> 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_EQ, FP_ONE, FP_TWO, RM_RNE, x"00000000", "00000", "FEQ 1==2 -> 0");

        -- +0 == -0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_EQ, FP_POS_ZERO, FP_NEG_ZERO, RM_RNE, x"00000001", "00000", "FEQ +0==-0 -> 1");

        -- NaN == NaN -> 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_EQ, FP_QNAN, FP_QNAN, RM_RNE, x"00000000", "00000", "FEQ NaN==NaN -> 0");

        -- sNaN == 1.0 -> 0 (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_EQ, FP_SNAN, FP_ONE, RM_RNE, x"00000000", "10000", "FEQ sNaN==1 -> 0 NV");

        -- ============================================================
        -- FLT
        -- ============================================================
        report "=== FLT ===" severity note;

        -- 1.0 < 2.0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LT, FP_ONE, FP_TWO, RM_RNE, x"00000001", "00000", "FLT 1<2 -> 1");

        -- 2.0 < 1.0 -> 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LT, FP_TWO, FP_ONE, RM_RNE, x"00000000", "00000", "FLT 2<1 -> 0");

        -- 1.0 < 1.0 -> 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LT, FP_ONE, FP_ONE, RM_RNE, x"00000000", "00000", "FLT 1<1 -> 0");

        -- -1.0 < 1.0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LT, FP_NEG_ONE, FP_ONE, RM_RNE, x"00000001", "00000", "FLT -1<1 -> 1");

        -- NaN < 1.0 -> 0 (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LT, FP_QNAN, FP_ONE, RM_RNE, x"00000000", "10000", "FLT NaN<1 -> 0 NV");

        -- sNaN < 1.0 -> 0 (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LT, FP_SNAN, FP_ONE, RM_RNE, x"00000000", "10000", "FLT sNaN<1 -> 0 NV");

        -- ============================================================
        -- FLE
        -- ============================================================
        report "=== FLE ===" severity note;

        -- 1.0 <= 2.0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LE, FP_ONE, FP_TWO, RM_RNE, x"00000001", "00000", "FLE 1<=2 -> 1");

        -- 1.0 <= 1.0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LE, FP_ONE, FP_ONE, RM_RNE, x"00000001", "00000", "FLE 1<=1 -> 1");

        -- 2.0 <= 1.0 -> 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LE, FP_TWO, FP_ONE, RM_RNE, x"00000000", "00000", "FLE 2<=1 -> 0");

        -- -0 <= +0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LE, FP_NEG_ZERO, FP_POS_ZERO, RM_RNE, x"00000001", "00000", "FLE -0<=+0 -> 1");

        -- NaN <= 1.0 -> 0 (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LE, FP_QNAN, FP_ONE, RM_RNE, x"00000000", "10000", "FLE NaN<=1 -> 0 NV");

        -- sNaN <= 1.0 -> 0 (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LE, FP_SNAN, FP_ONE, RM_RNE, x"00000000", "10000", "FLE sNaN<=1 -> 0 NV");

        -- ============================================================
        -- FCLASS
        -- ============================================================
        report "=== FCLASS ===" severity note;

        -- +normal (1.0) -> bit 6 = 0x0040
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_ONE, FP_POS_ZERO, RM_RNE, x"00000040", "00000", "FCLASS +normal");

        -- -normal (-1.0) -> bit 1 = 0x0002
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_NEG_ONE, FP_POS_ZERO, RM_RNE, x"00000002", "00000", "FCLASS -normal");

        -- +zero -> bit 4 = 0x0010
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_POS_ZERO, FP_POS_ZERO, RM_RNE, x"00000010", "00000", "FCLASS +zero");

        -- -zero -> bit 3 = 0x0008
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_NEG_ZERO, FP_POS_ZERO, RM_RNE, x"00000008", "00000", "FCLASS -zero");

        -- +inf -> bit 7 = 0x0080
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_POS_INF, FP_POS_ZERO, RM_RNE, x"00000080", "00000", "FCLASS +inf");

        -- -inf -> bit 0 = 0x0001
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_NEG_INF, FP_POS_ZERO, RM_RNE, x"00000001", "00000", "FCLASS -inf");

        -- qNaN -> bit 9 = 0x0200
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_QNAN, FP_POS_ZERO, RM_RNE, x"00000200", "00000", "FCLASS qNaN");

        -- sNaN -> bit 8 = 0x0100
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_SNAN, FP_POS_ZERO, RM_RNE, x"00000100", "00000", "FCLASS sNaN");

        -- ============================================================
        -- FCVT.W.S (float -> signed int, RTZ)
        -- ============================================================
        report "=== FCVT.W.S ===" severity note;

        -- 1.5 -> 1 (RTZ, inexact)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_ONEHALF, FP_POS_ZERO, RM_RTZ, x"00000001", "00001", "FCVT.W.S 1.5->1");

        -- -1.5 -> -1 (RTZ, inexact)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_NEG_HALF, FP_POS_ZERO, RM_RTZ, x"FFFFFFFF", "00001", "FCVT.W.S -1.5->-1");

        -- 1.0 -> 1 (exact)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_ONE, FP_POS_ZERO, RM_RTZ, x"00000001", "00000", "FCVT.W.S 1.0->1");

        -- 0.0 -> 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_POS_ZERO, FP_POS_ZERO, RM_RTZ, x"00000000", "00000", "FCVT.W.S 0->0");

        -- +inf -> INT_MAX (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_POS_INF, FP_POS_ZERO, RM_RTZ, x"7FFFFFFF", "10000", "FCVT.W.S inf->MAX");

        -- -inf -> INT_MIN (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_NEG_INF, FP_POS_ZERO, RM_RTZ, x"80000000", "10000", "FCVT.W.S -inf->MIN");

        -- NaN -> INT_MAX (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_QNAN, FP_POS_ZERO, RM_RTZ, x"7FFFFFFF", "10000", "FCVT.W.S NaN->MAX");

        -- ============================================================
        -- FCVT.WU.S (float -> unsigned int, RTZ)
        -- ============================================================
        report "=== FCVT.WU.S ===" severity note;

        -- 1.5 -> 1 (RTZ, inexact)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_WU_S, FP_ONEHALF, FP_POS_ZERO, RM_RTZ, x"00000001", "00001", "FCVT.WU.S 1.5->1");

        -- -1.0 -> 0 (NV for negative)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_WU_S, FP_NEG_ONE, FP_POS_ZERO, RM_RTZ, x"00000000", "10000", "FCVT.WU.S -1->0");

        -- 0.0 -> 0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_WU_S, FP_POS_ZERO, FP_POS_ZERO, RM_RTZ, x"00000000", "00000", "FCVT.WU.S 0->0");

        -- 1.0 -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_WU_S, FP_ONE, FP_POS_ZERO, RM_RTZ, x"00000001", "00000", "FCVT.WU.S 1->1");

        -- NaN -> UINT_MAX (NV)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_WU_S, FP_QNAN, FP_POS_ZERO, RM_RTZ, x"FFFFFFFF", "10000", "FCVT.WU.S NaN->MAX");

        -- ============================================================
        -- FCVT.S.W (signed int -> float)
        -- ============================================================
        report "=== FCVT.S.W ===" severity note;

        -- 1 -> 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"00000001", FP_POS_ZERO, RM_RNE, FP_ONE, "00000", "FCVT.S.W 1->1.0");

        -- -1 -> -1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"FFFFFFFF", FP_POS_ZERO, RM_RNE, FP_NEG_ONE, "00000", "FCVT.S.W -1->-1.0");

        -- 0 -> 0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"00000000", FP_POS_ZERO, RM_RNE, FP_POS_ZERO, "00000", "FCVT.S.W 0->0.0");

        -- 2 -> 2.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"00000002", FP_POS_ZERO, RM_RNE, FP_TWO, "00000", "FCVT.S.W 2->2.0");

        -- ============================================================
        -- FCVT.S.WU (unsigned int -> float)
        -- ============================================================
        report "=== FCVT.S.WU ===" severity note;

        -- 1 -> 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_WU, x"00000001", FP_POS_ZERO, RM_RNE, FP_ONE, "00000", "FCVT.S.WU 1->1.0");

        -- 0 -> 0.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_WU, x"00000000", FP_POS_ZERO, RM_RNE, FP_POS_ZERO, "00000", "FCVT.S.WU 0->0.0");

        -- 0xFFFFFFFF -> large float
        -- 4294967295 = 0x4F800000 (2^32 rounded) with inexact
        -- Actually 0x4F7FFFFF = 4294967040.0, 0x4F800000 = 4294967296.0
        -- RNE: 4294967295 rounds to 4294967296 = 0x4F800000
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_WU, x"FFFFFFFF", FP_POS_ZERO, RM_RNE, x"4F800000", "00001", "FCVT.S.WU 0xFFFFFFFF");

        -- ============================================================
        -- FMV.X.W (float bits -> int register, bit transfer)
        -- ============================================================
        report "=== FMV.X.W ===" severity note;

        -- Transfer 1.0 bits
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MV_X_W, FP_ONE, FP_POS_ZERO, RM_RNE, FP_ONE, "00000", "FMV.X.W 1.0");

        -- Transfer -inf bits
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MV_X_W, FP_NEG_INF, FP_POS_ZERO, RM_RNE, FP_NEG_INF, "00000", "FMV.X.W -inf");

        -- Transfer NaN bits
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MV_X_W, FP_QNAN, FP_POS_ZERO, RM_RNE, FP_QNAN, "00000", "FMV.X.W NaN");

        -- ============================================================
        -- FMV.W.X (int bits -> float register, bit transfer)
        -- ============================================================
        report "=== FMV.W.X ===" severity note;

        -- Transfer 0x3F800000 (1.0 encoding)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MV_W_X, x"3F800000", FP_POS_ZERO, RM_RNE, x"3F800000", "00000", "FMV.W.X 0x3F800000");

        -- Transfer 0xDEADBEEF
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MV_W_X, x"DEADBEEF", FP_POS_ZERO, RM_RNE, x"DEADBEEF", "00000", "FMV.W.X 0xDEADBEEF");

        -- Transfer 0x00000000
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MV_W_X, x"00000000", FP_POS_ZERO, RM_RNE, x"00000000", "00000", "FMV.W.X 0x00000000");

        -- ============================================================
        -- OVERFLOW (OF flag = "00101")
        -- ============================================================
        report "=== OVERFLOW ===" severity note;

        -- FADD: FLT_MAX + FLT_MAX -> +inf (OF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_FLT_MAX, FP_FLT_MAX, RM_RNE, FP_POS_INF, "00101", "FADD overflow +inf");

        -- FADD: -FLT_MAX + -FLT_MAX -> -inf (OF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_NEG_FLT_MAX, FP_NEG_FLT_MAX, RM_RNE, FP_NEG_INF, "00101", "FADD overflow -inf");

        -- FMUL: FLT_MAX * 2.0 -> +inf (OF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_FLT_MAX, FP_TWO, RM_RNE, FP_POS_INF, "00101", "FMUL overflow +inf");

        -- FMUL: -FLT_MAX * 2.0 -> -inf (OF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_NEG_FLT_MAX, FP_TWO, RM_RNE, FP_NEG_INF, "00101", "FMUL overflow -inf");

        -- FSUB: -FLT_MAX - FLT_MAX -> -inf (OF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SUB, FP_NEG_FLT_MAX, FP_FLT_MAX, RM_RNE, FP_NEG_INF, "00101", "FSUB overflow -inf");

        -- FDIV: FLT_MAX / 0.5 -> +inf (OF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_FLT_MAX, FP_HALF, RM_RNE, FP_POS_INF, "00101", "FDIV overflow +inf");

        -- FMADD: FLT_MAX * 2.0 + 0.0 -> +inf (OF+NX)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_FLT_MAX, FP_TWO, FP_POS_ZERO, RM_RNE, FP_POS_INF, "00101", "FMADD overflow +inf");

        -- ============================================================
        -- UNDERFLOW (UF flag = "00011")
        -- ============================================================
        report "=== UNDERFLOW ===" severity note;

        -- FMUL: 2^(-70) * 2^(-70) = 2^(-140) -> +0 (UF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_TINY, FP_TINY, RM_RNE, FP_POS_ZERO, "00011", "FMUL underflow +0");

        -- FMUL: -2^(-70) * 2^(-70) = -2^(-140) -> -0 (UF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_NEG_TINY, FP_TINY, RM_RNE, FP_NEG_ZERO, "00011", "FMUL underflow -0");

        -- FDIV: FLT_MIN / 4.0 = 2^(-128) -> +0 (UF+NX)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_DIV, FP_MIN_NORM, FP_FOUR, RM_RNE, FP_POS_ZERO, "00011", "FDIV underflow +0");

        -- FMADD: 2^(-70) * 2^(-70) + 0.0 = 2^(-140) -> +0 (UF+NX)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_TINY, FP_TINY, FP_POS_ZERO, RM_RNE, FP_POS_ZERO, "00011", "FMADD underflow +0");

        -- ============================================================
        -- SUBNORMAL FLUSH-TO-ZERO
        -- ============================================================
        report "=== SUBNORMAL FLUSH ===" severity note;

        -- FADD: subnormal + 1.0 = 1.0 (subnormal flushed to zero)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_POS_SUBN, FP_ONE, RM_RNE, FP_ONE, "00000", "FADD subn+1=1");

        -- FADD: subnormal + subnormal = +0 (both flushed to zero)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_POS_SUBN, FP_POS_SUBN, RM_RNE, FP_POS_ZERO, "00000", "FADD subn+subn=0");

        -- FMUL: subnormal * 2.0 = +0 (flushed to zero)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_MUL, FP_POS_SUBN, FP_TWO, RM_RNE, FP_POS_ZERO, "00000", "FMUL subn*2=0");

        -- FCLASS: +subnormal -> 0x0020 (bit 5, +subnormal)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_POS_SUBN, FP_POS_ZERO, RM_RNE, x"00000020", "00000", "FCLASS +subn");

        -- FCLASS: -subnormal -> 0x0004 (bit 2, -subnormal)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_NEG_SUBN, FP_POS_ZERO, RM_RNE, x"00000004", "00000", "FCLASS -subn");

        -- FCLASS: largest +subnormal -> 0x0020 (bit 5, +subnormal)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CLASS, FP_LRG_SUBN, FP_POS_ZERO, RM_RNE, x"00000020", "00000", "FCLASS lrg_subn");

        -- ============================================================
        -- ADDITIONAL FMA TESTS
        -- ============================================================
        report "=== ADDITIONAL FMA ===" severity note;

        -- FMADD: (1.0 * 2.0) + 3.0 = 5.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_ONE, FP_TWO, FP_THREE, RM_RNE, FP_FIVE, "00000", "FMADD 1*2+3=5");

        -- FMADD: (3.0 * 4.0) + (-2.0) = 10.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_THREE, FP_FOUR, FP_NEG_TWO, RM_RNE, FP_TEN, "00000", "FMADD 3*4+(-2)=10");

        -- FMSUB: (1.0 * 1.0) - 0.0 = 1.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMSUB, FP_ONE, FP_ONE, FP_POS_ZERO, RM_RNE, FP_ONE, "00000", "FMSUB 1*1-0=1");

        -- FMSUB: (3.0 * 3.0) - 2.0 = 7.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMSUB, FP_THREE, FP_THREE, FP_TWO, RM_RNE, FP_SEVEN, "00000", "FMSUB 3*3-2=7");

        -- FNMADD: -(1.0 * 1.0) - 1.0 = -2.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FNMADD, FP_ONE, FP_ONE, FP_ONE, RM_RNE, FP_NEG_TWO, "00000", "FNMADD -(1*1)-1=-2");

        -- FNMADD: -(3.0 * 2.0) - 0.0 = -6.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FNMADD, FP_THREE, FP_TWO, FP_POS_ZERO, RM_RNE, x"C0C00000", "00000", "FNMADD -(3*2)-0=-6");

        -- FNMSUB: -(1.0 * 1.0) + 2.0 = 1.0
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FNMSUB, FP_ONE, FP_ONE, FP_TWO, RM_RNE, FP_ONE, "00000", "FNMSUB -(1*1)+2=1");

        -- FNMSUB: -(2.0 * 2.0) + 7.0 = 3.0
        -- (c > |product| case: sign flip in FMA add)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FNMSUB, FP_TWO, FP_TWO, FP_SEVEN, RM_RNE, FP_THREE, "00000", "FNMSUB -(2*2)+7=3");

        -- FMA rounding modes: FMADD(1.0, 1.5, 2^(-24))
        -- product=1.5 exact, add epsilon -> tie at 0.5 ULP
        -- RTZ: truncate -> 1.5
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_ONE, FP_ONEHALF, FP_EPS24, RM_RTZ, x"3FC00000", "00001", "FMADD 1*1.5+eps RTZ");

        -- RUP: positive, round up -> nextafter(1.5)
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_ONE, FP_ONEHALF, FP_EPS24, RM_RUP, x"3FC00001", "00001", "FMADD 1*1.5+eps RUP");

        -- RDN: positive, floor -> 1.5
        check_fpu(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_FMADD, FP_ONE, FP_ONEHALF, FP_EPS24, RM_RDN, x"3FC00000", "00001", "FMADD 1*1.5+eps RDN");

        -- ============================================================
        -- ADDITIONAL FSQRT
        -- ============================================================
        report "=== ADDITIONAL FSQRT ===" severity note;

        -- sqrt(0.25) = 0.5 (exact)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_QUARTER, FP_POS_ZERO, RM_RNE, FP_HALF, "00000", "FSQRT 0.25=0.5");

        -- sqrt(9.0) = 3.0 (exact)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_NINE, FP_POS_ZERO, RM_RNE, FP_THREE, "00000", "FSQRT 9=3");

        -- sqrt(-0.0) = -0.0 (IEEE 754)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_SQRT, FP_NEG_ZERO, FP_POS_ZERO, RM_RNE, FP_NEG_ZERO, "00000", "FSQRT -0=-0");

        -- ============================================================
        -- ADDITIONAL COMPARISONS
        -- ============================================================
        report "=== ADDITIONAL CMP ===" severity note;

        -- FLT: -0 < +0 -> 0 (equal per IEEE 754)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LT, FP_NEG_ZERO, FP_POS_ZERO, RM_RNE, x"00000000", "00000", "FLT -0<+0 -> 0");

        -- FLE: +inf <= +inf -> 1
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_LE, FP_POS_INF, FP_POS_INF, RM_RNE, x"00000001", "00000", "FLE inf<=inf -> 1");

        -- ============================================================
        -- FADD ROUNDING MODES
        -- 1.0 + 2^(-24): exact tie between 1.0 and nextafter(1.0)
        -- ============================================================
        report "=== FADD ROUNDING ===" severity note;

        -- RNE: tie to even -> 1.0 (mantissa LSB=0 is even)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_EPS24, RM_RNE, x"3F800000", "00001", "FADD 1+eps RNE=1.0");

        -- RTZ: truncate -> 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_EPS24, RM_RTZ, x"3F800000", "00001", "FADD 1+eps RTZ=1.0");

        -- RDN: positive, floor -> 1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_EPS24, RM_RDN, x"3F800000", "00001", "FADD 1+eps RDN=1.0");

        -- RUP: positive, ceil -> nextafter(1.0) = 0x3F800001
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_EPS24, RM_RUP, x"3F800001", "00001", "FADD 1+eps RUP=1+ulp");

        -- RMM: tie -> max magnitude -> nextafter(1.0)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_ONE, FP_EPS24, RM_RMM, x"3F800001", "00001", "FADD 1+eps RMM=1+ulp");

        -- Negative: -1.0 + -2^(-24), RDN -> toward -inf -> -nextafter(1.0)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_NEG_ONE, FP_NEG_EPS24, RM_RDN, x"BF800001", "00001", "FADD -1-eps RDN=-1-ulp");

        -- RUP: negative, toward +inf -> -1.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_NEG_ONE, FP_NEG_EPS24, RM_RUP, x"BF800000", "00001", "FADD -1-eps RUP=-1.0");

        -- RMM: negative tie -> max magnitude -> -nextafter(1.0)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_ADD, FP_NEG_ONE, FP_NEG_EPS24, RM_RMM, x"BF800001", "00001", "FADD -1-eps RMM=-1-ulp");

        -- ============================================================
        -- FCVT.S.W ROUNDING MODES (int -> float, uses round_and_pack)
        -- 16777217 = 2^24+1: exact tie between 2^24 and 2^24+2
        -- ============================================================
        report "=== FCVT.S.W ROUNDING ===" severity note;

        -- RNE: tie to even -> 16777216.0 (even mantissa)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"01000001", FP_POS_ZERO, RM_RNE, x"4B800000", "00001", "CVT.S.W 2^24+1 RNE");

        -- RTZ: truncate -> 16777216.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"01000001", FP_POS_ZERO, RM_RTZ, x"4B800000", "00001", "CVT.S.W 2^24+1 RTZ");

        -- RDN: positive floor -> 16777216.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"01000001", FP_POS_ZERO, RM_RDN, x"4B800000", "00001", "CVT.S.W 2^24+1 RDN");

        -- RUP: positive ceil -> 16777218.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"01000001", FP_POS_ZERO, RM_RUP, x"4B800001", "00001", "CVT.S.W 2^24+1 RUP");

        -- RMM: tie -> max magnitude -> 16777218.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"01000001", FP_POS_ZERO, RM_RMM, x"4B800001", "00001", "CVT.S.W 2^24+1 RMM");

        -- Negative -16777217, RDN -> toward -inf -> -16777218.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"FEFFFFFF", FP_POS_ZERO, RM_RDN, x"CB800001", "00001", "CVT.S.W -2^24-1 RDN");

        -- Negative -16777217, RUP -> toward +inf -> -16777216.0
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_S_W, x"FEFFFFFF", FP_POS_ZERO, RM_RUP, x"CB800000", "00001", "CVT.S.W -2^24-1 RUP");

        -- ============================================================
        -- FCVT.W.S ROUNDING MODES (float -> int)
        -- ============================================================
        report "=== FCVT.W.S ROUNDING ===" severity note;

        -- 1.5 with all rounding modes
        -- RNE: 1.5 -> 2 (tie to even, 2 is even)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_ONEHALF, FP_POS_ZERO, RM_RNE, x"00000002", "00001", "CVT.W.S 1.5 RNE=2");

        -- RDN: 1.5 -> 1 (floor)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_ONEHALF, FP_POS_ZERO, RM_RDN, x"00000001", "00001", "CVT.W.S 1.5 RDN=1");

        -- RUP: 1.5 -> 2 (ceil)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_ONEHALF, FP_POS_ZERO, RM_RUP, x"00000002", "00001", "CVT.W.S 1.5 RUP=2");

        -- RMM: 1.5 -> 2 (tie, max magnitude)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_ONEHALF, FP_POS_ZERO, RM_RMM, x"00000002", "00001", "CVT.W.S 1.5 RMM=2");

        -- -1.5 with all rounding modes
        -- RNE: -1.5 -> -2 (tie to even)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_NEG_HALF, FP_POS_ZERO, RM_RNE, x"FFFFFFFE", "00001", "CVT.W.S -1.5 RNE=-2");

        -- RDN: -1.5 -> -2 (floor)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_NEG_HALF, FP_POS_ZERO, RM_RDN, x"FFFFFFFE", "00001", "CVT.W.S -1.5 RDN=-2");

        -- RUP: -1.5 -> -1 (ceil)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_NEG_HALF, FP_POS_ZERO, RM_RUP, x"FFFFFFFF", "00001", "CVT.W.S -1.5 RUP=-1");

        -- RMM: -1.5 -> -2 (tie, max magnitude)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_NEG_HALF, FP_POS_ZERO, RM_RMM, x"FFFFFFFE", "00001", "CVT.W.S -1.5 RMM=-2");

        -- 2.5 RNE: tie to even -> 2 (2 is even, NOT 3)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_TWOHALF, FP_POS_ZERO, RM_RNE, x"00000002", "00001", "CVT.W.S 2.5 RNE=2");

        -- 3.5 RNE: tie to even -> 4 (4 is even)
        check_fpu2(clk, start, op, a, b, c, rm_sig, result, flags, busy,
            FPU_CVT_W_S, FP_THREEHALF, FP_POS_ZERO, RM_RNE, x"00000004", "00001", "CVT.W.S 3.5 RNE=4");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
