-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Execute Stage
-- VHDL-2008
-- Combinational: ALU + forwarding + branch evaluation + CSR read/write

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_execute is
    generic (
        G_RVC : boolean := false
    );
    port (
        -- Pipeline data
        pc_in         : in  word_t;
        rs1_val       : in  word_t;
        rs2_val       : in  word_t;
        imm           : in  word_t;
        alu_op        : in  alu_op_t;
        rs1_addr      : in  reg_addr_t;
        rs2_addr      : in  reg_addr_t;
        alu_src       : in  std_logic;  -- 0=rs2, 1=imm
        is_compressed : in  std_logic;

        -- Forwarding from EX/MEM
        ex_mem_reg_write  : in  std_logic;
        ex_mem_rd         : in  reg_addr_t;
        ex_mem_alu_result : in  word_t;

        -- Forwarding from MEM/WB
        mem_wb_reg_write  : in  std_logic;
        mem_wb_rd         : in  reg_addr_t;
        mem_wb_alu_result : in  word_t;

        -- Branch evaluation
        branch_op  : in  std_logic_vector(2 downto 0);
        is_jalr    : in  std_logic;

        -- CSR interface
        csr_op        : in  std_logic_vector(2 downto 0);
        csr_addr      : in  csr_addr_t;
        csr_imm       : in  std_logic;
        csr_rdata_in  : in  word_t;
        csr_we_out    : out std_logic;
        csr_wdata_out : out word_t;

        -- Outputs
        alu_result      : out word_t;
        pc_branch       : out word_t;
        branch_taken    : out std_logic;
        jalr_misalign   : out std_logic;
        branch_misalign : out std_logic;
        rs1_fwd_out     : out word_t;
        rs2_fwd_out     : out word_t
    );
end entity quartz_execute;

architecture rtl of quartz_execute is

    -- Forwarded values
    signal rs1_fwd : word_t := (others => '0');
    signal rs2_fwd : word_t := (others => '0');

    -- ALU operands
    signal alu_a : word_t := (others => '0');
    signal alu_b : word_t := (others => '0');

    -- ALU instance output
    signal alu_out   : word_t := (others => '0');
    signal alu_flags : std_logic_vector(3 downto 0) := (others => '0');

    -- JALR bit-0 clear mask: (rs1 + imm) & ~1
    constant JALR_MASK : word_t := x"FFFFFFFE";

begin

    ---------------------------------------------------------------------------
    -- Forwarding mux (EX/MEM has priority over MEM/WB)
    ---------------------------------------------------------------------------
    rs1_fwd <= ex_mem_alu_result when (ex_mem_reg_write = '1'
                                       and ex_mem_rd /= 0
                                       and ex_mem_rd = rs1_addr)
               else mem_wb_alu_result when (mem_wb_reg_write = '1'
                                            and mem_wb_rd /= 0
                                            and mem_wb_rd = rs1_addr)
               else rs1_val;

    rs2_fwd <= ex_mem_alu_result when (ex_mem_reg_write = '1'
                                       and ex_mem_rd /= 0
                                       and ex_mem_rd = rs2_addr)
               else mem_wb_alu_result when (mem_wb_reg_write = '1'
                                            and mem_wb_rd /= 0
                                            and mem_wb_rd = rs2_addr)
               else rs2_val;

    rs1_fwd_out <= rs1_fwd;
    rs2_fwd_out <= rs2_fwd;

    ---------------------------------------------------------------------------
    -- ALU operand selection
    ---------------------------------------------------------------------------
    alu_a <= rs1_fwd;
    alu_b <= imm when alu_src = '1' else rs2_fwd;

    ---------------------------------------------------------------------------
    -- ALU instance
    ---------------------------------------------------------------------------
    alu_inst : entity work.quartz_alu
        port map (
            op            => alu_op,
            a             => alu_a,
            b             => alu_b,
            pc            => pc_in,
            is_compressed => is_compressed,
            result        => alu_out,
            flags         => alu_flags
        );

    ---------------------------------------------------------------------------
    -- ALU result mux: CSR reads override ALU result for reg_write
    ---------------------------------------------------------------------------
    alu_result <= csr_rdata_in when csr_op /= "000" else alu_out;

    ---------------------------------------------------------------------------
    -- Branch target: PC + B-imm for branch, (rs1+imm)&~1 for JALR, PC+J-imm for JAL
    ---------------------------------------------------------------------------
    process(all)
        variable jalr_target : unsigned(31 downto 0);
        variable jalr_masked : word_t;
        variable br_target   : word_t;
    begin
        jalr_misalign   <= '0';
        branch_misalign <= '0';
        if is_jalr = '1' then
            -- JALR: (rs1 + imm) & ~1 (bit-0 clear per spec)
            jalr_target := unsigned(rs1_fwd) + unsigned(imm);
            jalr_masked := std_logic_vector(jalr_target) and JALR_MASK;
            pc_branch <= jalr_masked;
            -- With RVC (IALIGN=16): JALR clears bit[0], target always halfword-aligned
            -- Without RVC (IALIGN=32): misalign if bit[1] set
            if not G_RVC then
                jalr_misalign <= jalr_masked(1);
            end if;
        else
            -- Branch / JAL: PC + immediate
            br_target := std_logic_vector(unsigned(pc_in) + unsigned(imm));
            pc_branch <= br_target;
            if not G_RVC then
                branch_misalign <= br_target(1);
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Branch evaluation (6 branch types) — uses ALU flags from subtraction
    -- flags: (3)=zero, (2)=negative, (1)=carry, (0)=overflow
    ---------------------------------------------------------------------------
    process(all)
    begin
        case branch_op is
            when F3_BEQ  => branch_taken <= alu_flags(3);                           -- zero
            when F3_BNE  => branch_taken <= not alu_flags(3);                       -- not zero
            when F3_BLT  => branch_taken <= alu_flags(2) xor alu_flags(0);          -- negative xor overflow
            when F3_BGE  => branch_taken <= not (alu_flags(2) xor alu_flags(0));    -- not (negative xor overflow)
            when F3_BLTU => branch_taken <= not alu_flags(1);                       -- borrow (not carry)
            when F3_BGEU => branch_taken <= alu_flags(1);                           -- carry (no borrow)
            when others  => branch_taken <= '0';
        end case;
    end process;

    ---------------------------------------------------------------------------
    -- CSR write logic
    ---------------------------------------------------------------------------
    process(all)
        variable csr_src : word_t;
    begin
        csr_we_out    <= '0';
        csr_wdata_out <= (others => '0');

        if csr_op /= "000" then
            -- Source: register or zero-extended uimm
            if csr_imm = '1' then
                csr_src := (others => '0');
                csr_src(4 downto 0) := std_logic_vector(rs1_addr);
            else
                csr_src := rs1_fwd;
            end if;

            if (csr_op = F3_CSRRS or csr_op = F3_CSRRC or
                csr_op = F3_CSRRSI or csr_op = F3_CSRRCI)
               and csr_src = x"00000000" then
                csr_we_out <= '0';
            else
                csr_we_out <= '1';
            end if;

            case csr_op is
                when F3_CSRRW | F3_CSRRWI =>
                    csr_wdata_out <= csr_src;
                when F3_CSRRS | F3_CSRRSI =>
                    csr_wdata_out <= csr_rdata_in or csr_src;
                when F3_CSRRC | F3_CSRRCI =>
                    csr_wdata_out <= csr_rdata_in and (not csr_src);
                when others =>
                    csr_we_out <= '0';
            end case;
        end if;
    end process;

end architecture rtl;
