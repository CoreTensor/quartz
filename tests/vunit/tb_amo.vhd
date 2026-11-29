-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32A Atomic Decode Testbench
-- VHDL-2008
-- Tests AMO instruction decoding: all 11 AMO ops, G_ATOMICS gating,
-- funct3 validation, LR rs2=x0 check, invalid funct5

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_amo is
end entity tb_amo;

architecture sim of tb_amo is

    -- DUT with G_ATOMICS=true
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
    signal amo_op        : amo_op_t;
    signal is_fpu        : std_logic;
    signal fpu_op        : fpu_op_t;
    signal fp_reg_write  : std_logic;
    signal fp_src2       : std_logic;

    -- DUT with G_ATOMICS=false (for gating test)
    signal na_illegal_instr : std_logic;
    signal na_amo_op        : amo_op_t;
    signal na_reg_write     : std_logic;
    signal na_mem_read      : std_logic;

    -- Helper: build AMO instruction
    -- Format: funct5[31:27] | aq[26] | rl[25] | rs2[24:20] | rs1[19:15] | funct3[14:12] | rd[11:7] | opcode[6:0]
    function make_amo(f5 : std_logic_vector(4 downto 0);
                      rs2_v : natural := 3;
                      rs1_v : natural := 2;
                      rd_v  : natural := 1;
                      f3    : std_logic_vector(2 downto 0) := "010") return std_logic_vector is
    begin
        return f5 & "00" & std_logic_vector(to_unsigned(rs2_v, 5))
             & std_logic_vector(to_unsigned(rs1_v, 5)) & f3
             & std_logic_vector(to_unsigned(rd_v, 5)) & OP_AMO;
    end function;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    -- DUT: G_ATOMICS=true
    dut : entity work.quartz_decode
        generic map (G_FPU => false, G_ATOMICS => true)
        port map (
            instr => instr, opcode => opcode, rd => rd, rs1 => rs1,
            rs2 => rs2, funct3 => funct3, funct7 => funct7,
            reg_write => reg_write, alu_op => alu_op,
            is_mul => is_mul, is_div => is_div,
            mem_read => mem_read, mem_write => mem_write,
            mem_sign_ext => mem_sign_ext,
            branch => branch, jump => jump, is_jalr => is_jalr,
            csr_op => csr_op, csr_addr => csr_addr, csr_imm => csr_imm,
            illegal_instr => illegal_instr, ecall => ecall,
            ebreak => ebreak, mret => mret, wfi => wfi, fence => fence,
            amo_op => amo_op,
            is_fpu => is_fpu, fpu_op => fpu_op,
            fp_reg_write => fp_reg_write, fp_src2 => fp_src2
        );

    -- DUT: G_ATOMICS=false (for gating tests)
    dut_no_amo : entity work.quartz_decode
        generic map (G_FPU => false, G_ATOMICS => false)
        port map (
            instr => instr, opcode => open, rd => open, rs1 => open,
            rs2 => open, funct3 => open, funct7 => open,
            reg_write => na_reg_write, alu_op => open,
            is_mul => open, is_div => open,
            mem_read => na_mem_read, mem_write => open,
            mem_sign_ext => open,
            branch => open, jump => open, is_jalr => open,
            csr_op => open, csr_addr => open, csr_imm => open,
            illegal_instr => na_illegal_instr, ecall => open,
            ebreak => open, mret => open, wfi => open, fence => open,
            amo_op => na_amo_op,
            is_fpu => open, fpu_op => open,
            fp_reg_write => open, fp_src2 => open
        );

    stim_proc : process
    begin
        wait for 10 ns;

        -----------------------------------------------------------------------
        -- LR.W: funct5=00010, rs2 must be 00000
        -----------------------------------------------------------------------
        report "=== LR.W ===" severity note;
        instr <= make_amo(F5_LR, rs2_v => 0);  -- LR.W x1, (x2)
        wait for 1 ns;
        check(amo_op = AMO_LR, "LR.W amo_op=AMO_LR");
        check(reg_write = '1', "LR.W reg_write");
        check(mem_read = '1', "LR.W mem_read");
        check(mem_write = '0', "LR.W no mem_write");
        check(alu_op = ALU_ADD, "LR.W alu_op=ADD");
        check(illegal_instr = '0', "LR.W legal");
        check(rd = to_unsigned(1, 5), "LR.W rd=1");
        check(rs1 = to_unsigned(2, 5), "LR.W rs1=2");

        -- LR.W with rs2 /= 0: illegal
        report "=== LR.W rs2!=0 ===" severity note;
        instr <= make_amo(F5_LR, rs2_v => 3);
        wait for 1 ns;
        check(illegal_instr = '1', "LR.W rs2!=0 illegal");

        -----------------------------------------------------------------------
        -- SC.W: funct5=00011
        -----------------------------------------------------------------------
        report "=== SC.W ===" severity note;
        instr <= make_amo(F5_SC);  -- SC.W x1, x3, (x2)
        wait for 1 ns;
        check(amo_op = AMO_SC, "SC.W amo_op=AMO_SC");
        check(reg_write = '1', "SC.W reg_write");
        check(mem_read = '0', "SC.W no mem_read");
        check(mem_write = '0', "SC.W no mem_write");
        check(alu_op = ALU_ADD, "SC.W alu_op=ADD");
        check(illegal_instr = '0', "SC.W legal");

        -----------------------------------------------------------------------
        -- AMOSWAP.W: funct5=00001
        -----------------------------------------------------------------------
        report "=== AMOSWAP.W ===" severity note;
        instr <= make_amo(F5_AMOSWAP);
        wait for 1 ns;
        check(amo_op = AMO_SWAP, "AMOSWAP amo_op=AMO_SWAP");
        check(reg_write = '1', "AMOSWAP reg_write");
        check(mem_read = '1', "AMOSWAP mem_read");
        check(mem_write = '0', "AMOSWAP no mem_write");
        check(illegal_instr = '0', "AMOSWAP legal");

        -----------------------------------------------------------------------
        -- AMOADD.W: funct5=00000
        -----------------------------------------------------------------------
        report "=== AMOADD.W ===" severity note;
        instr <= make_amo(F5_AMOADD);
        wait for 1 ns;
        check(amo_op = AMO_ADD, "AMOADD amo_op=AMO_ADD");
        check(reg_write = '1', "AMOADD reg_write");
        check(mem_read = '1', "AMOADD mem_read");
        check(illegal_instr = '0', "AMOADD legal");

        -----------------------------------------------------------------------
        -- AMOXOR.W: funct5=00100
        -----------------------------------------------------------------------
        report "=== AMOXOR.W ===" severity note;
        instr <= make_amo(F5_AMOXOR);
        wait for 1 ns;
        check(amo_op = AMO_XOR, "AMOXOR amo_op=AMO_XOR");
        check(reg_write = '1', "AMOXOR reg_write");
        check(mem_read = '1', "AMOXOR mem_read");
        check(illegal_instr = '0', "AMOXOR legal");

        -----------------------------------------------------------------------
        -- AMOAND.W: funct5=01100
        -----------------------------------------------------------------------
        report "=== AMOAND.W ===" severity note;
        instr <= make_amo(F5_AMOAND);
        wait for 1 ns;
        check(amo_op = AMO_AND, "AMOAND amo_op=AMO_AND");
        check(reg_write = '1', "AMOAND reg_write");
        check(mem_read = '1', "AMOAND mem_read");
        check(illegal_instr = '0', "AMOAND legal");

        -----------------------------------------------------------------------
        -- AMOOR.W: funct5=01000
        -----------------------------------------------------------------------
        report "=== AMOOR.W ===" severity note;
        instr <= make_amo(F5_AMOOR);
        wait for 1 ns;
        check(amo_op = AMO_OR, "AMOOR amo_op=AMO_OR");
        check(reg_write = '1', "AMOOR reg_write");
        check(mem_read = '1', "AMOOR mem_read");
        check(illegal_instr = '0', "AMOOR legal");

        -----------------------------------------------------------------------
        -- AMOMIN.W: funct5=10000
        -----------------------------------------------------------------------
        report "=== AMOMIN.W ===" severity note;
        instr <= make_amo(F5_AMOMIN);
        wait for 1 ns;
        check(amo_op = AMO_MIN, "AMOMIN amo_op=AMO_MIN");
        check(reg_write = '1', "AMOMIN reg_write");
        check(mem_read = '1', "AMOMIN mem_read");
        check(illegal_instr = '0', "AMOMIN legal");

        -----------------------------------------------------------------------
        -- AMOMAX.W: funct5=10100
        -----------------------------------------------------------------------
        report "=== AMOMAX.W ===" severity note;
        instr <= make_amo(F5_AMOMAX);
        wait for 1 ns;
        check(amo_op = AMO_MAX, "AMOMAX amo_op=AMO_MAX");
        check(reg_write = '1', "AMOMAX reg_write");
        check(mem_read = '1', "AMOMAX mem_read");
        check(illegal_instr = '0', "AMOMAX legal");

        -----------------------------------------------------------------------
        -- AMOMINU.W: funct5=11000
        -----------------------------------------------------------------------
        report "=== AMOMINU.W ===" severity note;
        instr <= make_amo(F5_AMOMINU);
        wait for 1 ns;
        check(amo_op = AMO_MINU, "AMOMINU amo_op=AMO_MINU");
        check(reg_write = '1', "AMOMINU reg_write");
        check(mem_read = '1', "AMOMINU mem_read");
        check(illegal_instr = '0', "AMOMINU legal");

        -----------------------------------------------------------------------
        -- AMOMAXU.W: funct5=11100
        -----------------------------------------------------------------------
        report "=== AMOMAXU.W ===" severity note;
        instr <= make_amo(F5_AMOMAXU);
        wait for 1 ns;
        check(amo_op = AMO_MAXU, "AMOMAXU amo_op=AMO_MAXU");
        check(reg_write = '1', "AMOMAXU reg_write");
        check(mem_read = '1', "AMOMAXU mem_read");
        check(illegal_instr = '0', "AMOMAXU legal");

        -----------------------------------------------------------------------
        -- aq/rl bits: verify they don't affect decode (should be NOPs)
        -----------------------------------------------------------------------
        report "=== aq/rl bits ===" severity note;

        -- LR.W.aqrl x1, (x2)
        instr <= F5_LR & "11" & "00000" & "00010" & "010" & "00001" & OP_AMO;
        wait for 1 ns;
        check(amo_op = AMO_LR, "LR.W.aqrl still AMO_LR");
        check(illegal_instr = '0', "LR.W.aqrl legal");

        -- AMOSWAP.W.aq x1, x3, (x2)
        instr <= F5_AMOSWAP & "10" & "00011" & "00010" & "010" & "00001" & OP_AMO;
        wait for 1 ns;
        check(amo_op = AMO_SWAP, "AMOSWAP.W.aq still AMO_SWAP");
        check(illegal_instr = '0', "AMOSWAP.W.aq legal");

        -- SC.W.rl x1, x3, (x2)
        instr <= F5_SC & "01" & "00011" & "00010" & "010" & "00001" & OP_AMO;
        wait for 1 ns;
        check(amo_op = AMO_SC, "SC.W.rl still AMO_SC");
        check(illegal_instr = '0', "SC.W.rl legal");

        -----------------------------------------------------------------------
        -- Wrong funct3 (not .W / "010")
        -----------------------------------------------------------------------
        report "=== Wrong funct3 ===" severity note;

        -- funct3=000 (byte)
        instr <= make_amo(F5_AMOADD, f3 => "000");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct3=000 illegal");

        -- funct3=001 (halfword)
        instr <= make_amo(F5_AMOADD, f3 => "001");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct3=001 illegal");

        -- funct3=011 (doubleword)
        instr <= make_amo(F5_AMOADD, f3 => "011");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct3=011 illegal");

        -- funct3=111
        instr <= make_amo(F5_AMOSWAP, f3 => "111");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct3=111 illegal");

        -----------------------------------------------------------------------
        -- Invalid funct5 values
        -----------------------------------------------------------------------
        report "=== Invalid funct5 ===" severity note;

        -- funct5=00101 (not assigned)
        instr <= make_amo("00101");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct5=00101 illegal");

        -- funct5=00110
        instr <= make_amo("00110");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct5=00110 illegal");

        -- funct5=01001
        instr <= make_amo("01001");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct5=01001 illegal");

        -- funct5=11111
        instr <= make_amo("11111");
        wait for 1 ns;
        check(illegal_instr = '1', "AMO funct5=11111 illegal");

        -----------------------------------------------------------------------
        -- G_ATOMICS=false: all AMO instructions illegal
        -----------------------------------------------------------------------
        report "=== G_ATOMICS=false ===" severity note;

        instr <= make_amo(F5_LR, rs2_v => 0);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: LR.W illegal");
        check(na_amo_op = AMO_NONE, "G_ATOMICS=false: amo_op=NONE");
        check(na_reg_write = '0', "G_ATOMICS=false: no reg_write");
        check(na_mem_read = '0', "G_ATOMICS=false: no mem_read");

        instr <= make_amo(F5_SC);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: SC.W illegal");

        instr <= make_amo(F5_AMOSWAP);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOSWAP illegal");

        instr <= make_amo(F5_AMOADD);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOADD illegal");

        instr <= make_amo(F5_AMOXOR);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOXOR illegal");

        instr <= make_amo(F5_AMOAND);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOAND illegal");

        instr <= make_amo(F5_AMOOR);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOOR illegal");

        instr <= make_amo(F5_AMOMIN);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOMIN illegal");

        instr <= make_amo(F5_AMOMAX);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOMAX illegal");

        instr <= make_amo(F5_AMOMINU);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOMINU illegal");

        instr <= make_amo(F5_AMOMAXU);
        wait for 1 ns;
        check(na_illegal_instr = '1', "G_ATOMICS=false: AMOMAXU illegal");

        -----------------------------------------------------------------------
        -- Register field extraction
        -----------------------------------------------------------------------
        report "=== Register fields ===" severity note;

        -- rd=x10, rs1=x15, rs2=x20
        instr <= make_amo(F5_AMOADD, rs2_v => 20, rs1_v => 15, rd_v => 10);
        wait for 1 ns;
        check(rd = to_unsigned(10, 5), "AMOADD rd=10");
        check(rs1 = to_unsigned(15, 5), "AMOADD rs1=15");
        check(rs2 = to_unsigned(20, 5), "AMOADD rs2=20");
        check(illegal_instr = '0', "AMOADD with custom regs legal");

        -- rd=x0 (write to zero register — still legal)
        instr <= make_amo(F5_AMOSWAP, rs2_v => 5, rs1_v => 8, rd_v => 0);
        wait for 1 ns;
        check(rd = to_unsigned(0, 5), "AMOSWAP rd=0");
        check(illegal_instr = '0', "AMOSWAP rd=0 legal");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
