-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I CSR Module
-- VHDL-2008
-- M-mode only: mstatus, misa, mtvec, mepc, mcause, mtval,
--              mscratch, mhartid, mie, mip, mcycle, minstret, sim_halt
-- Optional debug CSRs: dcsr, dpc, dscratch0, trigger proxy

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.safe_numeric_pkg.all;

entity quartz_csr is
    generic (
        G_PMP_ENTRIES : natural := 0;  -- 0 = no PMP, up to 16
        G_DEBUG       : boolean := false;
        G_TRIGGERS    : natural := 0;
        G_RVC         : boolean := false;
        G_CLIC        : boolean := false;
        G_FPU         : boolean := false;
        G_ATOMICS     : boolean := false
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- CSR read/write interface
        csr_rd_addr : in  csr_addr_t;   -- read address (from ID stage)
        csr_wr_addr : in  csr_addr_t;   -- write address (from EX stage)
        csr_we      : in  std_logic;
        csr_wdata   : in  word_t;
        csr_rdata   : out word_t;

        -- Simulation halt (custom CSR 0x7C0)
        sim_halt  : out std_logic;

        -- Trap entry (from cpu_top)
        trap_entry      : in  std_logic;
        trap_pc         : in  word_t;   -- PC of faulting instruction
        trap_cause      : in  exc_code_t;
        trap_value      : in  word_t;   -- mtval value
        trap_is_interrupt : in  std_logic;  -- 1 if interrupt

        -- MRET (from cpu_top)
        mret_exec : in  std_logic;
        mret_pc   : out word_t;

        -- Instruction commit (for minstret)
        commit    : in  std_logic;

        -- Interrupt inputs
        mtip_in   : in  std_logic;
        meip_in   : in  std_logic := '0';
        msip_in   : in  std_logic := '0';

        -- Interrupt status outputs
        interrupt_pending : out std_logic;
        interrupt_cause   : out exc_code_t;

        -- Trap vector output
        trap_vec  : out word_t;

        -- mstatus fields
        mstatus_mie : out std_logic;

        -- mtvec mode (0=Direct, 1=Vectored/CLIC)
        mtvec_mode : out std_logic;

        -- CLIC mode flag (mtvec[1:0]="11")
        clic_mode_out : out std_logic;

        -- PMP pre-decoded regions output
        pmp_regions : out pmp_region_array_t(0 to 15);

        -- Debug mode status
        debug_mode      : in  std_logic := '0';

        -- Debug entry (from cpu_top debug FSM)
        debug_entry     : in  std_logic := '0';
        debug_entry_pc  : in  word_t := (others => '0');
        debug_entry_cause : in std_logic_vector(2 downto 0) := "000";

        -- DPC output (for resume)
        dpc_out         : out word_t;

        -- ebreak → debug mode (dcsr.ebreakm)
        ebreak_to_debug : out std_logic;

        -- dcsr.step output
        dcsr_step_out   : out std_logic;

        -- Debug CSR direct port (from DM, bypasses pipeline)
        dbg_csr_addr    : in  csr_addr_t := (others => '0');
        dbg_csr_wdata   : in  word_t := (others => '0');
        dbg_csr_we      : in  std_logic := '0';
        dbg_csr_rdata   : out word_t;

        -- Trigger CSR proxy (to trigger module)
        tselect_we      : out std_logic;
        tselect_wd      : out word_t;
        tselect_rd      : in  word_t := (others => '0');
        tdata1_we       : out std_logic;
        tdata1_wd       : out word_t;
        tdata1_rd       : in  word_t := (others => '0');
        tdata2_we       : out std_logic;
        tdata2_wd       : out word_t;
        tdata2_rd       : in  word_t := (others => '0');
        tdata3_rd       : in  word_t := (others => '0');

        -- Illegal CSR access for debug regs (when not debug mode)
        dbg_csr_illegal : out std_logic;

        -- CLIC interface (active when G_CLIC)
        clic_irq_valid  : in  std_logic := '0';
        clic_irq_id     : in  clic_id_t := (others => '0');
        clic_irq_level  : in  clic_level_t := (others => '0');
        clic_irq_shv    : in  std_logic := '0';
        mil_out         : out clic_level_t;
        thresh_out      : out clic_level_t;
        mtvt_out        : out word_t;
        -- SHV vector fetch interface
        shv_vec_addr    : out word_t;
        shv_active      : out std_logic;

        -- FPU interface (active when G_FPU)
        fp_flags_we     : in  std_logic := '0';
        fp_flags_in     : in  std_logic_vector(4 downto 0) := "00000";
        fs_off          : out std_logic;
        frm_out         : out std_logic_vector(2 downto 0);
        fp_dirty        : in  std_logic := '0'
    );
end entity quartz_csr;

