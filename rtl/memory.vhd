-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Memory Stage
-- VHDL-2008
-- Load alignment/sign-extension, store byte-enable generation
-- Misaligned access trap detection

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;
use work.quartz_isa_pkg.all;

entity quartz_memory is
    port (
        -- Pipeline data
        alu_result_in   : in  word_t;   -- Address for load/store
        rs2_val_in      : in  word_t;   -- Store data
        rd_in           : in  reg_addr_t;
        mem_read        : in  std_logic;
        mem_write       : in  std_logic;
        mem_size        : in  std_logic_vector(2 downto 0);
        mem_sign_ext    : in  std_logic;
        exc_in          : in  exc_code_t;

        -- Data bus (simple, no AXI4)
        dbus_addr       : out word_t;
        dbus_wdata      : out word_t;
        dbus_we         : out std_logic;
        dbus_be         : out std_logic_vector(3 downto 0);
        dbus_rdata      : in  word_t;
        dbus_error      : in  std_logic := '0';

        -- Pipeline outputs
        alu_result_out  : out word_t;
        mem_data_out    : out word_t;
        rd_out          : out reg_addr_t;
        exc_out         : out exc_code_t
    );
end entity quartz_memory;

architecture rtl of quartz_memory is

    -- Byte offset within word
    signal byte_offset : unsigned(1 downto 0) := (others => '0');

    -- Misaligned store detection (suppress bus write)
    signal store_misaligned : std_logic;

begin

    byte_offset <= unsigned(alu_result_in(1 downto 0));

    -- Pass through non-memory signals
    alu_result_out <= alu_result_in;
    rd_out         <= rd_in;

    -- Bus address (word-aligned)
    dbus_addr <= alu_result_in;

    -- Store misalignment: SH requires 2-aligned, SW requires 4-aligned
    store_misaligned <= '1' when (mem_write = '1' and mem_size(1 downto 0) = "01"
                                  and alu_result_in(0) /= '0')
                        else '1' when (mem_write = '1' and mem_size(1 downto 0) = "10"
                                       and alu_result_in(1 downto 0) /= "00")
                        else '0';

    -- Write enable (suppress on exception, misalignment, bus error, or non-write)
    dbus_we <= mem_write when exc_in = EXC_NONE and store_misaligned = '0'
                              and dbus_error = '0' else '0';

    ---------------------------------------------------------------------------
    -- Store data alignment + byte enables
    ---------------------------------------------------------------------------
    process(all)
    begin
        dbus_wdata <= (others => '0');
        dbus_be    <= "0000";

        if mem_write = '1' then
            case mem_size(1 downto 0) is
                when "00" =>  -- SB
                    case byte_offset is
                        when "00" =>
                            dbus_wdata(7 downto 0) <= rs2_val_in(7 downto 0);
                            dbus_be <= "0001";
                        when "01" =>
                            dbus_wdata(15 downto 8) <= rs2_val_in(7 downto 0);
                            dbus_be <= "0010";
                        when "10" =>
                            dbus_wdata(23 downto 16) <= rs2_val_in(7 downto 0);
                            dbus_be <= "0100";
                        when others =>
                            dbus_wdata(31 downto 24) <= rs2_val_in(7 downto 0);
                            dbus_be <= "1000";
                    end case;
                when "01" =>  -- SH
                    case byte_offset(1) is
                        when '0' =>
                            dbus_wdata(15 downto 0) <= rs2_val_in(15 downto 0);
                            dbus_be <= "0011";
                        when others =>
                            dbus_wdata(31 downto 16) <= rs2_val_in(15 downto 0);
                            dbus_be <= "1100";
                    end case;
                when others =>  -- SW
                    dbus_wdata <= rs2_val_in;
                    dbus_be <= "1111";
            end case;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Load data alignment + sign/zero extension
    ---------------------------------------------------------------------------
    process(all)
        variable raw_byte : std_logic_vector(7 downto 0);
        variable raw_half : std_logic_vector(15 downto 0);
        variable result   : word_t;
    begin
        result := dbus_rdata;  -- default for LW

        if mem_read = '1' then
            case mem_size(1 downto 0) is
                when "00" =>  -- LB/LBU
                    case byte_offset is
                        when "00"   => raw_byte := dbus_rdata(7 downto 0);
                        when "01"   => raw_byte := dbus_rdata(15 downto 8);
                        when "10"   => raw_byte := dbus_rdata(23 downto 16);
                        when others => raw_byte := dbus_rdata(31 downto 24);
                    end case;
                    if mem_sign_ext = '1' then
                        result := (31 downto 8 => raw_byte(7)) & raw_byte;
                    else
                        result := x"000000" & raw_byte;
                    end if;

                when "01" =>  -- LH/LHU
                    case byte_offset(1) is
                        when '0'    => raw_half := dbus_rdata(15 downto 0);
                        when others => raw_half := dbus_rdata(31 downto 16);
                    end case;
                    if mem_sign_ext = '1' then
                        result := (31 downto 16 => raw_half(15)) & raw_half;
                    else
                        result := x"0000" & raw_half;
                    end if;

                when others =>  -- LW
                    result := dbus_rdata;
            end case;
        end if;

        mem_data_out <= result;
    end process;

    ---------------------------------------------------------------------------
    -- Misaligned access + bus error trap detection
    -- Priority: upstream exc > misalignment > bus error
    ---------------------------------------------------------------------------
    process(all)
        variable local_exc : exc_code_t;
    begin
        local_exc := EXC_NONE;

        if mem_read = '1' then
            case mem_size(1 downto 0) is
                when "01" =>  -- LH: addr must be 2-aligned
                    if alu_result_in(0) /= '0' then
                        local_exc := EXC_LOAD_MISALIGN;
                    end if;
                when "10" =>  -- LW: addr must be 4-aligned
                    if alu_result_in(1 downto 0) /= "00" then
                        local_exc := EXC_LOAD_MISALIGN;
                    end if;
                when others => null;
            end case;
            -- Bus error (lower priority than misalignment)
            if local_exc = EXC_NONE and dbus_error = '1' then
                local_exc := EXC_LOAD_ACCESS_FAULT;
            end if;
        elsif mem_write = '1' then
            case mem_size(1 downto 0) is
                when "01" =>  -- SH: addr must be 2-aligned
                    if alu_result_in(0) /= '0' then
                        local_exc := EXC_STORE_MISALIGN;
                    end if;
                when "10" =>  -- SW: addr must be 4-aligned
                    if alu_result_in(1 downto 0) /= "00" then
                        local_exc := EXC_STORE_MISALIGN;
                    end if;
                when others => null;
            end case;
            -- Bus error (lower priority than misalignment)
            if local_exc = EXC_NONE and dbus_error = '1' then
                local_exc := EXC_STORE_ACCESS_FAULT;
            end if;
        end if;

        -- Upstream exception has highest priority
        if exc_in /= EXC_NONE then
            exc_out <= exc_in;
        elsif local_exc /= EXC_NONE then
            exc_out <= local_exc;
        else
            exc_out <= EXC_NONE;
        end if;
    end process;

end architecture rtl;
