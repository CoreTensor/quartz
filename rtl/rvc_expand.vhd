-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32C Compressed Instruction Expander
-- VHDL-2008
-- Pure combinational: 16-bit RVC → 32-bit RV32I/M expansion
-- Illegal RVC encodings produce 0x00000000 (all-zero → illegal opcode)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity quartz_rvc_expand is
    port (
        instr16 : in  std_logic_vector(15 downto 0);
        instr32 : out std_logic_vector(31 downto 0);
        illegal : out std_logic
    );
end entity quartz_rvc_expand;

architecture rtl of quartz_rvc_expand is

    -- Compressed register mapping: 3-bit → 5-bit (x8-x15)
    function creg(r : std_logic_vector(2 downto 0)) return std_logic_vector is
    begin
        return "01" & r;
    end function;

    -- Zero-extend helper
    function zext(v : std_logic_vector; w : natural) return std_logic_vector is
        variable result : std_logic_vector(w-1 downto 0) := (others => '0');
    begin
        result(v'length-1 downto 0) := v;
        return result;
    end function;

    -- Sign-extend helper
    function sext(v : std_logic_vector; w : natural) return std_logic_vector is
        variable result : std_logic_vector(w-1 downto 0) := (others => v(v'left));
    begin
        result(v'length-1 downto 0) := v;
        return result;
    end function;

    signal quadrant : std_logic_vector(1 downto 0);
    signal funct3   : std_logic_vector(2 downto 0);

begin

    quadrant <= instr16(1 downto 0);
    funct3   <= instr16(15 downto 13);

    process(all)
        variable out_v   : std_logic_vector(31 downto 0);
        variable ill_v   : std_logic;
        variable rd_rs1  : std_logic_vector(4 downto 0);
        variable rs2     : std_logic_vector(4 downto 0);
        variable rd_p    : std_logic_vector(4 downto 0);  -- compressed rd'
        variable rs1_p   : std_logic_vector(4 downto 0);  -- compressed rs1'
        variable rs2_p   : std_logic_vector(4 downto 0);  -- compressed rs2'
        variable imm     : std_logic_vector(31 downto 0);
        variable nzuimm  : std_logic_vector(9 downto 0);
        variable off     : std_logic_vector(6 downto 0);
    begin
        out_v := (others => '0');
        ill_v := '0';

        -- Full-width register fields
        rd_rs1 := instr16(11 downto 7);
        rs2    := instr16(6 downto 2);

        -- Compressed register fields (map to x8-x15)
        rd_p  := creg(instr16(4 downto 2));
        rs1_p := creg(instr16(9 downto 7));
        rs2_p := creg(instr16(4 downto 2));

        case quadrant is

            -- =================================================================
            -- Quadrant 0 (bits[1:0] = "00")
            -- =================================================================
            when "00" =>
                case funct3 is
                    -- C.ADDI4SPN: addi rd', x2, nzuimm
                    when "000" =>
                        -- nzuimm[5:4|9:6|2|3] = instr16[12:5]
                        nzuimm := (others => '0');
                        nzuimm(5 downto 4) := instr16(12 downto 11);
                        nzuimm(9 downto 6) := instr16(10 downto 7);
                        nzuimm(2)          := instr16(6);
                        nzuimm(3)          := instr16(5);
                        if unsigned(nzuimm) = 0 then
                            out_v := (others => '0');
                            ill_v := '1';
                        else
                            -- addi rd', x2, nzuimm
                            imm := zext(nzuimm, 32);
                            out_v := imm(11 downto 0) & "00010" & "000" & rd_p & "0010011";
                        end if;

                    -- C.LW: lw rd', offset(rs1')
                    when "010" =>
                        -- offset[5:3|2|6] = instr16[12:10|6|5]
                        off := (others => '0');
                        off(5 downto 3) := instr16(12 downto 10);
                        off(2)          := instr16(6);
                        off(6)          := instr16(5);
                        imm := zext(off, 32);
                        out_v := imm(11 downto 0) & rs1_p & "010" & rd_p & "0000011";

                    -- C.SW: sw rs2', offset(rs1')
                    when "110" =>
                        -- offset[5:3|2|6] = instr16[12:10|6|5]
                        off := (others => '0');
                        off(5 downto 3) := instr16(12 downto 10);
                        off(2)          := instr16(6);
                        off(6)          := instr16(5);
                        imm := zext(off, 32);
                        -- S-type: imm[11:5] | rs2 | rs1 | f3 | imm[4:0] | opcode
                        out_v := imm(11 downto 5) & rs2_p & rs1_p & "010" & imm(4 downto 0) & "0100011";

                    when others =>
                        out_v := (others => '0');
                        ill_v := '1';
                end case;

            -- =================================================================
            -- Quadrant 1 (bits[1:0] = "01")
            -- =================================================================
            when "01" =>
                case funct3 is
                    -- C.NOP / C.ADDI: addi rd, rd, nzimm
                    when "000" =>
                        -- nzimm[5] = instr16[12], nzimm[4:0] = instr16[6:2]
                        imm := sext(instr16(12) & instr16(6 downto 2), 32);
                        -- C.NOP when rd=0, C.ADDI otherwise (both valid)
                        out_v := imm(11 downto 0) & rd_rs1 & "000" & rd_rs1 & "0010011";

                    -- C.JAL: jal x1, offset (RV32 only)
                    when "001" =>
                        -- offset[11|4|9:8|10|6|7|3:1|5]
                        imm := (others => instr16(12));  -- sign-extend
                        imm(11)          := instr16(12);
                        imm(4)           := instr16(11);
                        imm(9 downto 8)  := instr16(10 downto 9);
                        imm(10)          := instr16(8);
                        imm(6)           := instr16(7);
                        imm(7)           := instr16(6);
                        imm(3 downto 1)  := instr16(5 downto 3);
                        imm(5)           := instr16(2);
                        imm(0)           := '0';
                        -- J-type: imm[20|10:1|11|19:12] | rd | opcode
                        out_v := imm(20) & imm(10 downto 1) & imm(11) & imm(19 downto 12)
                                 & "00001" & "1101111";

                    -- C.LI: addi rd, x0, imm
                    when "010" =>
                        imm := sext(instr16(12) & instr16(6 downto 2), 32);
                        out_v := imm(11 downto 0) & "00000" & "000" & rd_rs1 & "0010011";

                    -- C.LUI / C.ADDI16SP
                    when "011" =>
                        if rd_rs1 = "00010" then
                            -- C.ADDI16SP: addi x2, x2, nzimm
                            -- nzimm[9] = instr16[12], [4|6|8:7|5] = instr16[6:2]
                            imm := (others => instr16(12));  -- sign-extend
                            imm(9) := instr16(12);
                            imm(4) := instr16(6);
                            imm(6) := instr16(5);
                            imm(8 downto 7) := instr16(4 downto 3);
                            imm(5) := instr16(2);
                            imm(3 downto 0) := "0000";
                            if imm(9 downto 4) = "000000" then
                                -- nzimm=0 is reserved
                                out_v := (others => '0');
                                ill_v := '1';
                            else
                                out_v := imm(11 downto 0) & "00010" & "000" & "00010" & "0010011";
                            end if;
                        else
                            -- C.LUI: lui rd, nzimm
                            -- nzimm[17] = instr16[12], nzimm[16:12] = instr16[6:2]
                            imm := (others => instr16(12));  -- sign-extend
                            imm(17)           := instr16(12);
                            imm(16 downto 12) := instr16(6 downto 2);
                            imm(11 downto 0)  := (others => '0');
                            if instr16(12) = '0' and instr16(6 downto 2) = "00000" then
                                -- nzimm=0 is reserved
                                out_v := (others => '0');
                                ill_v := '1';
                            else
                                out_v := imm(31 downto 12) & rd_rs1 & "0110111";
                            end if;
                        end if;

                    -- C.SRLI, C.SRAI, C.ANDI, C.SUB, C.XOR, C.OR, C.AND
                    when "100" =>
                        case instr16(11 downto 10) is
                            -- C.SRLI: srli rd', rd', shamt
                            when "00" =>
                                -- shamt[5] = instr16[12], shamt[4:0] = instr16[6:2]
                                -- RV32C: shamt[5] must be 0
                                if instr16(12) = '1' then
                                    out_v := (others => '0');
                                    ill_v := '1';
                                else
                                    out_v := "0000000" & instr16(6 downto 2) & rs1_p & "101" & rs1_p & "0010011";
                                end if;

                            -- C.SRAI: srai rd', rd', shamt
                            when "01" =>
                                if instr16(12) = '1' then
                                    out_v := (others => '0');
                                    ill_v := '1';
                                else
                                    out_v := "0100000" & instr16(6 downto 2) & rs1_p & "101" & rs1_p & "0010011";
                                end if;

                            -- C.ANDI: andi rd', rd', imm
                            when "10" =>
                                imm := sext(instr16(12) & instr16(6 downto 2), 32);
                                out_v := imm(11 downto 0) & rs1_p & "111" & rs1_p & "0010011";

                            -- C.SUB, C.XOR, C.OR, C.AND
                            when "11" =>
                                case instr16(6 downto 5) is
                                    -- C.SUB: sub rd', rd', rs2'
                                    when "00" =>
                                        out_v := "0100000" & rs2_p & rs1_p & "000" & rs1_p & "0110011";
                                    -- C.XOR: xor rd', rd', rs2'
                                    when "01" =>
                                        out_v := "0000000" & rs2_p & rs1_p & "100" & rs1_p & "0110011";
                                    -- C.OR: or rd', rd', rs2'
                                    when "10" =>
                                        out_v := "0000000" & rs2_p & rs1_p & "110" & rs1_p & "0110011";
                                    -- C.AND: and rd', rd', rs2'
                                    when "11" =>
                                        out_v := "0000000" & rs2_p & rs1_p & "111" & rs1_p & "0110011";
                                    when others =>
                                        out_v := (others => '0');
                                        ill_v := '1';
                                end case;

                            when others =>
                                out_v := (others => '0');
                                ill_v := '1';
                        end case;

                    -- C.J: jal x0, offset
                    when "101" =>
                        -- Same offset encoding as C.JAL
                        imm := (others => instr16(12));
                        imm(11)          := instr16(12);
                        imm(4)           := instr16(11);
                        imm(9 downto 8)  := instr16(10 downto 9);
                        imm(10)          := instr16(8);
                        imm(6)           := instr16(7);
                        imm(7)           := instr16(6);
                        imm(3 downto 1)  := instr16(5 downto 3);
                        imm(5)           := instr16(2);
                        imm(0)           := '0';
                        out_v := imm(20) & imm(10 downto 1) & imm(11) & imm(19 downto 12)
                                 & "00000" & "1101111";

                    -- C.BEQZ: beq rs1', x0, offset
                    when "110" =>
                        -- offset[8|4:3] = instr16[12:10], offset[7:6|2:1|5] = instr16[6:2]
                        imm := (others => instr16(12));
                        imm(8)           := instr16(12);
                        imm(4 downto 3)  := instr16(11 downto 10);
                        imm(7 downto 6)  := instr16(6 downto 5);
                        imm(2 downto 1)  := instr16(4 downto 3);
                        imm(5)           := instr16(2);
                        imm(0)           := '0';
                        -- B-type: imm[12|10:5] | rs2 | rs1 | f3 | imm[4:1|11] | opcode
                        out_v := imm(12) & imm(10 downto 5) & "00000" & rs1_p & "000"
                                 & imm(4 downto 1) & imm(11) & "1100011";

                    -- C.BNEZ: bne rs1', x0, offset
                    when "111" =>
                        imm := (others => instr16(12));
                        imm(8)           := instr16(12);
                        imm(4 downto 3)  := instr16(11 downto 10);
                        imm(7 downto 6)  := instr16(6 downto 5);
                        imm(2 downto 1)  := instr16(4 downto 3);
                        imm(5)           := instr16(2);
                        imm(0)           := '0';
                        out_v := imm(12) & imm(10 downto 5) & "00000" & rs1_p & "001"
                                 & imm(4 downto 1) & imm(11) & "1100011";

                    when others =>
                        out_v := (others => '0');
                        ill_v := '1';
                end case;

            -- =================================================================
            -- Quadrant 2 (bits[1:0] = "10")
            -- =================================================================
            when "10" =>
                case funct3 is
                    -- C.SLLI: slli rd, rd, shamt
                    when "000" =>
                        -- shamt[5] = instr16[12], shamt[4:0] = instr16[6:2]
                        -- RV32C: shamt[5] must be 0; shamt=0 is HINT (valid NOP)
                        if instr16(12) = '1' then
                            out_v := (others => '0');
                            ill_v := '1';
                        else
                            out_v := "0000000" & instr16(6 downto 2) & rd_rs1 & "001" & rd_rs1 & "0010011";
                        end if;

                    -- C.LWSP: lw rd, offset(x2)
                    when "010" =>
                        -- offset[5] = instr16[12], offset[4:2|7:6] = instr16[6:2]
                        if rd_rs1 = "00000" then
                            -- rd=0 is reserved
                            out_v := (others => '0');
                            ill_v := '1';
                        else
                            imm := (others => '0');
                            imm(5)           := instr16(12);
                            imm(4 downto 2)  := instr16(6 downto 4);
                            imm(7 downto 6)  := instr16(3 downto 2);
                            out_v := imm(11 downto 0) & "00010" & "010" & rd_rs1 & "0000011";
                        end if;

                    -- C.SWSP: sw rs2, offset(x2)
                    when "110" =>
                        -- offset[5:2|7:6] = instr16[12:7]
                        imm := (others => '0');
                        imm(5 downto 2)  := instr16(12 downto 9);
                        imm(7 downto 6)  := instr16(8 downto 7);
                        -- S-type: imm[11:5] | rs2 | x2 | 010 | imm[4:0] | 0100011
                        out_v := imm(11 downto 5) & rs2 & "00010" & "010" & imm(4 downto 0) & "0100011";

                    -- C.JR, C.MV, C.JALR, C.ADD, C.EBREAK
                    when "100" =>
                        if instr16(12) = '0' then
                            if rs2 = "00000" then
                                -- C.JR: jalr x0, rs1, 0
                                if rd_rs1 = "00000" then
                                    -- rs1=0 is reserved
                                    out_v := (others => '0');
                                    ill_v := '1';
                                else
                                    out_v := "000000000000" & rd_rs1 & "000" & "00000" & "1100111";
                                end if;
                            else
                                -- C.MV: add rd, x0, rs2
                                out_v := "0000000" & rs2 & "00000" & "000" & rd_rs1 & "0110011";
                            end if;
                        else
                            if rs2 = "00000" then
                                if rd_rs1 = "00000" then
                                    -- C.EBREAK: ebreak
                                    out_v := x"00100073";
                                else
                                    -- C.JALR: jalr x1, rs1, 0
                                    out_v := "000000000000" & rd_rs1 & "000" & "00001" & "1100111";
                                end if;
                            else
                                -- C.ADD: add rd, rd, rs2
                                out_v := "0000000" & rs2 & rd_rs1 & "000" & rd_rs1 & "0110011";
                            end if;
                        end if;

                    when others =>
                        out_v := (others => '0');
                        ill_v := '1';
                end case;

            -- Quadrant 3 = 32-bit instructions (should not reach expander)
            when others =>
                out_v := (others => '0');
                ill_v := '1';

        end case;

        instr32 <= out_v;
        illegal <= ill_v;
    end process;

end architecture rtl;
