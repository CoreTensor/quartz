-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32M Division Unit — Restoring divider + CLZ early termination
-- VHDL-2008
-- Produces 1 quotient bit per cycle. CLZ skip reduces iteration count.
-- A normal divide runs 32 - clz(|dividend|) iterations after one setup cycle,
-- then a DONE cycle: 34 cycles worst case (dividend MSB set), 2 for div-by-zero,
-- signed overflow or zero dividend.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_div is
    port (
        clk    : in  std_logic;
        rst    : in  std_logic;
        start  : in  std_logic;
        op     : in  std_logic_vector(1 downto 0);  -- 00=DIV 01=DIVU 10=REM 11=REMU
        a       : in  word_t;                         -- rs1 (dividend)
        b       : in  word_t;                         -- rs2 (divisor)
        consume : in  std_logic;                      -- consumer ready (DONE->IDLE guard)
        result  : out word_t;
        busy    : out std_logic
    );
end entity quartz_div;

architecture rtl of quartz_div is

    type state_t is (IDLE, COMPUTING, DONE);
    signal state : state_t := IDLE;

    -- Division registers
    signal partial_rem : unsigned(32 downto 0) := (others => '0');
    signal quotient    : unsigned(31 downto 0) := (others => '0');
    signal divisor_reg : unsigned(31 downto 0) := (others => '0');
    signal count       : unsigned(5 downto 0)  := (others => '0');

    -- Operation and sign tracking
    signal op_reg    : std_logic_vector(1 downto 0) := "00";
    signal negate_q  : std_logic := '0';
    signal negate_r  : std_logic := '0';

    -- Edge case (div-by-zero, signed overflow, zero dividend)
    signal edge_case  : std_logic := '0';
    signal result_reg : word_t := (others => '0');

    -- Count leading zeros of a 32-bit unsigned value
    function clz32(x : unsigned(31 downto 0)) return unsigned is
        variable n : unsigned(4 downto 0);
        variable v : unsigned(31 downto 0);
    begin
        n := "00000";
        v := x;
        if v(31 downto 16) = x"0000" then n := n + 16; v := v(15 downto 0) & x"0000"; end if;
        if v(31 downto 24) = x"00"   then n := n + 8;  v := v(23 downto 0) & x"00";   end if;
        if v(31 downto 28) = x"0"    then n := n + 4;  v := v(27 downto 0) & x"0";    end if;
        if v(31 downto 30) = "00"    then n := n + 2;  v := v(29 downto 0) & "00";     end if;
        if v(31) = '0'               then n := n + 1;                                   end if;
        return n;
    end function;

