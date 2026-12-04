--
-- OpenAudioFPGA - generic audio core for OpenX32 / OpenWING
-- Copyright 2025-2026 OpenMixerProject
-- https://github.com/OpenMixerProject/OpenAudioFPGA
--
-- This program is free software; you can redistribute it and/or
-- modify it under the terms of the GNU General Public License
-- version 3 as published by the Free Software Foundation.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
-- GNU General Public License for more details.
--
--
-- Control registers of one AES50 core: its system mode and its reset.
--
-- Registers (Wishbone, word addresses, classic cycles, one wait state, never err):
--   0  control (rw)  bits 1 .. 0: fixed sys_mode of aes50_core, used while bit 4 is set
--                      "00" AES50 slave / TDM master, "01" AES50 master / TDM master,
--                      "10" AES50 master / TDM slave
--                    bit 4: '1' = fixed mode (bits 1 .. 0), '0' = automatic: what the clock
--                      select wants (slave_i), AES50 slave "00" or AES50 master "10"
--                    bit 8: '1' holds the core in reset
--                    After configuration of the FPGA: automatic with G_AUTO, else fixed to
--                    sys_mode_default_i (what the console wants).
--   1  status  (ro)  bit 0: aes_ok_o of the core (sync signal good)
--                    bit 1: the core is in reset
--                    bits 9 .. 8: the sys_mode in use
--
-- Every change of the mode in use restarts the core, and so does restart_i (the core
-- became the source of the audio clock). rst_o is rst_i of the console (startup sequence)
-- or the reset from here. avail_o tells the clock select that the core may be a slave.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity aes50_ctrl_wb is
	generic (
		G_AUTO				: boolean := false;		-- after configuration: mode from the clock select
		G_RESTART_CLKS		: natural := 50000		-- reset pulse after a mode change (clocks of wb_clk_i)
	);
	port (
		-- Wishbone slave
		wb_clk_i			: in  std_logic;
		wb_adr_i			: in  std_logic_vector(29 downto 0);	-- word address, bit 0 is used
		wb_dat_i			: in  std_logic_vector(31 downto 0);
		wb_dat_o			: out std_logic_vector(31 downto 0);
		wb_sel_i			: in  std_logic_vector(3 downto 0);
		wb_cyc_i			: in  std_logic;
		wb_stb_i			: in  std_logic;
		wb_we_i				: in  std_logic;
		wb_ack_o			: out std_logic;
		wb_err_o			: out std_logic;

		-- AES50 core
		sys_mode_default_i	: in  std_logic_vector(1 downto 0);		-- constant
		rst_i				: in  std_logic;
		restart_i			: in  std_logic := '0';	-- pulse: restart the core
		slave_i				: in  std_logic := '0';	-- clock select: '1' = be AES50 slave, '0' = master
		avail_o				: out std_logic;
		aes_ok_i			: in  std_logic;
		sys_mode_o			: out std_logic_vector(1 downto 0);
		rst_o				: out std_logic
	);
end entity aes50_ctrl_wb;

architecture rtl of aes50_ctrl_wb is
	signal loaded		: std_logic := '0';		-- the default was taken over
	signal sys_mode		: std_logic_vector(1 downto 0) := "00";		-- fixed mode
	signal fixed		: std_logic := '0';
	signal mode			: std_logic_vector(1 downto 0) := "10";		-- mode in use
	signal mode_next	: std_logic_vector(1 downto 0);
	signal hold			: std_logic := '0';
	signal restart		: natural range 0 to G_RESTART_CLKS := G_RESTART_CLKS;
	signal rst			: std_logic := '1';
	signal ack			: std_logic := '0';
begin
	mode_next <= sys_mode when fixed = '1' else
				 "00" when slave_i = '1' else
				 "10";
	avail_o <= '1' when fixed = '0' or sys_mode = "00" else '0';

	process (wb_clk_i)
	begin
		if rising_edge(wb_clk_i) then
			if restart /= 0 then
				restart <= restart - 1;
			end if;
			if loaded = '1' then
				mode <= mode_next;
				if mode_next /= mode then
					restart <= G_RESTART_CLKS;
				end if;
			end if;

			if restart_i = '1' then
				restart <= G_RESTART_CLKS;
			end if;

			ack <= '0';
			if loaded = '0' then
				loaded <= '1';
				sys_mode <= sys_mode_default_i;
				if G_AUTO then
					fixed <= '0';
				else
					fixed <= '1';
				end if;
			elsif wb_cyc_i = '1' and wb_stb_i = '1' and ack = '0' then
				ack <= '1';
				if wb_we_i = '1' and wb_adr_i(0) = '0' then
					if wb_sel_i(0) = '1' then
						sys_mode <= wb_dat_i(1 downto 0);
						fixed <= wb_dat_i(4);
					end if;
					if wb_sel_i(1) = '1' then
						hold <= wb_dat_i(8);
					end if;
				end if;
			end if;

			if restart /= 0 or hold = '1' or rst_i = '1' then
				rst <= '1';
			else
				rst <= '0';
			end if;

			wb_dat_o <= (others => '0');
			if wb_adr_i(0) = '0' then
				wb_dat_o(1 downto 0) <= sys_mode;
				wb_dat_o(4) <= fixed;
				wb_dat_o(8) <= hold;
			else
				wb_dat_o(0) <= aes_ok_i;
				wb_dat_o(1) <= rst;
				wb_dat_o(9 downto 8) <= mode;
			end if;
		end if;
	end process;

	wb_ack_o <= ack;
	wb_err_o <= '0';
	sys_mode_o <= mode;
	rst_o <= rst;
end architecture rtl;