architecture rtl of quartz_csr is

    ---------------------------------------------------------------------------
    -- CSR Address Constants
    ---------------------------------------------------------------------------
    constant CSR_MSTATUS    : csr_addr_t := x"300";
    constant CSR_MISA       : csr_addr_t := x"301";
    constant CSR_MIE        : csr_addr_t := x"304";
    constant CSR_MTVEC      : csr_addr_t := x"305";
    constant CSR_MSCRATCH   : csr_addr_t := x"340";
    constant CSR_MEPC       : csr_addr_t := x"341";
    constant CSR_MCAUSE     : csr_addr_t := x"342";
    constant CSR_MTVAL      : csr_addr_t := x"343";
    constant CSR_MIP        : csr_addr_t := x"344";
    constant CSR_MCYCLE     : csr_addr_t := x"B00";
    constant CSR_MINSTRET   : csr_addr_t := x"B02";
    constant CSR_MCYCLEH    : csr_addr_t := x"B80";
    constant CSR_MINSTRETH  : csr_addr_t := x"B82";
    constant CSR_MCOUNTINHIBIT : csr_addr_t := x"320";
    constant CSR_MVENDORID  : csr_addr_t := x"F11";
    constant CSR_MARCHID    : csr_addr_t := x"F12";
    constant CSR_MIMPID     : csr_addr_t := x"F13";
    constant CSR_MHARTID    : csr_addr_t := x"F14";
    constant CSR_PMPCFG0    : csr_addr_t := x"3A0";
    constant CSR_PMPCFG1    : csr_addr_t := x"3A1";
    constant CSR_PMPCFG2    : csr_addr_t := x"3A2";
    constant CSR_PMPCFG3    : csr_addr_t := x"3A3";
    constant CSR_PMPADDR0   : csr_addr_t := x"3B0";
    constant CSR_SIM_HALT   : csr_addr_t := x"7C0";

    -- FPU CSR addresses
    constant CSR_FFLAGS     : csr_addr_t := x"001";
    constant CSR_FRM        : csr_addr_t := x"002";
    constant CSR_FCSR       : csr_addr_t := x"003";

    -- CLIC CSR addresses
    constant CSR_MTVT       : csr_addr_t := x"307";
    constant CSR_MNXTI      : csr_addr_t := x"345";
    constant CSR_MINTTHRESH : csr_addr_t := x"347";
    constant CSR_MSCRATCHCSWL : csr_addr_t := x"349";
    constant CSR_MINTSTATUS : csr_addr_t := x"FB1";

    ---------------------------------------------------------------------------
    -- mcountinhibit WARL mask: only bits 0 (CY) and 2 (IR) are writable
    ---------------------------------------------------------------------------
    constant MCOUNTINHIBIT_MASK : word_t := x"00000005";

    ---------------------------------------------------------------------------
    -- mstatus bit positions
    ---------------------------------------------------------------------------
    constant MSTATUS_MIE_BIT  : natural := 3;
    constant MSTATUS_MPIE_BIT : natural := 7;

    ---------------------------------------------------------------------------
    -- mie/mip bit positions
    ---------------------------------------------------------------------------
    constant MIE_MSIE_BIT : natural := 3;   -- Machine Software Interrupt Enable
    constant MIE_MTIE_BIT : natural := 7;   -- Machine Timer Interrupt Enable
    constant MIE_MEIE_BIT : natural := 11;  -- Machine External Interrupt Enable
    constant MIP_MSIP_BIT : natural := 3;   -- Machine Software Interrupt Pending
    constant MIP_MTIP_BIT : natural := 7;   -- Machine Timer Interrupt Pending
    constant MIP_MEIP_BIT : natural := 11;  -- Machine External Interrupt Pending

    ---------------------------------------------------------------------------
    -- mcause values for interrupts (priority: MEI > MSI > MTI)
    ---------------------------------------------------------------------------
    constant MCAUSE_M_SOFTWARE : exc_code_t := x"3";  -- Machine software interrupt
    constant MCAUSE_M_TIMER    : exc_code_t := x"7";  -- Machine timer interrupt
    constant MCAUSE_M_EXTERNAL : exc_code_t := x"B";  -- Machine external interrupt

    ---------------------------------------------------------------------------
    -- misa: RV32IM[A][C][F], read-only (WARL: writes ignored, returns constant)
    -- bit 0 = A, bit 2 = C, bit 5 = F, bit 8 = I, bit 12 = M, MXL = 01
    ---------------------------------------------------------------------------
    function misa_init return word_t is
        variable v : word_t := x"40001100";  -- MXL=01(32-bit), I=1, M=1
    begin
        if G_ATOMICS then v(0)  := '1'; end if;  -- A
        if G_RVC     then v(2)  := '1'; end if;  -- C
        if G_FPU     then v(5)  := '1'; end if;  -- F
        return v;
    end function;
    constant MISA_VALUE : word_t := misa_init;

    ---------------------------------------------------------------------------
    -- CSR Registers
    ---------------------------------------------------------------------------
    signal mstatus_reg  : word_t := (others => '0');
    signal mtvec_reg    : word_t := (others => '0');
    signal mepc_reg     : word_t := (others => '0');
    signal mcause_reg   : word_t := (others => '0');
    signal mtval_reg    : word_t := (others => '0');
    signal mscratch_reg : word_t := (others => '0');
    signal mie_reg      : word_t := (others => '0');

    -- Performance counters (split 32-bit halves)
    signal mcycle_lo    : unsigned(31 downto 0) := (others => '0');
    signal mcycle_hi    : unsigned(31 downto 0) := (others => '0');
    signal minstret_lo  : unsigned(31 downto 0) := (others => '0');
    signal minstret_hi  : unsigned(31 downto 0) := (others => '0');

    -- mcountinhibit register
    signal mcountinhibit_reg : word_t := (others => '0');

    -- Sim halt flag
    signal sim_halt_reg : std_logic := '0';

    -- Internal mstatus fields
    signal mie_bit  : std_logic;
    signal mpie_bit : std_logic;

    -- mstatus.FS field (bits 14:13)
    constant MSTATUS_FS_HI : natural := 14;
    constant MSTATUS_FS_LO : natural := 13;
    constant MSTATUS_SD_BIT : natural := 31;  -- SD = FS==Dirty

    -- FPU CSR registers (only when G_FPU)
    signal fflags_reg : std_logic_vector(4 downto 0) := "00000";  -- NV|DZ|OF|UF|NX
    signal frm_reg    : std_logic_vector(2 downto 0) := "000";    -- rounding mode

    ---------------------------------------------------------------------------
    -- Debug CSR registers (only when G_DEBUG = true)
    ---------------------------------------------------------------------------
    -- dcsr: xdebugver=4, prv=11, init = 0x40000003
    signal dcsr_reg     : word_t := x"40000003";
    signal dpc_reg      : word_t := (others => '0');
    signal dscratch0_reg: word_t := (others => '0');

    -- Trigger CSR proxy signals
    signal trig_tselect_we : std_logic := '0';
    signal trig_tselect_wd : word_t := (others => '0');
    signal trig_tdata1_we  : std_logic := '0';
    signal trig_tdata1_wd  : word_t := (others => '0');
    signal trig_tdata2_we  : std_logic := '0';
    signal trig_tdata2_wd  : word_t := (others => '0');

    ---------------------------------------------------------------------------
    -- PMP storage (only elaborated when G_PMP_ENTRIES > 0)
    ---------------------------------------------------------------------------
    type pmpaddr_array_t is array (natural range <>) of word_t;
    type pmpcfg_byte_array_t is array (natural range <>) of std_logic_vector(7 downto 0);

    -- Raw CSR storage
    signal pmpaddr_reg : pmpaddr_array_t(0 to 15) := (others => (others => '0'));
    signal pmpcfg_reg  : pmpcfg_byte_array_t(0 to 15) := (others => (others => '0'));

    -- Pre-decoded regions
    signal pmp_regions_r : pmp_region_array_t(0 to 15) := (others => PMP_REGION_ZERO);

    -- Derived mip (read-only, reflects external interrupt pins)
    signal mip_val : word_t;

    -- Interrupt logic
    signal int_pending : std_logic;
    signal int_cause   : exc_code_t;

    ---------------------------------------------------------------------------
    -- CLIC registers (only when G_CLIC = true)
    ---------------------------------------------------------------------------
    signal mtvt_reg       : word_t := (others => '0');
    signal mintthresh_reg : clic_level_t := (others => '0');
    signal mil_reg        : clic_level_t := (others => '0');  -- current interrupt level
    signal clic_mode      : std_logic;  -- mtvec[1:0] = "11"