begin

    -- Busy: high during COMPUTING and during the IDLE setup cycle
    busy <= '1' when state = COMPUTING else
            start when state = IDLE else '0';

    -- Result: combinational output in DONE state
    process(all)
    begin
        if state = DONE then
            if edge_case = '1' then
                result <= result_reg;
            elsif op_reg(1) = '0' then
                -- DIV/DIVU: return quotient
                if negate_q = '1' then
                    result <= std_logic_vector(0 - quotient);
                else
                    result <= std_logic_vector(quotient);
                end if;
            else
                -- REM/REMU: return remainder
                if negate_r = '1' then
                    result <= std_logic_vector(0 - unsigned(partial_rem(31 downto 0)));
                else
                    result <= std_logic_vector(partial_rem(31 downto 0));
                end if;
            end if;
        else
            result <= (others => '0');
        end if;
    end process;

    -- FSM + division iteration
    process(clk)
        variable neg_q_v     : std_logic;
        variable neg_r_v     : std_logic;
        variable abs_a_v     : unsigned(31 downto 0);
        variable abs_b_v     : unsigned(31 downto 0);
        variable clz_a_v     : unsigned(4 downto 0);
        variable clz_b_v     : unsigned(4 downto 0);
        variable skip_v      : unsigned(4 downto 0);
        variable iters_v     : unsigned(5 downto 0);
        variable shifted_rem : unsigned(32 downto 0);
        variable trial       : unsigned(32 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state       <= IDLE;
                partial_rem <= (others => '0');
                quotient    <= (others => '0');
                divisor_reg <= (others => '0');
                count       <= (others => '0');
                op_reg      <= "00";
                negate_q    <= '0';
                negate_r    <= '0';
                edge_case   <= '0';
                result_reg  <= (others => '0');
            else
                case state is
                    when IDLE =>
                        if start = '1' then
                            op_reg <= op;

                            -- Edge case: division by zero
                            if b = x"00000000" then
                                edge_case <= '1';
                                if op(1) = '0' then
                                    result_reg <= x"FFFFFFFF";  -- quotient = all-ones
                                else
                                    result_reg <= a;             -- remainder = dividend
                                end if;
                                state <= DONE;

                            -- Edge case: signed overflow (-2^31 / -1)
                            elsif op(0) = '0'
                                  and a = x"80000000"
                                  and b = x"FFFFFFFF" then
                                edge_case <= '1';
                                if op(1) = '0' then
                                    result_reg <= x"80000000";  -- quotient = -2^31
                                else
                                    result_reg <= x"00000000";  -- remainder = 0
                                end if;
                                state <= DONE;

                            -- Normal division
                            else
                                edge_case <= '0';

                                -- Convert operands to unsigned
                                neg_q_v := '0';
                                neg_r_v := '0';
                                abs_a_v := unsigned(a);
                                abs_b_v := unsigned(b);

                                if op(0) = '0' then  -- Signed ops (DIV/REM)
                                    if a(31) = '1' then
                                        abs_a_v := unsigned(not a) + 1;
                                        neg_q_v := '1';
                                        neg_r_v := '1';
                                    end if;
                                    if b(31) = '1' then
                                        abs_b_v := unsigned(not b) + 1;
                                        neg_q_v := not neg_q_v;
                                    end if;
                                end if;

                                negate_q <= neg_q_v;
                                negate_r <= neg_r_v;

                                -- Zero dividend fast path
                                if abs_a_v = 0 then
                                    edge_case <= '1';
                                    result_reg <= x"00000000";
                                    state <= DONE;
                                else
                                    -- CLZ early termination:
                                    -- The first clz_a iterations always produce quotient bit 0
                                    -- (partial_rem=0, dividend MSBs are 0, trial always fails).
                                    -- Skip them by pre-shifting the dividend.
                                    clz_a_v := clz32(abs_a_v);

                                    skip_v := clz_a_v;

                                    -- Iterations = 31 - skip (count goes from iters down to 0)
                                    iters_v := ('0' & to_unsigned(31, 5)) - ('0' & skip_v);

                                    -- Pre-shift: put dividend bits into quotient register
                                    -- left-shifted by skip so MSB is the first significant bit
                                    quotient    <= shift_left(abs_a_v, to_integer(skip_v));
                                    divisor_reg <= abs_b_v;
                                    partial_rem <= (others => '0');
                                    count       <= iters_v;
                                    state       <= COMPUTING;
                                end if;
                            end if;
                        end if;

                    when COMPUTING =>
                        -- Restoring binary division: one bit per cycle
                        -- Shift {partial_rem, quotient} left by 1
                        shifted_rem := partial_rem(31 downto 0) & quotient(31);

                        -- Trial subtraction
                        trial := shifted_rem - ('0' & divisor_reg);

                        if trial(32) = '0' then
                            -- No underflow: quotient bit = 1
                            partial_rem <= trial;
                            quotient    <= quotient(30 downto 0) & '1';
                        else
                            -- Underflow: restore, quotient bit = 0
                            partial_rem <= shifted_rem;
                            quotient    <= quotient(30 downto 0) & '0';
                        end if;

                        if count = 0 then
                            state <= DONE;
                        else
                            count <= count - 1;
                        end if;

                    when DONE =>
                        if consume = '1' then
                            state <= IDLE;
                        end if;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
