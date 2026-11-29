-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz PMP Checker Unit Tests
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_pmp is
end entity tb_pmp;

architecture sim of tb_pmp is

    signal pmp_regions : pmp_region_array_t(0 to 15) := (others => PMP_REGION_ZERO);
    signal i_addr      : std_logic_vector(31 downto 0) := (others => '0');
    signal i_fault     : std_logic;
    signal d_addr      : std_logic_vector(31 downto 0) := (others => '0');
    signal d_access    : pmp_access_t := PMP_ACC_READ;
    signal d_re        : std_logic := '0';
    signal d_we        : std_logic := '0';
    signal d_fault     : std_logic;

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

    -- Helper: set region as NAPOT with given base and size (power of 2, >= 8)
    -- pmpaddr encoding: addr[33:2] with low bits = ones for size
    -- For size=2^(N+3): low N+1 bits of pmpaddr are 1
    procedure set_napot_region(
        signal regs : inout pmp_region_array_t(0 to 15);
        idx    : natural;
        base   : unsigned(31 downto 0);  -- must be size-aligned
        size   : unsigned(31 downto 0);  -- power of 2, >= 8 bytes
        locked : std_logic;
        r, w, x : std_logic
    ) is
        variable lower_30 : unsigned(29 downto 0);
        variable upper_30 : unsigned(29 downto 0);
        variable sum      : unsigned(31 downto 0);
    begin
        -- Pre-decoded: lower = base[31:2], upper = (base+size)[31:2]
        lower_30 := base(31 downto 2);
        sum := base + size;
        upper_30 := sum(31 downto 2);
        regs(idx).lower <= lower_30;
        regs(idx).upper <= upper_30;
        regs(idx).cfg.L <= locked;
        regs(idx).cfg.A <= PMP_NAPOT;
        regs(idx).cfg.R <= r;
        regs(idx).cfg.W <= w;
        regs(idx).cfg.X <= x;
    end procedure;

    -- Helper: set region as TOR
    procedure set_tor_region(
        signal regs : inOut pmp_region_array_t(0 to 15);
        idx    : natural;
        lower  : unsigned(31 downto 0);
        upper  : unsigned(31 downto 0);
        locked : std_logic;
        r, w, x : std_logic
    ) is
    begin
        regs(idx).lower <= lower(31 downto 2);
        regs(idx).upper <= upper(31 downto 2);
        regs(idx).cfg.L <= locked;
        regs(idx).cfg.A <= PMP_TOR;
        regs(idx).cfg.R <= r;
        regs(idx).cfg.W <= w;
        regs(idx).cfg.X <= x;
    end procedure;

    -- Helper: set region as NA4 (exactly 4 bytes)
    procedure set_na4_region(
        signal regs : inOut pmp_region_array_t(0 to 15);
        idx    : natural;
        addr   : unsigned(31 downto 0);  -- 4-byte aligned
        locked : std_logic;
        r, w, x : std_logic
    ) is
    begin
        regs(idx).lower <= addr(31 downto 2);
        regs(idx).upper <= addr(31 downto 2) + 1;
        regs(idx).cfg.L <= locked;
        regs(idx).cfg.A <= PMP_NA4;
        regs(idx).cfg.R <= r;
        regs(idx).cfg.W <= w;
        regs(idx).cfg.X <= x;
    end procedure;

    -- Reset all regions
    procedure clear_regions(signal regs : inOut pmp_region_array_t(0 to 15)) is
    begin
        for i in 0 to 15 loop
            regs(i) <= PMP_REGION_ZERO;
        end loop;
    end procedure;

