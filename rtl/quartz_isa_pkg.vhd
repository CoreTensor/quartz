-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I ISA Constants and Enums
-- VHDL-2008
-- Hand-written: RV32I encoding maps directly to VHDL case statements

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

package quartz_isa_pkg is

    -- Opcodes (bits [6:0])
    constant OP_LOAD    : std_logic_vector(6 downto 0) := "0000011";  -- 0x03
    constant OP_STORE   : std_logic_vector(6 downto 0) := "0100011";  -- 0x23
    constant OP_BRANCH  : std_logic_vector(6 downto 0) := "1100011";  -- 0x63
    constant OP_JALR    : std_logic_vector(6 downto 0) := "1100111";  -- 0x67
    constant OP_JAL     : std_logic_vector(6 downto 0) := "1101111";  -- 0x6F
    constant OP_OP_IMM  : std_logic_vector(6 downto 0) := "0010011";  -- 0x13
    constant OP_OP      : std_logic_vector(6 downto 0) := "0110011";  -- 0x33
    constant OP_LUI     : std_logic_vector(6 downto 0) := "0110111";  -- 0x37
    constant OP_AUIPC   : std_logic_vector(6 downto 0) := "0010111";  -- 0x17
    constant OP_SYSTEM  : std_logic_vector(6 downto 0) := "1110011";  -- 0x73
    constant OP_FENCE   : std_logic_vector(6 downto 0) := "0001111";  -- 0x0F

    -- RV32A Opcode
    constant OP_AMO      : std_logic_vector(6 downto 0) := "0101111";  -- 0x2F

    -- RV32A funct5 constants (bits [31:27])
    constant F5_LR      : std_logic_vector(4 downto 0) := "00010";
    constant F5_SC      : std_logic_vector(4 downto 0) := "00011";
    constant F5_AMOSWAP : std_logic_vector(4 downto 0) := "00001";
    constant F5_AMOADD  : std_logic_vector(4 downto 0) := "00000";
    constant F5_AMOXOR  : std_logic_vector(4 downto 0) := "00100";
    constant F5_AMOAND  : std_logic_vector(4 downto 0) := "01100";
    constant F5_AMOOR   : std_logic_vector(4 downto 0) := "01000";
    constant F5_AMOMIN  : std_logic_vector(4 downto 0) := "10000";
    constant F5_AMOMAX  : std_logic_vector(4 downto 0) := "10100";
    constant F5_AMOMINU : std_logic_vector(4 downto 0) := "11000";
    constant F5_AMOMAXU : std_logic_vector(4 downto 0) := "11100";

    -- RV32F Opcodes
    constant OP_LOAD_FP  : std_logic_vector(6 downto 0) := "0000111";  -- 0x07
    constant OP_STORE_FP : std_logic_vector(6 downto 0) := "0100111";  -- 0x27
    constant OP_FMADD    : std_logic_vector(6 downto 0) := "1000011";  -- 0x43
    constant OP_FMSUB    : std_logic_vector(6 downto 0) := "1000111";  -- 0x47
    constant OP_FNMSUB   : std_logic_vector(6 downto 0) := "1001011";  -- 0x4B
    constant OP_FNMADD   : std_logic_vector(6 downto 0) := "1001111";  -- 0x4F
    constant OP_FP       : std_logic_vector(6 downto 0) := "1010011";  -- 0x53

    -- Funct3 for ALU ops (OP and OP_IMM)
    constant F3_ADD_SUB : std_logic_vector(2 downto 0) := "000";
    constant F3_SLL     : std_logic_vector(2 downto 0) := "001";
    constant F3_SLT     : std_logic_vector(2 downto 0) := "010";
    constant F3_SLTU    : std_logic_vector(2 downto 0) := "011";
    constant F3_XOR     : std_logic_vector(2 downto 0) := "100";
    constant F3_SRL_SRA : std_logic_vector(2 downto 0) := "101";
    constant F3_OR      : std_logic_vector(2 downto 0) := "110";
    constant F3_AND     : std_logic_vector(2 downto 0) := "111";

    -- Funct7 discriminators
    constant F7_NORMAL  : std_logic_vector(6 downto 0) := "0000000";
    constant F7_ALT     : std_logic_vector(6 downto 0) := "0100000";  -- SUB, SRA
    constant F7_MULDIV  : std_logic_vector(6 downto 0) := "0000001";  -- RV32M

    -- RV32F funct7 discriminators
    constant F7_FADD    : std_logic_vector(6 downto 0) := "0000000";
    constant F7_FSUB    : std_logic_vector(6 downto 0) := "0000100";
    constant F7_FMUL    : std_logic_vector(6 downto 0) := "0001000";
    constant F7_FDIV    : std_logic_vector(6 downto 0) := "0001100";
    constant F7_FSQRT   : std_logic_vector(6 downto 0) := "0101100";
    constant F7_FSGNJ   : std_logic_vector(6 downto 0) := "0010000";
    constant F7_FMINMAX : std_logic_vector(6 downto 0) := "0010100";
    constant F7_FCVT_W  : std_logic_vector(6 downto 0) := "1100000";
    constant F7_FMV_X   : std_logic_vector(6 downto 0) := "1110000";
    constant F7_FCMP    : std_logic_vector(6 downto 0) := "1010000";
    constant F7_FCLASS  : std_logic_vector(6 downto 0) := "1110000";  -- same as FMV_X, funct3 differs
    constant F7_FCVT_S  : std_logic_vector(6 downto 0) := "1101000";
    constant F7_FMV_W   : std_logic_vector(6 downto 0) := "1111000";

    -- Funct3 for branches
    constant F3_BEQ     : std_logic_vector(2 downto 0) := "000";
    constant F3_BNE     : std_logic_vector(2 downto 0) := "001";
    constant F3_BLT     : std_logic_vector(2 downto 0) := "100";
    constant F3_BGE     : std_logic_vector(2 downto 0) := "101";
    constant F3_BLTU    : std_logic_vector(2 downto 0) := "110";
    constant F3_BGEU    : std_logic_vector(2 downto 0) := "111";

    -- Funct3 for loads
    constant F3_LB      : std_logic_vector(2 downto 0) := "000";
    constant F3_LH      : std_logic_vector(2 downto 0) := "001";
    constant F3_LW      : std_logic_vector(2 downto 0) := "010";
    constant F3_LBU     : std_logic_vector(2 downto 0) := "100";
    constant F3_LHU     : std_logic_vector(2 downto 0) := "101";

    -- Funct3 for stores
    constant F3_SB      : std_logic_vector(2 downto 0) := "000";
    constant F3_SH      : std_logic_vector(2 downto 0) := "001";
    constant F3_SW      : std_logic_vector(2 downto 0) := "010";

    -- Funct3 for CSR ops
    constant F3_CSRRW   : std_logic_vector(2 downto 0) := "001";
    constant F3_CSRRS   : std_logic_vector(2 downto 0) := "010";
    constant F3_CSRRC   : std_logic_vector(2 downto 0) := "011";
    constant F3_CSRRWI  : std_logic_vector(2 downto 0) := "101";
    constant F3_CSRRSI  : std_logic_vector(2 downto 0) := "110";
    constant F3_CSRRCI  : std_logic_vector(2 downto 0) := "111";

    -- SYSTEM funct12 constants
    constant F12_ECALL  : std_logic_vector(11 downto 0) := x"000";
    constant F12_EBREAK : std_logic_vector(11 downto 0) := x"001";
    constant F12_MRET   : std_logic_vector(11 downto 0) := x"302";
    constant F12_WFI    : std_logic_vector(11 downto 0) := x"105";

    -- ALU operation type
    type alu_op_t is (
        ALU_NOP,
        ALU_ADD, ALU_SUB,
        ALU_AND, ALU_OR, ALU_XOR,
        ALU_SLT, ALU_SLTU,
        ALU_SLL, ALU_SRL, ALU_SRA,
        ALU_LUI, ALU_AUIPC,
        ALU_JAL, ALU_JALR
    );

    -- FPU operation type (RV32F)
    type fpu_op_t is (
        FPU_NOP,
        FPU_ADD, FPU_SUB, FPU_MUL, FPU_DIV, FPU_SQRT,
        FPU_FMADD, FPU_FMSUB, FPU_FNMADD, FPU_FNMSUB,
        FPU_SGNJ, FPU_SGNJN, FPU_SGNJX,
        FPU_MIN, FPU_MAX,
        FPU_EQ, FPU_LT, FPU_LE,
        FPU_CVT_W_S, FPU_CVT_WU_S, FPU_CVT_S_W, FPU_CVT_S_WU,
        FPU_MV_X_W, FPU_MV_W_X, FPU_CLASS
    );

    -- AMO operation type (RV32A)
    type amo_op_t is (
        AMO_NONE,
        AMO_LR, AMO_SC,
        AMO_SWAP, AMO_ADD, AMO_XOR, AMO_AND, AMO_OR,
        AMO_MIN, AMO_MAX, AMO_MINU, AMO_MAXU
    );

    ---------------------------------------------------------------------------
    -- Pipeline Record Types
    ---------------------------------------------------------------------------

    -- IF/ID pipeline bundle
    type if_id_t is record
        pc            : word_t;
        instr         : word_t;
        exc           : exc_code_t;
        is_compressed : std_logic;
    end record if_id_t;

    constant IF_ID_INIT : if_id_t := (
        pc            => (others => '0'),
        instr         => x"00000013",  -- NOP: addi x0,x0,0
        exc           => EXC_NONE,
        is_compressed => '0'
    );

    -- ID/EX pipeline bundle
    type id_ex_t is record
        pc            : word_t;
        rs1_val       : word_t;
        rs2_val       : word_t;
        imm           : word_t;
        rd            : reg_addr_t;
        rs1_addr      : reg_addr_t;
        rs2_addr      : reg_addr_t;
        alu_op        : alu_op_t;
        is_mul        : std_logic;
        is_div        : std_logic;
        funct3        : std_logic_vector(2 downto 0);
        reg_write     : std_logic;
        alu_src       : std_logic;
        is_jalr       : std_logic;
        branch        : std_logic;
        jump          : std_logic;
        mem_read      : std_logic;
        mem_write     : std_logic;
        mem_sign_ext  : std_logic;
        csr_op        : std_logic_vector(2 downto 0);
        csr_addr      : csr_addr_t;
        csr_imm       : std_logic;
        mret          : std_logic;
        wfi           : std_logic;
        fence         : std_logic;
        exc           : exc_code_t;
        is_compressed : std_logic;
        -- RV32A fields
        amo_op        : amo_op_t;
        -- RV32F fields
        is_fpu        : std_logic;
        fpu_op        : fpu_op_t;
        fp_rs1_val    : word_t;
        fp_rs2_val    : word_t;
        fp_rs3_val    : word_t;
        fp_reg_write  : std_logic;
        fp_src2       : std_logic;  -- FSW: store data from FP rs2
        fp_rm         : std_logic_vector(2 downto 0);
    end record id_ex_t;

    constant ID_EX_INIT : id_ex_t := (
        pc            => (others => '0'),
        rs1_val       => (others => '0'),
        rs2_val       => (others => '0'),
        imm           => (others => '0'),
        rd            => (others => '0'),
        rs1_addr      => (others => '0'),
        rs2_addr      => (others => '0'),
        alu_op        => ALU_NOP,
        is_mul        => '0',
        is_div        => '0',
        funct3        => "000",
        reg_write     => '0',
        alu_src       => '0',
        is_jalr       => '0',
        branch        => '0',
        jump          => '0',
        mem_read      => '0',
        mem_write     => '0',
        mem_sign_ext  => '0',
        csr_op        => "000",
        csr_addr      => (others => '0'),
        csr_imm       => '0',
        mret          => '0',
        wfi           => '0',
        fence         => '0',
        exc           => EXC_NONE,
        is_compressed => '0',
        amo_op        => AMO_NONE,
        is_fpu        => '0',
        fpu_op        => FPU_NOP,
        fp_rs1_val    => (others => '0'),
        fp_rs2_val    => (others => '0'),
        fp_rs3_val    => (others => '0'),
        fp_reg_write  => '0',
        fp_src2       => '0',
        fp_rm         => "000"
    );

    -- EX/MEM pipeline bundle
    type ex_mem_t is record
        pc            : word_t;
        alu_result    : word_t;
        rs2_val       : word_t;
        rd            : reg_addr_t;
        reg_write     : std_logic;
        mem_read      : std_logic;
        mem_write     : std_logic;
        mem_size      : std_logic_vector(2 downto 0);
        mem_sign_ext  : std_logic;
        exc           : exc_code_t;
        is_compressed : std_logic;
        -- RV32A fields
        amo_op        : amo_op_t;
        -- RV32F fields
        fp_reg_write  : std_logic;
        fp_result     : word_t;
    end record ex_mem_t;

    constant EX_MEM_INIT : ex_mem_t := (
        pc            => (others => '0'),
        alu_result    => (others => '0'),
        rs2_val       => (others => '0'),
        rd            => (others => '0'),
        reg_write     => '0',
        mem_read      => '0',
        mem_write     => '0',
        mem_size      => "010",
        mem_sign_ext  => '0',
        exc           => EXC_NONE,
        is_compressed => '0',
        amo_op        => AMO_NONE,
        fp_reg_write  => '0',
        fp_result     => (others => '0')
    );

    -- MEM/WB pipeline bundle
    type mem_wb_t is record
        pc            : word_t;
        alu_result    : word_t;
        mem_data      : word_t;
        rd            : reg_addr_t;
        reg_write     : std_logic;
        mem_read      : std_logic;
        exc           : exc_code_t;
        is_compressed : std_logic;
        -- RV32F fields
        fp_reg_write  : std_logic;
        fp_result     : word_t;
    end record mem_wb_t;

    constant MEM_WB_INIT : mem_wb_t := (
        pc            => (others => '0'),
        alu_result    => (others => '0'),
        mem_data      => (others => '0'),
        rd            => (others => '0'),
        reg_write     => '0',
        mem_read      => '0',
        exc           => EXC_NONE,
        is_compressed => '0',
        fp_reg_write  => '0',
        fp_result     => (others => '0')
    );

    -- Immediate extraction functions (return 32-bit signed)
    function rv_imm_i(instr : std_logic_vector(31 downto 0)) return word_t;
    function rv_imm_s(instr : std_logic_vector(31 downto 0)) return word_t;
    function rv_imm_b(instr : std_logic_vector(31 downto 0)) return word_t;
    function rv_imm_u(instr : std_logic_vector(31 downto 0)) return word_t;
    function rv_imm_j(instr : std_logic_vector(31 downto 0)) return word_t;

