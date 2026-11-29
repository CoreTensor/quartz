-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I ALU Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_alu is
end entity tb_alu;

architecture sim of tb_alu is

    signal op            : alu_op_t := ALU_ADD;
    signal a             : word_t := (others => '0');
    signal b             : word_t := (others => '0');
    signal pc            : word_t := (others => '0');
    signal is_compressed : std_logic := '0';
    signal result        : word_t;
    signal flags         : std_logic_vector(3 downto 0);

    constant ZERO       : word_t := x"00000000";
    constant ONE        : word_t := x"00000001";
    constant NEG_ONE    : word_t := x"FFFFFFFF";
    constant MAX_SIGNED : word_t := x"7FFFFFFF";
    constant MIN_SIGNED : word_t := x"80000000";

    procedure check_result(
        signal res : in word_t;
        expected : word_t;
        msg : string
    ) is
    begin
        assert res = expected
            report "FAIL: " & msg & ": expected " & to_hstring(expected) &
                   " got " & to_hstring(res)
            severity failure;
    end procedure;

begin

    dut : entity work.quartz_alu
        port map (op => op, a => a, b => b, pc => pc,
                  is_compressed => is_compressed, result => result, flags => flags);

    stim_proc : process
    begin
        wait for 10 ns;

        -- ADD
        report "=== ADD ===" severity note;
        op <= ALU_ADD; a <= x"00000001"; b <= x"00000002"; wait for 1 ns;
        check_result(result, x"00000003", "ADD 1+2");
        a <= NEG_ONE; b <= ONE; wait for 1 ns;
        check_result(result, ZERO, "ADD -1+1");
        a <= NEG_ONE; b <= NEG_ONE; wait for 1 ns;
        check_result(result, x"FFFFFFFE", "ADD -1+(-1)");
        a <= MAX_SIGNED; b <= ONE; wait for 1 ns;
        check_result(result, MIN_SIGNED, "ADD overflow");
        a <= ZERO; b <= ZERO; wait for 1 ns;
        check_result(result, ZERO, "ADD 0+0");

        -- SUB
        report "=== SUB ===" severity note;
        op <= ALU_SUB; a <= x"00000005"; b <= x"00000003"; wait for 1 ns;
        check_result(result, x"00000002", "SUB 5-3");
        a <= ZERO; b <= ONE; wait for 1 ns;
        check_result(result, NEG_ONE, "SUB 0-1");
        a <= x"DEADBEEF"; b <= x"DEADBEEF"; wait for 1 ns;
        check_result(result, ZERO, "SUB X-X");
        a <= MIN_SIGNED; b <= ONE; wait for 1 ns;
        check_result(result, MAX_SIGNED, "SUB underflow");

        -- SLL
        report "=== SLL ===" severity note;
        op <= ALU_SLL; a <= ONE; b <= ZERO; wait for 1 ns;
        check_result(result, ONE, "SLL 1<<0");
        a <= ONE; b <= x"00000003"; wait for 1 ns;
        check_result(result, x"00000008", "SLL 1<<3");
        a <= ONE; b <= x"0000001F"; wait for 1 ns;
        check_result(result, MIN_SIGNED, "SLL 1<<31");
        -- Only lower 5 bits used
        a <= ONE; b <= x"00000020"; wait for 1 ns;
        check_result(result, ONE, "SLL 1<<32 wraps to 0");
        for i in 0 to 31 loop
            a <= ONE; b <= std_logic_vector(to_unsigned(i, 32)); wait for 1 ns;
            assert result = std_logic_vector(shift_left(unsigned(ONE), i))
                report "FAIL: SLL 1<<" & integer'image(i) severity failure;
        end loop;

        -- SRL
        report "=== SRL ===" severity note;
        op <= ALU_SRL; a <= MIN_SIGNED; b <= ONE; wait for 1 ns;
        check_result(result, x"40000000", "SRL MSB>>1");
        a <= NEG_ONE; b <= x"00000004"; wait for 1 ns;
        check_result(result, x"0FFFFFFF", "SRL -1>>4");
        a <= NEG_ONE; b <= x"0000001F"; wait for 1 ns;
        check_result(result, ONE, "SRL -1>>31");

        -- SRA
        report "=== SRA ===" severity note;
        op <= ALU_SRA; a <= MIN_SIGNED; b <= ONE; wait for 1 ns;
        check_result(result, x"C0000000", "SRA MIN>>1");
        a <= NEG_ONE; b <= x"00000004"; wait for 1 ns;
        check_result(result, NEG_ONE, "SRA -1>>4 stays -1");
        a <= x"00000010"; b <= x"00000002"; wait for 1 ns;
        check_result(result, x"00000004", "SRA positive>>2");
        a <= MIN_SIGNED; b <= x"0000001F"; wait for 1 ns;
        check_result(result, NEG_ONE, "SRA MIN>>31");

        -- AND
        report "=== AND ===" severity note;
        op <= ALU_AND; a <= x"000000FF"; b <= x"000000F0"; wait for 1 ns;
        check_result(result, x"000000F0", "AND FF&F0");
        a <= x"AAAAAAAA"; b <= x"55555555"; wait for 1 ns;
        check_result(result, ZERO, "AND alternating");
        a <= NEG_ONE; b <= x"0F0F0F0F"; wait for 1 ns;
        check_result(result, x"0F0F0F0F", "AND -1&pattern");

        -- OR
        report "=== OR ===" severity note;
        op <= ALU_OR; a <= x"000000F0"; b <= x"0000000F"; wait for 1 ns;
        check_result(result, x"000000FF", "OR F0|0F");
        a <= x"AAAAAAAA"; b <= x"55555555"; wait for 1 ns;
        check_result(result, NEG_ONE, "OR alternating");

        -- XOR
        report "=== XOR ===" severity note;
        op <= ALU_XOR; a <= x"000000FF"; b <= x"000000F0"; wait for 1 ns;
        check_result(result, x"0000000F", "XOR FF^F0");
        a <= x"DEADBEEF"; b <= x"DEADBEEF"; wait for 1 ns;
        check_result(result, ZERO, "XOR X^X");

        -- SLT
        report "=== SLT ===" severity note;
        op <= ALU_SLT; a <= ONE; b <= x"00000002"; wait for 1 ns;
        check_result(result, ONE, "SLT 1<2");
        a <= x"00000002"; b <= ONE; wait for 1 ns;
        check_result(result, ZERO, "SLT 2<1");
        a <= ONE; b <= ONE; wait for 1 ns;
        check_result(result, ZERO, "SLT 1<1");
        a <= MIN_SIGNED; b <= ONE; wait for 1 ns;
        check_result(result, ONE, "SLT MIN<1");
        a <= ONE; b <= MIN_SIGNED; wait for 1 ns;
        check_result(result, ZERO, "SLT 1<MIN");
        a <= NEG_ONE; b <= ZERO; wait for 1 ns;
        check_result(result, ONE, "SLT -1<0");

        -- SLTU
        report "=== SLTU ===" severity note;
        op <= ALU_SLTU; a <= ONE; b <= x"00000002"; wait for 1 ns;
        check_result(result, ONE, "SLTU 1<2");
        a <= ONE; b <= MIN_SIGNED; wait for 1 ns;
        check_result(result, ONE, "SLTU 1<0x80000000");
        a <= MIN_SIGNED; b <= ONE; wait for 1 ns;
        check_result(result, ZERO, "SLTU 0x80000000<1");
        a <= ZERO; b <= NEG_ONE; wait for 1 ns;
        check_result(result, ONE, "SLTU 0<MAX");

        -- LUI
        report "=== LUI ===" severity note;
        op <= ALU_LUI; a <= x"DEADBEEF"; b <= x"12345000"; wait for 1 ns;
        check_result(result, x"12345000", "LUI passthrough B");

        -- AUIPC
        report "=== AUIPC ===" severity note;
        op <= ALU_AUIPC; pc <= x"80001000"; b <= x"00005000"; wait for 1 ns;
        check_result(result, x"80006000", "AUIPC pc+imm");
        pc <= ZERO;

        -- JAL / JALR (link = PC + 4 for 32-bit, PC + 2 for compressed)
        report "=== JAL/JALR ===" severity note;
        is_compressed <= '0';
        op <= ALU_JAL; pc <= x"80001000"; wait for 1 ns;
        check_result(result, x"80001004", "JAL pc+4");
        op <= ALU_JALR; pc <= x"80002000"; wait for 1 ns;
        check_result(result, x"80002004", "JALR pc+4");
        -- Compressed: link = PC + 2
        is_compressed <= '1';
        op <= ALU_JAL; pc <= x"80001000"; wait for 1 ns;
        check_result(result, x"80001002", "JAL pc+2 (compressed)");
        op <= ALU_JALR; pc <= x"80002000"; wait for 1 ns;
        check_result(result, x"80002002", "JALR pc+2 (compressed)");
        is_compressed <= '0';
        pc <= ZERO;

        -- NOP
        report "=== NOP ===" severity note;
        op <= ALU_NOP; a <= x"DEADBEEF"; b <= x"CAFEBABE"; wait for 1 ns;
        check_result(result, ZERO, "NOP returns zero");

        -- FLAGS (always computed from a - b)
        report "=== FLAGS ===" severity note;
        -- Equal: zero=1, negative=0, carry=1, overflow=0
        a <= x"00000005"; b <= x"00000005"; wait for 1 ns;
        assert flags(3) = '1' report "FAIL: flags zero (equal)" severity failure;
        assert flags(2) = '0' report "FAIL: flags neg (equal)" severity failure;
        assert flags(1) = '1' report "FAIL: flags carry (equal)" severity failure;
        assert flags(0) = '0' report "FAIL: flags overflow (equal)" severity failure;

        -- a > b unsigned: zero=0, carry=1
        a <= x"00000010"; b <= x"00000005"; wait for 1 ns;
        assert flags(3) = '0' report "FAIL: flags zero (a>b)" severity failure;
        assert flags(1) = '1' report "FAIL: flags carry (a>b unsigned)" severity failure;

        -- a < b unsigned: zero=0, carry=0 (borrow)
        a <= x"00000005"; b <= x"00000010"; wait for 1 ns;
        assert flags(3) = '0' report "FAIL: flags zero (a<b)" severity failure;
        assert flags(1) = '0' report "FAIL: flags carry (a<b unsigned borrow)" severity failure;

        -- Signed overflow: 0x7FFFFFFF - 0xFFFFFFFF = 0x80000000 (pos - neg = neg: overflow)
        a <= MAX_SIGNED; b <= NEG_ONE; wait for 1 ns;
        assert flags(0) = '1' report "FAIL: flags overflow (pos-neg=neg)" severity failure;

        -- Signed overflow: 0x80000000 - 0x00000001 = 0x7FFFFFFF (neg - pos = pos: overflow)
        a <= MIN_SIGNED; b <= ONE; wait for 1 ns;
        assert flags(0) = '1' report "FAIL: flags overflow (neg-pos=pos)" severity failure;

        -- No overflow: 5 - 3 = 2
        a <= x"00000005"; b <= x"00000003"; wait for 1 ns;
        assert flags(0) = '0' report "FAIL: flags no overflow (5-3)" severity failure;
        assert flags(2) = '0' report "FAIL: flags negative (5-3)" severity failure;

        -- Negative result: 3 - 5 = -2
        a <= x"00000003"; b <= x"00000005"; wait for 1 ns;
        assert flags(2) = '1' report "FAIL: flags negative (3-5)" severity failure;

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
