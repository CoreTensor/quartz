-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-S-2.0
--
-- Quartz RV32I Register File Testbench
-- VHDL-2008

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.quartz_pkg.all;

entity tb_regfile is
end entity tb_regfile;

architecture sim of tb_regfile is

    signal clk       : std_logic := '0';
    signal rd_en     : std_logic := '0';
    signal rd_addr_a : reg_addr_t := (others => '0');
    signal rd_data_a : word_t;
    signal rd_addr_b : reg_addr_t := (others => '0');
    signal rd_data_b : word_t;
    signal wr_en     : std_logic := '0';
    signal wr_addr   : reg_addr_t := (others => '0');
    signal wr_data   : word_t := (others => '0');

    constant CLK_PERIOD : time := 10 ns;
    constant ZERO : word_t := x"00000000";

    procedure check(condition : boolean; msg : string) is
    begin
        assert condition report "FAIL: " & msg severity failure;
    end procedure;

begin

    dut : entity work.quartz_regfile
        port map (
            clk => clk, rd_en => rd_en,
            rd_addr_a => rd_addr_a, rd_data_a => rd_data_a,
            rd_addr_b => rd_addr_b, rd_data_b => rd_data_b,
            wr_en => wr_en, wr_addr => wr_addr, wr_data => wr_data
        );

    clk <= not clk after CLK_PERIOD / 2;

    stim_proc : process
        variable test_data : word_t;
    begin
        wait for CLK_PERIOD * 2;

        -- X0 HARDWIRED ZERO
        report "=== X0 TESTS ===" severity note;
        rd_addr_a <= "00000"; rd_en <= '1'; wait for CLK_PERIOD;
        check(rd_data_a = ZERO, "x0 read");
        rd_en <= '0';

        -- Write to x0 ignored
        wr_en <= '1'; wr_addr <= "00000"; wr_data <= x"DEADBEEF"; wait for CLK_PERIOD;
        wr_en <= '0';
        rd_addr_a <= "00000"; rd_en <= '1'; wait for CLK_PERIOD;
        check(rd_data_a = ZERO, "x0 write ignored");
        rd_en <= '0';

        -- ALL 32 REGISTERS
        report "=== ALL REGISTERS ===" severity note;
        for i in 1 to 31 loop
            test_data := std_logic_vector(to_unsigned(i * 111, 32));
            wr_en <= '1'; wr_addr <= to_unsigned(i, 5); wr_data <= test_data;
            wait for CLK_PERIOD;
        end loop;
        wr_en <= '0';

        rd_en <= '1';
        for i in 1 to 31 loop
            test_data := std_logic_vector(to_unsigned(i * 111, 32));
            rd_addr_a <= to_unsigned(i, 5);
            wait for CLK_PERIOD;
            check(rd_data_a = test_data, "x" & integer'image(i) & " read back");
        end loop;
        rd_en <= '0';

        -- DUAL READ
        report "=== DUAL READ ===" severity note;
        wr_en <= '1'; wr_addr <= "00001"; wr_data <= x"AAAA0001"; wait for CLK_PERIOD;
        wr_addr <= "00010"; wr_data <= x"BBBB0002"; wait for CLK_PERIOD;
        wr_en <= '0';

        rd_addr_a <= "00001"; rd_addr_b <= "00010"; rd_en <= '1';
        wait for CLK_PERIOD;
        check(rd_data_a = x"AAAA0001", "dual read A");
        check(rd_data_b = x"BBBB0002", "dual read B");

        -- Same register both ports
        rd_addr_a <= "00001"; rd_addr_b <= "00001";
        wait for CLK_PERIOD;
        check(rd_data_a = x"AAAA0001", "same reg A");
        check(rd_data_b = x"AAAA0001", "same reg B");
        rd_en <= '0';

        -- WRITE ENABLE CONTROL
        report "=== WR_EN CONTROL ===" severity note;
        wr_en <= '1'; wr_addr <= "01010"; wr_data <= x"11111111"; wait for CLK_PERIOD;
        wr_en <= '0';
        wr_addr <= "01010"; wr_data <= x"22222222"; wait for CLK_PERIOD;
        rd_addr_a <= "01010"; rd_en <= '1'; wait for CLK_PERIOD;
        check(rd_data_a = x"11111111", "wr_en=0 prevents write");
        rd_en <= '0';

        -- SEQUENTIAL WRITES
        report "=== SEQUENTIAL WRITES ===" severity note;
        wr_en <= '1'; wr_addr <= "01001"; wr_data <= x"11111111"; wait for CLK_PERIOD;
        wr_data <= x"22222222"; wait for CLK_PERIOD;
        wr_data <= x"33333333"; wait for CLK_PERIOD;
        wr_en <= '0';
        rd_addr_a <= "01001"; rd_en <= '1'; wait for CLK_PERIOD;
        check(rd_data_a = x"33333333", "last write wins");
        rd_en <= '0';

        -- X0 INTERNAL BYPASS: explicit tests
        report "=== X0 INTERNAL BYPASS ===" severity note;

        -- Write non-zero to x0, then read x0: still zero
        wr_en <= '1'; wr_addr <= "00000"; wr_data <= x"CAFEBABE"; wait for CLK_PERIOD;
        wr_en <= '0';
        rd_addr_a <= "00000"; rd_en <= '1'; wait for CLK_PERIOD;
        check(rd_data_a = ZERO, "x0 still zero after write 0xCAFEBABE");
        rd_en <= '0';

        -- Read x0 on port A, x5 on port B: x0=0, x5=correct
        wr_en <= '1'; wr_addr <= "00101"; wr_data <= x"55550005"; wait for CLK_PERIOD;
        wr_en <= '0';
        rd_addr_a <= "00000"; rd_addr_b <= "00101"; rd_en <= '1'; wait for CLK_PERIOD;
        check(rd_data_a = ZERO, "x0 on port A = 0");
        check(rd_data_b = x"55550005", "x5 on port B correct");
        rd_en <= '0';

        -- Read x0 on both ports simultaneously: both zero
        rd_addr_a <= "00000"; rd_addr_b <= "00000"; rd_en <= '1'; wait for CLK_PERIOD;
        check(rd_data_a = ZERO, "x0 both ports A = 0");
        check(rd_data_b = ZERO, "x0 both ports B = 0");
        rd_en <= '0';

        report "=== ALL TESTS PASSED ===" severity note;
        std.env.stop(0);
    end process;

end architecture sim;
