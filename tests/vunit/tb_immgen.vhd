-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Immediate Generator Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_immgen is
end entity tb_immgen;

architecture sim of tb_immgen is

    signal instr : std_logic_vector(31 downto 0) := (others => '0');
    signal imm   : word_t;

    procedure check_imm(
        signal actual : in word_t;
        expected : word_t;
        msg : string
    ) is
    begin
        assert actual = expected
            report "FAIL: " & msg & ": expected " & to_hstring(expected) &
                   " got " & to_hstring(actual)
            severity failure;
    end procedure;

begin

    dut : entity work.quartz_immgen
        port map (instr => instr, imm => imm);

    stim_proc : process
    begin
        wait for 10 ns;

        -- I-type: addi x1, x0, 10 → imm = 10
        report "=== I-TYPE ===" severity note;
        instr <= x"00A00093";  -- addi x1, x0, 10
        wait for 1 ns;
        check_imm(imm, x"0000000A", "I-type imm=10");

        -- I-type negative: addi x1, x0, -1 → imm = 0xFFF sign-ext
        instr <= x"FFF00093";  -- addi x1, x0, -1
        wait for 1 ns;
        check_imm(imm, x"FFFFFFFF", "I-type imm=-1");

        -- I-type: lw x1, 4(x2) → imm = 4
        instr <= x"00412083";  -- lw x1, 4(x2)
        wait for 1 ns;
        check_imm(imm, x"00000004", "I-type load imm=4");

        -- S-type: sw x1, 8(x2) → imm = 8
        report "=== S-TYPE ===" severity note;
        instr <= x"00112423";  -- sw x1, 8(x2)
        wait for 1 ns;
        check_imm(imm, x"00000008", "S-type imm=8");

        -- S-type negative: sw x1, -4(x2)
        instr <= x"FE112E23";  -- sw x1, -4(x2)
        wait for 1 ns;
        check_imm(imm, x"FFFFFFFC", "S-type imm=-4");

        -- B-type: beq x0, x0, +8 → imm = 8
        report "=== B-TYPE ===" severity note;
        instr <= x"00000463";  -- beq x0, x0, +8
        wait for 1 ns;
        check_imm(imm, x"00000008", "B-type imm=8");

        -- B-type negative: beq x0, x0, -8
        instr <= x"FE000CE3";  -- beq x0, x0, -8
        wait for 1 ns;
        check_imm(imm, x"FFFFFFF8", "B-type imm=-8");

        -- U-type: lui x1, 0x12345 → imm = 0x12345000
        report "=== U-TYPE ===" severity note;
        instr <= x"123450B7";  -- lui x1, 0x12345
        wait for 1 ns;
        check_imm(imm, x"12345000", "U-type imm=0x12345000");

        -- U-type: auipc x1, 0xFFFFF → imm = 0xFFFFF000
        instr <= x"FFFFF097";  -- auipc x1, 0xFFFFF
        wait for 1 ns;
        check_imm(imm, x"FFFFF000", "U-type imm=0xFFFFF000");

        -- J-type: jal x1, +4 → imm = 4
        report "=== J-TYPE ===" severity note;
        instr <= x"004000EF";  -- jal x1, +4
        wait for 1 ns;
        check_imm(imm, x"00000004", "J-type imm=4");

        -- J-type negative: jal x0, -4
        instr <= x"FFDFF06F";  -- jal x0, -4
        wait for 1 ns;
        check_imm(imm, x"FFFFFFFC", "J-type imm=-4");

        -- J-type: jal x1, +20
        instr <= x"014000EF";  -- jal x1, +20
        wait for 1 ns;
        check_imm(imm, x"00000014", "J-type imm=20");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
