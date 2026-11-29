-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Hazard Detection Unit
-- VHDL-2008
-- Detects load-use hazards and FP RAW hazards, generates stall signal
-- Other RAW hazards resolved by forwarding in execute stage.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity quartz_hazard is
    generic (
        G_FPU : boolean := false
    );
    port (
        -- Instruction decode stage source registers
        id_rs1       : in  reg_addr_t;
        id_rs2       : in  reg_addr_t;

        -- EX stage destination
        ex_rd        : in  reg_addr_t;
        ex_reg_write : in  std_logic;
        ex_mem_read  : in  std_logic;

        -- FP hazard ports (active when G_FPU)
        id_fp_rs1      : in  reg_addr_t := (others => '0');
        id_fp_rs2      : in  reg_addr_t := (others => '0');
        id_fp_rs3      : in  reg_addr_t := (others => '0');
        id_uses_fp_rs1 : in  std_logic := '0';
        id_uses_fp_rs2 : in  std_logic := '0';
        id_uses_fp_rs3 : in  std_logic := '0';
        ex_fp_reg_write : in  std_logic := '0';
        mem_fp_reg_write : in  std_logic := '0';
        mem_rd           : in  reg_addr_t := (others => '0');
        wb_fp_reg_write  : in  std_logic := '0';
        wb_rd            : in  reg_addr_t := (others => '0');
        ex_is_fpu_busy  : in  std_logic := '0';
        id_is_fpu       : in  std_logic := '0';

        -- Output
        stall        : out std_logic
    );
end entity quartz_hazard;

architecture rtl of quartz_hazard is

begin

    process(all)
        variable hazard_v : std_logic;
    begin
        hazard_v := '0';

        -- Load-use hazard: EX has load writing to register that ID reads
        if ex_mem_read = '1' and ex_reg_write = '1'
           and ex_rd /= 0 then
            if id_rs1 = ex_rd
               or id_rs2 = ex_rd then
                hazard_v := '1';
            end if;
        end if;

        if G_FPU then
            -- FP RAW hazard: EX writes FP reg that ID reads
            if ex_fp_reg_write = '1' then
                if (id_uses_fp_rs1 = '1' and id_fp_rs1 = ex_rd)
                   or (id_uses_fp_rs2 = '1' and id_fp_rs2 = ex_rd)
                   or (id_uses_fp_rs3 = '1' and id_fp_rs3 = ex_rd) then
                    hazard_v := '1';
                end if;
            end if;

            -- FP load-use: EX has FLW (mem_read + fp_reg_write) and ID reads same FP reg
            if ex_mem_read = '1' and ex_fp_reg_write = '1' then
                if (id_uses_fp_rs1 = '1' and id_fp_rs1 = ex_rd)
                   or (id_uses_fp_rs2 = '1' and id_fp_rs2 = ex_rd)
                   or (id_uses_fp_rs3 = '1' and id_fp_rs3 = ex_rd) then
                    hazard_v := '1';
                end if;
            end if;

            -- FP RAW hazard: MEM writes FP reg that ID reads (no FP forwarding)
            if mem_fp_reg_write = '1' then
                if (id_uses_fp_rs1 = '1' and id_fp_rs1 = mem_rd)
                   or (id_uses_fp_rs2 = '1' and id_fp_rs2 = mem_rd)
                   or (id_uses_fp_rs3 = '1' and id_fp_rs3 = mem_rd) then
                    hazard_v := '1';
                end if;
            end if;

            -- FP RAW hazard: WB writes FP reg that ID reads (no FP forwarding)
            if wb_fp_reg_write = '1' then
                if (id_uses_fp_rs1 = '1' and id_fp_rs1 = wb_rd)
                   or (id_uses_fp_rs2 = '1' and id_fp_rs2 = wb_rd)
                   or (id_uses_fp_rs3 = '1' and id_fp_rs3 = wb_rd) then
                    hazard_v := '1';
                end if;
            end if;

            -- FPU busy: stall if FPU is computing and ID has FP instruction
            if ex_is_fpu_busy = '1' and id_is_fpu = '1' then
                hazard_v := '1';
            end if;
        end if;

        stall <= hazard_v;
    end process;

end architecture rtl;
