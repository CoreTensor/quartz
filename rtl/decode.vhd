-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Instruction Decoder
-- VHDL-2008
-- Combinational decoder: opcode -> funct3 -> funct7
-- Optional RV32F decode (G_FPU generic)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_decode is
    generic (
        G_FPU     : boolean := false;
        G_ATOMICS : boolean := false
    );
    port (
        instr         : in  std_logic_vector(31 downto 0);
        fs_off        : in  std_logic := '0';  -- mstatus.FS=Off (block FP)
        -- Decoded fields
        opcode        : out std_logic_vector(6 downto 0);
        rd            : out reg_addr_t;
        rs1           : out reg_addr_t;
        rs2           : out reg_addr_t;
        funct3        : out std_logic_vector(2 downto 0);
        funct7        : out std_logic_vector(6 downto 0);
        -- Control signals
        reg_write     : out std_logic;
        alu_op        : out alu_op_t;
        is_mul        : out std_logic;
        is_div        : out std_logic;
        mem_read      : out std_logic;
        mem_write     : out std_logic;
        mem_sign_ext  : out std_logic;
        branch        : out std_logic;
        jump          : out std_logic;
        is_jalr       : out std_logic;
        csr_op        : out std_logic_vector(2 downto 0);
        csr_addr      : out csr_addr_t;
        csr_imm       : out std_logic;
        illegal_instr : out std_logic;
        ecall         : out std_logic;
        ebreak        : out std_logic;
        mret          : out std_logic;
        wfi           : out std_logic;
        fence         : out std_logic;
        -- RV32A outputs
        amo_op        : out amo_op_t;
        -- RV32F outputs
        is_fpu        : out std_logic;
        fpu_op        : out fpu_op_t;
        fp_reg_write  : out std_logic;
        fp_src2       : out std_logic  -- FSW: store data comes from FP regfile
    );
end entity quartz_decode;

architecture rtl of quartz_decode is
    signal op   : std_logic_vector(6 downto 0);
    signal f3   : std_logic_vector(2 downto 0);
    signal f7   : std_logic_vector(6 downto 0);
    signal f12  : std_logic_vector(11 downto 0);
    signal rs2_field : std_logic_vector(4 downto 0);
