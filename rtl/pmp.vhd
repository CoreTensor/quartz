-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz PMP (Physical Memory Protection) Checker
-- VHDL-2008
-- Combinational dual-port checker (I-side + D-side)
-- Uses pre-decoded {lower, upper} ranges from csr.vhd
-- Runtime: two 30-bit unsigned comparisons per entry, no NAPOT decode

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_pmp is
    generic (
        G_PMP_ENTRIES : natural := 0
    );
    port (
        -- Pre-decoded regions from CSR module
        pmp_regions : in pmp_region_array_t(0 to 15);

        -- I-side (fetch): word-aligned address
        i_addr  : in  std_logic_vector(31 downto 0);
        i_fault : out std_logic;

        -- D-side (load/store): word-aligned address + access type
        d_addr   : in  std_logic_vector(31 downto 0);
        d_access : in  pmp_access_t;
        d_re     : in  std_logic;  -- data read enable
        d_we     : in  std_logic;  -- data write enable
        d_fault  : out std_logic
    );
end entity quartz_pmp;

architecture rtl of quartz_pmp is

    -- Check one address against all PMP entries, return fault
    -- M-mode rules: L=1 -> enforce permissions; L=0 -> allow all; no match -> allow
    function pmp_check(
        addr    : unsigned(29 downto 0);
        acc     : pmp_access_t;
        active  : std_logic;
        regions : pmp_region_array_t(0 to 15);
        n_entries : natural
    ) return std_logic is
        variable matched : boolean;
        variable denied  : boolean;
        variable r       : pmp_region_t;
    begin
        if active = '0' or n_entries = 0 then
            return '0';
        end if;

        for i in 0 to n_entries - 1 loop
            r := regions(i);
            -- Only check active entries (positive match avoids metavalue issues)
            if r.cfg.A = PMP_TOR or r.cfg.A = PMP_NA4 or r.cfg.A = PMP_NAPOT then
                -- Range match: lower <= addr < upper
                if r.lower <= addr and addr < r.upper then
                    -- First match: check permissions
                    if r.cfg.L = '1' then
                        -- Locked: enforce R/W/X
                        case acc is
                            when PMP_ACC_EXEC  => return not r.cfg.X;
                            when PMP_ACC_READ  => return not r.cfg.R;
                            when PMP_ACC_WRITE => return not r.cfg.W;
                        end case;
                    else
                        -- Unlocked in M-mode: full access
                        return '0';
                    end if;
                end if;
            end if;
        end loop;

        -- No match: M-mode default allows all access
        return '0';
    end function;

begin

    gen_no_pmp : if G_PMP_ENTRIES = 0 generate
        i_fault <= '0';
        d_fault <= '0';
    end generate;

    gen_pmp : if G_PMP_ENTRIES > 0 generate
        -- I-side check (fetch, always execute access)
        process(all)
        begin
            i_fault <= pmp_check(
                unsigned(i_addr(31 downto 2)),
                PMP_ACC_EXEC,
                '1',
                pmp_regions,
                G_PMP_ENTRIES
            );
        end process;

        -- D-side check (load/store)
        process(all)
            variable active : std_logic;
        begin
            active := d_re or d_we;
            d_fault <= pmp_check(
                unsigned(d_addr(31 downto 2)),
                d_access,
                active,
                pmp_regions,
                G_PMP_ENTRIES
            );
        end process;
    end generate;

end architecture rtl;
