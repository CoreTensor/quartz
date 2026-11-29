-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I ALU
-- VHDL-2008
-- Combinational 32-bit ALU

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_alu is
    port (
        op            : in  alu_op_t;
        a             : in  word_t;
        b             : in  word_t;
        pc            : in  word_t;
        is_compressed : in  std_logic;
        result        : out word_t;
        flags         : out std_logic_vector(3 downto 0)  -- (3)zero (2)negative (1)carry (0)overflow
    );
end entity quartz_alu;

architecture rtl of quartz_alu is

    -- Shift amount (lower 5 bits for RV32I)
    constant SHAMT_BITS : natural := 5;

begin

    -- Branch flags: always computed from a - b (33-bit subtraction)
    process(all)
        variable diff_ext : unsigned(32 downto 0);
    begin
        diff_ext := ('0' & unsigned(a)) - ('0' & unsigned(b));
        -- (3) zero: a == b (reduction OR avoids NUMERIC_STD metavalue assertion)
        flags(3) <= not (or std_logic_vector(diff_ext(31 downto 0)));
        -- (2) negative: sign of result
        flags(2) <= std_logic(diff_ext(31));
        -- (1) carry: no borrow (a >= b unsigned)
        flags(1) <= not std_logic(diff_ext(32));
        -- (0) overflow: signed overflow
        flags(0) <= (a(31) xor b(31)) and (a(31) xor std_logic(diff_ext(31)));
    end process;

    process(all)
        variable temp : word_t;
    begin
        temp := (others => '0');

        case op is
            when ALU_ADD =>
                temp := std_logic_vector(unsigned(a) + unsigned(b));

            when ALU_SUB =>
                temp := std_logic_vector(unsigned(a) - unsigned(b));

            when ALU_SLL =>
                temp := std_logic_vector(shift_left(unsigned(a),
                    to_integer(unsigned(b(SHAMT_BITS-1 downto 0)))));

            when ALU_SRL =>
                temp := std_logic_vector(shift_right(unsigned(a),
                    to_integer(unsigned(b(SHAMT_BITS-1 downto 0)))));

            when ALU_SRA =>
                temp := std_logic_vector(shift_right(signed(a),
                    to_integer(unsigned(b(SHAMT_BITS-1 downto 0)))));

            when ALU_AND =>
                temp := a and b;

            when ALU_OR =>
                temp := a or b;

            when ALU_XOR =>
                temp := a xor b;

            when ALU_SLT =>
                if signed(a) < signed(b) then
                    temp := x"00000001";
                end if;

            when ALU_SLTU =>
                if unsigned(a) < unsigned(b) then
                    temp := x"00000001";
                end if;

            when ALU_LUI =>
                temp := b;

            when ALU_AUIPC =>
                temp := std_logic_vector(unsigned(pc) + unsigned(b));

            when ALU_JAL | ALU_JALR =>
                -- Link value: PC + 2 (compressed) or PC + 4 (32-bit)
                if is_compressed = '1' then
                    temp := std_logic_vector(unsigned(pc) + 2);
                else
                    temp := std_logic_vector(unsigned(pc) + 4);
                end if;

            when others =>
                -- ALU_NOP: returns 0
                temp := (others => '0');
        end case;

        result <= temp;
    end process;

end architecture rtl;