begin

    op  <= instr(6 downto 0);
    f3  <= instr(14 downto 12);
    f7  <= instr(31 downto 25);
    f12 <= instr(31 downto 20);
    rs2_field <= instr(24 downto 20);

    -- Direct field extraction
    opcode <= op;
    rd     <= unsigned(instr(11 downto 7));
    rs1    <= unsigned(instr(19 downto 15));
    rs2    <= unsigned(instr(24 downto 20));
    funct3 <= f3;
    funct7 <= f7;

    -- CSR fields (always extracted, gated by csr_op)
    csr_addr <= instr(31 downto 20);

    process(all)
        variable fp_illegal : std_logic;
    begin
        -- Defaults
        reg_write     <= '0';
        alu_op        <= ALU_NOP;
        is_mul        <= '0';
        is_div        <= '0';
        mem_read      <= '0';
        mem_write     <= '0';
        mem_sign_ext  <= '0';
        branch        <= '0';
        jump          <= '0';
        is_jalr       <= '0';
        csr_op        <= "000";
        csr_imm       <= '0';
        illegal_instr <= '0';
        ecall         <= '0';
        ebreak        <= '0';
        mret          <= '0';
        wfi           <= '0';
        fence         <= '0';
        amo_op        <= AMO_NONE;
        is_fpu        <= '0';
        fpu_op        <= FPU_NOP;
        fp_reg_write  <= '0';
        fp_src2       <= '0';

        -- FP instructions illegal when G_FPU=false or mstatus.FS=Off
        fp_illegal := '0';
        if not G_FPU or fs_off = '1' then
            fp_illegal := '1';
        end if;

        case op is
            when OP_OP_IMM =>
                reg_write <= '1';
                case f3 is
                    when F3_ADD_SUB => alu_op <= ALU_ADD;
                    when F3_SLT     => alu_op <= ALU_SLT;
                    when F3_SLTU    => alu_op <= ALU_SLTU;
                    when F3_XOR     => alu_op <= ALU_XOR;
                    when F3_OR      => alu_op <= ALU_OR;
                    when F3_AND     => alu_op <= ALU_AND;
                    when F3_SLL     =>
                        if f7 = F7_NORMAL then
                            alu_op <= ALU_SLL;
                        else
                            illegal_instr <= '1';
                        end if;
                    when F3_SRL_SRA =>
                        if f7 = F7_NORMAL then
                            alu_op <= ALU_SRL;
                        elsif f7 = F7_ALT then
                            alu_op <= ALU_SRA;
                        else
                            illegal_instr <= '1';
                        end if;
                    when others =>
                        illegal_instr <= '1';
                end case;

            when OP_OP =>
                reg_write <= '1';
                if f7 = F7_MULDIV then
                    -- RV32M multiply/divide: funct3[2] selects mul vs div
                    if f3(2) = '0' then
                        is_mul <= '1';
                    else
                        is_div <= '1';
                    end if;
                elsif f7 = F7_NORMAL then
                    case f3 is
                        when F3_ADD_SUB => alu_op <= ALU_ADD;
                        when F3_SLL     => alu_op <= ALU_SLL;
                        when F3_SLT     => alu_op <= ALU_SLT;
                        when F3_SLTU    => alu_op <= ALU_SLTU;
                        when F3_XOR     => alu_op <= ALU_XOR;
                        when F3_SRL_SRA => alu_op <= ALU_SRL;
                        when F3_OR      => alu_op <= ALU_OR;
                        when F3_AND     => alu_op <= ALU_AND;
                        when others     => illegal_instr <= '1';
                    end case;
                elsif f7 = F7_ALT then
                    case f3 is
                        when F3_ADD_SUB => alu_op <= ALU_SUB;
                        when F3_SRL_SRA => alu_op <= ALU_SRA;
                        when others     => illegal_instr <= '1';
                    end case;
                else
                    illegal_instr <= '1';
                end if;

            when OP_LUI =>
                reg_write <= '1';
                alu_op <= ALU_LUI;

            when OP_AUIPC =>
                reg_write <= '1';
                alu_op <= ALU_AUIPC;

            when OP_JAL =>
                reg_write <= '1';
                jump <= '1';
                alu_op <= ALU_JAL;

            when OP_JALR =>
                reg_write <= '1';
                jump <= '1';
                is_jalr <= '1';
                alu_op <= ALU_JALR;
                if f3 /= "000" then
                    illegal_instr <= '1';
                end if;

            when OP_BRANCH =>
                branch <= '1';
                alu_op <= ALU_SUB;
                case f3 is
                    when F3_BEQ | F3_BNE | F3_BLT | F3_BGE | F3_BLTU | F3_BGEU =>
                        null;
                    when others =>
                        illegal_instr <= '1';
                end case;

            when OP_LOAD =>
                reg_write <= '1';
                mem_read <= '1';
                alu_op <= ALU_ADD;
                case f3 is
                    when F3_LB  => mem_sign_ext <= '1';
                    when F3_LH  => mem_sign_ext <= '1';
                    when F3_LW  => mem_sign_ext <= '0';
                    when F3_LBU => mem_sign_ext <= '0';
                    when F3_LHU => mem_sign_ext <= '0';
                    when others => illegal_instr <= '1';
                end case;

            when OP_STORE =>
                mem_write <= '1';
                alu_op <= ALU_ADD;
                case f3 is
                    when F3_SB | F3_SH | F3_SW =>
                        null;
                    when others =>
                        illegal_instr <= '1';
                end case;

            when OP_SYSTEM =>
                case f3 is
                    when "000" =>
                        -- ECALL/EBREAK/MRET/WFI
                        case f12 is
                            when F12_ECALL  => ecall <= '1';
                            when F12_EBREAK => ebreak <= '1';
                            when F12_MRET   => mret <= '1';
                            when F12_WFI    => wfi <= '1';  -- Decode as NOP
                            when others     => illegal_instr <= '1';
                        end case;
                    when F3_CSRRW | F3_CSRRS | F3_CSRRC =>
                        csr_op <= f3;
                        reg_write <= '1';
                    when F3_CSRRWI | F3_CSRRSI | F3_CSRRCI =>
                        csr_op <= f3;
                        csr_imm <= '1';
                        reg_write <= '1';
                    when others =>
                        illegal_instr <= '1';
                end case;

            when OP_FENCE =>
                fence <= '1';  -- NOP behavior

            -- ================================================================
            -- RV32A Atomic Instructions
            -- ================================================================

            when OP_AMO =>
                if not G_ATOMICS then
                    illegal_instr <= '1';
                elsif f3 /= "010" then
                    -- Only .W (funct3=010) supported
                    illegal_instr <= '1';
                else
                    reg_write <= '1';
                    alu_op    <= ALU_ADD;  -- address = rs1 + 0
                    case instr(31 downto 27) is
                        when F5_LR =>
                            if rs2_field /= "00000" then
                                illegal_instr <= '1';
                            else
                                amo_op   <= AMO_LR;
                                mem_read <= '1';
                            end if;
                        when F5_SC      => amo_op <= AMO_SC;
                        when F5_AMOSWAP => amo_op <= AMO_SWAP; mem_read <= '1';
                        when F5_AMOADD  => amo_op <= AMO_ADD;  mem_read <= '1';
                        when F5_AMOXOR  => amo_op <= AMO_XOR;  mem_read <= '1';
                        when F5_AMOAND  => amo_op <= AMO_AND;  mem_read <= '1';
                        when F5_AMOOR   => amo_op <= AMO_OR;   mem_read <= '1';
                        when F5_AMOMIN  => amo_op <= AMO_MIN;  mem_read <= '1';
                        when F5_AMOMAX  => amo_op <= AMO_MAX;  mem_read <= '1';
                        when F5_AMOMINU => amo_op <= AMO_MINU; mem_read <= '1';
                        when F5_AMOMAXU => amo_op <= AMO_MAXU; mem_read <= '1';
                        when others     => illegal_instr <= '1';
                    end case;
                end if;

            -- ================================================================
            -- RV32F Floating-Point Instructions
            -- ================================================================

            when OP_LOAD_FP =>
                -- FLW: load float, address from GPR via ALU
                if fp_illegal = '1' then
                    illegal_instr <= '1';
                elsif f3 = F3_LW then
                    mem_read     <= '1';
                    fp_reg_write <= '1';
                    alu_op       <= ALU_ADD;
                else
                    illegal_instr <= '1';
                end if;

            when OP_STORE_FP =>
                -- FSW: store float, address from GPR via ALU, data from FP regfile
                if fp_illegal = '1' then
                    illegal_instr <= '1';
                elsif f3 = F3_SW then
                    mem_write <= '1';
                    fp_src2   <= '1';
                    alu_op    <= ALU_ADD;
                else
                    illegal_instr <= '1';
                end if;

            when OP_FMADD | OP_FMSUB | OP_FNMSUB | OP_FNMADD =>
                -- R4-type FMA: check fmt=00 (single)
                if fp_illegal = '1' then
                    illegal_instr <= '1';
                elsif f7(1 downto 0) = "00" then
                    is_fpu       <= '1';
                    fp_reg_write <= '1';
                    case op is
                        when OP_FMADD  => fpu_op <= FPU_FMADD;
                        when OP_FMSUB  => fpu_op <= FPU_FMSUB;
                        when OP_FNMSUB => fpu_op <= FPU_FNMSUB;
                        when OP_FNMADD => fpu_op <= FPU_FNMADD;
                        when others    => null;
                    end case;
                else
                    illegal_instr <= '1';
                end if;

            when OP_FP =>
                -- R-type FP: dispatch on funct7
                if fp_illegal = '1' then
                    illegal_instr <= '1';
                else
                    case f7 is
                        when F7_FADD =>
                            is_fpu <= '1'; fp_reg_write <= '1'; fpu_op <= FPU_ADD;
                        when F7_FSUB =>
                            is_fpu <= '1'; fp_reg_write <= '1'; fpu_op <= FPU_SUB;
                        when F7_FMUL =>
                            is_fpu <= '1'; fp_reg_write <= '1'; fpu_op <= FPU_MUL;
                        when F7_FDIV =>
                            is_fpu <= '1'; fp_reg_write <= '1'; fpu_op <= FPU_DIV;
                        when F7_FSQRT =>
                            -- rs2 must be 00000
                            if rs2_field = "00000" then
                                is_fpu <= '1'; fp_reg_write <= '1'; fpu_op <= FPU_SQRT;
                            else
                                illegal_instr <= '1';
                            end if;
                        when F7_FSGNJ =>
                            is_fpu <= '1'; fp_reg_write <= '1';
                            case f3 is
                                when "000" => fpu_op <= FPU_SGNJ;
                                when "001" => fpu_op <= FPU_SGNJN;
                                when "010" => fpu_op <= FPU_SGNJX;
                                when others => illegal_instr <= '1';
                            end case;
                        when F7_FMINMAX =>
                            is_fpu <= '1'; fp_reg_write <= '1';
                            case f3 is
                                when "000" => fpu_op <= FPU_MIN;
                                when "001" => fpu_op <= FPU_MAX;
                                when others => illegal_instr <= '1';
                            end case;
                        when F7_FCVT_W =>
                            -- FCVT.W.S (rs2=0) or FCVT.WU.S (rs2=1) → GPR
                            is_fpu <= '1'; reg_write <= '1';
                            case rs2_field is
                                when "00000" => fpu_op <= FPU_CVT_W_S;
                                when "00001" => fpu_op <= FPU_CVT_WU_S;
                                when others  => illegal_instr <= '1';
                            end case;
                        when F7_FMV_X =>
                            -- FMV.X.W (f3=000) or FCLASS (f3=001) → GPR
                            is_fpu <= '1'; reg_write <= '1';
                            case f3 is
                                when "000" =>
                                    if rs2_field = "00000" then
                                        fpu_op <= FPU_MV_X_W;
                                    else
                                        illegal_instr <= '1';
                                    end if;
                                when "001" =>
                                    if rs2_field = "00000" then
                                        fpu_op <= FPU_CLASS;
                                    else
                                        illegal_instr <= '1';
                                    end if;
                                when others => illegal_instr <= '1';
                            end case;
                        when F7_FCMP =>
                            -- FEQ/FLT/FLE → GPR
                            is_fpu <= '1'; reg_write <= '1';
                            case f3 is
                                when "010" => fpu_op <= FPU_EQ;
                                when "001" => fpu_op <= FPU_LT;
                                when "000" => fpu_op <= FPU_LE;
                                when others => illegal_instr <= '1';
                            end case;
                        when F7_FCVT_S =>
                            -- FCVT.S.W (rs2=0) or FCVT.S.WU (rs2=1) → FPR
                            is_fpu <= '1'; fp_reg_write <= '1';
                            case rs2_field is
                                when "00000" => fpu_op <= FPU_CVT_S_W;
                                when "00001" => fpu_op <= FPU_CVT_S_WU;
                                when others  => illegal_instr <= '1';
                            end case;
                        when F7_FMV_W =>
                            -- FMV.W.X: GPR → FPR
                            if f3 = "000" and rs2_field = "00000" then
                                is_fpu <= '1'; fp_reg_write <= '1';
                                fpu_op <= FPU_MV_W_X;
                            else
                                illegal_instr <= '1';
                            end if;
                        when others =>
                            illegal_instr <= '1';
                    end case;
                end if;

            when others =>
                illegal_instr <= '1';
        end case;
    end process;

end architecture rtl;
