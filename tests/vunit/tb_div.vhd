-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32M Division Unit Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_div is
end entity tb_div;

architecture sim of tb_div is

    constant CLK_PERIOD : time := 10 ns;

    signal clk     : std_logic := '0';
    signal rst     : std_logic := '1';
    signal start   : std_logic := '0';
    signal op      : std_logic_vector(1 downto 0) := "00";
    signal a       : word_t := (others => '0');
    signal b       : word_t := (others => '0');
    signal consume : std_logic := '1';
    signal result  : word_t;
    signal busy    : std_logic;

    constant DIV_OP_DIV  : std_logic_vector(1 downto 0) := "00";
    constant DIV_OP_DIVU : std_logic_vector(1 downto 0) := "01";
    constant DIV_OP_REM  : std_logic_vector(1 downto 0) := "10";
    constant DIV_OP_REMU : std_logic_vector(1 downto 0) := "11";

    procedure check_div(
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
        -- After rising edge: operands latched, state transitions
        start_s <= '0';
        -- Wait for computation to complete (busy drops)
        wait for 1 ns;
        while busy_s = '1' loop
            wait until rising_edge(clk_s);
            wait for 1 ns;
        end loop;
        -- Result is valid (DONE state)
        assert result_s = expected
            report "FAIL: " & msg & ": expected " & to_hstring(expected) &
                   " got " & to_hstring(result_s)
            severity failure;
        -- Wait for DONE->IDLE transition before next test
        wait until rising_edge(clk_s);
    end procedure;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.quartz_div
        port map (
            clk     => clk,
            rst     => rst,
            start   => start,
            op      => op,
            a       => a,
            b       => b,
            consume => consume,
            result  => result,
            busy    => busy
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
        -- DIV (signed quotient)
        -- ============================================================
        report "=== DIV ===" severity note;

        -- 42 / 7 = 6
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"0000002A", x"00000007", x"00000006", "DIV 42/7");

        -- -42 / 7 = -6 (0xFFFFFFFA)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"FFFFFFD6", x"00000007", x"FFFFFFFA", "DIV -42/7");

        -- 42 / -7 = -6 (0xFFFFFFFA)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"0000002A", x"FFFFFFF9", x"FFFFFFFA", "DIV 42/-7");

        -- -42 / -7 = 6
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"FFFFFFD6", x"FFFFFFF9", x"00000006", "DIV -42/-7");

        -- 0 / 5 = 0
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"00000000", x"00000005", x"00000000", "DIV 0/5");

        -- 1 / 1 = 1
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"00000001", x"00000001", x"00000001", "DIV 1/1");

        -- 100 / 10 = 10
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"00000064", x"0000000A", x"0000000A", "DIV 100/10");

        -- ============================================================
        -- DIVU (unsigned quotient)
        -- ============================================================
        report "=== DIVU ===" severity note;

        -- 42 / 7 = 6
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"0000002A", x"00000007", x"00000006", "DIVU 42/7");

        -- 0xFFFFFFFF / 2 = 0x7FFFFFFF
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"FFFFFFFF", x"00000002", x"7FFFFFFF", "DIVU max/2");

        -- 0xFFFFFFFF / 1 = 0xFFFFFFFF
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"FFFFFFFF", x"00000001", x"FFFFFFFF", "DIVU max/1");

        -- 0x80000000 / 0x10000 = 0x8000
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"80000000", x"00010000", x"00008000", "DIVU 0x80000000/0x10000");

        -- ============================================================
        -- REM (signed remainder, sign = dividend sign)
        -- ============================================================
        report "=== REM ===" severity note;

        -- 43 % 7 = 1
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REM, x"0000002B", x"00000007", x"00000001", "REM 43%7");

        -- -43 % 7 = -1 (0xFFFFFFFF) — sign of remainder = sign of dividend
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REM, x"FFFFFFD5", x"00000007", x"FFFFFFFF", "REM -43%7");

        -- 43 % -7 = 1 — sign of remainder = sign of dividend (positive)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REM, x"0000002B", x"FFFFFFF9", x"00000001", "REM 43%-7");

        -- -43 % -7 = -1 (0xFFFFFFFF)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REM, x"FFFFFFD5", x"FFFFFFF9", x"FFFFFFFF", "REM -43%-7");

        -- 42 % 7 = 0 (exact division)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REM, x"0000002A", x"00000007", x"00000000", "REM 42%7");

        -- ============================================================
        -- REMU (unsigned remainder)
        -- ============================================================
        report "=== REMU ===" severity note;

        -- 43 % 7 = 1
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REMU, x"0000002B", x"00000007", x"00000001", "REMU 43%7");

        -- 0xFFFFFFFF % 2 = 1
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REMU, x"FFFFFFFF", x"00000002", x"00000001", "REMU max%2");

        -- 0xFFFFFFFF % 3 = 0
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REMU, x"FFFFFFFF", x"00000003", x"00000000", "REMU max%3");

        -- ============================================================
        -- Edge cases
        -- ============================================================
        report "=== Edge Cases ===" severity note;

        -- DIV by zero: quotient = 0xFFFFFFFF
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"0000002A", x"00000000", x"FFFFFFFF", "DIV by zero q");

        -- DIVU by zero: quotient = 0xFFFFFFFF
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"0000002A", x"00000000", x"FFFFFFFF", "DIVU by zero q");

        -- REM by zero: remainder = dividend
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REM, x"0000002A", x"00000000", x"0000002A", "REM by zero r");

        -- REMU by zero: remainder = dividend
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REMU, x"0000002A", x"00000000", x"0000002A", "REMU by zero r");

        -- Signed overflow: -2^31 / -1 = -2^31
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"80000000", x"FFFFFFFF", x"80000000", "DIV signed overflow q");

        -- Signed overflow: -2^31 % -1 = 0
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REM, x"80000000", x"FFFFFFFF", x"00000000", "REM signed overflow r");

        -- ============================================================
        -- CLZ-boundary vectors
        -- ============================================================
        report "=== CLZ boundary ===" severity note;

        -- 1 / 0xFFFFFFFF = 0 rem 1 (max CLZ skip, quotient=0)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"00000001", x"FFFFFFFF", x"00000000", "DIVU 1/max");
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REMU, x"00000001", x"FFFFFFFF", x"00000001", "REMU 1/max");

        -- 0xFFFFFFFF / 0xFFFFFFFF = 1 rem 0 (equal operands)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"FFFFFFFF", x"FFFFFFFF", x"00000001", "DIVU max/max");

        -- 7 / 0x80000000 = 0 rem 7 (small / large)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"00000007", x"80000000", x"00000000", "DIVU 7/0x80000000");
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REMU, x"00000007", x"80000000", x"00000007", "REMU 7/0x80000000");

        -- 0x80000000 / 1 = 0x80000000 (worst case: 32 iterations)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"80000000", x"00000001", x"80000000", "DIVU 0x80000000/1");

        -- 0x100 / 0x10 = 16 (power-of-2)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIVU, x"00000100", x"00000010", x"00000010", "DIVU 256/16");

        -- REMU 0x80000001 / 2 = 1 (large unsigned remainder test)
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_REMU, x"80000001", x"00000002", x"00000001", "REMU 0x80000001/2");

        -- ============================================================
        -- Back-to-back divisions
        -- ============================================================
        report "=== Back-to-back ===" severity note;

        -- Two consecutive divisions
        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"00000064", x"0000000A", x"0000000A", "DIV back-to-back 1");

        check_div(clk, start, op, a, b, result, busy,
            DIV_OP_DIV, x"0000000A", x"00000005", x"00000002", "DIV back-to-back 2");

        -- ============================================================
        -- DONE held during stall (consume='0')
        -- ============================================================
        report "=== DONE stall ===" severity note;

        -- Start 42/7 = 6
        a <= x"0000002A"; b <= x"00000007"; op <= DIV_OP_DIV;
        consume <= '0';  -- stall before DONE
        start <= '1';
        wait until rising_edge(clk);
        start <= '0';
        -- Wait for busy to drop (DONE state)
        wait for 1 ns;
        while busy = '1' loop
            wait until rising_edge(clk);
            wait for 1 ns;
        end loop;
        -- Result valid in DONE, consume held low
        assert result = x"00000006"
            report "FAIL: DONE stall result expected 6 got " & to_hstring(result)
            severity failure;
        -- Hold for 5 extra cycles, result must stay valid
        for i in 1 to 5 loop
            wait until rising_edge(clk);
            wait for 1 ns;
            assert result = x"00000006"
                report "FAIL: DONE stall result lost after " & integer'image(i) & " cycles"
                severity failure;
        end loop;
        -- Release consume
        consume <= '1';
        wait until rising_edge(clk);
        wait for 1 ns;
        -- Should now be IDLE (busy='0', result goes to 0)
        -- Next start should work
        consume <= '1';

        -- ============================================================
        -- Back-to-back with stall between
        -- ============================================================
        report "=== Back-to-back with stall ===" severity note;

        -- Start first div: 100/10 = 10
        a <= x"00000064"; b <= x"0000000A"; op <= DIV_OP_DIV;
        consume <= '0';
        start <= '1';
        wait until rising_edge(clk);
        start <= '0';
        wait for 1 ns;
        while busy = '1' loop
            wait until rising_edge(clk);
            wait for 1 ns;
        end loop;
        assert result = x"0000000A"
            report "FAIL: back-to-back stall div1 expected 10 got " & to_hstring(result)
            severity failure;
        -- Hold stall for 3 cycles
        for i in 1 to 3 loop
            wait until rising_edge(clk);
        end loop;
        -- Release consume, immediately start next
        consume <= '1';
        wait until rising_edge(clk);  -- DONE->IDLE transition
        -- Start second div: 10/5 = 2
        a <= x"0000000A"; b <= x"00000005"; op <= DIV_OP_DIV;
        start <= '1';
        wait until rising_edge(clk);
        start <= '0';
        wait for 1 ns;
        while busy = '1' loop
            wait until rising_edge(clk);
            wait for 1 ns;
        end loop;
        assert result = x"00000002"
            report "FAIL: back-to-back stall div2 expected 2 got " & to_hstring(result)
            severity failure;
        wait until rising_edge(clk);  -- DONE->IDLE

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
