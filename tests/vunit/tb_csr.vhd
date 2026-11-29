-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I CSR Module Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_csr is
end entity tb_csr;

architecture sim of tb_csr is

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '1';

    signal csr_addr  : std_logic_vector(11 downto 0) := (others => '0');
    signal csr_we    : std_logic := '0';
    signal csr_wdata : word_t := (others => '0');
    signal csr_rdata : word_t;

    signal sim_halt  : std_logic;

    signal trap_entry        : std_logic := '0';
    signal trap_pc           : word_t := (others => '0');
    signal trap_cause        : exc_code_t := EXC_NONE;
    signal trap_value        : word_t := (others => '0');
    signal trap_is_interrupt : std_logic := '0';

    signal mret_exec : std_logic := '0';
    signal mret_pc   : word_t;

    signal commit    : std_logic := '0';
    signal mtip_in   : std_logic := '0';
    signal meip_in   : std_logic := '0';
    signal msip_in   : std_logic := '0';

    signal interrupt_pending : std_logic;
    signal interrupt_cause   : exc_code_t;
    signal trap_vec          : word_t;
    signal mstatus_mie       : std_logic;
    signal mtvec_mode        : std_logic;
    signal pmp_regions       : pmp_region_array_t(0 to 15);

    constant CLK_PERIOD : time := 10 ns;

    -- CSR addresses
    constant CSR_MSTATUS  : std_logic_vector(11 downto 0) := x"300";
    constant CSR_MISA     : std_logic_vector(11 downto 0) := x"301";
    constant CSR_MIE      : std_logic_vector(11 downto 0) := x"304";
    constant CSR_MTVEC    : std_logic_vector(11 downto 0) := x"305";
    constant CSR_MSCRATCH : std_logic_vector(11 downto 0) := x"340";
    constant CSR_MEPC     : std_logic_vector(11 downto 0) := x"341";
    constant CSR_MCAUSE   : std_logic_vector(11 downto 0) := x"342";
    constant CSR_MTVAL    : std_logic_vector(11 downto 0) := x"343";
    constant CSR_MIP      : std_logic_vector(11 downto 0) := x"344";
    constant CSR_MCYCLE   : std_logic_vector(11 downto 0) := x"B00";
    constant CSR_MINSTRET : std_logic_vector(11 downto 0) := x"B02";
    constant CSR_MCYCLEH  : std_logic_vector(11 downto 0) := x"B80";
    constant CSR_MINSTRETH: std_logic_vector(11 downto 0) := x"B82";
    constant CSR_MCOUNTINHIBIT : std_logic_vector(11 downto 0) := x"320";
    constant CSR_MVENDORID : std_logic_vector(11 downto 0) := x"F11";
    constant CSR_MARCHID   : std_logic_vector(11 downto 0) := x"F12";
    constant CSR_MIMPID    : std_logic_vector(11 downto 0) := x"F13";
    constant CSR_MHARTID  : std_logic_vector(11 downto 0) := x"F14";
    constant CSR_PMPCFG0  : std_logic_vector(11 downto 0) := x"3A0";
    constant CSR_PMPADDR0 : std_logic_vector(11 downto 0) := x"3B0";
    constant CSR_PMPADDR1 : std_logic_vector(11 downto 0) := x"3B1";
    constant CSR_PMPADDR2 : std_logic_vector(11 downto 0) := x"3B2";
    constant CSR_PMPADDR3 : std_logic_vector(11 downto 0) := x"3B3";
    constant CSR_SIM_HALT : std_logic_vector(11 downto 0) := x"7C0";

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

    procedure write_csr(
        signal addr : out std_logic_vector(11 downto 0);
        signal we   : out std_logic;
        signal wdata: out word_t;
        csr  : std_logic_vector(11 downto 0);
        val  : word_t
    ) is
    begin
        addr <= csr; we <= '1'; wdata <= val;
        wait for CLK_PERIOD;
        we <= '0';
    end procedure;

    procedure read_csr(
        signal addr : out std_logic_vector(11 downto 0);
        csr  : std_logic_vector(11 downto 0)
    ) is
    begin
        addr <= csr;
        wait for 1 ns;
    end procedure;