begin

    ---------------------------------------------------------------------------
    -- mstatus field extraction
    ---------------------------------------------------------------------------
    mie_bit  <= mstatus_reg(MSTATUS_MIE_BIT);
    mpie_bit <= mstatus_reg(MSTATUS_MPIE_BIT);
    mstatus_mie <= mie_bit;
    clic_mode <= '1' when G_CLIC and mtvec_reg(1 downto 0) = "11" else '0';

    -- FPU outputs
    fs_off  <= '1' when G_FPU and mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) = "00" else
               '1' when not G_FPU else '0';
    frm_out <= frm_reg when G_FPU else "000";

    ---------------------------------------------------------------------------
    -- mip (read-only): reflects external interrupt inputs
    ---------------------------------------------------------------------------
    mip_val <= (MIP_MEIP_BIT => meip_in,
                MIP_MTIP_BIT => mtip_in,
                MIP_MSIP_BIT => msip_in,
                others => '0');

    ---------------------------------------------------------------------------
    -- Interrupt detection
    -- CLIC mode: uses CLIC arbiter output
    -- Legacy mode: priority encoder (MEI > MSI > MTI)
    ---------------------------------------------------------------------------
    process(all)
    begin
        int_pending <= '0';
        int_cause   <= MCAUSE_M_TIMER;

        if G_CLIC and clic_mode = '1' then
            -- CLIC: interrupt pending from CLIC arbiter (already mie-gated)
            int_pending <= clic_irq_valid;
            int_cause   <= std_logic_vector(clic_irq_id(3 downto 0));
        else
            if mie_bit = '1' then
                if meip_in = '1' and mie_reg(MIE_MEIE_BIT) = '1' then
                    int_pending <= '1';
                    int_cause   <= MCAUSE_M_EXTERNAL;
                elsif msip_in = '1' and mie_reg(MIE_MSIE_BIT) = '1' then
                    int_pending <= '1';
                    int_cause   <= MCAUSE_M_SOFTWARE;
                elsif mtip_in = '1' and mie_reg(MIE_MTIE_BIT) = '1' then
                    int_pending <= '1';
                    int_cause   <= MCAUSE_M_TIMER;
                end if;
            end if;
        end if;
    end process;

    interrupt_pending <= int_pending;
    interrupt_cause   <= int_cause;

    ---------------------------------------------------------------------------
    -- Trap vector (mask MODE bits [1:0] to get BASE address)
    ---------------------------------------------------------------------------
    trap_vec <= mtvec_reg(31 downto 2) & "00";

    ---------------------------------------------------------------------------
    -- mtvec mode output (bit 0: 0=Direct, 1=Vectored/CLIC)
    ---------------------------------------------------------------------------
    mtvec_mode <= mtvec_reg(0);

    ---------------------------------------------------------------------------
    -- MRET PC
    ---------------------------------------------------------------------------
    mret_pc <= mepc_reg;

    ---------------------------------------------------------------------------
    -- CSR read (combinational)
    ---------------------------------------------------------------------------
    process(all)
        variable pmp_csr_idx : natural;
    begin
        case csr_rd_addr is
            when CSR_MSTATUS    =>
                -- WARL: only MIE(3), MPIE(7) writable; MPP=11 hardwired
                -- FS(14:13) and SD(31) when G_FPU
                csr_rdata <= (MSTATUS_MIE_BIT => mie_bit,
                              MSTATUS_MPIE_BIT => mpie_bit,
                              12 => '1', 11 => '1',  -- MPP = M-mode (11)
                              others => '0');
                if G_FPU then
                    csr_rdata(MSTATUS_FS_HI downto MSTATUS_FS_LO) <=
                        mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO);
                    -- SD bit: 1 when FS=Dirty ("11")
                    if mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) = "11" then
                        csr_rdata(MSTATUS_SD_BIT) <= '1';
                    end if;
                end if;
            when CSR_MISA       => csr_rdata <= MISA_VALUE;
            -- FPU CSRs
            when CSR_FFLAGS =>
                if G_FPU then
                    csr_rdata <= (4 downto 0 => fflags_reg, others => '0');
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_FRM =>
                if G_FPU then
                    csr_rdata <= (2 downto 0 => frm_reg, others => '0');
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_FCSR =>
                if G_FPU then
                    csr_rdata <= (others => '0');
                    csr_rdata(7 downto 5) <= frm_reg;
                    csr_rdata(4 downto 0) <= fflags_reg;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_MIE        =>
                -- CLIC mode: mie reads as 0
                if clic_mode = '1' then
                    csr_rdata <= (others => '0');
                else
                    csr_rdata <= mie_reg;
                end if;
            when CSR_MTVEC      => csr_rdata <= mtvec_reg;
            when CSR_MSCRATCH   => csr_rdata <= mscratch_reg;
            when CSR_MEPC       => csr_rdata <= mepc_reg;
            when CSR_MCAUSE     => csr_rdata <= mcause_reg;
            when CSR_MTVAL      => csr_rdata <= mtval_reg;
            when CSR_MIP        =>
                -- CLIC mode: mip reads as 0
                if clic_mode = '1' then
                    csr_rdata <= (others => '0');
                else
                    csr_rdata <= mip_val;
                end if;
            when CSR_MCYCLE     => csr_rdata <= std_logic_vector(mcycle_lo);
            when CSR_MINSTRET   => csr_rdata <= std_logic_vector(minstret_lo);
            when CSR_MCYCLEH    => csr_rdata <= std_logic_vector(mcycle_hi);
            when CSR_MINSTRETH  => csr_rdata <= std_logic_vector(minstret_hi);
            when CSR_MCOUNTINHIBIT => csr_rdata <= mcountinhibit_reg;
            when CSR_PMPCFG0 | CSR_PMPCFG1 | CSR_PMPCFG2 | CSR_PMPCFG3 =>
                -- Each pmpcfgN packs 4 x 8-bit entries
                if G_PMP_ENTRIES > 0 then
                    pmp_csr_idx := safe_to_nat(unsigned(csr_rd_addr(1 downto 0))) * 4;
                    csr_rdata <= pmpcfg_reg(pmp_csr_idx + 3)
                               & pmpcfg_reg(pmp_csr_idx + 2)
                               & pmpcfg_reg(pmp_csr_idx + 1)
                               & pmpcfg_reg(pmp_csr_idx + 0);
                else
                    csr_rdata <= (others => '0');
                end if;
            -- CLIC CSRs
            when CSR_MTVT =>
                if G_CLIC then
                    csr_rdata <= mtvt_reg;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_MNXTI =>
                if G_CLIC and clic_mode = '1' then
                    -- Read: if CLIC has qualifying interrupt → mtvt + 4*irq_id
                    if clic_irq_valid = '1' then
                        csr_rdata <= std_logic_vector(unsigned(mtvt_reg)
                            + shift_left(resize(unsigned(clic_irq_id), 32), 2));
                    else
                        csr_rdata <= (others => '0');
                    end if;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_MINTTHRESH =>
                if G_CLIC then
                    csr_rdata <= (others => '0');
                    csr_rdata(7 downto 0) <= std_logic_vector(mintthresh_reg);
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_MSCRATCHCSWL =>
                if G_CLIC then
                    -- Conditional swap: if mcause.mpil /= mil then return mscratch
                    if mcause_reg(23 downto 16) /= std_logic_vector(mil_reg) then
                        csr_rdata <= mscratch_reg;
                    else
                        csr_rdata <= (others => '0');  -- placeholder, rd value used
                    end if;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_MINTSTATUS =>
                if G_CLIC then
                    csr_rdata <= (others => '0');
                    csr_rdata(31 downto 24) <= std_logic_vector(mil_reg);
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_MVENDORID  => csr_rdata <= (others => '0');
            when CSR_MARCHID    => csr_rdata <= (others => '0');
            when CSR_MIMPID     => csr_rdata <= (others => '0');
            -- Debug CSRs
            when CSR_DCSR =>
                if G_DEBUG then
                    csr_rdata <= dcsr_reg;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_DPC =>
                if G_DEBUG then
                    csr_rdata <= dpc_reg;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_DSCRATCH0 =>
                if G_DEBUG then
                    csr_rdata <= dscratch0_reg;
                else
                    csr_rdata <= (others => '0');
                end if;
            -- Trigger CSRs
            when CSR_TSELECT =>
                if G_TRIGGERS > 0 then
                    csr_rdata <= tselect_rd;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_TDATA1 =>
                if G_TRIGGERS > 0 then
                    csr_rdata <= tdata1_rd;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_TDATA2 =>
                if G_TRIGGERS > 0 then
                    csr_rdata <= tdata2_rd;
                else
                    csr_rdata <= (others => '0');
                end if;
            when CSR_TDATA3 =>
                if G_TRIGGERS > 0 then
                    csr_rdata <= tdata3_rd;
                else
                    csr_rdata <= (others => '0');
                end if;
            when others         =>
                -- pmpaddr0..pmpaddr15: 0x3B0-0x3BF
                if csr_rd_addr(11 downto 4) = x"3B" and G_PMP_ENTRIES > 0 then
                    pmp_csr_idx := safe_to_nat(unsigned(csr_rd_addr(3 downto 0)));
                    if pmp_csr_idx < G_PMP_ENTRIES then
                        csr_rdata <= pmpaddr_reg(pmp_csr_idx);
                    else
                        csr_rdata <= (others => '0');
                    end if;
                else
                    csr_rdata <= (others => '0');
                end if;
        end case;
    end process;

    ---------------------------------------------------------------------------
    -- CSR write + trap entry/exit (clocked)
    ---------------------------------------------------------------------------
    process(clk)
        variable mcause_val : word_t;
        variable pmp_idx     : natural;
        variable pmp_cfg_byte : std_logic_vector(7 downto 0);
        variable pmp_locked  : boolean;
        -- Range decode variables
        variable v_addr      : unsigned(29 downto 0);
        variable v_addr_prev : unsigned(29 downto 0);
        variable v_mask      : unsigned(29 downto 0);
        variable v_lower     : unsigned(29 downto 0);
        variable v_upper     : unsigned(29 downto 0);
        variable v_mode      : std_logic_vector(1 downto 0);
        -- Flag to re-decode a specific entry
        variable need_redecode : boolean;
        variable redecode_idx  : natural;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                mstatus_reg  <= (others => '0');
                mtvec_reg    <= (others => '0');
                mepc_reg     <= (others => '0');
                mcause_reg   <= (others => '0');
                mtval_reg    <= (others => '0');
                mscratch_reg <= (others => '0');
                mie_reg      <= (others => '0');
                mcycle_lo    <= (others => '0');
                mcycle_hi    <= (others => '0');
                minstret_lo  <= (others => '0');
                minstret_hi  <= (others => '0');
                mcountinhibit_reg <= (others => '0');
                sim_halt_reg <= '0';
                if G_FPU then
                    fflags_reg <= "00000";
                    frm_reg    <= "000";
                    -- mstatus.FS reset to Initial ("01") so FP is available at boot
                    mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <= "01";
                end if;
                if G_CLIC then
                    mtvt_reg       <= (others => '0');
                    mintthresh_reg <= (others => '0');
                    mil_reg        <= (others => '0');
                end if;
                if G_DEBUG then
                    dcsr_reg      <= x"40000003";
                    dpc_reg       <= (others => '0');
                    dscratch0_reg <= (others => '0');
                end if;
                trig_tselect_we <= '0';
                trig_tdata1_we  <= '0';
                trig_tdata2_we  <= '0';
                if G_PMP_ENTRIES > 0 then
                    for i in 0 to 15 loop
                        pmpaddr_reg(i) <= (others => '0');
                        pmpcfg_reg(i)  <= (others => '0');
                        pmp_regions_r(i) <= PMP_REGION_ZERO;
                    end loop;
                end if;
            else
                -- Performance counters (gated by mcountinhibit)
                if mcountinhibit_reg(0) = '0' then
                    mcycle_lo <= mcycle_lo + 1;
                    if mcycle_lo = x"FFFFFFFF" then
                        mcycle_hi <= mcycle_hi + 1;
                    end if;
                end if;
                if commit = '1' and mcountinhibit_reg(2) = '0' then
                    minstret_lo <= minstret_lo + 1;
                    if minstret_lo = x"FFFFFFFF" then
                        minstret_hi <= minstret_hi + 1;
                    end if;
                end if;

                -- Default trigger proxy pulses off
                trig_tselect_we <= '0';
                trig_tdata1_we  <= '0';
                trig_tdata2_we  <= '0';

                -- Debug entry: save DPC and cause
                if G_DEBUG and debug_entry = '1' then
                    if G_RVC then
                        dpc_reg <= debug_entry_pc(31 downto 1) & '0';
                    else
                        dpc_reg <= debug_entry_pc(31 downto 2) & "00";
                    end if;
                    dcsr_reg(8 downto 6) <= debug_entry_cause;
                end if;

                -- DM direct CSR write port (highest priority for debug CSRs)
                if G_DEBUG and dbg_csr_we = '1' then
                    case dbg_csr_addr is
                        when CSR_DCSR =>
                            -- Only ebreakm(15) and step(2) are writable
                            dcsr_reg(15) <= dbg_csr_wdata(15);
                            dcsr_reg(2)  <= dbg_csr_wdata(2);
                        when CSR_DPC =>
                            if G_RVC then
                                dpc_reg <= dbg_csr_wdata(31 downto 1) & '0';
                            else
                                dpc_reg <= dbg_csr_wdata(31 downto 2) & "00";
                            end if;
                        when CSR_DSCRATCH0 =>
                            dscratch0_reg <= dbg_csr_wdata;
                        when CSR_MSCRATCH =>
                            mscratch_reg <= dbg_csr_wdata;
                        when CSR_MEPC =>
                            if G_RVC then
                                mepc_reg <= dbg_csr_wdata(31 downto 1) & '0';
                            else
                                mepc_reg <= dbg_csr_wdata(31 downto 2) & "00";
                            end if;
                        when CSR_MCAUSE =>
                            mcause_reg <= dbg_csr_wdata;
                        when CSR_MTVAL =>
                            mtval_reg <= dbg_csr_wdata;
                        when CSR_MSTATUS =>
                            mstatus_reg(MSTATUS_MIE_BIT)  <= dbg_csr_wdata(MSTATUS_MIE_BIT);
                            mstatus_reg(MSTATUS_MPIE_BIT) <= dbg_csr_wdata(MSTATUS_MPIE_BIT);
                            if G_FPU then
                                mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <=
                                    dbg_csr_wdata(MSTATUS_FS_HI downto MSTATUS_FS_LO);
                            end if;
                        when CSR_MIE =>
                            mie_reg <= dbg_csr_wdata;
                        when CSR_MTVEC =>
                            if G_CLIC then
                                mtvec_reg <= dbg_csr_wdata(31 downto 2) & dbg_csr_wdata(1 downto 0);
                            else
                                mtvec_reg <= dbg_csr_wdata(31 downto 2) & '0' & dbg_csr_wdata(0);
                            end if;
                        when CSR_TSELECT =>
                            trig_tselect_we <= '1';
                            trig_tselect_wd <= dbg_csr_wdata;
                        when CSR_TDATA1 =>
                            trig_tdata1_we <= '1';
                            trig_tdata1_wd <= dbg_csr_wdata;
                        when CSR_TDATA2 =>
                            trig_tdata2_we <= '1';
                            trig_tdata2_wd <= dbg_csr_wdata;
                        when others => null;
                    end case;
                end if;

                -- Trap entry has highest priority
                if trap_entry = '1' then
                    -- Save PC and cause (mask per IALIGN)
                    if G_RVC then
                        mepc_reg <= trap_pc(31 downto 1) & '0';
                    else
                        mepc_reg <= trap_pc(31 downto 2) & "00";
                    end if;

                    if G_CLIC and clic_mode = '1' and trap_is_interrupt = '1' then
                        -- CLIC extended mcause for interrupts:
                        -- [31]=1, [30]=minhv(0), [29:28]=mpp(11), [27]=mpie,
                        -- [23:16]=mpil(=mil), [11:0]=exccode(=irq_id)
                        mcause_val := (others => '0');
                        mcause_val(31) := '1';  -- interrupt
                        mcause_val(30) := '0';  -- minhv (set by SHV FSM in cpu_top)
                        mcause_val(29 downto 28) := "11";  -- mpp = M-mode
                        mcause_val(27) := mie_bit;  -- mpie
                        mcause_val(23 downto 16) := std_logic_vector(mil_reg);  -- mpil
                        mcause_val(11 downto 0) := std_logic_vector(clic_irq_id);
                        mcause_reg <= mcause_val;
                        -- Update mil to new interrupt's level
                        mil_reg <= clic_irq_level;
                    else
                        -- Standard mcause: bit 31 = interrupt flag
                        mcause_val := (others => '0');
                        mcause_val(3 downto 0) := trap_cause;
                        mcause_val(31) := trap_is_interrupt;
                        mcause_reg <= mcause_val;
                    end if;

                    mtval_reg <= trap_value;

                    -- Save MIE to MPIE, clear MIE
                    mstatus_reg(MSTATUS_MPIE_BIT) <= mie_bit;
                    mstatus_reg(MSTATUS_MIE_BIT)  <= '0';

                elsif mret_exec = '1' then
                    if G_CLIC and clic_mode = '1' then
                        -- CLIC MRET: restore mil from mcause.mpil
                        mil_reg <= unsigned(mcause_reg(23 downto 16));
                        -- Restore MIE from mcause.mpie (bit 27)
                        mstatus_reg(MSTATUS_MIE_BIT)  <= mcause_reg(27);
                        mstatus_reg(MSTATUS_MPIE_BIT) <= '1';
                    else
                        -- Standard MRET: restore MIE from MPIE, set MPIE=1
                        mstatus_reg(MSTATUS_MIE_BIT)  <= mpie_bit;
                        mstatus_reg(MSTATUS_MPIE_BIT) <= '1';
                    end if;

                elsif csr_we = '1' then
                    case csr_wr_addr is
                        when CSR_MSTATUS    =>
                            -- WARL: only MIE(3) and MPIE(7) writable
                            mstatus_reg(MSTATUS_MIE_BIT) <= csr_wdata(MSTATUS_MIE_BIT);
                            mstatus_reg(MSTATUS_MPIE_BIT) <= csr_wdata(MSTATUS_MPIE_BIT);
                            -- FS field writable when G_FPU
                            if G_FPU then
                                mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <=
                                    csr_wdata(MSTATUS_FS_HI downto MSTATUS_FS_LO);
                            end if;
                        when CSR_MIE        =>
                            -- CLIC mode: writes ignored
                            if clic_mode = '0' then
                                mie_reg <= csr_wdata;
                            end if;
                        when CSR_MTVEC      =>
                            if G_CLIC then
                                -- CLIC: mode 11 is valid (CLIC mode)
                                mtvec_reg <= csr_wdata(31 downto 2) & csr_wdata(1 downto 0);
                            else
                                -- WARL: bit 1 always 0 (modes 2,3 reserved)
                                mtvec_reg <= csr_wdata(31 downto 2) & '0' & csr_wdata(0);
                            end if;
                        when CSR_MSCRATCH   => mscratch_reg <= csr_wdata;
                        when CSR_MEPC       =>
                            -- WARL: bit[0] always 0; bit[1] writable when G_RVC
                            if G_RVC then
                                mepc_reg <= csr_wdata(31 downto 1) & '0';
                            else
                                mepc_reg <= csr_wdata(31 downto 2) & "00";
                            end if;
                        when CSR_MCAUSE     => mcause_reg <= csr_wdata;
                        when CSR_MTVAL      => mtval_reg <= csr_wdata;
                        when CSR_MCYCLE     => mcycle_lo <= unsigned(csr_wdata);
                        when CSR_MCYCLEH    => mcycle_hi <= unsigned(csr_wdata);
                        when CSR_MINSTRET   => minstret_lo <= unsigned(csr_wdata);
                        when CSR_MINSTRETH  => minstret_hi <= unsigned(csr_wdata);
                        when CSR_MCOUNTINHIBIT =>
                            mcountinhibit_reg <= csr_wdata and MCOUNTINHIBIT_MASK;
                        when CSR_SIM_HALT   => sim_halt_reg <= '1';
                        -- FPU CSRs
                        when CSR_FFLAGS =>
                            if G_FPU then
                                fflags_reg <= csr_wdata(4 downto 0);
                                mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <= "11";
                            end if;
                        when CSR_FRM =>
                            if G_FPU then
                                frm_reg <= csr_wdata(2 downto 0);
                                mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <= "11";
                            end if;
                        when CSR_FCSR =>
                            if G_FPU then
                                frm_reg    <= csr_wdata(7 downto 5);
                                fflags_reg <= csr_wdata(4 downto 0);
                                mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <= "11";
                            end if;
                        -- CLIC CSRs
                        when CSR_MTVT =>
                            if G_CLIC then
                                -- Alignment: must be >= max(64, 4*NUM_IRQ)
                                -- WARL: low 6 bits always 0 (64-byte aligned minimum)
                                mtvt_reg <= csr_wdata(31 downto 6) & "000000";
                            end if;
                        when CSR_MNXTI =>
                            if G_CLIC and clic_mode = '1' then
                                -- Write side-effect: if CLIC has qualifying interrupt,
                                -- update mcause.exccode and mil
                                if clic_irq_valid = '1' then
                                    mcause_reg(11 downto 0) <= std_logic_vector(clic_irq_id);
                                    mcause_reg(23 downto 16) <= std_logic_vector(mil_reg);
                                    mil_reg <= clic_irq_level;
                                end if;
                                -- CSRRSI applies immediate to mstatus (sets MIE)
                                -- The pipeline CSR logic handles the RMW; wdata has
                                -- the new mstatus value after set-immediate.
                                mstatus_reg(MSTATUS_MIE_BIT) <= csr_wdata(MSTATUS_MIE_BIT);
                                mstatus_reg(MSTATUS_MPIE_BIT) <= csr_wdata(MSTATUS_MPIE_BIT);
                            end if;
                        when CSR_MINTTHRESH =>
                            if G_CLIC then
                                mintthresh_reg <= unsigned(csr_wdata(7 downto 0));
                            end if;
                        when CSR_MSCRATCHCSWL =>
                            if G_CLIC then
                                -- Conditional swap: if mcause.mpil /= mil, swap rd↔mscratch
                                if mcause_reg(23 downto 16) /= std_logic_vector(mil_reg) then
                                    mscratch_reg <= csr_wdata;  -- rd→mscratch (wdata = old rd)
                                    -- csr_rdata already returns mscratch→rd
                                end if;
                            end if;
                        -- Debug CSRs (pipeline write, only in debug mode)
                        when CSR_DCSR =>
                            if G_DEBUG and debug_mode = '1' then
                                dcsr_reg(15) <= csr_wdata(15);  -- ebreakm
                                dcsr_reg(2)  <= csr_wdata(2);   -- step
                            end if;
                        when CSR_DPC =>
                            if G_DEBUG and debug_mode = '1' then
                                if G_RVC then
                                    dpc_reg <= csr_wdata(31 downto 1) & '0';
                                else
                                    dpc_reg <= csr_wdata(31 downto 2) & "00";
                                end if;
                            end if;
                        when CSR_DSCRATCH0 =>
                            if G_DEBUG and debug_mode = '1' then
                                dscratch0_reg <= csr_wdata;
                            end if;
                        -- Trigger CSRs
                        when CSR_TSELECT =>
                            if G_TRIGGERS > 0 then
                                trig_tselect_we <= '1';
                                trig_tselect_wd <= csr_wdata;
                            end if;
                        when CSR_TDATA1 =>
                            if G_TRIGGERS > 0 then
                                trig_tdata1_we <= '1';
                                trig_tdata1_wd <= csr_wdata;
                            end if;
                        when CSR_TDATA2 =>
                            if G_TRIGGERS > 0 then
                                trig_tdata2_we <= '1';
                                trig_tdata2_wd <= csr_wdata;
                            end if;
                        when CSR_PMPCFG0 | CSR_PMPCFG1 | CSR_PMPCFG2 | CSR_PMPCFG3 =>
                            if G_PMP_ENTRIES > 0 then
                                pmp_idx := safe_to_nat(unsigned(csr_wr_addr(1 downto 0))) * 4;
                                for b in 0 to 3 loop
                                    if pmp_idx + b < G_PMP_ENTRIES then
                                        -- Check lock: L=1 -> ignore writes
                                        pmp_locked := pmpcfg_reg(pmp_idx + b)(7) = '1';
                                        if not pmp_locked then
                                            pmp_cfg_byte := csr_wdata(b*8+7 downto b*8);
                                            -- WARL: W=1 requires R=1; force W=0 when R=0
                                            if pmp_cfg_byte(1) = '1' and pmp_cfg_byte(0) = '0' then
                                                pmp_cfg_byte(1) := '0';
                                            end if;
                                            -- WARL: bits 6:5 reserved, always 0
                                            pmp_cfg_byte(6 downto 5) := "00";
                                            pmpcfg_reg(pmp_idx + b) <= pmp_cfg_byte;
                                        end if;
                                    end if;
                                end loop;
                            end if;
                        when others         =>
                            -- pmpaddr0..15: 0x3B0-0x3BF
                            if csr_wr_addr(11 downto 4) = x"3B" and G_PMP_ENTRIES > 0 then
                                pmp_idx := safe_to_nat(unsigned(csr_wr_addr(3 downto 0)));
                                if pmp_idx < G_PMP_ENTRIES then
                                    -- Lock check: own entry locked
                                    pmp_locked := pmpcfg_reg(pmp_idx)(7) = '1';
                                    -- TOR cross-lock: if entry i+1 is TOR and locked, addr i is also locked
                                    if not pmp_locked and pmp_idx + 1 < G_PMP_ENTRIES then
                                        if pmpcfg_reg(pmp_idx + 1)(7) = '1'
                                           and pmpcfg_reg(pmp_idx + 1)(4 downto 3) = PMP_TOR then
                                            pmp_locked := true;
                                        end if;
                                    end if;
                                    if not pmp_locked then
                                        pmpaddr_reg(pmp_idx) <= csr_wdata;
                                    end if;
                                end if;
                            end if;
                    end case;
                end if;

                ---------------------------------------------------------------
                -- FPU exception flag accumulation (OR in new flags)
                ---------------------------------------------------------------
                if G_FPU then
                    if fp_flags_we = '1' then
                        fflags_reg <= fflags_reg or fp_flags_in;
                        mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <= "11";
                    end if;
                    -- Set FS=Dirty on any FP register writeback
                    if fp_dirty = '1' then
                        mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) <= "11";
                    end if;
                end if;

                ---------------------------------------------------------------
                -- PMP range pre-decode (runs every cycle, updates from regs)
                -- Off critical path: decode from registered values
                ---------------------------------------------------------------
                if G_PMP_ENTRIES > 0 then
                    for i in 0 to G_PMP_ENTRIES - 1 loop
                        v_mode := pmpcfg_reg(i)(4 downto 3);
                        v_addr := unsigned(pmpaddr_reg(i)(29 downto 0));

                        case v_mode is
                            when PMP_OFF =>
                                v_lower := (others => '0');
                                v_upper := (others => '0');
                            when PMP_TOR =>
                                if i = 0 then
                                    v_lower := (others => '0');
                                else
                                    v_lower := unsigned(pmpaddr_reg(i-1)(29 downto 0));
                                end if;
                                v_upper := v_addr;
                            when PMP_NA4 =>
                                v_lower := v_addr;
                                v_upper := v_addr + 1;
                            when others =>  -- PMP_NAPOT
                                -- mask = addr XOR (addr + 1): finds lowest differing bit
                                v_mask := v_addr xor (v_addr + 1);
                                v_lower := v_addr and not v_mask;
                                v_upper := v_lower + v_mask + 1;
                        end case;

                        pmp_regions_r(i).lower <= v_lower;
                        pmp_regions_r(i).upper <= v_upper;
                        pmp_regions_r(i).cfg.L <= pmpcfg_reg(i)(7);
                        pmp_regions_r(i).cfg.A <= pmpcfg_reg(i)(4 downto 3);
                        pmp_regions_r(i).cfg.X <= pmpcfg_reg(i)(2);
                        pmp_regions_r(i).cfg.W <= pmpcfg_reg(i)(1);
                        pmp_regions_r(i).cfg.R <= pmpcfg_reg(i)(0);
                    end loop;
                end if;
            end if;
        end if;
    end process;

    sim_halt <= sim_halt_reg;

    -- PMP regions output
    pmp_regions <= pmp_regions_r;

    ---------------------------------------------------------------------------
    -- Debug CSR outputs
    ---------------------------------------------------------------------------
    gen_debug_out : if G_DEBUG generate
        dpc_out         <= dpc_reg;
        ebreak_to_debug <= dcsr_reg(15);  -- ebreakm
        dcsr_step_out   <= dcsr_reg(2);   -- step
    end generate;
    gen_no_debug_out : if not G_DEBUG generate
        dpc_out         <= (others => '0');
        ebreak_to_debug <= '0';
        dcsr_step_out   <= '0';
    end generate;

    ---------------------------------------------------------------------------
    -- Trigger CSR proxy outputs
    ---------------------------------------------------------------------------
    tselect_we <= trig_tselect_we;
    tselect_wd <= trig_tselect_wd;
    tdata1_we  <= trig_tdata1_we;
    tdata1_wd  <= trig_tdata1_wd;
    tdata2_we  <= trig_tdata2_we;
    tdata2_wd  <= trig_tdata2_wd;

    ---------------------------------------------------------------------------
    -- Debug CSR direct port (from DM, combinational read + clocked write)
    ---------------------------------------------------------------------------
    process(all)
    begin
        dbg_csr_rdata <= (others => '0');
        if G_DEBUG then
            case dbg_csr_addr is
                when CSR_MSTATUS =>
                    dbg_csr_rdata <= (MSTATUS_MIE_BIT => mie_bit,
                                     MSTATUS_MPIE_BIT => mpie_bit,
                                     12 => '1', 11 => '1',
                                     others => '0');
                    if G_FPU then
                        dbg_csr_rdata(MSTATUS_FS_HI downto MSTATUS_FS_LO) <=
                            mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO);
                        if mstatus_reg(MSTATUS_FS_HI downto MSTATUS_FS_LO) = "11" then
                            dbg_csr_rdata(MSTATUS_SD_BIT) <= '1';
                        end if;
                    end if;
                when CSR_MISA       => dbg_csr_rdata <= MISA_VALUE;
                when CSR_MIE        => dbg_csr_rdata <= mie_reg;
                when CSR_MTVEC      => dbg_csr_rdata <= mtvec_reg;
                when CSR_MSCRATCH   => dbg_csr_rdata <= mscratch_reg;
                when CSR_MEPC       => dbg_csr_rdata <= mepc_reg;
                when CSR_MCAUSE     => dbg_csr_rdata <= mcause_reg;
                when CSR_MTVAL      => dbg_csr_rdata <= mtval_reg;
                when CSR_MIP        => dbg_csr_rdata <= mip_val;
                when CSR_DCSR       => dbg_csr_rdata <= dcsr_reg;
                when CSR_DPC        => dbg_csr_rdata <= dpc_reg;
                when CSR_DSCRATCH0  => dbg_csr_rdata <= dscratch0_reg;
                when CSR_TSELECT    => dbg_csr_rdata <= tselect_rd;
                when CSR_TDATA1     => dbg_csr_rdata <= tdata1_rd;
                when CSR_TDATA2     => dbg_csr_rdata <= tdata2_rd;
                when CSR_TDATA3     => dbg_csr_rdata <= tdata3_rd;
                when CSR_MCYCLE     => dbg_csr_rdata <= std_logic_vector(mcycle_lo);
                when CSR_MINSTRET   => dbg_csr_rdata <= std_logic_vector(minstret_lo);
                when CSR_MCYCLEH    => dbg_csr_rdata <= std_logic_vector(mcycle_hi);
                when CSR_MINSTRETH  => dbg_csr_rdata <= std_logic_vector(minstret_hi);
                when others         => dbg_csr_rdata <= (others => '0');
            end case;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- CLIC outputs
    ---------------------------------------------------------------------------
    gen_clic_out : if G_CLIC generate
        clic_mode_out <= clic_mode;
        mil_out     <= mil_reg;
        thresh_out  <= mintthresh_reg;
        mtvt_out    <= mtvt_reg;
        shv_vec_addr <= std_logic_vector(unsigned(mtvt_reg)
                        + shift_left(resize(unsigned(clic_irq_id), 32), 2));
        shv_active   <= clic_irq_shv;
    end generate;
    gen_no_clic_out : if not G_CLIC generate
        mil_out      <= (others => '0');
        thresh_out   <= (others => '0');
        mtvt_out     <= (others => '0');
        shv_vec_addr <= (others => '0');
        shv_active   <= '0';
        clic_mode_out <= '0';
    end generate;

    ---------------------------------------------------------------------------
    -- Illegal CSR detection: 0x7B0-0x7B3 when not in debug mode
    ---------------------------------------------------------------------------
    dbg_csr_illegal <= '1' when G_DEBUG
                                and csr_rd_addr(11 downto 2) = "0111101100"
                                and debug_mode = '0'
                       else '0';

end architecture rtl;