end package quartz_isa_pkg;

package body quartz_isa_pkg is

    -- I-type: instr[31:20] sign-extended
    function rv_imm_i(instr : std_logic_vector(31 downto 0)) return word_t is
        variable result : word_t;
    begin
        result(11 downto 0) := instr(31 downto 20);
        result(31 downto 12) := (others => instr(31));
        return result;
    end function;

    -- S-type: {instr[31:25], instr[11:7]} sign-extended
    function rv_imm_s(instr : std_logic_vector(31 downto 0)) return word_t is
        variable result : word_t;
    begin
        result(4 downto 0) := instr(11 downto 7);
        result(11 downto 5) := instr(31 downto 25);
        result(31 downto 12) := (others => instr(31));
        return result;
    end function;

    -- B-type: {instr[31], instr[7], instr[30:25], instr[11:8], 0} sign-extended
    function rv_imm_b(instr : std_logic_vector(31 downto 0)) return word_t is
        variable result : word_t;
    begin
        result(0) := '0';
        result(4 downto 1) := instr(11 downto 8);
        result(10 downto 5) := instr(30 downto 25);
        result(11) := instr(7);
        result(12) := instr(31);
        result(31 downto 13) := (others => instr(31));
        return result;
    end function;

    -- U-type: {instr[31:12], 12'b0}
    function rv_imm_u(instr : std_logic_vector(31 downto 0)) return word_t is
        variable result : word_t;
    begin
        result(11 downto 0) := (others => '0');
        result(31 downto 12) := instr(31 downto 12);
        return result;
    end function;

    -- J-type: {instr[31], instr[19:12], instr[20], instr[30:21], 0} sign-extended
    function rv_imm_j(instr : std_logic_vector(31 downto 0)) return word_t is
        variable result : word_t;
    begin
        result(0) := '0';
        result(10 downto 1) := instr(30 downto 21);
        result(11) := instr(20);
        result(19 downto 12) := instr(19 downto 12);
        result(20) := instr(31);
        result(31 downto 21) := (others => instr(31));
        return result;
    end function;

end package body quartz_isa_pkg;
