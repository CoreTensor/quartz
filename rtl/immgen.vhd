-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Immediate Generator
-- VHDL-2008
-- Combinational: opcode -> I/S/B/U/J format immediate

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_immgen is
    port (
        instr : in  std_logic_vector(31 downto 0);
        imm   : out word_t
    );
end entity quartz_immgen;

architecture rtl of quartz_immgen is
begin

    process(all)
        variable opcode : std_logic_vector(6 downto 0);
    begin
        opcode := instr(6 downto 0);
        case opcode is
            when OP_OP_IMM | OP_LOAD | OP_JALR =>
                imm <= rv_imm_i(instr);
            when OP_STORE =>
                imm <= rv_imm_s(instr);
            when OP_BRANCH =>
                imm <= rv_imm_b(instr);
            when OP_LUI | OP_AUIPC =>
                imm <= rv_imm_u(instr);
            when OP_JAL =>
                imm <= rv_imm_j(instr);
            when OP_SYSTEM =>
                -- CSR immediate (zero-extended uimm in bits [19:15])
                imm <= rv_imm_i(instr);
            when others =>
                imm <= (others => '0');
        end case;
    end process;

end architecture rtl;
