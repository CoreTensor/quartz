-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I CPU Top Level
-- VHDL-2008
-- 5-stage in-order pipeline: Fetch -> Decode -> Execute -> Memory -> Writeback
-- M-mode only, AXI4-Lite bus interface

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;
use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_cpu_top is
    generic (
        G_RESET_PC     : word_t := x"80000000";
        G_PMP_ENTRIES  : natural := 0;
        G_PREFETCH     : boolean := false;
        G_DEBUG        : boolean := false;
        G_TRIGGERS     : natural := 0;
        G_RVC          : boolean := false;
        G_CLIC         : boolean := false;
        G_CLIC_INTERRUPTS : positive := 32;
        G_FPU          : boolean := false;
        G_ATOMICS      : boolean := false;
        G_BUS_TIMEOUT  : natural := 0
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- Instruction bus (AXI4-Lite master, read-only)
        m_ibus_out : out axi4lite_master_out_t := AXIL_MASTER_OUT_INIT;
        m_ibus_in  : in  axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

        -- Data bus (AXI4-Lite master, read/write)
        m_dbus_out : out axi4lite_master_out_t := AXIL_MASTER_OUT_INIT;
        m_dbus_in  : in  axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

        -- SMP atomic reservation ports (active when G_ATOMICS=true)
        bus_lock_hold  : out std_logic := '0';
        ext_inv_valid  : in  std_logic := '0';
        ext_inv_addr   : in  word_t := (others => '0');

        -- Interrupt inputs (legacy, used when G_CLIC=false)
        mtip_in    : in  std_logic := '0';
        meip_in    : in  std_logic := '0';
        msip_in    : in  std_logic := '0';

        -- CLIC sideband (active when G_CLIC=true)
        clic_irq_valid_in  : in  std_logic := '0';
        clic_irq_id_in     : in  clic_id_t := (others => '0');
        clic_irq_level_in  : in  clic_level_t := (others => '0');
        clic_irq_shv_in    : in  std_logic := '0';
        clic_irq_wake_in   : in  std_logic := '0';
        clic_mil_out        : out clic_level_t := (others => '0');
        clic_thresh_out     : out clic_level_t := (others => '0');
        clic_mie_out        : out std_logic := '0';

        -- Bus error inputs (from SoC address decode)
        ibus_error : in  std_logic := '0';

        -- Debug / status outputs
        pc_out     : out word_t := (others => '0');
        halted     : out std_logic := '0';
        instr_out  : out std_logic_vector(31 downto 0) := (others => '0');

        -- Debug GPR read port (legacy, used by testbench)
        dbg_gpr_addr : in  reg_addr_t;
        dbg_gpr_data : out word_t := (others => '0');

        -- JTAG pins (active only when G_DEBUG=true)
        jtag_tck    : in  std_logic := '0';
        jtag_tms    : in  std_logic := '1';
        jtag_tdi    : in  std_logic := '0';
        jtag_tdo    : out std_logic := '0';
        jtag_trst_n : in  std_logic := '1';

        -- Non-maskable debug reset output
        ndm_reset_o : out std_logic := '0'
    );
end entity quartz_cpu_top;

