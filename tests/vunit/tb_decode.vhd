-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Decoder Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_decode is
end entity tb_decode;

architecture sim of tb_decode is

    signal instr         : std_logic_vector(31 downto 0) := x"00000013";
    signal opcode        : std_logic_vector(6 downto 0);
    signal rd            : reg_addr_t;
    signal rs1           : reg_addr_t;
    signal rs2           : reg_addr_t;
    signal funct3        : std_logic_vector(2 downto 0);
    signal funct7        : std_logic_vector(6 downto 0);
    signal reg_write     : std_logic;
    signal alu_op        : alu_op_t;
    signal is_mul        : std_logic;
    signal is_div        : std_logic;
    signal mem_read      : std_logic;
    signal mem_write     : std_logic;
    signal mem_sign_ext  : std_logic;
    signal branch        : std_logic;
    signal jump          : std_logic;
    signal is_jalr       : std_logic;
    signal csr_op        : std_logic_vector(2 downto 0);
    signal csr_addr      : csr_addr_t;
    signal csr_imm       : std_logic;
    signal illegal_instr : std_logic;
    signal ecall         : std_logic;
    signal ebreak        : std_logic;
    signal mret          : std_logic;
    signal wfi           : std_logic;
    signal fence         : std_logic;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_decode
        port map (
            instr => instr, opcode => opcode, rd => rd, rs1 => rs1,
            rs2 => rs2, funct3 => funct3, funct7 => funct7,
            reg_write => reg_write, alu_op => alu_op,
            is_mul => is_mul, is_div => is_div,
            mem_read => mem_read, mem_write => mem_write,
            mem_sign_ext => mem_sign_ext,
            branch => branch,
            jump => jump, is_jalr => is_jalr,
            csr_op => csr_op, csr_addr => csr_addr,
            csr_imm => csr_imm,
            illegal_instr => illegal_instr, ecall => ecall,
            ebreak => ebreak, mret => mret, wfi => wfi, fence => fence
        );

    stim_proc : process
    begin
        wait for 10 ns;

        -- OP_IMM: addi x1, x2, 10
        report "=== OP_IMM ===" severity note;
        instr <= x"00A10093";  -- addi x1, x2, 10
        wait for 1 ns;
        check(reg_write = '1', "addi reg_write");
        check(alu_op = ALU_ADD, "addi alu_op=ADD");
        check(mem_read = '0', "addi no mem_read");
        check(illegal_instr = '0', "addi legal");
        check(rd = to_unsigned(1, 5), "addi rd=1");
        check(rs1 = to_unsigned(2, 5), "addi rs1=2");

        -- OP_IMM: slli x3, x4, 5
        instr <= x"00521193";  -- slli x3, x4, 5
        wait for 1 ns;
        check(alu_op = ALU_SLL, "slli alu_op=SLL");
        check(reg_write = '1', "slli reg_write");
        check(illegal_instr = '0', "slli legal");

        -- OP_IMM: srli x3, x4, 5
        instr <= x"00525193";  -- srli x3, x4, 5
        wait for 1 ns;
        check(alu_op = ALU_SRL, "srli alu_op=SRL");

        -- OP_IMM: srai x3, x4, 5
        instr <= x"40525193";  -- srai x3, x4, 5
        wait for 1 ns;
        check(alu_op = ALU_SRA, "srai alu_op=SRA");

        -- OP: add x1, x2, x3
        report "=== OP ===" severity note;
        instr <= x"003100B3";  -- add x1, x2, x3
        wait for 1 ns;
        check(reg_write = '1', "add reg_write");
        check(alu_op = ALU_ADD, "add alu_op=ADD");

        -- OP: sub x1, x2, x3
        instr <= x"403100B3";  -- sub x1, x2, x3
        wait for 1 ns;
        check(alu_op = ALU_SUB, "sub alu_op=SUB");

        -- OP: sra x1, x2, x3
        instr <= x"403150B3";  -- sra x1, x2, x3
        wait for 1 ns;
        check(alu_op = ALU_SRA, "sra alu_op=SRA");

        -- OP: slt x1, x2, x3 (f7=0x00, f3=010)
        instr <= "0000000" & "00011" & "00010" & "010" & "00001" & "0110011";
        wait for 1 ns;
        check(alu_op = ALU_SLT, "slt alu_op=SLT");
        check(illegal_instr = '0', "slt legal");

        -- OP: sltu x1, x2, x3 (f7=0x00, f3=011)
        instr <= "0000000" & "00011" & "00010" & "011" & "00001" & "0110011";
        wait for 1 ns;
        check(alu_op = ALU_SLTU, "sltu alu_op=SLTU");
        check(illegal_instr = '0', "sltu legal");

        -- OP: xor x1, x2, x3 (f7=0x00, f3=100)
        instr <= "0000000" & "00011" & "00010" & "100" & "00001" & "0110011";
        wait for 1 ns;
        check(alu_op = ALU_XOR, "xor alu_op=XOR");
        check(illegal_instr = '0', "xor legal");

        -- OP: srl x1, x2, x3 (f7=0x00, f3=101)
        instr <= "0000000" & "00011" & "00010" & "101" & "00001" & "0110011";
        wait for 1 ns;
        check(alu_op = ALU_SRL, "srl alu_op=SRL");
        check(illegal_instr = '0', "srl legal");

        -- OP: or x1, x2, x3 (f7=0x00, f3=110)
        instr <= "0000000" & "00011" & "00010" & "110" & "00001" & "0110011";
        wait for 1 ns;
        check(alu_op = ALU_OR, "or alu_op=OR");
        check(illegal_instr = '0', "or legal");

        -- OP: and x1, x2, x3 (f7=0x00, f3=111)
        instr <= "0000000" & "00011" & "00010" & "111" & "00001" & "0110011";
        wait for 1 ns;
        check(alu_op = ALU_AND, "and alu_op=AND");
        check(illegal_instr = '0', "and legal");

        -- OP MULDIV: mul x1, x2, x3 (f7=0x01, f3=000)
        instr <= "0000001" & "00011" & "00010" & "000" & "00001" & "0110011";
        wait for 1 ns;
        check(is_mul = '1', "mul is_mul");
        check(is_div = '0', "mul not is_div");
        check(illegal_instr = '0', "mul legal");

        -- OP MULDIV: div x1, x2, x3 (f7=0x01, f3=100)
        instr <= "0000001" & "00011" & "00010" & "100" & "00001" & "0110011";
        wait for 1 ns;
        check(is_mul = '0', "div not is_mul");
        check(is_div = '1', "div is_div");
        check(illegal_instr = '0', "div legal");

        -- LUI
        report "=== LUI ===" severity note;
        instr <= x"123450B7";  -- lui x1, 0x12345
        wait for 1 ns;
        check(reg_write = '1', "lui reg_write");
        check(alu_op = ALU_LUI, "lui alu_op=LUI");

        -- AUIPC
        report "=== AUIPC ===" severity note;
        instr <= x"12345097";  -- auipc x1, 0x12345
        wait for 1 ns;
        check(reg_write = '1', "auipc reg_write");
        check(alu_op = ALU_AUIPC, "auipc alu_op=AUIPC");

        -- JAL
        report "=== JAL ===" severity note;
        instr <= x"004000EF";  -- jal x1, +4
        wait for 1 ns;
        check(reg_write = '1', "jal reg_write");
        check(jump = '1', "jal jump");
        check(is_jalr = '0', "jal not jalr");
        check(alu_op = ALU_JAL, "jal alu_op=JAL");

        -- JALR
        report "=== JALR ===" severity note;
        instr <= x"000100E7";  -- jalr x1, 0(x2)
        wait for 1 ns;
        check(reg_write = '1', "jalr reg_write");
        check(jump = '1', "jalr jump");
        check(is_jalr = '1', "jalr is_jalr");

        -- BRANCH: beq
        report "=== BRANCH ===" severity note;
        instr <= x"00208463";  -- beq x1, x2, +8
        wait for 1 ns;
        check(branch = '1', "beq branch");
        check(reg_write = '0', "beq no reg_write");
        check(funct3 = F3_BEQ, "beq funct3");
        check(illegal_instr = '0', "beq legal");

        -- BRANCH: bne
        instr <= x"00209463";  -- bne x1, x2, +8
        wait for 1 ns;
        check(branch = '1', "bne branch");
        check(funct3 = F3_BNE, "bne funct3");

        -- LOAD: lw
        report "=== LOAD ===" severity note;
        instr <= x"00012083";  -- lw x1, 0(x2)
        wait for 1 ns;
        check(reg_write = '1', "lw reg_write");
        check(mem_read = '1', "lw mem_read");
        check(alu_op = ALU_ADD, "lw alu_op=ADD");
        check(funct3 = "010", "lw funct3=word");

        -- LOAD: lb (signed)
        instr <= x"00010083";  -- lb x1, 0(x2)
        wait for 1 ns;
        check(mem_sign_ext = '1', "lb sign_ext");
        check(funct3 = "000", "lb funct3=byte");

        -- LOAD: lbu (unsigned)
        instr <= x"00014083";  -- lbu x1, 0(x2)
        wait for 1 ns;
        check(mem_sign_ext = '0', "lbu no sign_ext");

        -- STORE: sw
        report "=== STORE ===" severity note;
        instr <= x"00112023";  -- sw x1, 0(x2)
        wait for 1 ns;
        check(mem_write = '1', "sw mem_write");
        check(reg_write = '0', "sw no reg_write");

        -- SYSTEM: ecall
        report "=== SYSTEM ===" severity note;
        instr <= x"00000073";  -- ecall
        wait for 1 ns;
        check(ecall = '1', "ecall");

        -- SYSTEM: ebreak
        instr <= x"00100073";  -- ebreak
        wait for 1 ns;
        check(ebreak = '1', "ebreak");

        -- SYSTEM: mret
        instr <= x"30200073";  -- mret
        wait for 1 ns;
        check(mret = '1', "mret");

        -- SYSTEM: wfi
        instr <= x"10500073";  -- wfi
        wait for 1 ns;
        check(wfi = '1', "wfi");
        check(illegal_instr = '0', "wfi legal");

        -- SYSTEM: csrrw
        instr <= x"34009073";  -- csrrw x0, mtvec, x1 (actually csrrw x0, 0x340, x1)
        wait for 1 ns;
        check(csr_op = F3_CSRRW, "csrrw csr_op");
        check(reg_write = '1', "csrrw reg_write");

        -- SYSTEM: csrrwi
        instr <= x"34005073";  -- csrrwi x0, mtvec, 0
        wait for 1 ns;
        check(csr_op = F3_CSRRWI, "csrrwi csr_op");
        check(csr_imm = '1', "csrrwi csr_imm");

        -- FENCE
        report "=== FENCE ===" severity note;
        instr <= x"0000000F";  -- fence
        wait for 1 ns;
        check(fence = '1', "fence");
        check(illegal_instr = '0', "fence legal");

        -- FUNCT7 VALIDATION (OP with invalid funct7)
        report "=== FUNCT7 VALIDATION ===" severity note;
        -- SLL x1,x2,x3 with bad funct7=0x20 (should be 0x00)
        instr <= "0100000" & "00011" & "00010" & "001" & "00001" & "0110011";
        wait for 1 ns;
        check(illegal_instr = '1', "SLL bad funct7");

        -- SLT x1,x2,x3 with bad funct7=0x01 (MULDIV, but funct3=010 is MULHSU not SLT)
        -- Actually test a clearly bad funct7=0x7F
        instr <= "1111111" & "00011" & "00010" & "010" & "00001" & "0110011";
        wait for 1 ns;
        check(illegal_instr = '1', "SLT bad funct7");

        -- SLTU x1,x2,x3 with bad funct7=0x20
        instr <= "0100000" & "00011" & "00010" & "011" & "00001" & "0110011";
        wait for 1 ns;
        check(illegal_instr = '1', "SLTU bad funct7");

        -- XOR x1,x2,x3 with bad funct7=0x20
        instr <= "0100000" & "00011" & "00010" & "100" & "00001" & "0110011";
        wait for 1 ns;
        check(illegal_instr = '1', "XOR bad funct7");

        -- OR x1,x2,x3 with bad funct7=0x20
        instr <= "0100000" & "00011" & "00010" & "110" & "00001" & "0110011";
        wait for 1 ns;
        check(illegal_instr = '1', "OR bad funct7");

        -- AND x1,x2,x3 with bad funct7=0x20
        instr <= "0100000" & "00011" & "00010" & "111" & "00001" & "0110011";
        wait for 1 ns;
        check(illegal_instr = '1', "AND bad funct7");

        -- Valid SLL x1,x2,x3 with funct7=0x00 — should be legal
        instr <= "0000000" & "00011" & "00010" & "001" & "00001" & "0110011";
        wait for 1 ns;
        check(illegal_instr = '0', "SLL valid funct7");
        check(alu_op = ALU_SLL, "SLL correct alu_op");

        -- ILLEGAL INSTRUCTION
        report "=== ILLEGAL ===" severity note;
        instr <= x"00000000";  -- all zeros
        wait for 1 ns;
        check(illegal_instr = '1', "all-zeros illegal");

        instr <= x"FFFFFFFF";  -- all ones
        wait for 1 ns;
        check(illegal_instr = '1', "all-ones illegal");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
