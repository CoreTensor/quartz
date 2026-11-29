-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Execute Stage Testbench
-- VHDL-2008
-- Tests forwarding, branch evaluation, JALR bit-0 clear, CSR passthrough

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity tb_execute is
end entity tb_execute;

architecture sim of tb_execute is

    signal pc_in      : word_t := x"80000000";
    signal rs1_val    : word_t := (others => '0');
    signal rs2_val    : word_t := (others => '0');
    signal imm        : word_t := (others => '0');
    signal alu_op     : alu_op_t := ALU_NOP;
    signal rs1_addr   : reg_addr_t := (others => '0');
    signal rs2_addr   : reg_addr_t := (others => '0');
    signal alu_src    : std_logic := '0';

    signal ex_mem_reg_write  : std_logic := '0';
    signal ex_mem_rd         : reg_addr_t := (others => '0');
    signal ex_mem_alu_result : word_t := (others => '0');

    signal mem_wb_reg_write  : std_logic := '0';
    signal mem_wb_rd         : reg_addr_t := (others => '0');
    signal mem_wb_alu_result : word_t := (others => '0');

    signal branch_op  : std_logic_vector(2 downto 0) := "000";
    signal is_jalr    : std_logic := '0';

    signal csr_op        : std_logic_vector(2 downto 0) := "000";
    signal csr_addr      : csr_addr_t := (others => '0');
    signal csr_imm       : std_logic := '0';
    signal csr_rdata_in  : word_t := (others => '0');
    signal csr_we_out    : std_logic;
    signal csr_wdata_out : word_t;

    signal alu_result       : word_t;
    signal pc_branch        : word_t;
    signal branch_taken     : std_logic;
    signal jalr_misalign    : std_logic;
    signal branch_misalign  : std_logic;
    signal rs1_fwd_out      : word_t;
    signal rs2_fwd_out      : word_t;

    constant ZERO : word_t := x"00000000";

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_execute
        port map (
            pc_in => pc_in, rs1_val => rs1_val, rs2_val => rs2_val,
            imm => imm, alu_op => alu_op, rs1_addr => rs1_addr,
            rs2_addr => rs2_addr, alu_src => alu_src,
            is_compressed => '0',
            ex_mem_reg_write => ex_mem_reg_write, ex_mem_rd => ex_mem_rd,
            ex_mem_alu_result => ex_mem_alu_result,
            mem_wb_reg_write => mem_wb_reg_write, mem_wb_rd => mem_wb_rd,
            mem_wb_alu_result => mem_wb_alu_result,
            branch_op => branch_op, is_jalr => is_jalr,
            csr_op => csr_op, csr_addr => csr_addr, csr_imm => csr_imm,
            csr_rdata_in => csr_rdata_in,
            csr_we_out => csr_we_out, csr_wdata_out => csr_wdata_out,
            alu_result => alu_result, pc_branch => pc_branch,
            branch_taken => branch_taken, jalr_misalign => jalr_misalign,
            branch_misalign => branch_misalign,
            rs1_fwd_out => rs1_fwd_out, rs2_fwd_out => rs2_fwd_out
        );

    stim_proc : process
    begin
        wait for 10 ns;

        -----------------------------------------------------------------------
        -- FORWARDING: EX/MEM → EX
        -----------------------------------------------------------------------
        report "=== FORWARDING EX/MEM ===" severity note;

        -- rs1 forwarded from EX/MEM
        rs1_val <= x"00000001"; rs1_addr <= to_unsigned(5, 5);
        ex_mem_reg_write <= '1'; ex_mem_rd <= to_unsigned(5, 5);
        ex_mem_alu_result <= x"AAAA0000";
        alu_op <= ALU_ADD; alu_src <= '0'; rs2_val <= ZERO; rs2_addr <= to_unsigned(0, 5);
        mem_wb_reg_write <= '0';
        wait for 1 ns;
        check(rs1_fwd_out = x"AAAA0000", "EX/MEM fwd rs1");
        check(alu_result = x"AAAA0000", "ALU uses forwarded rs1");

        -- rs2 forwarded from EX/MEM
        rs1_addr <= to_unsigned(0, 5); rs2_addr <= to_unsigned(5, 5);
        rs1_val <= ZERO; rs2_val <= x"00000001";
        wait for 1 ns;
        check(rs2_fwd_out = x"AAAA0000", "EX/MEM fwd rs2");

        ex_mem_reg_write <= '0';

        -----------------------------------------------------------------------
        -- FORWARDING: MEM/WB → EX
        -----------------------------------------------------------------------
        report "=== FORWARDING MEM/WB ===" severity note;

        rs1_addr <= to_unsigned(7, 5); rs1_val <= x"00000001";
        mem_wb_reg_write <= '1'; mem_wb_rd <= to_unsigned(7, 5);
        mem_wb_alu_result <= x"BBBB0000";
        rs2_addr <= to_unsigned(0, 5); alu_src <= '0'; rs2_val <= ZERO;
        wait for 1 ns;
        check(rs1_fwd_out = x"BBBB0000", "MEM/WB fwd rs1");

        mem_wb_reg_write <= '0';

        -----------------------------------------------------------------------
        -- FORWARDING PRIORITY: EX/MEM wins over MEM/WB
        -----------------------------------------------------------------------
        report "=== FWD PRIORITY ===" severity note;

        rs1_addr <= to_unsigned(5, 5); rs1_val <= x"00000001";
        ex_mem_reg_write <= '1'; ex_mem_rd <= to_unsigned(5, 5);
        ex_mem_alu_result <= x"11110000";
        mem_wb_reg_write <= '1'; mem_wb_rd <= to_unsigned(5, 5);
        mem_wb_alu_result <= x"22220000";
        wait for 1 ns;
        check(rs1_fwd_out = x"11110000", "EX/MEM wins over MEM/WB");

        ex_mem_reg_write <= '0'; mem_wb_reg_write <= '0';

        -----------------------------------------------------------------------
        -- FORWARDING: x0 never forwarded
        -----------------------------------------------------------------------
        report "=== X0 NO FWD ===" severity note;

        rs1_addr <= to_unsigned(0, 5); rs1_val <= ZERO;
        ex_mem_reg_write <= '1'; ex_mem_rd <= to_unsigned(0, 5);
        ex_mem_alu_result <= x"DEADBEEF";
        wait for 1 ns;
        check(rs1_fwd_out = ZERO, "x0 not forwarded");

        ex_mem_reg_write <= '0';

        -----------------------------------------------------------------------
        -- ALU_SRC: imm vs rs2
        -----------------------------------------------------------------------
        report "=== ALU_SRC ===" severity note;

        rs1_val <= x"00000010"; rs2_val <= x"00000002"; imm <= x"00000005";
        rs1_addr <= to_unsigned(1, 5); rs2_addr <= to_unsigned(2, 5);
        alu_op <= ALU_ADD;

        alu_src <= '0'; wait for 1 ns;
        check(alu_result = x"00000012", "alu_src=0: rs2 used (0x10+0x02)");

        alu_src <= '1'; wait for 1 ns;
        check(alu_result = x"00000015", "alu_src=1: imm used (0x10+0x05)");

        -----------------------------------------------------------------------
        -- BRANCH EVALUATION (ALU_SUB drives flags for branch decisions)
        -----------------------------------------------------------------------
        report "=== BRANCHES ===" severity note;

        rs1_val <= x"00000005"; rs2_val <= x"00000005";
        rs1_addr <= to_unsigned(1, 5); rs2_addr <= to_unsigned(2, 5);
        alu_src <= '0'; alu_op <= ALU_SUB;

        branch_op <= F3_BEQ; wait for 1 ns;
        check(branch_taken = '1', "BEQ taken (equal)");
        branch_op <= F3_BNE; wait for 1 ns;
        check(branch_taken = '0', "BNE not taken (equal)");

        rs1_val <= x"00000003"; rs2_val <= x"00000005";
        branch_op <= F3_BLT; wait for 1 ns;
        check(branch_taken = '1', "BLT taken (3<5)");
        branch_op <= F3_BGE; wait for 1 ns;
        check(branch_taken = '0', "BGE not taken (3<5)");

        -- Signed: -1 < 5
        rs1_val <= x"FFFFFFFF"; rs2_val <= x"00000005";
        branch_op <= F3_BLT; wait for 1 ns;
        check(branch_taken = '1', "BLT signed (-1<5)");
        branch_op <= F3_BLTU; wait for 1 ns;
        check(branch_taken = '0', "BLTU unsigned (0xFFFFFFFF > 5)");
        branch_op <= F3_BGEU; wait for 1 ns;
        check(branch_taken = '1', "BGEU unsigned (0xFFFFFFFF >= 5)");

        -----------------------------------------------------------------------
        -- BRANCH TARGET: PC + imm
        -----------------------------------------------------------------------
        report "=== BRANCH TARGET ===" severity note;

        pc_in <= x"80000100"; imm <= x"00000008"; is_jalr <= '0';
        wait for 1 ns;
        check(pc_branch = x"80000108", "branch target PC+imm");

        -----------------------------------------------------------------------
        -- JALR: (rs1 + imm) & ~1
        -----------------------------------------------------------------------
        report "=== JALR TARGET ===" severity note;

        is_jalr <= '1'; rs1_val <= x"80001001"; imm <= x"00000002";
        rs1_addr <= to_unsigned(1, 5);
        wait for 1 ns;
        check(pc_branch = x"80001002", "JALR (0x80001001+2)&~1 = 0x80001002");

        rs1_val <= x"80001001"; imm <= x"00000001";
        wait for 1 ns;
        check(pc_branch = x"80001002", "JALR bit-0 clear");

        is_jalr <= '0';

        -----------------------------------------------------------------------
        -- JALR MISALIGNMENT DETECTION
        -----------------------------------------------------------------------
        report "=== JALR MISALIGN ===" severity note;

        -- JALR to aligned target: no misalign
        is_jalr <= '1'; rs1_val <= x"80001000"; imm <= x"00000004";
        rs1_addr <= to_unsigned(1, 5);
        wait for 1 ns;
        check(jalr_misalign = '0', "JALR aligned target no misalign");
        check(pc_branch = x"80001004", "JALR aligned target addr");

        -- JALR to misaligned target (bit 1 set after mask)
        -- rs1=0x80001000 + imm=0x00000002 = 0x80001002, &~1 = 0x80001002 (bit1=1)
        rs1_val <= x"80001000"; imm <= x"00000002";
        wait for 1 ns;
        check(jalr_misalign = '1', "JALR misaligned target (bit 1 set)");
        check(pc_branch = x"80001002", "JALR misaligned target addr");

        -- JALR: bit 0 set but bit 1 clear → aligned (bit 0 cleared by mask)
        -- rs1=0x80001001 + imm=0x00000000 = 0x80001001, &~1 = 0x80001000
        rs1_val <= x"80001001"; imm <= x"00000000";
        wait for 1 ns;
        check(jalr_misalign = '0', "JALR bit0 set but bit1 clear = aligned");
        check(pc_branch = x"80001000", "JALR bit0 cleared");

        -- JALR: both bit 0 and bit 1 set → misaligned
        -- rs1=0x80001003 + imm=0x00000000 = 0x80001003, &~1 = 0x80001002
        rs1_val <= x"80001003"; imm <= x"00000000";
        wait for 1 ns;
        check(jalr_misalign = '1', "JALR bit0+bit1 set = misaligned");
        check(pc_branch = x"80001002", "JALR bit0+bit1 target");

        -- Non-JALR: jalr_misalign always 0
        is_jalr <= '0'; pc_in <= x"80000100"; imm <= x"00000002";
        wait for 1 ns;
        check(jalr_misalign = '0', "non-JALR no misalign");

        is_jalr <= '0';

        -----------------------------------------------------------------------
        -- BRANCH/JAL MISALIGNMENT DETECTION
        -----------------------------------------------------------------------
        report "=== BRANCH/JAL MISALIGN ===" severity note;

        -- Branch to aligned target (imm=+8): no misalign
        is_jalr <= '0'; pc_in <= x"80000100"; imm <= x"00000008";
        wait for 1 ns;
        check(branch_misalign = '0', "branch aligned +8 no misalign");
        check(pc_branch = x"80000108", "branch aligned +8 target");

        -- Branch to misaligned target (imm=+2): misalign
        imm <= x"00000002";
        wait for 1 ns;
        check(branch_misalign = '1', "branch misaligned +2");
        check(pc_branch = x"80000102", "branch misaligned +2 target");

        -- Branch to misaligned target (imm=+6): misalign
        imm <= x"00000006";
        wait for 1 ns;
        check(branch_misalign = '1', "branch misaligned +6");
        check(pc_branch = x"80000106", "branch misaligned +6 target");

        -- JAL to aligned target (imm=+4): no misalign
        imm <= x"00000004";
        wait for 1 ns;
        check(branch_misalign = '0', "JAL aligned +4 no misalign");
        check(pc_branch = x"80000104", "JAL aligned +4 target");

        -- JAL to misaligned target (imm=+6): misalign
        imm <= x"00000006";
        wait for 1 ns;
        check(branch_misalign = '1', "JAL misaligned +6");
        check(pc_branch = x"80000106", "JAL misaligned +6 target");

        -- JALR path: branch_misalign must be 0 (only jalr_misalign used)
        is_jalr <= '1'; rs1_val <= x"80001002"; imm <= x"00000000";
        rs1_addr <= to_unsigned(1, 5);
        wait for 1 ns;
        check(branch_misalign = '0', "JALR path: branch_misalign=0");

        is_jalr <= '0';

        -----------------------------------------------------------------------
        -- CSR: CSRRW
        -----------------------------------------------------------------------
        report "=== CSR OPS ===" severity note;

        csr_op <= F3_CSRRW; csr_rdata_in <= x"AABB0000";
        rs1_val <= x"11220000"; rs1_addr <= to_unsigned(1, 5); csr_imm <= '0';
        ex_mem_reg_write <= '0'; mem_wb_reg_write <= '0';
        wait for 1 ns;
        check(csr_we_out = '1', "CSRRW write enable");
        check(csr_wdata_out = x"11220000", "CSRRW wdata = rs1");
        check(alu_result = x"AABB0000", "CSRRW result = csr_rdata");

        -- CSRRS
        csr_op <= F3_CSRRS; csr_rdata_in <= x"F0F0F0F0";
        rs1_val <= x"0F0F0F0F";
        wait for 1 ns;
        check(csr_wdata_out = x"FFFFFFFF", "CSRRS set bits");

        -- CSRRC
        csr_op <= F3_CSRRC; csr_rdata_in <= x"FFFFFFFF";
        rs1_val <= x"0F0F0F0F";
        wait for 1 ns;
        check(csr_wdata_out = x"F0F0F0F0", "CSRRC clear bits");

        -- CSRRWI (immediate)
        csr_op <= F3_CSRRWI; csr_imm <= '1'; rs1_addr <= to_unsigned(21, 5);
        wait for 1 ns;
        check(csr_wdata_out = x"00000015", "CSRRWI uimm=21");

        csr_op <= "000";

        -----------------------------------------------------------------------
        -- CSR WRITE SUPPRESSION: rs1=x0 or uimm=0
        -----------------------------------------------------------------------
        report "=== CSR WRITE SUPPRESSION ===" severity note;

        -- CSRRS with rs1_addr=0 (x0): write suppressed
        csr_op <= F3_CSRRS; csr_imm <= '0'; rs1_addr <= to_unsigned(0, 5);
        rs1_val <= ZERO; csr_rdata_in <= x"AABB0000";
        ex_mem_reg_write <= '0'; mem_wb_reg_write <= '0';
        wait for 1 ns;
        check(csr_we_out = '0', "CSRRS rs1=x0 suppresses write");

        -- CSRRC with rs1_addr=0 (x0): write suppressed
        csr_op <= F3_CSRRC; csr_imm <= '0'; rs1_addr <= to_unsigned(0, 5);
        rs1_val <= ZERO;
        wait for 1 ns;
        check(csr_we_out = '0', "CSRRC rs1=x0 suppresses write");

        -- CSRRSI with uimm=0 (rs1_addr=0): write suppressed
        csr_op <= F3_CSRRSI; csr_imm <= '1'; rs1_addr <= to_unsigned(0, 5);
        wait for 1 ns;
        check(csr_we_out = '0', "CSRRSI uimm=0 suppresses write");

        -- CSRRCI with uimm=0 (rs1_addr=0): write suppressed
        csr_op <= F3_CSRRCI; csr_imm <= '1'; rs1_addr <= to_unsigned(0, 5);
        wait for 1 ns;
        check(csr_we_out = '0', "CSRRCI uimm=0 suppresses write");

        -- CSRRS with rs1_addr/=0: write NOT suppressed (regression)
        csr_op <= F3_CSRRS; csr_imm <= '0'; rs1_addr <= to_unsigned(5, 5);
        rs1_val <= x"0F0F0F0F";
        wait for 1 ns;
        check(csr_we_out = '1', "CSRRS rs1/=0 still writes");

        -- CSRRW with rs1_addr=0: write NOT suppressed (CSRRW always writes)
        csr_op <= F3_CSRRW; csr_imm <= '0'; rs1_addr <= to_unsigned(0, 5);
        rs1_val <= ZERO;
        wait for 1 ns;
        check(csr_we_out = '1', "CSRRW rs1=x0 still writes (spec)");

        csr_op <= "000";

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