architecture rtl of quartz_cpu_top is

    ---------------------------------------------------------------------------
    -- Fetch stage signals
    ---------------------------------------------------------------------------
    signal fetch_pc           : word_t := (others => '0');
    signal fetch_instr        : std_logic_vector(31 downto 0) := (others => '0');
    signal fetch_is_compressed : std_logic := '0';
    signal fetch_stall_out    : std_logic := '0';

    ---------------------------------------------------------------------------
    -- Pipeline records (input/output for each pipeline register)
    ---------------------------------------------------------------------------
    signal if_id_in  : if_id_t := IF_ID_INIT;
    signal if_id     : if_id_t := IF_ID_INIT;
    signal id_ex_in  : id_ex_t := ID_EX_INIT;
    signal id_ex     : id_ex_t := ID_EX_INIT;
    signal ex_mem_in : ex_mem_t := EX_MEM_INIT;
    signal ex_mem    : ex_mem_t := EX_MEM_INIT;
    signal mem_wb_in : mem_wb_t := MEM_WB_INIT;
    signal mem_wb    : mem_wb_t := MEM_WB_INIT;

    ---------------------------------------------------------------------------
    -- Decode signals
    ---------------------------------------------------------------------------
    signal opcode_d      : std_logic_vector(6 downto 0) := (others => '0');
    signal rd_d          : reg_addr_t := (others => '0');
    signal rs1_d         : reg_addr_t := (others => '0');
    signal rs2_d         : reg_addr_t := (others => '0');
    signal funct3_d      : std_logic_vector(2 downto 0) := (others => '0');
    signal funct7_d      : std_logic_vector(6 downto 0) := (others => '0');
    signal reg_write_d   : std_logic := '0';
    signal decode_alu_op : alu_op_t := ALU_ADD;
    signal is_mul_d      : std_logic := '0';
    signal is_div_d      : std_logic := '0';
    signal mem_read_d    : std_logic := '0';
    signal mem_write_d   : std_logic := '0';
    signal mem_sign_ext_d: std_logic;
    signal branch_d      : std_logic := '0';
    signal jump_d        : std_logic := '0';
    signal is_jalr_d     : std_logic := '0';
    signal csr_op_d      : std_logic_vector(2 downto 0) := (others => '0');
    signal csr_addr_d    : csr_addr_t := (others => '0');
    signal csr_imm_d     : std_logic := '0';
    signal illegal_instr : std_logic := '0';
    signal ecall_d       : std_logic := '0';
    signal ebreak_d      : std_logic := '0';
    signal mret_d        : std_logic := '0';
    signal wfi_d         : std_logic := '0';
    signal fence_d       : std_logic := '0';

    -- Decode AMO output
    signal amo_op_d : amo_op_t := AMO_NONE;

    -- ALU source control
    signal alu_src : std_logic := '0';

    -- Immediate
    signal imm : word_t := (others => '0');

    -- Exception combining (fetch + decode)
    signal id_exc_in : exc_code_t := EXC_NONE;

    ---------------------------------------------------------------------------
    -- Execute stage outputs
    ---------------------------------------------------------------------------
    signal alu_result    : word_t := (others => '0');
    signal alu_result_final : word_t;  -- ALU or multicycle result mux
    signal multicycle_result : word_t;  -- MUL/DIV/FPU consolidated
    signal multicycle_sel    : std_logic;  -- '1' when multicycle result active
    signal pc_branch     : word_t := (others => '0');
    signal branch_taken  : std_logic := '0';
    signal rs1_forwarded : word_t := (others => '0');
    signal rs2_forwarded : word_t := (others => '0');

    ---------------------------------------------------------------------------
    -- Multiply unit signals
    ---------------------------------------------------------------------------
    signal mul_is_mul   : std_logic := '0';
    signal mul_start    : std_logic := '0';
    signal mul_op       : std_logic_vector(1 downto 0) := (others => '0');
    signal mul_result   : word_t := (others => '0');
    signal mul_stall    : std_logic := '0';

    ---------------------------------------------------------------------------
    -- Division unit signals
    ---------------------------------------------------------------------------
    signal div_is_div   : std_logic := '0';
    signal div_start    : std_logic := '0';
    signal div_op       : std_logic_vector(1 downto 0) := (others => '0');
    signal div_result   : word_t := (others => '0');
    signal div_stall    : std_logic := '0';

    -- JALR/branch misalign detection (from execute)
    signal jalr_misalign        : std_logic := '0';
    signal branch_misalign      : std_logic := '0';
    signal branch_misalign_exc  : std_logic := '0';
    signal jal_id_misalign      : std_logic := '0';
    signal jalr_misalign_addr   : word_t := (others => '0');
    signal ex_exc_combined      : exc_code_t := EXC_NONE;

    -- CSR signals (from execute)
    signal csr_rdata       : word_t := (others => '0');
    signal csr_rdata_reg   : word_t := (others => '0');
    signal csr_we_from_ex  : std_logic := '0';
    signal csr_wdata_from_ex : word_t := (others => '0');

    ---------------------------------------------------------------------------
    -- Memory stage outputs
    ---------------------------------------------------------------------------
    signal mem_alu_result : word_t := (others => '0');
    signal mem_mem_data   : word_t := (others => '0');
    signal mem_rd         : reg_addr_t := (others => '0');
    signal mem_exc        : exc_code_t := EXC_NONE;

    ---------------------------------------------------------------------------
    -- Register file signals
    ---------------------------------------------------------------------------
    signal rf_rs1_data : word_t := (others => '0');
    signal rf_rs2_data : word_t := (others => '0');
    signal rf_wr_en    : std_logic := '0';
    signal rf_wr_en_gated : std_logic := '0';
    signal rf_wr_addr  : reg_addr_t := (others => '0');
    signal rf_wr_data  : word_t := (others => '0');
    signal rf_rd_addr_a : reg_addr_t := (others => '0');
    signal rf_rd_addr_b : reg_addr_t := (others => '0');
    signal rf_rd_en    : std_logic := '0';

    -- WB→ID bypass signals
    signal rf_rs1_final : word_t := (others => '0');
    signal rf_rs2_final : word_t := (others => '0');
    signal wb_en_d1     : std_logic := '0';
    signal wb_addr_d1   : reg_addr_t := (others => '0');
    signal wb_data_d1   : word_t := (others => '0');

    ---------------------------------------------------------------------------
    -- Pipeline control
    ---------------------------------------------------------------------------
    signal flush          : std_logic := '0';
    signal id_ex_flush    : std_logic := '0';
    signal ex_mem_flush      : std_logic := '0';  -- flushes ex_mem reg (includes bubble)
    signal ex_mem_flush_hard : std_logic := '0';  -- traps/mret/debug only (no bubble)
    signal pc_src         : std_logic := '0';
    signal pc_target      : word_t := (others => '0');
    signal pipeline_stall : std_logic;  -- back-end stall (halt, wfi)
    signal front_stall    : std_logic;  -- front-end stall (includes hazard)
    signal hazard_stall   : std_logic := '0';
    signal csr_hazard     : std_logic := '0';
    signal id_ex_consumed : std_logic := '0';  -- id_ex result already in ex_mem

    -- JAL-in-ID early redirect
    signal jal_in_id    : std_logic := '0';
    signal pc_target_id : word_t := (others => '0');

    -- Halt mechanism
    signal halted_reg  : std_logic := '0';
    signal halt_delay  : std_logic_vector(2 downto 0) := "000";
    signal sim_halt    : std_logic := '0';

    -- Trap control
    signal trap_entry       : std_logic := '0';
    signal trap_pending     : std_logic := '0';
    signal trap_pc          : word_t := (others => '0');
    signal trap_cause       : exc_code_t := EXC_NONE;
    signal trap_value       : word_t := (others => '0');
    signal trap_is_interrupt: std_logic;
    signal trap_vec_out     : word_t := (others => '0');
    signal trap_vec_target_r : word_t := (others => '0');  -- pre-registered vectored trap target

    -- MRET control
    signal mret_exec    : std_logic := '0';
    signal mret_pending : std_logic := '0';
    signal mret_pc      : word_t := (others => '0');

    -- WFI control
    signal wfi_active : std_logic := '0';
    signal wfi_stall  : std_logic := '0';

    -- Interrupt signals
    signal interrupt_pending : std_logic := '0';
    signal interrupt_cause   : exc_code_t := EXC_NONE;
    signal mstatus_mie       : std_logic := '0';

    -- Vectored mtvec mode
    signal mtvec_mode        : std_logic := '0';
    signal clic_mode_sig     : std_logic := '0';

    -- Pipeline fill counter
    signal reset_count    : unsigned(2 downto 0) := "101";
    signal pipeline_valid : std_logic := '0';

    -- Per-stage validity (prevents interrupts from firing on pipeline bubbles)
    signal if_id_valid  : std_logic := '0';
    signal id_ex_valid  : std_logic := '0';
    signal ex_mem_valid : std_logic := '0';
    signal mem_wb_valid : std_logic := '0';

    -- Instruction commit
    signal instr_commit : std_logic := '0';

    -- Instruction bus error → fetch exception
    signal if_exc : exc_code_t := EXC_NONE;

    -- PMP signals
    signal pmp_regions      : pmp_region_array_t(0 to 15) := (others => PMP_REGION_ZERO);
    signal pmp_i_fault      : std_logic := '0';
    signal pmp_d_fault      : std_logic := '0';
    signal pmp_d_access     : pmp_access_t := PMP_ACC_READ;
    signal dbus_error_combined : std_logic := '0';

    -- Prefetch buffer signals
    signal fetch_ibus_addr  : word_t := (others => '0');  -- from fetch stage
    signal fetch_ibus_rdata : std_logic_vector(31 downto 0) := (others => '0');  -- to fetch stage
    signal prefetch_valid   : std_logic := '0';
    signal prefetch_stall_s : std_logic := '0';
    signal fetch_data_valid : std_logic := '0';

    ---------------------------------------------------------------------------
    -- Debug signals (G_DEBUG)
    ---------------------------------------------------------------------------
    signal debug_state      : debug_state_t := DBG_RUNNING;
    signal debug_halt       : std_logic := '0';
    signal debug_flush      : std_logic := '0';
    signal debug_mode_r     : std_logic := '0';
    signal debug_entry      : std_logic := '0';
    signal debug_entry_pc   : word_t := (others => '0');
    signal debug_entry_cause: std_logic_vector(2 downto 0) := "000";
    signal debug_pc_redirect: std_logic := '0';
    signal dpc_out_sig      : word_t := (others => '0');

    -- DM <-> hart
    signal dm_halt_req     : std_logic := '0';
    signal dm_resume_req   : std_logic := '0';
    signal dm_hart_halted  : std_logic := '0';
    signal dm_hart_running : std_logic := '1';
    signal dm_hart_resumeack : std_logic := '0';
    signal dm_hart_havereset : std_logic := '0';
    signal dm_ack_havereset  : std_logic := '0';
    signal dm_ndm_reset    : std_logic := '0';

    -- DM GPR debug port
    signal dm_gpr_addr     : reg_addr_t := (others => '0');
    signal dm_gpr_wdata    : word_t := (others => '0');
    signal dm_gpr_we       : std_logic := '0';
    signal dm_gpr_rdata    : word_t := (others => '0');

    -- DM CSR debug port
    signal dm_csr_addr     : csr_addr_t := (others => '0');
    signal dm_csr_wdata    : word_t := (others => '0');
    signal dm_csr_we       : std_logic := '0';
    signal dm_csr_rdata    : word_t := (others => '0');

    -- DMI bus (DTM <-> DM)
    signal dmi_req_valid   : std_logic := '0';
    signal dmi_req_addr    : std_logic_vector(6 downto 0) := (others => '0');
    signal dmi_req_data    : word_t := (others => '0');
    signal dmi_req_op      : std_logic_vector(1 downto 0) := (others => '0');
    signal dmi_req_ready   : std_logic := '0';
    signal dmi_resp_valid  : std_logic := '0';
    signal dmi_resp_data   : word_t := (others => '0');
    signal dmi_resp_op     : std_logic_vector(1 downto 0) := (others => '0');
    signal dmi_resp_ready  : std_logic := '0';

    -- CSR debug signals
    signal ebreak_to_debug : std_logic := '0';
    signal dcsr_step       : std_logic := '0';
    signal dbg_csr_illegal : std_logic := '0';

    -- Trigger signals
    signal trig_hit        : std_logic := '0';
    signal trig_action_dbg : std_logic := '0';
    signal tselect_we      : std_logic := '0';
    signal tselect_wd      : word_t := (others => '0');
    signal tselect_rd      : word_t := (others => '0');
    signal tdata1_we       : std_logic := '0';
    signal tdata1_wd       : word_t := (others => '0');
    signal tdata1_rd       : word_t := (others => '0');
    signal tdata2_we       : std_logic := '0';
    signal tdata2_wd       : word_t := (others => '0');
    signal tdata2_rd       : word_t := (others => '0');
    signal tdata3_rd       : word_t := (others => '0');

    -- Regfile write mux signals
    signal rf_wr_addr_mux : reg_addr_t := (others => '0');
    signal rf_wr_data_mux : word_t := (others => '0');

    ---------------------------------------------------------------------------
    -- CLIC sideband signals (G_CLIC)
    ---------------------------------------------------------------------------
    signal csr_mil_out_s    : clic_level_t := (others => '0');
    signal csr_thresh_out_s : clic_level_t := (others => '0');
    signal csr_mtvt_out     : word_t := (others => '0');
    signal csr_shv_vec_addr : word_t := (others => '0');
    signal csr_shv_active   : std_logic := '0';

    ---------------------------------------------------------------------------
    -- AXI4-Lite master bridge signals
    ---------------------------------------------------------------------------
    -- Instruction bus internal (between fetch/prefetch and axil_master)
    signal ibus_addr_internal  : word_t := (others => '0');
    signal ibus_rdata_internal : std_logic_vector(31 downto 0) := (others => '0');
    signal ibus_stall_s        : std_logic := '0';
    signal ibus_error_s        : std_logic := '0';
    signal ibus_discard        : std_logic := '0';  -- discard stale ibus response after redirect

    -- Data bus internal (between memory stage and axil_master)
    signal dbus_rdata_s        : word_t := (others => '0');
    signal dbus_stall_s        : std_logic := '0';
    signal dbus_error_s        : std_logic := '0';

    -- SHV vector fetch FSM
    type shv_state_t is (SHV_IDLE, SHV_FETCH, SHV_DONE);
    signal shv_state        : shv_state_t := SHV_IDLE;
    signal shv_target       : word_t := (others => '0');
    signal shv_stall        : std_logic := '0';
    signal shv_pc_redirect  : std_logic := '0';

    -- Internal dbus signals (pre-mux for SHV)
    signal dbus_addr_i      : word_t := (others => '0');
    signal dbus_wdata_i     : word_t := (others => '0');
    signal dbus_we_i        : std_logic := '0';
    signal dbus_be_i        : std_logic_vector(3 downto 0) := (others => '0');
    signal dbus_re_i        : std_logic := '0';

    -- dbus read data (from axil_master, includes CLIC via bus decode)
    signal dbus_rdata_mux   : word_t := (others => '0');

    -- SHV mux signals for dbus axil_master input
    signal dbus_addr_mux  : word_t := (others => '0');
    signal dbus_wdata_mux : word_t := (others => '0');
    signal dbus_we_mux    : std_logic := '0';
    signal dbus_be_mux    : std_logic_vector(3 downto 0) := (others => '0');
    signal dbus_re_mux    : std_logic := '0';

    -- Debug halt drain counter
    signal debug_drain_cnt : unsigned(2 downto 0) := "000";

    -- Single-step tracking
    signal step_armed      : std_logic := '0';

    -- havereset tracking
    signal havereset_r     : std_logic := '0';

    ---------------------------------------------------------------------------
    -- FPU signals (G_FPU)
    ---------------------------------------------------------------------------
    -- Decoder FP outputs
    signal is_fpu_d       : std_logic := '0';
    signal fpu_op_d       : fpu_op_t := FPU_NOP;
    signal fp_reg_write_d : std_logic := '0';
    signal fp_src2_d      : std_logic := '0';

    -- FP register file signals
    signal fp_rs1_data    : word_t := (others => '0');
    signal fp_rs2_data    : word_t := (others => '0');
    signal fp_rs3_data    : word_t := (others => '0');
    signal fp_rd_en       : std_logic := '0';  -- separate from GPR rd_en
    signal fp_rd_addr_a   : reg_addr_t := (others => '0');
    signal fp_rd_addr_b   : reg_addr_t := (others => '0');
    signal fp_rd_addr_c   : reg_addr_t := (others => '0');
    signal fp_wr_en       : std_logic := '0';
    signal fp_wr_addr     : reg_addr_t := (others => '0');
    signal fp_wr_data     : word_t := (others => '0');

    -- FPU unit signals
    signal fpu_start      : std_logic := '0';
    signal fpu_a_in       : word_t := (others => '0');  -- FPU input a mux
    signal fpu_result     : word_t := (others => '0');
    signal fpu_flags      : std_logic_vector(4 downto 0) := "00000";
    signal fpu_busy       : std_logic := '0';
    signal fpu_stall      : std_logic := '0';
    signal fpu_is_fpu     : std_logic := '0';
    signal effective_rm   : std_logic_vector(2 downto 0) := "000";

    -- CSR FPU interface
    signal fs_off         : std_logic := '0';
    signal frm_csr        : std_logic_vector(2 downto 0) := "000";
    signal fp_flags_we    : std_logic := '0';
    signal fp_flags_in    : std_logic_vector(4 downto 0) := "00000";
    signal fp_dirty       : std_logic := '0';

    -- FP result through pipeline
    signal fp_result_ex   : word_t := (others => '0');
    signal store_data_mux : word_t := (others => '0');

    -- Writeback FP outputs
    signal fp_rf_wr_en    : std_logic := '0';
    signal fp_rf_wr_addr  : reg_addr_t := (others => '0');
    signal fp_rf_wr_data  : word_t := (others => '0');

    ---------------------------------------------------------------------------
    -- AMO signals (G_ATOMICS)
    ---------------------------------------------------------------------------
    type amo_state_t is (AMO_IDLE, AMO_WRITE_ISSUE, AMO_WRITE_WAIT);
    signal amo_state      : amo_state_t := AMO_IDLE;

    -- Reservation register (LR/SC)
    signal lr_valid        : std_logic := '0';
    signal lr_addr         : word_t := (others => '0');

    -- AMO bus signals (from AMO FSM, muxed onto dbus)
    signal amo_addr        : word_t := (others => '0');
    signal amo_wdata       : word_t := (others => '0');
    signal amo_we          : std_logic := '0';
    signal amo_be          : std_logic_vector(3 downto 0) := "0000";
    signal amo_re          : std_logic := '0';
    signal amo_bus_active  : std_logic := '0';

    -- AMO result / active tracking
    signal amo_result_r    : word_t := (others => '0');
    signal amo_active_r    : std_logic := '0';
    signal amo_stall       : std_logic := '0';

    -- AMO compute
    signal amo_wr_data     : word_t := (others => '0');
    signal amo_mem_val     : word_t := (others => '0');  -- captured dbus_rdata_s
    signal amo_rs2_val     : word_t := (others => '0');  -- captured rs2

    -- WB override for AMO
    signal rf_wr_data_final : word_t := (others => '0');

