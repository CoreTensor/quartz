-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32M Multiply Unit Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_mul is
end entity tb_mul;

architecture sim of tb_mul is

    constant CLK_PERIOD : time := 10 ns;

    signal clk    : std_logic := '0';
    signal rst    : std_logic := '1';
    signal start  : std_logic := '0';
    signal op     : std_logic_vector(1 downto 0) := "00";
    signal a      : word_t := (others => '0');
    signal b      : word_t := (others => '0');
    signal result : word_t;
    signal busy   : std_logic;

    constant MUL_OP_MUL    : std_logic_vector(1 downto 0) := "00";
    constant MUL_OP_MULH   : std_logic_vector(1 downto 0) := "01";
    constant MUL_OP_MULHSU : std_logic_vector(1 downto 0) := "10";
    constant MUL_OP_MULHU  : std_logic_vector(1 downto 0) := "11";

    procedure check_mul(
        signal clk_s    : in  std_logic;
        signal start_s  : out std_logic;
        signal op_s     : out std_logic_vector(1 downto 0);
        signal a_s      : out word_t;
        signal b_s      : out word_t;
        signal result_s : in  word_t;
        signal busy_s   : in  std_logic;
        test_op  : std_logic_vector(1 downto 0);
        test_a   : std_logic_vector(31 downto 0);
        test_b   : std_logic_vector(31 downto 0);
        expected : std_logic_vector(31 downto 0);
        msg      : string
    ) is
    begin
        -- Set up operands and start
        a_s <= test_a;
        b_s <= test_b;
        op_s <= test_op;
        start_s <= '1';
        wait until rising_edge(clk_s);
        -- After rising edge: operands latched, state -> COMPUTING, busy was 1
        start_s <= '0';
        wait until rising_edge(clk_s);
        -- After this edge: state -> IDLE, result available
        wait for 1 ns;  -- let combinational settle
        assert result_s = expected
            report "FAIL: " & msg & ": expected " & to_hstring(expected) &
                   " got " & to_hstring(result_s)
            severity failure;
    end procedure;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.quartz_mul
        port map (
            clk    => clk,
            rst    => rst,
            start  => start,
            op     => op,
            a      => a,
            b      => b,
            result => result,
            busy   => busy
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
        -- MUL (low 32 bits of product)
        -- ============================================================
        report "=== MUL ===" severity note;

        -- 0 * 0 = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MUL, x"00000000", x"00000000", x"00000000", "MUL 0*0");

        -- 1 * 1 = 1
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MUL, x"00000001", x"00000001", x"00000001", "MUL 1*1");

        -- 3 * 7 = 21
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MUL, x"00000003", x"00000007", x"00000015", "MUL 3*7");

        -- -1 * -1 = 1 (low 32 bits of 0x00000001)
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MUL, x"FFFFFFFF", x"FFFFFFFF", x"00000001", "MUL -1*-1");

        -- -1 * 1 = -1 (low 32 bits)
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MUL, x"FFFFFFFF", x"00000001", x"FFFFFFFF", "MUL -1*1");

        -- 0x10000 * 0x10000 = 0x100000000 -> low 32 = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MUL, x"00010000", x"00010000", x"00000000", "MUL overflow");

        -- 0x12345678 * 2 = 0x2468ACF0 (low 32)
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MUL, x"12345678", x"00000002", x"2468ACF0", "MUL large*2");

        -- ============================================================
        -- MULH (signed * signed, upper 32 bits)
        -- ============================================================
        report "=== MULH ===" severity note;

        -- 0 * 0 = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULH, x"00000000", x"00000000", x"00000000", "MULH 0*0");

        -- 1 * 1 = 0 (upper)
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULH, x"00000001", x"00000001", x"00000000", "MULH 1*1");

        -- -1 * -1: full product = +1, upper = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULH, x"FFFFFFFF", x"FFFFFFFF", x"00000000", "MULH -1*-1");

        -- -1 * 1: full product = -1 (0xFFFFFFFF_FFFFFFFF), upper = 0xFFFFFFFF
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULH, x"FFFFFFFF", x"00000001", x"FFFFFFFF", "MULH -1*1");

        -- 0x10000 * 0x10000 = 0x100000000, upper = 1
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULH, x"00010000", x"00010000", x"00000001", "MULH 64K*64K");

        -- 0x7FFFFFFF * 2 = 0xFFFFFFFE, upper = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULH, x"7FFFFFFF", x"00000002", x"00000000", "MULH max*2");

        -- 0x80000000 * 2: -2147483648 * 2 = -4294967296 = 0xFFFFFFFF_00000000
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULH, x"80000000", x"00000002", x"FFFFFFFF", "MULH min*2");

        -- ============================================================
        -- MULHSU (signed * unsigned, upper 32 bits)
        -- ============================================================
        report "=== MULHSU ===" severity note;

        -- 0 * 0 = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHSU, x"00000000", x"00000000", x"00000000", "MULHSU 0*0");

        -- 1 * 1 = 0 (upper)
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHSU, x"00000001", x"00000001", x"00000000", "MULHSU 1*1");

        -- -1 (signed) * 1 (unsigned) = -1 → upper = 0xFFFFFFFF
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHSU, x"FFFFFFFF", x"00000001", x"FFFFFFFF", "MULHSU -1*1");

        -- -1 (signed) * 0xFFFFFFFF (unsigned):
        -- = -1 * 4294967295 = -4294967295 = 0xFFFFFFFF_00000001
        -- upper = 0xFFFFFFFF
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHSU, x"FFFFFFFF", x"FFFFFFFF", x"FFFFFFFF", "MULHSU -1*max_u");

        -- 1 (signed) * 0xFFFFFFFF (unsigned) = 4294967295
        -- upper = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHSU, x"00000001", x"FFFFFFFF", x"00000000", "MULHSU 1*max_u");

        -- 0x80000000 (signed=-2G) * 2 (unsigned): -2147483648 * 2 = -4294967296
        -- = 0xFFFFFFFF_00000000 → upper = 0xFFFFFFFF
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHSU, x"80000000", x"00000002", x"FFFFFFFF", "MULHSU min*2");

        -- ============================================================
        -- MULHU (unsigned * unsigned, upper 32 bits)
        -- ============================================================
        report "=== MULHU ===" severity note;

        -- 0 * 0 = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHU, x"00000000", x"00000000", x"00000000", "MULHU 0*0");

        -- 1 * 1 = 0 (upper)
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHU, x"00000001", x"00000001", x"00000000", "MULHU 1*1");

        -- 0xFFFFFFFF * 0xFFFFFFFF = 0xFFFFFFFE_00000001
        -- upper = 0xFFFFFFFE
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHU, x"FFFFFFFF", x"FFFFFFFF", x"FFFFFFFE", "MULHU max*max");

        -- 0xFFFFFFFF * 1 = 0xFFFFFFFF, upper = 0
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHU, x"FFFFFFFF", x"00000001", x"00000000", "MULHU max*1");

        -- 0x10000 * 0x10000 = 0x100000000, upper = 1
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHU, x"00010000", x"00010000", x"00000001", "MULHU 64K*64K");

        -- 0x80000000 * 2 = 0x100000000, upper = 1
        check_mul(clk, start, op, a, b, result, busy,
            MUL_OP_MULHU, x"80000000", x"00000002", x"00000001", "MULHU 0x80000000*2");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