begin

    dut : entity work.quartz_csr
        generic map (G_PMP_ENTRIES => 4)
        port map (
            clk => clk, rst => rst,
            csr_rd_addr => csr_addr, csr_wr_addr => csr_addr,
            csr_we => csr_we,
            csr_wdata => csr_wdata, csr_rdata => csr_rdata,
            sim_halt => sim_halt,
            trap_entry => trap_entry, trap_pc => trap_pc,
            trap_cause => trap_cause, trap_value => trap_value,
            trap_is_interrupt => trap_is_interrupt,
            mret_exec => mret_exec, mret_pc => mret_pc,
            commit => commit, mtip_in => mtip_in,
            meip_in => meip_in, msip_in => msip_in,
            interrupt_pending => interrupt_pending,
            interrupt_cause => interrupt_cause,
            trap_vec => trap_vec, mstatus_mie => mstatus_mie,
            mtvec_mode => mtvec_mode,
            pmp_regions => pmp_regions
        );

    clk <= not clk after CLK_PERIOD / 2;

    stim_proc : process
    begin
        -- Reset
        rst <= '1'; wait for CLK_PERIOD * 3;
        rst <= '0'; wait for CLK_PERIOD;

        -----------------------------------------------------------------------
        -- READ-ONLY CSRS
        -----------------------------------------------------------------------
        report "=== READ-ONLY ===" severity note;

        -- misa: RV32I = bit 8 set, MXL=01 (32-bit)
        read_csr(csr_addr, CSR_MISA);
        check(csr_rdata(8) = '1', "misa bit I");
        check(csr_rdata(31 downto 30) = "01", "misa MXL=32bit");

        -- mhartid = 0
        read_csr(csr_addr, CSR_MHARTID);
        check(csr_rdata = x"00000000", "mhartid=0");

        -----------------------------------------------------------------------
        -- R/W CSRS: mscratch
        -----------------------------------------------------------------------
        report "=== MSCRATCH ===" severity note;

        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSCRATCH, x"DEADBEEF");
        read_csr(csr_addr, CSR_MSCRATCH);
        check(csr_rdata = x"DEADBEEF", "mscratch write/read");

        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSCRATCH, x"00000000");
        read_csr(csr_addr, CSR_MSCRATCH);
        check(csr_rdata = x"00000000", "mscratch clear");

        -----------------------------------------------------------------------
        -- MTVEC
        -----------------------------------------------------------------------
        report "=== MTVEC ===" severity note;

        write_csr(csr_addr, csr_we, csr_wdata, CSR_MTVEC, x"80001000");
        read_csr(csr_addr, CSR_MTVEC);
        check(csr_rdata = x"80001000", "mtvec write/read");
        check(trap_vec = x"80001000", "trap_vec output");

        -----------------------------------------------------------------------
        -- MSTATUS: MIE/MPIE
        -----------------------------------------------------------------------
        report "=== MSTATUS ===" severity note;

        -- Enable MIE (bit 3)
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000008");
        read_csr(csr_addr, CSR_MSTATUS);
        check(csr_rdata(3) = '1', "mstatus MIE set");
        check(mstatus_mie = '1', "mstatus_mie output");

        -- Disable MIE
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000000");
        check(mstatus_mie = '0', "mstatus_mie cleared");

        -----------------------------------------------------------------------
        -- TRAP ENTRY
        -----------------------------------------------------------------------
        report "=== TRAP ENTRY ===" severity note;

        -- Enable MIE first
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000008");

        -- Trigger trap
        trap_entry <= '1'; trap_pc <= x"80000100";
        trap_cause <= EXC_ILLEGAL_INSTR; trap_value <= x"DEADBEEF";
        trap_is_interrupt <= '0';
        wait for CLK_PERIOD;
        trap_entry <= '0';

        -- Check mepc
        read_csr(csr_addr, CSR_MEPC);
        check(csr_rdata = x"80000100", "mepc = trap_pc");

        -- Check mcause
        read_csr(csr_addr, CSR_MCAUSE);
        check(csr_rdata(3 downto 0) = EXC_ILLEGAL_INSTR, "mcause = illegal");
        check(csr_rdata(31) = '0', "mcause not interrupt");

        -- Check mtval
        read_csr(csr_addr, CSR_MTVAL);
        check(csr_rdata = x"DEADBEEF", "mtval = trap_value");

        -- MIE should be cleared, MPIE should have old MIE
        read_csr(csr_addr, CSR_MSTATUS);
        check(csr_rdata(3) = '0', "trap clears MIE");
        check(csr_rdata(7) = '1', "trap saves MIE to MPIE");

        -----------------------------------------------------------------------
        -- MRET
        -----------------------------------------------------------------------
        report "=== MRET ===" severity note;

        -- Write mepc for mret target
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MEPC, x"80000200");

        mret_exec <= '1';
        wait for CLK_PERIOD;
        mret_exec <= '0';

        check(mret_pc = x"80000200", "mret_pc = mepc");

        -- MPIE should be restored to MIE, MPIE set to 1
        read_csr(csr_addr, CSR_MSTATUS);
        check(csr_rdata(3) = '1', "mret restores MIE from MPIE");
        check(csr_rdata(7) = '1', "mret sets MPIE=1");

        -----------------------------------------------------------------------
        -- TIMER INTERRUPT
        -----------------------------------------------------------------------
        report "=== TIMER INTERRUPT ===" severity note;

        -- Enable MIE and MTIE
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000008");
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MIE, x"00000080");  -- MTIE = bit 7

        mtip_in <= '1'; wait for 1 ns;
        check(interrupt_pending = '1', "timer interrupt pending");

        mtip_in <= '0'; wait for 1 ns;
        check(interrupt_pending = '0', "timer interrupt cleared");

        -----------------------------------------------------------------------
        -- MCYCLE auto-increment
        -----------------------------------------------------------------------
        report "=== MCYCLE ===" severity note;

        read_csr(csr_addr, CSR_MCYCLE);
        check(unsigned(csr_rdata) >= 1, "mcycle incremented");
        wait for CLK_PERIOD;
        wait for CLK_PERIOD;

        -- MCYCLEH should be 0 (counter far too small to wrap)
        read_csr(csr_addr, CSR_MCYCLEH);
        check(csr_rdata = x"00000000", "mcycleh=0 (no wrap)");

        -----------------------------------------------------------------------
        -- MINSTRET
        -----------------------------------------------------------------------
        report "=== MINSTRET ===" severity note;

        write_csr(csr_addr, csr_we, csr_wdata, CSR_MINSTRET, x"00000000");
        commit <= '1'; wait for CLK_PERIOD;
        commit <= '1'; wait for CLK_PERIOD;
        commit <= '0'; wait for CLK_PERIOD;
        read_csr(csr_addr, CSR_MINSTRET);
        check(unsigned(csr_rdata) >= 2, "minstret incremented");

        -- MINSTRETH should be 0 (counter far too small to wrap)
        read_csr(csr_addr, CSR_MINSTRETH);
        check(csr_rdata = x"00000000", "minstreth=0 (no wrap)");

        -----------------------------------------------------------------------
        -- CSR WARL MASKS
        -----------------------------------------------------------------------
        report "=== WARL MASKS ===" severity note;

        -- mstatus WARL: write 0xFFFFFFFF, only bits 3,7 should be set
        -- Read should also show MPP=11 (bits 12:11)
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"FFFFFFFF");
        read_csr(csr_addr, CSR_MSTATUS);
        check(csr_rdata(3) = '1', "mstatus WARL MIE set");
        check(csr_rdata(7) = '1', "mstatus WARL MPIE set");
        check(csr_rdata(12 downto 11) = "11", "mstatus MPP=11 hardwired");
        check(csr_rdata(2 downto 0) = "000", "mstatus low bits masked");
        check(csr_rdata(6 downto 4) = "000", "mstatus bits 6:4 masked");
        check(csr_rdata(10 downto 8) = "000", "mstatus bits 10:8 masked");
        check(csr_rdata(31 downto 13) = "0000000000000000000", "mstatus high bits masked");

        -- mepc WARL: low 2 bits always zero
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MEPC, x"80000103");
        read_csr(csr_addr, CSR_MEPC);
        check(csr_rdata = x"80000100", "mepc low 2 bits masked");

        write_csr(csr_addr, csr_we, csr_wdata, CSR_MEPC, x"FFFFFFFF");
        read_csr(csr_addr, CSR_MEPC);
        check(csr_rdata(1 downto 0) = "00", "mepc WARL all-ones");

        -- mtvec: trap_vec masks MODE bits
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MTVEC, x"80001003");
        check(trap_vec = x"80001000", "trap_vec MODE masked");

        -----------------------------------------------------------------------
        -- MULTIPLE INTERRUPT SOURCES
        -----------------------------------------------------------------------
        report "=== MULTIPLE INTERRUPTS ===" severity note;

        -- Reset all interrupts and enable MIE
        mtip_in <= '0'; meip_in <= '0'; msip_in <= '0';
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000008");

        -- External interrupt: MEIE=bit 11
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MIE, x"00000800");
        meip_in <= '1'; wait for 1 ns;
        check(interrupt_pending = '1', "external interrupt pending");
        check(interrupt_cause = x"B", "external interrupt cause=0xB");

        meip_in <= '0'; wait for 1 ns;
        check(interrupt_pending = '0', "external interrupt cleared");

        -- Software interrupt: MSIE=bit 3
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MIE, x"00000008");
        msip_in <= '1'; wait for 1 ns;
        check(interrupt_pending = '1', "software interrupt pending");
        check(interrupt_cause = x"3", "software interrupt cause=0x3");

        msip_in <= '0'; wait for 1 ns;
        check(interrupt_pending = '0', "software interrupt cleared");

        -- Priority: MEI > MSI > MTI (all enabled, all pending)
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MIE, x"00000888");
        meip_in <= '1'; msip_in <= '1'; mtip_in <= '1'; wait for 1 ns;
        check(interrupt_pending = '1', "all 3 pending");
        check(interrupt_cause = x"B", "MEI wins priority");

        -- Remove MEI: MSI should win
        meip_in <= '0'; wait for 1 ns;
        check(interrupt_cause = x"3", "MSI wins when MEI gone");

        -- Remove MSI: MTI should win
        msip_in <= '0'; wait for 1 ns;
        check(interrupt_cause = x"7", "MTI wins when MEI+MSI gone");

        -- Disabled MEIE blocks external interrupt
        mtip_in <= '0';
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MIE, x"00000080");  -- only MTIE
        meip_in <= '1'; wait for 1 ns;
        check(interrupt_pending = '0', "disabled MEIE blocks ext int");
        meip_in <= '0';

        -- MIP reflects all three sources
        mtip_in <= '1'; meip_in <= '1'; msip_in <= '1';
        read_csr(csr_addr, CSR_MIP);
        check(csr_rdata(7) = '1', "MIP.MTIP reflects mtip_in");
        check(csr_rdata(11) = '1', "MIP.MEIP reflects meip_in");
        check(csr_rdata(3) = '1', "MIP.MSIP reflects msip_in");
        mtip_in <= '0'; meip_in <= '0'; msip_in <= '0';

        -----------------------------------------------------------------------
        -- MCYCLE/MINSTRET WRITABILITY
        -----------------------------------------------------------------------
        report "=== COUNTER WRITABILITY ===" severity note;

        -- Write 0x42 to MINSTRET, immediately read back
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MINSTRET, x"00000042");
        commit <= '0';  -- no commit to avoid increment
        read_csr(csr_addr, CSR_MINSTRET);
        check(csr_rdata = x"00000042", "minstret write/read 0x42");

        -- Write 0xDEAD to MINSTRETH, read back
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MINSTRETH, x"0000DEAD");
        read_csr(csr_addr, CSR_MINSTRETH);
        check(csr_rdata = x"0000DEAD", "minstreth write/read 0xDEAD");

        -- Write 0x100 to MCYCLE, wait 3 cycles, read back (should be 0x103)
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MCYCLE, x"00000100");
        wait for CLK_PERIOD * 3;
        read_csr(csr_addr, CSR_MCYCLE);
        check(csr_rdata = x"00000103", "mcycle write + 3 auto-increments");

        -- Write 0xBEEF to MCYCLEH, read back
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MCYCLEH, x"0000BEEF");
        read_csr(csr_addr, CSR_MCYCLEH);
        check(csr_rdata = x"0000BEEF", "mcycleh write/read 0xBEEF");

        -----------------------------------------------------------------------
        -- VENDOR ID CSRS (read-only, always 0)
        -----------------------------------------------------------------------
        report "=== VENDOR ID CSRS ===" severity note;

        read_csr(csr_addr, CSR_MVENDORID);
        check(csr_rdata = x"00000000", "mvendorid=0");

        read_csr(csr_addr, CSR_MARCHID);
        check(csr_rdata = x"00000000", "marchid=0");

        read_csr(csr_addr, CSR_MIMPID);
        check(csr_rdata = x"00000000", "mimpid=0");

        -- Write to mvendorid should be ignored (read-only)
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MVENDORID, x"DEADBEEF");
        read_csr(csr_addr, CSR_MVENDORID);
        check(csr_rdata = x"00000000", "mvendorid still 0 after write");

        -----------------------------------------------------------------------
        -- MCOUNTINHIBIT
        -----------------------------------------------------------------------
        report "=== MCOUNTINHIBIT ===" severity note;

        -- WARL mask: write all-ones, read back only bits 0,2 = 0x5
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MCOUNTINHIBIT, x"FFFFFFFF");
        read_csr(csr_addr, CSR_MCOUNTINHIBIT);
        check(csr_rdata = x"00000005", "mcountinhibit WARL mask");

        -- CY=1 inhibits mcycle: record value, wait, check unchanged
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MCYCLE, x"00000200");
        wait for CLK_PERIOD * 3;
        read_csr(csr_addr, CSR_MCYCLE);
        check(csr_rdata = x"00000200", "mcycle inhibited by CY=1");

        -- IR=1 inhibits minstret: record value, commit, check unchanged
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MINSTRET, x"00000100");
        commit <= '1'; wait for CLK_PERIOD;
        commit <= '1'; wait for CLK_PERIOD;
        commit <= '0';
        read_csr(csr_addr, CSR_MINSTRET);
        check(csr_rdata = x"00000100", "minstret inhibited by IR=1");

        -- Clear mcountinhibit: counters resume
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MCOUNTINHIBIT, x"00000000");

        write_csr(csr_addr, csr_we, csr_wdata, CSR_MCYCLE, x"00000300");
        wait for CLK_PERIOD * 3;
        read_csr(csr_addr, CSR_MCYCLE);
        check(csr_rdata = x"00000303", "mcycle resumes after CY cleared");

        write_csr(csr_addr, csr_we, csr_wdata, CSR_MINSTRET, x"00000400");
        commit <= '1'; wait for CLK_PERIOD;
        commit <= '1'; wait for CLK_PERIOD;
        commit <= '0';
        read_csr(csr_addr, CSR_MINSTRET);
        check(unsigned(csr_rdata) >= x"00000402", "minstret resumes after IR cleared");

        -----------------------------------------------------------------------
        -- VECTORED MTVEC
        -----------------------------------------------------------------------
        report "=== VECTORED MTVEC ===" severity note;

        -- WARL: mode=2 rejected (bit 1 forced to 0), becomes mode=0
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MTVEC, x"80002002");
        read_csr(csr_addr, CSR_MTVEC);
        check(csr_rdata = x"80002000", "mtvec WARL rejects mode=2");
        check(mtvec_mode = '0', "mtvec_mode=0 for mode=2 write");

        -- WARL: mode=3 rejected (bit 1 forced to 0), becomes mode=1
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MTVEC, x"80003003");
        read_csr(csr_addr, CSR_MTVEC);
        check(csr_rdata = x"80003001", "mtvec WARL rejects mode=3, keeps bit 0");
        check(mtvec_mode = '1', "mtvec_mode=1 for mode=3 write");

        -- mode=1 (vectored) accepted
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MTVEC, x"80004001");
        read_csr(csr_addr, CSR_MTVEC);
        check(csr_rdata = x"80004001", "mtvec vectored mode=1 accepted");
        check(mtvec_mode = '1', "mtvec_mode=1 output");
        check(trap_vec = x"80004000", "trap_vec base unaffected by mode");

        -- mode=0 (direct) accepted
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MTVEC, x"80005000");
        read_csr(csr_addr, CSR_MTVEC);
        check(csr_rdata = x"80005000", "mtvec direct mode=0 accepted");
        check(mtvec_mode = '0', "mtvec_mode=0 output");

        -----------------------------------------------------------------------
        -- PMP CSR READ/WRITE
        -----------------------------------------------------------------------
        report "=== PMP CSRS ===" severity note;

        -- pmpcfg0 read: initial value = 0
        read_csr(csr_addr, CSR_PMPCFG0);
        check(csr_rdata = x"00000000", "pmpcfg0 initial = 0");

        -- pmpaddr0 write/read
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPADDR0, x"20000000");
        read_csr(csr_addr, CSR_PMPADDR0);
        check(csr_rdata = x"20000000", "pmpaddr0 write/read");

        -- pmpaddr1 write/read
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPADDR1, x"20001000");
        read_csr(csr_addr, CSR_PMPADDR1);
        check(csr_rdata = x"20001000", "pmpaddr1 write/read");

        -- pmpcfg0: write entry 0 as NAPOT, L=1, R=1, W=0, X=1
        -- byte 0: L=1(bit7), A=11(bits4:3=NAPOT), X=1(bit2), W=0(bit1), R=1(bit0)
        -- = 1_00_11_1_0_1 = 0x9D
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPCFG0, x"0000009D");
        read_csr(csr_addr, CSR_PMPCFG0);
        check(csr_rdata(7 downto 0) = x"9D", "pmpcfg0[0] write locked NAPOT R+X");

        -- Lock bit test: entry 0 is now locked, writes should be ignored
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPADDR0, x"FFFFFFFF");
        read_csr(csr_addr, CSR_PMPADDR0);
        check(csr_rdata = x"20000000", "pmpaddr0 locked - write ignored");

        -- pmpcfg write to locked entry ignored
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPCFG0, x"00000000");
        read_csr(csr_addr, CSR_PMPCFG0);
        check(csr_rdata(7 downto 0) = x"9D", "pmpcfg0[0] locked - write ignored");

        -- WARL: W=1 with R=0 → W forced to 0
        -- Entry 1 (byte 1 of pmpcfg0): set A=NAPOT(11), W=1, R=0
        -- byte 1: L=0, A=11, X=0, W=1, R=0 = 0_00_11_0_1_0 = 0x1A
        -- After WARL: W forced to 0 → 0x18
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPCFG0, x"00001A9D");
        read_csr(csr_addr, CSR_PMPCFG0);
        check(csr_rdata(15 downto 8) = x"18", "pmpcfg WARL: W=1 R=0 -> W=0");

        -- TOR cross-lock: entry 1 is TOR+locked → pmpaddr0 also locked
        -- First unlock entry 0 by reset (can't unlock L=1... need fresh entries)
        -- Use entries 2 and 3 for this test
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPADDR2, x"10000000");
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPADDR3, x"10001000");
        -- Set entry 3 as TOR + locked: L=1, A=TOR(01), R=1
        -- byte 3: L=1, A=01, X=0, W=0, R=1 = 1_00_01_0_0_1 = 0x89
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPCFG0,
                  x"89" & x"00" & x"18" & x"9D");
        wait for CLK_PERIOD;
        -- Now pmpaddr2 should be cross-locked (entry 3 is TOR+L)
        write_csr(csr_addr, csr_we, csr_wdata, CSR_PMPADDR2, x"FFFFFFFF");
        read_csr(csr_addr, CSR_PMPADDR2);
        check(csr_rdata = x"10000000", "TOR cross-lock: pmpaddr2 write blocked");

        -- pmpaddr for entries >= G_PMP_ENTRIES returns 0
        -- (We have 4 entries, so pmpaddr4 = 0x3B4 should return 0)
        read_csr(csr_addr, x"3B4");
        check(csr_rdata = x"00000000", "pmpaddr4 (beyond entries) = 0");

        -- Pre-decoded region check: verify pmp_regions output
        -- Entry 0 is NAPOT locked, addr=0x20000000
        -- Wait for decode to settle
        wait for CLK_PERIOD;
        check(pmp_regions(0).cfg.L = '1', "pmp_regions(0).L = 1");
        check(pmp_regions(0).cfg.A = PMP_NAPOT, "pmp_regions(0).A = NAPOT");
        check(pmp_regions(0).cfg.R = '1', "pmp_regions(0).R = 1");
        check(pmp_regions(0).cfg.X = '1', "pmp_regions(0).X = 1");

        -----------------------------------------------------------------------
        -- MEPC TRAP MASKING (G_RVC=false: bits[1:0] forced to 00)
        -----------------------------------------------------------------------
        report "=== MEPC TRAP MASKING ===" severity note;

        -- Enable MIE for trap entry
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000008");

        -- Trap with trap_pc = 0x80000006 (bits[2:0]=110)
        trap_entry <= '1'; trap_pc <= x"80000006";
        trap_cause <= EXC_ILLEGAL_INSTR; trap_value <= (others => '0');
        trap_is_interrupt <= '0';
        wait for CLK_PERIOD;
        trap_entry <= '0';

        read_csr(csr_addr, CSR_MEPC);
        check(csr_rdata = x"80000004", "mepc trap mask: 0x80000006 -> 0x80000004");

        -- Restore MIE (cleared by trap)
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000008");

        -- Trap with trap_pc = 0x80000002 (bit[1]=1)
        trap_entry <= '1'; trap_pc <= x"80000002";
        trap_cause <= EXC_ILLEGAL_INSTR; trap_value <= (others => '0');
        trap_is_interrupt <= '0';
        wait for CLK_PERIOD;
        trap_entry <= '0';

        read_csr(csr_addr, CSR_MEPC);
        check(csr_rdata = x"80000000", "mepc trap mask: 0x80000002 -> 0x80000000");

        -- Restore MIE
        write_csr(csr_addr, csr_we, csr_wdata, CSR_MSTATUS, x"00000008");

        -- Trap with trap_pc = 0x80000004 (already aligned)
        trap_entry <= '1'; trap_pc <= x"80000004";
        trap_cause <= EXC_ILLEGAL_INSTR; trap_value <= (others => '0');
        trap_is_interrupt <= '0';
        wait for CLK_PERIOD;
        trap_entry <= '0';

        read_csr(csr_addr, CSR_MEPC);
        check(csr_rdata = x"80000004", "mepc trap mask: aligned 0x80000004 unchanged");

        -----------------------------------------------------------------------
        -- SIM_HALT
        -----------------------------------------------------------------------
        report "=== SIM_HALT ===" severity note;

        check(sim_halt = '0', "sim_halt initially 0");
        write_csr(csr_addr, csr_we, csr_wdata, CSR_SIM_HALT, x"00000001");
        wait for 1 ns;
        check(sim_halt = '1', "sim_halt set");

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