begin

    ---------------------------------------------------------------------------
    -- Pipeline stall
    ---------------------------------------------------------------------------
    wfi_stall <= wfi_active and not interrupt_pending;
    pipeline_stall <= halted_reg or wfi_stall or dbus_stall_s or mul_stall or div_stall or debug_halt or shv_stall or fpu_stall or amo_stall;

    -- dbus read data comes from axil_master (bus_decode routes to CLIC/CLINT/SRAM externally)
    dbus_rdata_mux <= dbus_rdata_s;

    -- CSR hazard: EX has CSR op, ID has CSR op on same address
    csr_hazard <= '1' when (id_ex.csr_op /= "000" and csr_op_d /= "000"
                            and id_ex.csr_addr = csr_addr_d) else '0';
    front_stall <= pipeline_stall or hazard_stall or csr_hazard or fetch_stall_out or prefetch_stall_s;
    dbus_re_i <= ex_mem.mem_read and not pmp_d_fault;

    -- PMP D-side: combine with bus error (suppresses store, generates access fault)
    dbus_error_combined <= dbus_error_s or pmp_d_fault;

    -- PMP D-side access type
    pmp_d_access <= PMP_ACC_WRITE when ex_mem.mem_write = '1' else PMP_ACC_READ;

    -- Instruction commit: WB retires without exception
    -- Interrupts still commit (instruction completed, mepc=PC+4)
    instr_commit <= pipeline_valid and not pipeline_stall
                    when mem_wb.exc = EXC_NONE else '0';

    ---------------------------------------------------------------------------
    -- Fetch Stage
    ---------------------------------------------------------------------------
    fetch_inst : entity work.quartz_fetch
        generic map (
            G_RESET_PC => G_RESET_PC,
            G_RVC      => G_RVC
        )
        port map (
            clk           => clk,
            rst           => rst,
            stall         => front_stall,
            flush         => flush,
            pc_src        => pc_src,
            pc_target     => pc_target,
            ibus_addr     => fetch_ibus_addr,
            ibus_rdata    => fetch_ibus_rdata,  -- from prefetch or axil_master
            data_valid    => fetch_data_valid,
            pc_out        => fetch_pc,
            instr_out     => fetch_instr,
            is_compressed => fetch_is_compressed,
            fetch_stall   => fetch_stall_out
        );

    ---------------------------------------------------------------------------
    -- Prefetch Buffer (optional)
    ---------------------------------------------------------------------------
    gen_prefetch : if G_PREFETCH generate
        prefetch_inst : entity work.quartz_prefetch
            port map (
                clk            => clk,
                rst            => rst,
                stall          => front_stall,
                flush          => flush,
                fetch_pc       => fetch_ibus_addr,
                ibus_addr      => ibus_addr_internal,
                ibus_rdata     => ibus_rdata_internal,
                ibus_stall     => ibus_stall_s,
                prefetch_rdata => fetch_ibus_rdata,
                prefetch_valid => prefetch_valid,
                prefetch_stall => prefetch_stall_s
            );
        fetch_data_valid <= not prefetch_stall_s;
        ibus_discard <= '0';  -- prefetch handles stale responses internally
    end generate;
    gen_no_prefetch : if not G_PREFETCH generate
        ibus_addr_internal <= fetch_ibus_addr;
        fetch_ibus_rdata   <= ibus_rdata_internal;
        prefetch_valid     <= '0';

        -- Track when a redirect (flush) happens during an in-flight ibus
        -- transaction.  The stale response must be discarded; keep stalling
        -- until a fresh fetch for the correct PC completes.
        process(clk)
        begin
            if rising_edge(clk) then
                if rst = '1' then
                    ibus_discard <= '0';
                elsif flush = '1' and ibus_stall_s = '1' then
                    ibus_discard <= '1';
                elsif ibus_stall_s = '0' then
                    ibus_discard <= '0';
                end if;
            end if;
        end process;

        prefetch_stall_s <= ibus_stall_s or ibus_discard;
        fetch_data_valid <= not (ibus_stall_s or ibus_discard);
    end generate;

    ---------------------------------------------------------------------------
    -- Register file address extraction (from IF stage for sync read)
    -- During front_stall: read if_id's registers to keep rf_rs1/rs2_data
    -- fresh. WB writes update the regfile array during stalls, but the
    -- output register freezes when rd_en='0'. Using if_id addresses + rd_en='1'
    -- ensures write-first bypass produces correct values for the instruction
    -- that enters id_ex when the stall releases.
    ---------------------------------------------------------------------------
    rf_rd_addr_a <= dm_gpr_addr when (debug_halt = '1' and G_DEBUG)
                    else dbg_gpr_addr when halted_reg = '1'
                    else unsigned(if_id.instr(19 downto 15)) when front_stall = '1'
                    else unsigned(fetch_instr(19 downto 15));
    rf_rd_addr_b <= unsigned(if_id.instr(24 downto 20)) when front_stall = '1'
                    else unsigned(fetch_instr(24 downto 20));
    rf_rd_en <= '1';

    ---------------------------------------------------------------------------
    -- Exception combining (fetch + decode)
    ---------------------------------------------------------------------------
    process(if_id.exc, illegal_instr, ecall_d, ebreak_d,
            ebreak_to_debug, dbg_csr_illegal)
    begin
        if if_id.exc /= EXC_NONE then
            id_exc_in <= if_id.exc;
        elsif illegal_instr = '1' or dbg_csr_illegal = '1' then
            id_exc_in <= EXC_ILLEGAL_INSTR;
        elsif ebreak_d = '1' and ebreak_to_debug = '0' then
            -- ebreak: normal breakpoint exception (not debug mode redirect)
            id_exc_in <= EXC_BREAKPOINT;
        elsif ecall_d = '1' then
            id_exc_in <= EXC_ECALL_MMODE;
        else
            id_exc_in <= EXC_NONE;
        end if;
    end process;

    -- Fetch exception: instruction bus error or PMP I-side fault
    if_exc <= EXC_INST_ACCESS_FAULT when (ibus_error = '1' or ibus_error_s = '1' or pmp_i_fault = '1') else EXC_NONE;

    ---------------------------------------------------------------------------
    -- IF/ID Pipeline Register
    ---------------------------------------------------------------------------
    if_id_in <= (pc => fetch_pc, instr => fetch_instr, exc => if_exc,
                  is_compressed => fetch_is_compressed);

    if_id_reg_inst : entity work.quartz_if_id_reg
        port map (
            clk   => clk,
            rst   => rst,
            stall => front_stall,
            flush => flush,
            d     => if_id_in,
            q     => if_id
        );

    ---------------------------------------------------------------------------
    -- Immediate Generator
    ---------------------------------------------------------------------------
    immgen_inst : entity work.quartz_immgen
        port map (
            instr => if_id.instr,
            imm   => imm
        );

    ---------------------------------------------------------------------------
    -- Instruction Decoder
    ---------------------------------------------------------------------------
    decode_inst : entity work.quartz_decode
        generic map (
            G_FPU     => G_FPU,
            G_ATOMICS => G_ATOMICS
        )
        port map (
            instr         => if_id.instr,
            fs_off        => fs_off,
            opcode        => opcode_d,
            rd            => rd_d,
            rs1           => rs1_d,
            rs2           => rs2_d,
            funct3        => funct3_d,
            funct7        => funct7_d,
            reg_write     => reg_write_d,
            alu_op        => decode_alu_op,
            is_mul        => is_mul_d,
            is_div        => is_div_d,
            mem_read      => mem_read_d,
            mem_write     => mem_write_d,
            mem_sign_ext  => mem_sign_ext_d,
            branch        => branch_d,
            jump          => jump_d,
            is_jalr       => is_jalr_d,
            csr_op        => csr_op_d,
            csr_addr      => csr_addr_d,
            csr_imm       => csr_imm_d,
            illegal_instr => illegal_instr,
            ecall         => ecall_d,
            ebreak        => ebreak_d,
            mret          => mret_d,
            wfi           => wfi_d,
            fence         => fence_d,
            amo_op        => amo_op_d,
            is_fpu        => is_fpu_d,
            fpu_op        => fpu_op_d,
            fp_reg_write  => fp_reg_write_d,
            fp_src2       => fp_src2_d
        );

    -- ALU source: 1 for I-type/S-type/U-type (use imm), 0 for R-type (use rs2)
    process(if_id.instr)
    begin
        case if_id.instr(6 downto 0) is
            when OP_OP_IMM | OP_LOAD | OP_STORE | OP_JALR | OP_LUI | OP_AUIPC
                 | OP_LOAD_FP | OP_STORE_FP | OP_AMO =>
                alu_src <= '1';
            when others =>
                alu_src <= '0';
        end case;
    end process;

    ---------------------------------------------------------------------------
    -- Hazard Detection Unit
    ---------------------------------------------------------------------------
    hazard_inst : entity work.quartz_hazard
        generic map (G_FPU => G_FPU)
        port map (
            id_rs1       => rs1_d,
            id_rs2       => rs2_d,
            ex_rd        => id_ex.rd,
            ex_reg_write => id_ex.reg_write,
            ex_mem_read  => id_ex.mem_read,
            -- FP hazard ports
            id_fp_rs1      => unsigned(if_id.instr(19 downto 15)),
            id_fp_rs2      => unsigned(if_id.instr(24 downto 20)),
            id_fp_rs3      => unsigned(if_id.instr(31 downto 27)),
            id_uses_fp_rs1 => is_fpu_d,
            id_uses_fp_rs2 => is_fpu_d,
            id_uses_fp_rs3 => is_fpu_d,  -- FMA uses rs3; must stall for RAW
            ex_fp_reg_write  => id_ex.fp_reg_write,
            mem_fp_reg_write => ex_mem.fp_reg_write,
            mem_rd           => ex_mem.rd,
            wb_fp_reg_write  => mem_wb.fp_reg_write,
            wb_rd            => mem_wb.rd,
            ex_is_fpu_busy   => fpu_busy,
            id_is_fpu        => is_fpu_d,
            stall        => hazard_stall
        );

    ---------------------------------------------------------------------------
    -- JAL-in-ID: early redirect (1-cycle penalty vs 2)
    -- Suppress during stall (IF/ID frozen) and during higher-priority redirects
    ---------------------------------------------------------------------------
    jal_id_misalign <= pc_target_id(1) when not G_RVC else '0';
    jal_in_id <= jump_d and not is_jalr_d and not front_stall
                 and not jal_id_misalign;
    pc_target_id <= std_logic_vector(unsigned(if_id.pc) + unsigned(imm));

    ---------------------------------------------------------------------------
    -- Register File
    ---------------------------------------------------------------------------
    -- Gate writes during trap/mret/halt
    -- Exceptions suppress WB write (faulting instr should not commit)
    -- Interrupts allow WB write (instruction already completed)
    -- DM GPR writes steal the write port during debug halt
    rf_wr_en_gated <= dm_gpr_we when (debug_halt = '1' and G_DEBUG)
                      else rf_wr_en
                      and not (trap_entry and not trap_is_interrupt)
                      and not halted_reg;

    -- AMO WB override: AMO result replaces normal WB data
    rf_wr_data_final <= amo_result_r when amo_active_r = '1' else rf_wr_data;

    -- Regfile write mux: DM steals write port during debug halt
    rf_wr_addr_mux <= dm_gpr_addr when (debug_halt = '1' and G_DEBUG) else rf_wr_addr;
    rf_wr_data_mux <= dm_gpr_wdata when (debug_halt = '1' and G_DEBUG) else rf_wr_data_final;

    regfile_inst : entity work.quartz_regfile
        port map (
            clk       => clk,
            rd_en     => rf_rd_en,
            rd_addr_a => rf_rd_addr_a,
            rd_data_a => rf_rs1_data,
            rd_addr_b => rf_rd_addr_b,
            rd_data_b => rf_rs2_data,
            wr_en     => rf_wr_en_gated,
            wr_addr   => rf_wr_addr_mux,
            wr_data   => rf_wr_data_mux
        );

    -- Registered WB bypass: capture previous-cycle WB write
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                wb_en_d1 <= '0';
            elsif pipeline_stall = '0' then
                wb_en_d1   <= rf_wr_en_gated;
                wb_addr_d1 <= rf_wr_addr;
                wb_data_d1 <= rf_wr_data_final;
            end if;
        end if;
    end process;

    -- WB->ID bypass (x0 bypass now handled internally by regfile)
    -- Priority: current WB > previous WB (d1) > regfile data
    rf_rs1_final <= rf_wr_data_final when (rf_wr_en_gated = '1' and rf_wr_addr /= 0 and rf_wr_addr = rs1_d)
        else wb_data_d1 when (wb_en_d1 = '1' and wb_addr_d1 /= 0 and wb_addr_d1 = rs1_d)
        else rf_rs1_data;
    rf_rs2_final <= rf_wr_data_final when (rf_wr_en_gated = '1' and rf_wr_addr /= 0 and rf_wr_addr = rs2_d)
        else wb_data_d1 when (wb_en_d1 = '1' and wb_addr_d1 /= 0 and wb_addr_d1 = rs2_d)
        else rf_rs2_data;

    ---------------------------------------------------------------------------
    -- ID/EX Pipeline Register
    ---------------------------------------------------------------------------
    id_ex_in <= (
        pc            => if_id.pc,
        rs1_val       => rf_rs1_final,
        rs2_val       => rf_rs2_final,
        imm           => imm,
        rd            => rd_d,
        rs1_addr      => rs1_d,
        rs2_addr      => rs2_d,
        alu_op        => decode_alu_op,
        is_mul        => is_mul_d,
        is_div        => is_div_d,
        funct3        => funct3_d,
        reg_write     => reg_write_d,
        alu_src       => alu_src,
        is_jalr       => is_jalr_d,
        branch        => branch_d,
        jump          => jump_d,
        mem_read      => mem_read_d,
        mem_write     => mem_write_d,
        mem_sign_ext  => mem_sign_ext_d,
        csr_op        => csr_op_d,
        csr_addr      => csr_addr_d,
        csr_imm       => csr_imm_d,
        mret          => mret_d,
        wfi           => wfi_d,
        fence         => fence_d,
        exc           => id_exc_in,
        is_compressed => if_id.is_compressed,
        amo_op        => amo_op_d,
        is_fpu        => is_fpu_d,
        fpu_op        => fpu_op_d,
        fp_rs1_val    => fp_rs1_data,
        fp_rs2_val    => fp_rs2_data,
        fp_rs3_val    => fp_rs3_data,
        fp_reg_write  => fp_reg_write_d,
        fp_src2       => fp_src2_d,
        fp_rm         => funct3_d
    );

    id_ex_reg_inst : entity work.quartz_id_ex_reg
        port map (
            clk   => clk,
            rst   => rst,
            stall => front_stall,
            flush => id_ex_flush,
            d     => id_ex_in,
            q     => id_ex
        );

    ---------------------------------------------------------------------------
    -- Execute Stage
    ---------------------------------------------------------------------------
    execute_inst : entity work.quartz_execute
        generic map (G_RVC => G_RVC)
        port map (
            pc_in         => id_ex.pc,
            rs1_val       => id_ex.rs1_val,
            rs2_val       => id_ex.rs2_val,
            imm           => id_ex.imm,
            alu_op        => id_ex.alu_op,
            rs1_addr      => id_ex.rs1_addr,
            rs2_addr      => id_ex.rs2_addr,
            alu_src       => id_ex.alu_src,
            is_compressed => id_ex.is_compressed,
            ex_mem_reg_write  => ex_mem.reg_write,
            ex_mem_rd         => ex_mem.rd,
            ex_mem_alu_result => ex_mem.alu_result,
            mem_wb_reg_write  => mem_wb.reg_write,
            mem_wb_rd         => mem_wb.rd,
            mem_wb_alu_result => rf_wr_data_final,
            branch_op  => id_ex.funct3,
            is_jalr    => id_ex.is_jalr,
            csr_op     => id_ex.csr_op,
            csr_addr   => id_ex.csr_addr,
            csr_imm    => id_ex.csr_imm,
            csr_rdata_in  => csr_rdata_reg,
            csr_we_out    => csr_we_from_ex,
            csr_wdata_out => csr_wdata_from_ex,
            alu_result => alu_result,
            pc_branch  => pc_branch,
            branch_taken => branch_taken,
            jalr_misalign => jalr_misalign,
            branch_misalign => branch_misalign,
            rs1_fwd_out => rs1_forwarded,
            rs2_fwd_out => rs2_forwarded
        );

    ---------------------------------------------------------------------------
    -- Multiply Unit
    ---------------------------------------------------------------------------
    mul_is_mul <= id_ex.is_mul;
    -- Gate by non-mul stall sources to avoid combinational loop
    -- (pipeline_stall includes mul_stall, so we exclude it)
    mul_start <= mul_is_mul and not halted_reg and not wfi_stall and not dbus_stall_s;
    mul_op <= id_ex.funct3(1 downto 0);

    mul_inst : entity work.quartz_mul
        port map (
            clk    => clk,
            rst    => rst,
            start  => mul_start,
            op     => mul_op,
            a      => rs1_forwarded,
            b      => rs2_forwarded,
            result => mul_result,
            busy   => mul_stall
        );

    ---------------------------------------------------------------------------
    -- Division Unit
    ---------------------------------------------------------------------------
    div_is_div <= id_ex.is_div;
    -- Gate by non-div stall sources to avoid combinational loop
    -- (pipeline_stall includes div_stall, so we exclude it;
    --  mul_stall excluded too — MUL/DIV are mutually exclusive in EX)
    div_start <= div_is_div and not halted_reg and not wfi_stall
                 and not dbus_stall_s;
    div_op <= id_ex.funct3(1 downto 0);

    div_inst : entity work.quartz_div
        port map (
            clk     => clk,
            rst     => rst,
            start   => div_start,
            op      => div_op,
            a       => rs1_forwarded,
            b       => rs2_forwarded,
            consume => not pipeline_stall,
            result  => div_result,
            busy    => div_stall
        );

    -- Result mux: MUL, DIV, FPU (GPR-targeting ops), or ALU result into EX/MEM
    -- FPU results that go to GPR: FEQ/FLT/FLE, FCLASS, FCVT.W.S, FCVT.WU.S, FMV.X.W
    -- Two-level mux: first consolidate multicycle results (selects are registered,
    -- so this mux is fast), then 2-input mux with ALU as default fast path.
    fpu_is_fpu <= id_ex.is_fpu;
    multicycle_sel <= mul_is_mul or div_is_div
                      or (fpu_is_fpu and id_ex.reg_write);
    multicycle_result <= mul_result when mul_is_mul = '1'
                         else div_result when div_is_div = '1'
                         else fpu_result;
    alu_result_final <= multicycle_result when multicycle_sel = '1'
                        else alu_result;

    -- FP result for FP regfile (compute ops that write to FPR)
    -- FMV.W.X bypasses FPU: route GPR value directly
    fp_result_ex <= rs1_forwarded when (id_ex.fpu_op = FPU_MV_W_X and id_ex.is_fpu = '1')
                    else fpu_result when (fpu_is_fpu = '1' and id_ex.fp_reg_write = '1')
                    else (others => '0');

    -- FSW store data mux: FP rs2 value for FSW, GPR rs2 for normal stores
    store_data_mux <= id_ex.fp_rs2_val when id_ex.fp_src2 = '1' else rs2_forwarded;

    -- Branch/JAL misalign: only for taken branches or unconditional JAL
    branch_misalign_exc <= branch_misalign
        and ((id_ex.branch and branch_taken)
             or (id_ex.jump and not id_ex.is_jalr));

    -- Combine EX exception: JALR/branch misalign, SC misalign overrides
    ex_exc_combined <= EXC_INST_MISALIGN
        when (jalr_misalign = '1' or branch_misalign_exc = '1')
             and id_ex.exc = EXC_NONE
        else EXC_STORE_MISALIGN
        when (id_ex.amo_op = AMO_SC and alu_result(1 downto 0) /= "00"
              and id_ex.exc = EXC_NONE)
        else id_ex.exc;

    -- Latch JALR misalign address at detection time (saves 64 pipeline FFs)
    -- Safe: pipeline flushes on JALR misalign, so no second JALR can overwrite before WB
    process(clk)
    begin
        if rising_edge(clk) then
            if jalr_misalign = '1' or branch_misalign_exc = '1' then
                jalr_misalign_addr <= pc_branch;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- EX/MEM Pipeline Register
    ---------------------------------------------------------------------------
    ex_mem_in <= (
        pc            => id_ex.pc,
        alu_result    => alu_result_final,
        rs2_val       => store_data_mux,
        rd            => id_ex.rd,
        reg_write     => id_ex.reg_write,
        mem_read      => id_ex.mem_read,
        mem_write     => id_ex.mem_write,
        mem_size      => id_ex.funct3,
        mem_sign_ext  => id_ex.mem_sign_ext,
        exc           => ex_exc_combined,
        is_compressed => id_ex.is_compressed,
        amo_op        => id_ex.amo_op,
        fp_reg_write  => id_ex.fp_reg_write,
        fp_result     => fp_result_ex
    );

    ex_mem_reg_inst : entity work.quartz_ex_mem_reg
        port map (
            clk   => clk,
            rst   => rst,
            stall => pipeline_stall,
            flush => ex_mem_flush,
            d     => ex_mem_in,
            q     => ex_mem
        );

    ---------------------------------------------------------------------------
    -- Memory Stage
    ---------------------------------------------------------------------------
    memory_inst : entity work.quartz_memory
        port map (
            alu_result_in   => ex_mem.alu_result,
            rs2_val_in      => ex_mem.rs2_val,
            rd_in           => ex_mem.rd,
            mem_read        => ex_mem.mem_read,
            mem_write       => ex_mem.mem_write,
            mem_size        => ex_mem.mem_size,
            mem_sign_ext    => ex_mem.mem_sign_ext,
            exc_in          => ex_mem.exc,
            dbus_addr       => dbus_addr_i,
            dbus_wdata      => dbus_wdata_i,
            dbus_we         => dbus_we_i,
            dbus_be         => dbus_be_i,
            dbus_rdata      => dbus_rdata_mux,
            dbus_error      => dbus_error_combined,
            alu_result_out  => mem_alu_result,
            mem_data_out    => mem_mem_data,
            rd_out          => mem_rd,
            exc_out         => mem_exc
        );

    ---------------------------------------------------------------------------
    -- MEM/WB Pipeline Register
    ---------------------------------------------------------------------------
    mem_wb_in <= (
        pc            => ex_mem.pc,
        alu_result    => mem_alu_result,
        mem_data      => mem_mem_data,
        rd            => mem_rd,
        reg_write     => ex_mem.reg_write,
        mem_read      => ex_mem.mem_read,
        exc           => mem_exc,
        is_compressed => ex_mem.is_compressed,
        fp_reg_write  => ex_mem.fp_reg_write,
        fp_result     => ex_mem.fp_result
    );

    mem_wb_reg_inst : entity work.quartz_mem_wb_reg
        port map (
            clk   => clk,
            rst   => rst,
            stall => pipeline_stall,
            flush => ex_mem_flush_hard,
            d     => mem_wb_in,
            q     => mem_wb
        );

    ---------------------------------------------------------------------------
    -- Writeback Stage
    ---------------------------------------------------------------------------
    writeback_inst : entity work.quartz_writeback
        generic map (G_FPU => G_FPU)
        port map (
            alu_result_in   => mem_wb.alu_result,
            mem_data_in     => mem_wb.mem_data,
            rd_in           => mem_wb.rd,
            mem_to_reg      => mem_wb.mem_read,
            reg_write_in    => mem_wb.reg_write,
            reg_write       => rf_wr_en,
            reg_addr        => rf_wr_addr,
            reg_data        => rf_wr_data,
            -- FP writeback
            fp_reg_write_in => mem_wb.fp_reg_write,
            fp_result_in    => mem_wb.fp_result,
            fp_reg_write    => fp_rf_wr_en,
            fp_reg_addr     => fp_rf_wr_addr,
            fp_reg_data     => fp_rf_wr_data
        );

    ---------------------------------------------------------------------------
    -- CSR Module
    ---------------------------------------------------------------------------
    csr_inst : entity work.quartz_csr
        generic map (
            G_PMP_ENTRIES => G_PMP_ENTRIES,
            G_DEBUG       => G_DEBUG,
            G_TRIGGERS    => G_TRIGGERS,
            G_RVC         => G_RVC,
            G_CLIC        => G_CLIC,
            G_FPU         => G_FPU,
            G_ATOMICS     => G_ATOMICS
        )
        port map (
            clk       => clk,
            rst       => rst,
            csr_rd_addr => csr_addr_d,
            csr_wr_addr => id_ex.csr_addr,
            csr_we    => csr_we_from_ex and not pipeline_stall
                                          and not id_ex_consumed,
            csr_wdata => csr_wdata_from_ex,
            csr_rdata => csr_rdata,
            sim_halt  => sim_halt,
            trap_entry      => trap_entry,
            trap_pc         => trap_pc,
            trap_cause      => trap_cause,
            trap_value      => trap_value,
            trap_is_interrupt => trap_is_interrupt,
            mret_exec => mret_exec,
            mret_pc   => mret_pc,
            commit    => instr_commit,
            mtip_in   => mtip_in,
            meip_in   => meip_in,
            msip_in   => msip_in,
            interrupt_pending => interrupt_pending,
            interrupt_cause   => interrupt_cause,
            trap_vec  => trap_vec_out,
            mstatus_mie => mstatus_mie,
            mtvec_mode => mtvec_mode,
            clic_mode_out => clic_mode_sig,
            pmp_regions => pmp_regions,
            -- Debug ports
            debug_mode      => debug_mode_r,
            debug_entry     => debug_entry,
            debug_entry_pc  => debug_entry_pc,
            debug_entry_cause => debug_entry_cause,
            dpc_out         => dpc_out_sig,
            ebreak_to_debug => ebreak_to_debug,
            dcsr_step_out   => dcsr_step,
            dbg_csr_addr    => dm_csr_addr,
            dbg_csr_wdata   => dm_csr_wdata,
            dbg_csr_we      => dm_csr_we,
            dbg_csr_rdata   => dm_csr_rdata,
            tselect_we      => tselect_we,
            tselect_wd      => tselect_wd,
            tselect_rd      => tselect_rd,
            tdata1_we       => tdata1_we,
            tdata1_wd       => tdata1_wd,
            tdata1_rd       => tdata1_rd,
            tdata2_we       => tdata2_we,
            tdata2_wd       => tdata2_wd,
            tdata2_rd       => tdata2_rd,
            tdata3_rd       => tdata3_rd,
            dbg_csr_illegal => dbg_csr_illegal,
            -- CLIC sideband interface (CLIC is external)
            clic_irq_valid  => clic_irq_valid_in,
            clic_irq_id     => clic_irq_id_in,
            clic_irq_level  => clic_irq_level_in,
            clic_irq_shv    => clic_irq_shv_in,
            mil_out         => csr_mil_out_s,
            thresh_out      => csr_thresh_out_s,
            mtvt_out        => csr_mtvt_out,
            shv_vec_addr    => csr_shv_vec_addr,
            shv_active      => csr_shv_active,
            -- FPU interface
            fp_flags_we     => fp_flags_we,
            fp_flags_in     => fp_flags_in,
            fs_off          => fs_off,
            frm_out         => frm_csr,
            fp_dirty        => fp_dirty
        );

    ---------------------------------------------------------------------------
    -- PMP Checker (dual-port: I-side + D-side)
    ---------------------------------------------------------------------------
    pmp_inst : entity work.quartz_pmp
        generic map (G_PMP_ENTRIES => G_PMP_ENTRIES)
        port map (
            pmp_regions => pmp_regions,
            i_addr      => fetch_ibus_addr,
            i_fault     => pmp_i_fault,
            d_addr      => ex_mem.alu_result,
            d_access    => pmp_d_access,
            d_re        => ex_mem.mem_read,
            d_we        => ex_mem.mem_write,
            d_fault     => pmp_d_fault
        );

    ---------------------------------------------------------------------------
    -- CSR read data register (ID→EX boundary, removes CSR MUX from EX path)
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or id_ex_flush = '1' then
                csr_rdata_reg <= (others => '0');
            elsif front_stall = '0' then
                csr_rdata_reg <= csr_rdata;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Pipeline fill counter (5 cycles after reset)
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                reset_count    <= "101";
                pipeline_valid <= '0';
            elsif reset_count /= "000" then
                reset_count    <= reset_count - 1;
                pipeline_valid <= '0';
            else
                pipeline_valid <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Per-stage validity tracking
    -- Prevents interrupts from firing on pipeline bubbles (flushed stages
    -- have pc=0, which would corrupt mepc). Matches spirit pattern.
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                if_id_valid  <= '0';
                id_ex_valid  <= '0';
                ex_mem_valid <= '0';
                mem_wb_valid <= '0';
            elsif pipeline_stall = '0' then
                if_id_valid  <= pipeline_valid and not flush;
                id_ex_valid  <= if_id_valid and not id_ex_flush;
                ex_mem_valid <= id_ex_valid and not ex_mem_flush;
                mem_wb_valid <= ex_mem_valid and not ex_mem_flush_hard;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Trap detection
    ---------------------------------------------------------------------------
    trap_entry <= '1' when (pipeline_valid = '1' and pipeline_stall = '0'
                            and mret_pending = '0'
                            and (mem_wb.exc /= EXC_NONE
                                 or (interrupt_pending = '1' and mem_wb_valid = '1')))
                  else '0';
    -- Exceptions: mepc = faulting instruction PC (re-execute after handler)
    -- Interrupts: mepc = PC+2 (compressed) or PC+4 (32-bit) — resume at next
    trap_pc <= mem_wb.pc when mem_wb.exc /= EXC_NONE
               else std_logic_vector(unsigned(mem_wb.pc) + 2)
                    when mem_wb.is_compressed = '1'
               else std_logic_vector(unsigned(mem_wb.pc) + 4);
    trap_cause <= mem_wb.exc when mem_wb.exc /= EXC_NONE else interrupt_cause;
    trap_value <= jalr_misalign_addr when mem_wb.exc = EXC_INST_MISALIGN
                  else mem_wb.alu_result when (mem_wb.exc = EXC_LOAD_MISALIGN
                                               or mem_wb.exc = EXC_STORE_MISALIGN
                                               or mem_wb.exc = EXC_LOAD_ACCESS_FAULT
                                               or mem_wb.exc = EXC_STORE_ACCESS_FAULT)
                  else (others => '0');
    trap_is_interrupt <= '1' when (pipeline_valid = '1' and mem_wb.exc = EXC_NONE
                                   and interrupt_pending = '1' and mem_wb_valid = '1'
                                   and pipeline_stall = '0')
                         else '0';

    -- trap_pending: squash younger instructions for 1 cycle after trap
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                trap_pending <= '0';
            else
                trap_pending <= trap_entry;
            end if;
        end if;
    end process;

    -- Pre-register vectored trap target: mtvec_base + 4*cause
    -- Removes 32-bit adder from pc_target combinational path.
    -- Safe: trap_vec_out (mtvec) is registered, interrupt_cause is stable.
    process(clk)
    begin
        if rising_edge(clk) then
            trap_vec_target_r <= std_logic_vector(unsigned(trap_vec_out)
                + shift_left(resize(unsigned(trap_cause), 32), 2));
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- WFI: stall pipeline until interrupt pending
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                wfi_active <= '0';
            elsif wfi_active = '1' then
                -- CLIC: WFI wakes on any pending interrupt regardless of MIE
                if G_CLIC and clic_irq_wake_in = '1' then
                    wfi_active <= '0';
                elsif interrupt_pending = '1' then
                    wfi_active <= '0';
                end if;
            elsif id_ex.wfi = '1' and pipeline_stall = '0' then
                wfi_active <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- MRET execution
    ---------------------------------------------------------------------------
    mret_exec <= id_ex.mret and not trap_pending and not trap_entry and not pipeline_stall;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                mret_pending <= '0';
            else
                mret_pending <= mret_exec;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- PC control (priority: debug_resume > trap > mret > branch > jalr > jal-in-id)
    ---------------------------------------------------------------------------
    pc_src <= debug_pc_redirect
              or shv_pc_redirect
              or trap_entry or mret_exec
              or (id_ex.branch and branch_taken and not branch_misalign)
              or (id_ex.jump and id_ex.is_jalr and not jalr_misalign)
              or jal_in_id;

    pc_target <= dpc_out_sig when debug_pc_redirect = '1'
                 else shv_target when shv_pc_redirect = '1'
                 -- Legacy vectored (mtvec[1:0]=01): mtvec_base + 4*cause
                 -- CLIC non-SHV: mtvec_base only (handler uses mcause/mnxti)
                 -- Uses pre-registered target (adder removed from comb path)
                 else trap_vec_target_r
                     when trap_entry = '1' and mtvec_mode = '1'
                          and trap_is_interrupt = '1'
                          and clic_mode_sig = '0'
                 else trap_vec_out  when trap_entry = '1'
                 else mret_pc  when mret_exec = '1'
                 else pc_branch when (id_ex.branch and branch_taken and not branch_misalign) = '1'
                 else pc_branch when (id_ex.jump and id_ex.is_jalr and not jalr_misalign) = '1'
                 else pc_target_id;

    -- flush: kills IF/ID (speculatively fetched instr -> NOP)
    -- JAL-in-ID flushes IF only; branch/JALR in EX flush IF too
    flush <= debug_flush or debug_pc_redirect or shv_pc_redirect
             or trap_entry or mret_exec
             or (id_ex.branch and branch_taken and not branch_misalign)
             or (id_ex.jump and id_ex.is_jalr and not jalr_misalign)
             or jal_in_id;

    -- ID/EX flush: hazard bubble + trap/mret + branch/JALR from EX + debug
    -- JAL-in-ID does NOT flush ID/EX (JAL must reach EX for link write)
    id_ex_flush <= trap_entry or mret_exec
                   or debug_flush or debug_pc_redirect
                   or ((hazard_stall or csr_hazard
                        or (id_ex.branch and branch_taken and not branch_misalign)
                        or (id_ex.jump and id_ex.is_jalr and not jalr_misalign))
                       and not pipeline_stall);

    -- Track when id_ex result has already been consumed by ex_mem.
    -- When front_stall holds id_ex but pipeline_stall='0', ex_mem advances
    -- and captures the result.  On subsequent cycles the stale id_ex would
    -- re-execute — squash those duplicates via ex_mem_flush.
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or id_ex_flush = '1' or front_stall = '0' then
                id_ex_consumed <= '0';
            elsif front_stall = '1' and pipeline_stall = '0' then
                id_ex_consumed <= '1';
            end if;
        end if;
    end process;

    -- Hard flush: traps/mret/debug — kills everything including mem_wb
    ex_mem_flush_hard <= trap_entry or mret_exec or debug_flush or debug_pc_redirect;

    -- EX/MEM flush: hard flush + stale re-execution bubble.
    -- Bubble only flushes ex_mem register (prevents duplicate execution),
    -- NOT mem_wb (current ex_mem content must advance to writeback).
    ex_mem_flush <= ex_mem_flush_hard
                    or (id_ex_consumed and not pipeline_stall);

    ---------------------------------------------------------------------------
    -- Halt mechanism: 3-cycle delay to drain pipeline
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                halted_reg <= '0';
                halt_delay <= "000";
            elsif halted_reg = '0' then
                if pipeline_stall = '0' then
                    halt_delay <= halt_delay(1 downto 0) & sim_halt;
                end if;
                if halt_delay(2) = '1' and pipeline_stall = '0' then
                    halted_reg <= '1';
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Debug outputs
    ---------------------------------------------------------------------------
    pc_out    <= if_id.pc;
    halted    <= halted_reg;
    instr_out <= if_id.instr;
    dbg_gpr_data <= rf_rs1_data;

    -- DM GPR read: rf_rs1_data (port A) is driven by dm_gpr_addr during halt
    dm_gpr_rdata <= rf_rs1_data;

    ---------------------------------------------------------------------------
    -- CLIC sideband outputs
    ---------------------------------------------------------------------------
    clic_mil_out    <= csr_mil_out_s;
    clic_thresh_out <= csr_thresh_out_s;
    clic_mie_out    <= mstatus_mie;

    ---------------------------------------------------------------------------
    -- SHV vector fetch FSM (CLIC)
    ---------------------------------------------------------------------------
    gen_clic : if G_CLIC generate

        -------------------------------------------------------------------
        -- SHV vector fetch FSM
        -- On CLIC interrupt with SHV=1: fetch handler pointer from mtvt table
        -------------------------------------------------------------------
        process(clk)
        begin
            if rising_edge(clk) then
                if rst = '1' then
                    shv_state      <= SHV_IDLE;
                    shv_target     <= (others => '0');
                    shv_stall      <= '0';
                    shv_pc_redirect <= '0';
                else
                    shv_pc_redirect <= '0';

                    case shv_state is
                        when SHV_IDLE =>
                            if trap_entry = '1' and trap_is_interrupt = '1'
                               and csr_shv_active = '1' then
                                shv_stall <= '1';
                                shv_state <= SHV_FETCH;
                            end if;

                        when SHV_FETCH =>
                            -- Wait for dbus response (stall=0 means data ready)
                            if dbus_stall_s = '0' then
                                shv_target <= dbus_rdata_s;
                                shv_state  <= SHV_DONE;
                            end if;

                        when SHV_DONE =>
                            shv_stall       <= '0';
                            shv_pc_redirect <= '1';
                            shv_state       <= SHV_IDLE;
                    end case;
                end if;
            end if;
        end process;

    end generate gen_clic;

    gen_no_clic : if not G_CLIC generate
        shv_stall     <= '0';
        shv_pc_redirect <= '0';
    end generate gen_no_clic;

    ---------------------------------------------------------------------------
    -- AXI4-Lite Master: Instruction Bus (read-only)
    ---------------------------------------------------------------------------
    u_ibus_axil : entity work.axil_master
        generic map (G_READ_ONLY => true, G_BUS_TIMEOUT => G_BUS_TIMEOUT)
        port map (
            clk   => clk,
            rst   => rst,
            addr  => ibus_addr_internal,
            wdata => (others => '0'),
            rdata => ibus_rdata_internal,
            we    => '0',
            be    => "0000",
            re    => '1',  -- continuous fetch (axil_master ignores re when not idle)
            stall => ibus_stall_s,
            error => ibus_error_s,
            m_out => m_ibus_out,
            m_in  => m_ibus_in
        );

    ---------------------------------------------------------------------------
    -- Data bus mux: SHV fetch steals dbus during SHV_FETCH
    ---------------------------------------------------------------------------
    -- Internal signals pre-mux for SHV
    -- dbus_addr_i, dbus_wdata_i, dbus_we_i, dbus_be_i, dbus_re_i from memory stage

    ---------------------------------------------------------------------------
    -- Data bus mux: 3-level priority SHV > AMO > normal
    ---------------------------------------------------------------------------
    dbus_addr_mux  <= csr_shv_vec_addr when shv_state = SHV_FETCH
                      else amo_addr    when amo_bus_active = '1'
                      else dbus_addr_i;
    dbus_wdata_mux <= (others => '0')  when shv_state = SHV_FETCH
                      else amo_wdata   when amo_bus_active = '1'
                      else dbus_wdata_i;
    dbus_we_mux    <= '0'              when shv_state = SHV_FETCH
                      else amo_we      when amo_bus_active = '1'
                      else dbus_we_i;
    dbus_be_mux    <= "1111"           when shv_state = SHV_FETCH
                      else amo_be      when amo_bus_active = '1'
                      else dbus_be_i;
    dbus_re_mux    <= '1'              when shv_state = SHV_FETCH
                      else amo_re      when amo_bus_active = '1'
                      else dbus_re_i;

    ---------------------------------------------------------------------------
    -- AXI4-Lite Master: Data Bus (read/write)
    ---------------------------------------------------------------------------
    u_dbus_axil : entity work.axil_master
        generic map (G_READ_ONLY => false, G_BUS_TIMEOUT => G_BUS_TIMEOUT)
        port map (
            clk   => clk,
            rst   => rst,
            addr  => dbus_addr_mux,
            wdata => dbus_wdata_mux,
            rdata => dbus_rdata_s,
            we    => dbus_we_mux,
            be    => dbus_be_mux,
            re    => dbus_re_mux,
            stall => dbus_stall_s,
            error => dbus_error_s,
            m_out => m_dbus_out,
            m_in  => m_dbus_in
        );

    ---------------------------------------------------------------------------
    -- JTAG Debug Infrastructure (G_DEBUG generate block)
    ---------------------------------------------------------------------------
    gen_debug : if G_DEBUG generate

        -- DTM instance
        u_dtm : entity work.quartz_dtm
            generic map (
                G_IDCODE_VALUE => x"10E31913",
                G_ABITS        => 7
            )
            port map (
                tck     => jtag_tck,
                tms     => jtag_tms,
                tdi     => jtag_tdi,
                tdo     => jtag_tdo,
                trst_n  => jtag_trst_n,
                sys_clk => clk,
                sys_rst => rst,
                dmi_req_valid  => dmi_req_valid,
                dmi_req_addr   => dmi_req_addr,
                dmi_req_data   => dmi_req_data,
                dmi_req_op     => dmi_req_op,
                dmi_req_ready  => dmi_req_ready,
                dmi_resp_valid => dmi_resp_valid,
                dmi_resp_data  => dmi_resp_data,
                dmi_resp_op    => dmi_resp_op,
                dmi_resp_ready => dmi_resp_ready
            );

        -- DM instance
        u_dm : entity work.quartz_dm
            generic map (G_ABITS => 7)
            port map (
                clk => clk,
                rst => rst,
                dmi_req_valid  => dmi_req_valid,
                dmi_req_addr   => dmi_req_addr,
                dmi_req_data   => dmi_req_data,
                dmi_req_op     => dmi_req_op,
                dmi_req_ready  => dmi_req_ready,
                dmi_resp_valid => dmi_resp_valid,
                dmi_resp_data  => dmi_resp_data,
                dmi_resp_op    => dmi_resp_op,
                dmi_resp_ready => dmi_resp_ready,
                halt_req       => dm_halt_req,
                resume_req     => dm_resume_req,
                hart_halted    => dm_hart_halted,
                hart_running   => dm_hart_running,
                hart_resumeack => dm_hart_resumeack,
                hart_havereset => dm_hart_havereset,
                ack_havereset  => dm_ack_havereset,
                ndm_reset      => dm_ndm_reset,
                dbg_gpr_addr   => dm_gpr_addr,
                dbg_gpr_wdata  => dm_gpr_wdata,
                dbg_gpr_we     => dm_gpr_we,
                dbg_gpr_rdata  => dm_gpr_rdata,
                dbg_csr_addr   => dm_csr_addr,
                dbg_csr_wdata  => dm_csr_wdata,
                dbg_csr_we     => dm_csr_we,
                dbg_csr_rdata  => dm_csr_rdata
            );

        -- Trigger module
        u_triggers : entity work.quartz_triggers
            generic map (G_TRIGGERS => G_TRIGGERS)
            port map (
                clk        => clk,
                rst        => rst,
                debug_mode => debug_mode_r,
                tselect_we => tselect_we,
                tselect_wd => tselect_wd,
                tselect_rd => tselect_rd,
                tdata1_we  => tdata1_we,
                tdata1_wd  => tdata1_wd,
                tdata1_rd  => tdata1_rd,
                tdata2_we  => tdata2_we,
                tdata2_wd  => tdata2_wd,
                tdata2_rd  => tdata2_rd,
                tdata3_rd  => tdata3_rd,
                if_pc      => id_ex.pc,
                ex_mem_addr => ex_mem.alu_result,
                ex_mem_load  => ex_mem.mem_read,
                ex_mem_store => ex_mem.mem_write,
                trigger_hit        => trig_hit,
                trigger_action_dbg => trig_action_dbg
            );

        ndm_reset_o <= dm_ndm_reset;

        -----------------------------------------------------------------------
        -- Debug state machine
        -----------------------------------------------------------------------
        process(clk)
        begin
            if rising_edge(clk) then
                if rst = '1' then
                    debug_state      <= DBG_RUNNING;
                    debug_halt       <= '0';
                    debug_flush      <= '0';
                    debug_mode_r     <= '0';
                    debug_entry      <= '0';
                    debug_entry_pc   <= (others => '0');
                    debug_entry_cause <= "000";
                    debug_pc_redirect <= '0';
                    debug_drain_cnt  <= "000";
                    dm_hart_halted   <= '0';
                    dm_hart_running  <= '1';
                    dm_hart_resumeack <= '0';
                    step_armed       <= '0';
                    havereset_r      <= '1';
                else
                    -- Default pulses
                    debug_entry      <= '0';
                    debug_flush      <= '0';
                    debug_pc_redirect <= '0';
                    dm_hart_resumeack <= '0';

                    -- havereset tracking
                    dm_hart_havereset <= havereset_r;
                    if dm_ack_havereset = '1' then
                        havereset_r <= '0';
                    end if;

                    case debug_state is
                        when DBG_RUNNING =>
                            dm_hart_running <= '1';
                            dm_hart_halted  <= '0';

                            -- Single step: after resume, count one committed instr then re-halt
                            if step_armed = '1' and instr_commit = '1' then
                                step_armed      <= '0';
                                debug_entry_pc  <= mem_wb.pc;
                                debug_entry_cause <= DBG_CAUSE_STEP;
                                debug_entry     <= '1';
                                debug_flush     <= '1';
                                debug_state     <= DBG_HALTING;
                                debug_drain_cnt <= "100";
                            -- Halt triggers (priority)
                            elsif trig_hit = '1' and trig_action_dbg = '1' and id_ex_valid = '1' then
                                debug_entry_pc  <= id_ex.pc;
                                debug_entry_cause <= DBG_CAUSE_TRIGGER;
                                debug_entry     <= '1';
                                debug_flush     <= '1';
                                debug_state     <= DBG_HALTING;
                                debug_drain_cnt <= "100";
                            elsif ebreak_d = '1' and ebreak_to_debug = '1' and if_id_valid = '1' then
                                debug_entry_pc  <= if_id.pc;
                                debug_entry_cause <= DBG_CAUSE_EBREAK;
                                debug_entry     <= '1';
                                debug_flush     <= '1';
                                debug_state     <= DBG_HALTING;
                                debug_drain_cnt <= "100";
                            elsif dm_halt_req = '1' then
                                debug_entry_pc  <= if_id.pc;
                                debug_entry_cause <= DBG_CAUSE_HALTREQ;
                                debug_entry     <= '1';
                                debug_flush     <= '1';
                                debug_state     <= DBG_HALTING;
                                debug_drain_cnt <= "100";
                            end if;

                        when DBG_HALTING =>
                            -- Drain pipeline (4 cycles)
                            debug_halt <= '1';
                            if debug_drain_cnt /= 0 then
                                debug_drain_cnt <= debug_drain_cnt - 1;
                            else
                                debug_state    <= DBG_HALTED;
                                debug_mode_r   <= '1';
                                dm_hart_halted <= '1';
                                dm_hart_running <= '0';
                            end if;

                        when DBG_HALTED =>
                            -- Stay halted until DM requests resume
                            if dm_resume_req = '1' then
                                debug_state <= DBG_RESUMING;
                            end if;

                        when DBG_RESUMING =>
                            -- Resume: redirect PC to DPC
                            debug_halt       <= '0';
                            debug_mode_r     <= '0';
                            debug_pc_redirect <= '1';
                            dm_hart_halted   <= '0';
                            dm_hart_running  <= '1';
                            dm_hart_resumeack <= '1';
                            -- Arm single-step if dcsr.step=1
                            if dcsr_step = '1' then
                                step_armed <= '1';
                            end if;
                            debug_state <= DBG_RUNNING;
                    end case;
                end if;
            end if;
        end process;

    end generate gen_debug;

    ---------------------------------------------------------------------------
    -- FPU (G_FPU generate block)
    ---------------------------------------------------------------------------
    gen_fpu : if G_FPU generate

        -- Rounding mode resolution: instruction rm=111 means use CSR frm
        effective_rm <= id_ex.fp_rm when id_ex.fp_rm /= "111" else frm_csr;

        -- FPU start: same gate pattern as mul/div.
        -- Gate with id_ex_consumed to prevent restart during consumed cycles.
        -- FMV.W.X bypasses the FPU (direct GPR→FPR wire).
        fpu_start <= id_ex.is_fpu and not halted_reg and not wfi_stall
                     and not dbus_stall_s and not id_ex_consumed
                     when id_ex.fpu_op /= FPU_MV_W_X else '0';

        -- FPU input a: GPR value for ops reading from integer register
        fpu_a_in <= rs1_forwarded when (id_ex.fpu_op = FPU_CVT_S_W or
                                        id_ex.fpu_op = FPU_CVT_S_WU)
                    else id_ex.fp_rs1_val;

        -- FPU stall: busy and not yet consumed
        fpu_stall <= fpu_busy;

        -- FP exception flags to CSR (pulse on FPU completion)
        fp_flags_we <= '1' when fpu_busy = '0' and fpu_is_fpu = '1'
                                and pipeline_stall = '0'
                       else '0';
        fp_flags_in <= fpu_flags;

        -- FS=Dirty on FP regfile write
        fp_dirty <= fp_rf_wr_en;

        -- FP Register File (3R/1W)
        -- FP regfile read: from fetch_instr normally, from if_id.instr during
        -- stall so that WB writes are re-read via write-first bypass.
        -- Unlike GPR (which has EX-stage forwarding), FP has no forwarding,
        -- so re-reading during stall is essential.
        fp_rd_en <= '1';  -- always active (re-read during stall)
        fp_rd_addr_a <= unsigned(if_id.instr(19 downto 15)) when front_stall = '1'
                        else unsigned(fetch_instr(19 downto 15));
        fp_rd_addr_b <= unsigned(if_id.instr(24 downto 20)) when front_stall = '1'
                        else unsigned(fetch_instr(24 downto 20));
        fp_rd_addr_c <= unsigned(if_id.instr(31 downto 27)) when front_stall = '1'
                        else unsigned(fetch_instr(31 downto 27));

        u_fp_regfile : entity work.quartz_fp_regfile
            port map (
                clk       => clk,
                rd_en     => fp_rd_en,
                rd_addr_a => fp_rd_addr_a,
                rd_data_a => fp_rs1_data,
                rd_addr_b => fp_rd_addr_b,
                rd_data_b => fp_rs2_data,
                rd_addr_c => fp_rd_addr_c,
                rd_data_c => fp_rs3_data,
                wr_en     => fp_rf_wr_en,
                wr_addr   => fp_rf_wr_addr,
                wr_data   => fp_rf_wr_data
            );

        -- FPU core
        u_fpu : entity work.quartz_fpu
            port map (
                clk     => clk,
                rst     => rst,
                start   => fpu_start,
                op      => id_ex.fpu_op,
                a       => fpu_a_in,
                b       => id_ex.fp_rs2_val,
                c       => id_ex.fp_rs3_val,
                rm      => effective_rm,
                result  => fpu_result,
                flags   => fpu_flags,
                busy    => fpu_busy,
                consume => not pipeline_stall
            );

    end generate gen_fpu;

    gen_no_fpu : if not G_FPU generate
        fpu_stall    <= '0';
        fpu_a_in     <= (others => '0');
        fpu_result   <= (others => '0');
        fpu_flags    <= (others => '0');
        fpu_busy     <= '0';
        fp_rd_en     <= '0';
        fp_rd_addr_a <= (others => '0');
        fp_rd_addr_b <= (others => '0');
        fp_rd_addr_c <= (others => '0');
        fp_rs1_data  <= (others => '0');
        fp_rs2_data  <= (others => '0');
        fp_rs3_data  <= (others => '0');
        fp_rf_wr_en  <= '0';
        fp_rf_wr_addr <= (others => '0');
        fp_rf_wr_data <= (others => '0');
        fp_flags_we  <= '0';
        fp_flags_in  <= (others => '0');
        fp_dirty     <= '0';
        effective_rm <= "000";
    end generate gen_no_fpu;

    ---------------------------------------------------------------------------
    -- AMO FSM (G_ATOMICS generate block)
    ---------------------------------------------------------------------------
    gen_atomics : if G_ATOMICS generate

        -- AMO compute: combinational ALU for RMW write-back value
        process(all)
            variable a_s, b_s : signed(31 downto 0);
            variable a_u, b_u : unsigned(31 downto 0);
        begin
            a_s := signed(amo_mem_val);
            b_s := signed(amo_rs2_val);
            a_u := unsigned(amo_mem_val);
            b_u := unsigned(amo_rs2_val);
            case ex_mem.amo_op is
                when AMO_SWAP => amo_wr_data <= amo_rs2_val;
                when AMO_ADD  => amo_wr_data <= std_logic_vector(a_u + b_u);
                when AMO_XOR  => amo_wr_data <= amo_mem_val xor amo_rs2_val;
                when AMO_AND  => amo_wr_data <= amo_mem_val and amo_rs2_val;
                when AMO_OR   => amo_wr_data <= amo_mem_val or amo_rs2_val;
                when AMO_MIN  =>
                    if a_s < b_s then amo_wr_data <= amo_mem_val;
                    else              amo_wr_data <= amo_rs2_val; end if;
                when AMO_MAX  =>
                    if a_s > b_s then amo_wr_data <= amo_mem_val;
                    else              amo_wr_data <= amo_rs2_val; end if;
                when AMO_MINU =>
                    if a_u < b_u then amo_wr_data <= amo_mem_val;
                    else              amo_wr_data <= amo_rs2_val; end if;
                when AMO_MAXU =>
                    if a_u > b_u then amo_wr_data <= amo_mem_val;
                    else              amo_wr_data <= amo_rs2_val; end if;
                when others   => amo_wr_data <= (others => '0');
            end case;
        end process;

        -- AMO FSM
        process(clk)
            variable sc_success : std_logic;
        begin
            if rising_edge(clk) then
                if rst = '1' then
                    amo_state      <= AMO_IDLE;
                    amo_stall      <= '0';
                    amo_bus_active <= '0';
                    amo_active_r   <= '0';
                    amo_result_r   <= (others => '0');
                    amo_addr       <= (others => '0');
                    amo_wdata      <= (others => '0');
                    amo_we         <= '0';
                    amo_be         <= "0000";
                    amo_re         <= '0';
                    lr_valid       <= '0';
                    lr_addr        <= (others => '0');
                    amo_mem_val    <= (others => '0');
                    amo_rs2_val    <= (others => '0');
                    bus_lock_hold  <= '0';
                else
                    -- Clear amo_active_r only when pipeline advances.
                    -- While stalled the AMO instr stays in WB; regfile
                    -- writes every cycle so amo_active_r must stay '1' to
                    -- keep rf_wr_data_final = amo_result_r.  Use
                    -- pipeline_stall (not amo_stall) because back-to-back
                    -- stalls (amo then dbus) keep the AMO in WB.
                    if pipeline_stall = '0' then
                        amo_active_r <= '0';
                    end if;

                    -- Reservation invalidation (always active, even during FSM)
                    if trap_entry = '1' then
                        lr_valid <= '0';
                    elsif ext_inv_valid = '1' and ext_inv_addr(31 downto 2) = lr_addr(31 downto 2) then
                        lr_valid <= '0';
                    end if;

                    case amo_state is
                        when AMO_IDLE =>
                            amo_bus_active <= '0';
                            amo_we         <= '0';
                            amo_re         <= '0';

                            -- Only act when MEM stage has valid AMO and no exception
                            if pipeline_stall = '0' and ex_mem.amo_op /= AMO_NONE
                               and ex_mem.exc = EXC_NONE then

                                case ex_mem.amo_op is
                                    when AMO_LR =>
                                        -- LR: normal load path handles data read.
                                        -- Just set reservation.
                                        lr_valid <= '1';
                                        lr_addr  <= ex_mem.alu_result;

                                    when AMO_SC =>
                                        -- SC: check reservation
                                        if lr_valid = '1' and lr_addr(31 downto 2) = ex_mem.alu_result(31 downto 2) then
                                            sc_success := '1';
                                        else
                                            sc_success := '0';
                                        end if;

                                        -- Clear reservation on any SC
                                        lr_valid <= '0';

                                        if sc_success = '1' then
                                            -- SC success: issue store, rd=0
                                            amo_result_r   <= (others => '0');
                                            amo_active_r   <= '1';
                                            amo_stall      <= '1';
                                            amo_bus_active <= '1';
                                            amo_addr       <= ex_mem.alu_result;
                                            amo_wdata      <= ex_mem.rs2_val;
                                            amo_we         <= '1';
                                            amo_be         <= "1111";
                                            amo_re         <= '0';
                                            amo_state      <= AMO_WRITE_WAIT;
                                        else
                                            -- SC failure: rd=1, no store
                                            amo_result_r <= x"00000001";
                                            amo_active_r <= '1';
                                        end if;

                                    when others =>
                                        -- RMW AMOs: load already done by normal path.
                                        -- Capture dbus_rdata_s and rs2, then write back.
                                        lr_valid       <= '0';
                                        amo_mem_val    <= dbus_rdata_s;
                                        amo_rs2_val    <= ex_mem.rs2_val;
                                        amo_result_r   <= dbus_rdata_s;  -- rd = old memory value
                                        amo_active_r   <= '1';
                                        amo_addr       <= ex_mem.alu_result;
                                        amo_stall      <= '1';
                                        amo_bus_active <= '1';
                                        bus_lock_hold  <= '1';
                                        amo_state      <= AMO_WRITE_ISSUE;
                                end case;

                            -- Normal store clears reservation for matching address
                            elsif pipeline_stall = '0' and ex_mem.mem_write = '1'
                                  and ex_mem.amo_op = AMO_NONE
                                  and lr_valid = '1'
                                  and ex_mem.alu_result(31 downto 2) = lr_addr(31 downto 2) then
                                lr_valid <= '0';
                            end if;

                        when AMO_WRITE_ISSUE =>
                            -- Drive write with computed value
                            amo_we    <= '1';
                            amo_be    <= "1111";
                            amo_wdata <= amo_wr_data;
                            amo_state <= AMO_WRITE_WAIT;

                        when AMO_WRITE_WAIT =>
                            -- Hold write, wait for dbus to accept
                            if dbus_stall_s = '0' then
                                amo_stall      <= '0';
                                amo_bus_active <= '0';
                                amo_we         <= '0';
                                amo_re         <= '0';
                                bus_lock_hold  <= '0';
                                amo_state      <= AMO_IDLE;
                            end if;
                    end case;
                end if;
            end if;
        end process;

    end generate gen_atomics;

    gen_no_atomics : if not G_ATOMICS generate
        amo_stall      <= '0';
        amo_active_r   <= '0';
        amo_result_r   <= (others => '0');
        amo_bus_active <= '0';
        amo_addr       <= (others => '0');
        amo_wdata      <= (others => '0');
        amo_we         <= '0';
        amo_be         <= "0000";
        amo_re         <= '0';
        bus_lock_hold  <= '0';
    end generate gen_no_atomics;

    gen_no_debug : if not G_DEBUG generate
        -- Trigger module (can exist without full debug)
        gen_trig_only : if G_TRIGGERS > 0 generate
            u_triggers : entity work.quartz_triggers
                generic map (G_TRIGGERS => G_TRIGGERS)
                port map (
                    clk        => clk,
                    rst        => rst,
                    debug_mode => '0',
                    tselect_we => tselect_we,
                    tselect_wd => tselect_wd,
                    tselect_rd => tselect_rd,
                    tdata1_we  => tdata1_we,
                    tdata1_wd  => tdata1_wd,
                    tdata1_rd  => tdata1_rd,
                    tdata2_we  => tdata2_we,
                    tdata2_wd  => tdata2_wd,
                    tdata2_rd  => tdata2_rd,
                    tdata3_rd  => tdata3_rd,
                    if_pc      => id_ex.pc,
                    ex_mem_addr => ex_mem.alu_result,
                    ex_mem_load  => ex_mem.mem_read,
                    ex_mem_store => ex_mem.mem_write,
                    trigger_hit        => trig_hit,
                    trigger_action_dbg => trig_action_dbg
                );
        end generate;
        jtag_tdo     <= '0';
        ndm_reset_o  <= '0';
    end generate gen_no_debug;

end architecture rtl;