begin

    dut : entity work.quartz_pmp
        generic map (G_PMP_ENTRIES => 4)
        port map (
            pmp_regions => pmp_regions,
            i_addr  => i_addr,
            i_fault => i_fault,
            d_addr  => d_addr,
            d_access => d_access,
            d_re    => d_re,
            d_we    => d_we,
            d_fault => d_fault
        );

    stim_proc : process
    begin
        wait for 10 ns;

        -----------------------------------------------------------------------
        -- TEST 1: All OFF → no faults (M-mode default allow)
        -----------------------------------------------------------------------
        report "=== TEST 1: All OFF ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;

        i_addr <= x"80000000"; wait for 1 ns;
        check(i_fault = '0', "all OFF: no I-fault");

        d_addr <= x"80001000"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "all OFF: no D-fault read");
        d_we <= '1'; d_re <= '0'; d_access <= PMP_ACC_WRITE; wait for 1 ns;
        check(d_fault = '0', "all OFF: no D-fault write");
        d_we <= '0';

        -----------------------------------------------------------------------
        -- TEST 2: NAPOT locked no-X → blocks fetch in region
        -----------------------------------------------------------------------
        report "=== TEST 2: NAPOT locked no-X ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        -- 256-byte region at 0x80000000, locked, R+W but no X
        set_napot_region(pmp_regions, 0, x"80000000", x"00000100", '1', '1', '1', '0');
        wait for 1 ns;

        i_addr <= x"80000040"; wait for 1 ns;
        check(i_fault = '1', "NAPOT no-X: I-fault inside region");

        i_addr <= x"80000100"; wait for 1 ns;
        check(i_fault = '0', "NAPOT no-X: no I-fault outside region");

        -- D-side read should be allowed (R=1)
        d_addr <= x"80000040"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "NAPOT no-X: D-read allowed");
        d_re <= '0';

        -----------------------------------------------------------------------
        -- TEST 3: NAPOT locked R-only → allows read, blocks write
        -----------------------------------------------------------------------
        report "=== TEST 3: NAPOT locked R-only ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        -- 64-byte region at 0x40000000, locked, R only
        set_napot_region(pmp_regions, 0, x"40000000", x"00000040", '1', '1', '0', '0');
        wait for 1 ns;

        d_addr <= x"40000010"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "R-only: read allowed");
        d_re <= '0';

        d_addr <= x"40000010"; d_we <= '1'; d_access <= PMP_ACC_WRITE; wait for 1 ns;
        check(d_fault = '1', "R-only: write blocked");
        d_we <= '0';

        -----------------------------------------------------------------------
        -- TEST 4: NAPOT unlocked → M-mode full access (L=0 bypasses)
        -----------------------------------------------------------------------
        report "=== TEST 4: Unlocked M-mode access ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        -- Unlocked region: R=0, W=0, X=0 but L=0 → M-mode still has full access
        set_napot_region(pmp_regions, 0, x"80000000", x"00000100", '0', '0', '0', '0');
        wait for 1 ns;

        i_addr <= x"80000040"; wait for 1 ns;
        check(i_fault = '0', "unlocked: I-access allowed despite X=0");

        d_addr <= x"80000040"; d_we <= '1'; d_access <= PMP_ACC_WRITE; wait for 1 ns;
        check(d_fault = '0', "unlocked: W-access allowed despite W=0");
        d_we <= '0';

        -----------------------------------------------------------------------
        -- TEST 5: TOR locked → blocks in range, allows outside
        -----------------------------------------------------------------------
        report "=== TEST 5: TOR locked ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        -- TOR: range [0x20000000, 0x20001000), locked, no R/W/X
        set_tor_region(pmp_regions, 0, x"20000000", x"20001000", '1', '0', '0', '0');
        wait for 1 ns;

        d_addr <= x"20000800"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '1', "TOR: read blocked inside");
        d_re <= '0';

        d_addr <= x"20001000"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "TOR: read allowed at upper bound (exclusive)");
        d_re <= '0';

        d_addr <= x"1FFFFFFC"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "TOR: read allowed below lower bound");
        d_re <= '0';

        -----------------------------------------------------------------------
        -- TEST 6: TOR entry 0 (lower bound = 0)
        -----------------------------------------------------------------------
        report "=== TEST 6: TOR entry 0 ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        -- TOR entry 0: lower bound = 0 (implicit), upper = 0x1000
        set_tor_region(pmp_regions, 0, x"00000000", x"00001000", '1', '1', '0', '1');
        wait for 1 ns;

        i_addr <= x"00000100"; wait for 1 ns;
        check(i_fault = '0', "TOR entry 0: X allowed");

        d_addr <= x"00000100"; d_we <= '1'; d_access <= PMP_ACC_WRITE; wait for 1 ns;
        check(d_fault = '1', "TOR entry 0: W blocked");
        d_we <= '0';

        -----------------------------------------------------------------------
        -- TEST 7: NA4 locked → exact 4-byte match
        -----------------------------------------------------------------------
        report "=== TEST 7: NA4 locked ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        -- NA4: exactly 4 bytes at 0x10000000, locked, no access
        set_na4_region(pmp_regions, 0, x"10000000", '1', '0', '0', '0');
        wait for 1 ns;

        d_addr <= x"10000000"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '1', "NA4: read blocked at exact address");
        d_re <= '0';

        d_addr <= x"10000004"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "NA4: read allowed at address+4");
        d_re <= '0';

        -----------------------------------------------------------------------
        -- TEST 8: Priority → lowest-numbered entry wins
        -----------------------------------------------------------------------
        report "=== TEST 8: Priority ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        -- Entry 0: small locked no-R region at 0x80000000-0x80000100
        set_napot_region(pmp_regions, 0, x"80000000", x"00000100", '1', '0', '0', '0');
        -- Entry 1: large locked R+W+X region at 0x80000000-0x80010000 (overlaps entry 0)
        set_napot_region(pmp_regions, 1, x"80000000", x"00010000", '1', '1', '1', '1');
        wait for 1 ns;

        -- Address in entry 0 range: entry 0 wins (no access)
        d_addr <= x"80000040"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '1', "priority: entry 0 wins (blocks read)");
        d_re <= '0';

        -- Address only in entry 1 range: entry 1 grants access
        d_addr <= x"80001000"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "priority: entry 1 allows read outside entry 0");
        d_re <= '0';

        -----------------------------------------------------------------------
        -- TEST 9: No match → M-mode default full access
        -----------------------------------------------------------------------
        report "=== TEST 9: No match ===" severity note;
        -- Regions from test 8 still active; address outside all regions
        d_addr <= x"C0000000"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "no match: M-mode default read");

        d_addr <= x"C0000000"; d_we <= '1'; d_access <= PMP_ACC_WRITE; wait for 1 ns;
        check(d_fault = '0', "no match: M-mode default write");
        d_we <= '0'; d_re <= '0';

        i_addr <= x"C0000000"; wait for 1 ns;
        check(i_fault = '0', "no match: M-mode default exec");

        -----------------------------------------------------------------------
        -- TEST 10: NAPOT sizes (8B, 4KB)
        -----------------------------------------------------------------------
        report "=== TEST 10: NAPOT sizes ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;

        -- 8-byte NAPOT at 0x50000000
        set_napot_region(pmp_regions, 0, x"50000000", x"00000008", '1', '0', '0', '0');
        wait for 1 ns;

        d_addr <= x"50000004"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '1', "NAPOT 8B: inside blocked");

        d_addr <= x"50000008"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "NAPOT 8B: outside allowed");
        d_re <= '0';

        clear_regions(pmp_regions);
        wait for 1 ns;

        -- 4KB NAPOT at 0x60000000
        set_napot_region(pmp_regions, 0, x"60000000", x"00001000", '1', '0', '0', '0');
        wait for 1 ns;

        d_addr <= x"60000FFC"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '1', "NAPOT 4KB: last word blocked");

        d_addr <= x"60001000"; d_re <= '1'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "NAPOT 4KB: first word outside allowed");
        d_re <= '0';

        -----------------------------------------------------------------------
        -- TEST 11: Inactive D-side (no read/write) → no fault
        -----------------------------------------------------------------------
        report "=== TEST 11: Inactive D-side ===" severity note;
        clear_regions(pmp_regions);
        wait for 1 ns;
        set_napot_region(pmp_regions, 0, x"80000000", x"00000100", '1', '0', '0', '0');
        wait for 1 ns;

        d_addr <= x"80000040"; d_re <= '0'; d_we <= '0'; d_access <= PMP_ACC_READ; wait for 1 ns;
        check(d_fault = '0', "inactive D-side: no fault when re/we both 0");

        report "=== ALL PMP TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
