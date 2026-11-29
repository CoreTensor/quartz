-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32M Multiply Unit
-- VHDL-2008
-- 1-stall-cycle pipelined multiplier targeting ECP5 MULT18X18D inference
-- Single signed(33) * signed(33) expression; operands conditioned for
-- MUL/MULH (signed x signed), MULHSU (signed x unsigned), MULHU (unsigned x unsigned)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_mul is
    port (
        clk    : in  std_logic;
        rst    : in  std_logic;
        start  : in  std_logic;
        op     : in  std_logic_vector(1 downto 0);  -- funct3[1:0]
        a      : in  word_t;                         -- rs1 (forwarded)
        b      : in  word_t;                         -- rs2 (forwarded)
        result : out word_t;
        busy   : out std_logic
    );
end entity quartz_mul;

architecture rtl of quartz_mul is

    -- op encoding (matches funct3[1:0])
    constant MUL_OP_MUL    : std_logic_vector(1 downto 0) := "00";
    constant MUL_OP_MULH   : std_logic_vector(1 downto 0) := "01";
    constant MUL_OP_MULHSU : std_logic_vector(1 downto 0) := "10";
    constant MUL_OP_MULHU  : std_logic_vector(1 downto 0) := "11";

    type state_t is (IDLE, COMPUTING);
    signal state : state_t := IDLE;

    -- Registered operands (33-bit: 32 data + 1 sign/zero)
    signal a_ext_reg : signed(32 downto 0) := (others => '0');
    signal b_ext_reg : signed(32 downto 0) := (others => '0');
    signal op_reg    : std_logic_vector(1 downto 0) := "00";

    -- Product: 33 * 33 = 66 bits
    signal prod : signed(65 downto 0) := (others => '0');

begin

    -- Combinational multiply from registered operands (DSP inference)
    prod <= a_ext_reg * b_ext_reg;

    -- Result mux: [31:0] for MUL, [63:32] for MULH/MULHSU/MULHU
    result <= std_logic_vector(prod(31 downto 0)) when op_reg = MUL_OP_MUL
              else std_logic_vector(prod(63 downto 32));

    -- Busy: combinational, 1 cycle only (start in IDLE)
    busy <= start when state = IDLE else '0';

    -- FSM + operand registration
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= IDLE;
                a_ext_reg <= (others => '0');
                b_ext_reg <= (others => '0');
                op_reg <= "00";
            else
                case state is
                    when IDLE =>
                        if start = '1' then
                            -- Latch operands with sign conditioning
                            op_reg <= op;
                            case op is
                                when MUL_OP_MUL | MUL_OP_MULH =>
                                    -- signed x signed
                                    a_ext_reg <= resize(signed(a), 33);
                                    b_ext_reg <= resize(signed(b), 33);
                                when MUL_OP_MULHSU =>
                                    -- signed x unsigned
                                    a_ext_reg <= resize(signed(a), 33);
                                    b_ext_reg <= signed('0' & unsigned(b));
                                when MUL_OP_MULHU =>
                                    -- unsigned x unsigned
                                    a_ext_reg <= signed('0' & unsigned(a));
                                    b_ext_reg <= signed('0' & unsigned(b));
                                when others =>
                                    null;
                            end case;
                            state <= COMPUTING;
                        end if;

                    when COMPUTING =>
                        -- Result available combinationally; advance
                        state <= IDLE;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
