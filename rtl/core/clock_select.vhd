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
-- Selects the reference of the audio PLL (64 fs, so the PLL ratio is x16 for every source)
-- and with it who is the clock master on the AES50 ports.
--
-- Sources:
--   AES67 core     its PTP disciplined 512 fs clock, divided by 8 here. That clock comes out
--                  of an NCO clocked with aes67_clk_i and is no clock net, so its edges are
--                  counted with aes67_clk_i.
--   AES50 core k   the sync signal it receives (clk_to_pll_o of aes50_core in AES50 slave
--                  mode).
--
-- Automatic selection:
--   1. The AES67 port has a link: AES67. The network is the clock, every AES50 port is an
--      AES50 master and hands that clock on.
--      "Link" = a frame was received within the last G_LINK_CLKS clocks (there is no other
--      link signal from the PHY).
--   2. Else the first AES50 port (core 0 first) with a good sync signal: that port becomes
--      the AES50 slave and its sync signal the reference, all other ports are masters.
--   3. Else AES67 again (its clock runs free), all AES50 ports are masters.
-- A manual selection works the same way (the selected AES50 port is the slave), but it is
-- taken as it is, usable or not; a source that does not exist gives no reference.
-- aes50_slave_o(k) says which mode core k should have; aes50_ctrl_wb of the core follows
-- it unless the host fixed the mode there. A core with a fixed master mode can not be a
-- source (aes50_avail_i).
--
-- Registers (Wishbone, word addresses, classic cycles, one wait state, never err):
--   0  select  (rw)  bits 7 .. 0: 0 = automatic (reset value), 1 = AES67 core,
--                    2 + k = AES50 core k
--   1  status  (ro)  bits 7 .. 0: the source in use, coded as above, 0 = none
--                    bit 8: AES67 core present
--                    bit 9: AES67 port has a link
--                    bit 16 + k: AES50 core k is usable (good sync signal, may be slave)
--
-- An AES50 core aligns its blocks to the sync signal only once, when it starts. That
-- alignment is gone after the audio clock ran on another reference, so a core that becomes
-- the source is restarted (aes50_restart_o, one clock). A restart takes "usable" away
-- for a moment: for G_HOLD_CLKS clocks after a change the automatic selection stays as it is.
--
-- fs_follow_aes67_o is '1' while the AES67 core is the source: only then its frame sync
-- fits the clock of the PLL and the frame divider of the core may follow it.
--
-- The output is a plain multiplexer: the PLL sees a disturbed reference for a moment
-- when the source changes.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity clock_select is
	generic (
		G_AES50_PORTS		: natural := 1;
		G_AES67				: boolean := true;
		G_HOLD_CLKS			: natural := 50000000;	-- 1 s of wb_clk_i
		G_LINK_CLKS			: natural := 150000000	-- 3 s without a received frame: no AES67 link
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

		-- AES50 cores (wb_clk_i domain or quasi-static)
		aes50_ref_i			: in  std_logic_vector(G_AES50_PORTS - 1 downto 0);
		aes50_ok_i			: in  std_logic_vector(G_AES50_PORTS - 1 downto 0);
		aes50_avail_i		: in  std_logic_vector(G_AES50_PORTS - 1 downto 0);	-- '1': the core may be slave
		aes50_slave_o		: out std_logic_vector(G_AES50_PORTS - 1 downto 0);	-- '1': be AES50 slave, '0': master
		aes50_restart_o		: out std_logic_vector(G_AES50_PORTS - 1 downto 0);	-- pulse: restart the core

		-- AES67 core
		aes67_clk_i			: in  std_logic;
		aes67_ref_i			: in  std_logic;	-- 512 fs
		aes67_rx_dv_i		: in  std_logic;	-- RMII CRS_DV of the AES67 port (wb_clk_i domain)

		pll_ref_o			: out std_logic;	-- 64 fs
		fs_follow_aes67_o	: out std_logic
	);
end entity clock_select;

architecture rtl of clock_select is
	constant C_AUTO		: natural := 0;
	constant C_AES67	: natural := 1;
	constant C_AES50	: natural := 2;

	signal sel			: unsigned(7 downto 0) := to_unsigned(C_AUTO, 8);
	signal active		: unsigned(7 downto 0) := (others => '0');
	signal hold			: natural range 0 to G_HOLD_CLKS := 0;
	signal rx_dv_z		: std_logic := '0';
	signal link_cnt		: natural range 0 to G_LINK_CLKS := 0;
	signal aes67_link	: std_logic := '0';
	signal usable		: std_logic_vector(G_AES50_PORTS - 1 downto 0) := (others => '0');
	signal status		: std_logic_vector(31 downto 0);
	signal ack			: std_logic := '0';

	signal aes67_ref_z	: std_logic := '0';
	signal aes67_div	: unsigned(2 downto 0) := (others => '0');
begin
	------------------------------------------------------------------------
	-- Wishbone
	------------------------------------------------------------------------
	process (wb_clk_i)
	begin
		if rising_edge(wb_clk_i) then
			ack <= '0';
			if wb_cyc_i = '1' and wb_stb_i = '1' and ack = '0' then
				ack <= '1';
				if wb_we_i = '1' and wb_sel_i(0) = '1' and wb_adr_i(0) = '0' then
					sel <= unsigned(wb_dat_i(7 downto 0));
				end if;
			end if;
			if wb_adr_i(0) = '0' then
				wb_dat_o <= x"000000" & std_logic_vector(sel);
			else
				wb_dat_o <= status;
			end if;
		end if;
	end process;

	wb_ack_o <= ack;
	wb_err_o <= '0';

	process (active, usable, aes67_link)
	begin
		status <= (others => '0');
		status(7 downto 0) <= std_logic_vector(active);
		if G_AES67 then
			status(8) <= '1';
			status(9) <= aes67_link;
		end if;
		for k in 0 to G_AES50_PORTS - 1 loop
			if k < 16 then
				status(16 + k) <= usable(k);
			end if;
		end loop;
	end process;

	------------------------------------------------------------------------
	-- selection
	------------------------------------------------------------------------
	process (wb_clk_i)
		variable v : unsigned(7 downto 0);
	begin
		if rising_edge(wb_clk_i) then
			usable <= aes50_ok_i and aes50_avail_i;

			rx_dv_z <= aes67_rx_dv_i;
			if G_AES67 and aes67_rx_dv_i = '1' and rx_dv_z = '0' then
				link_cnt <= G_LINK_CLKS;
				aes67_link <= '1';
			elsif link_cnt /= 0 then
				link_cnt <= link_cnt - 1;
			else
				aes67_link <= '0';
			end if;

			if sel = C_AUTO and hold /= 0 then
				v := active;
			elsif sel = C_AUTO then
				v := (others => '0');
				if G_AES67 then
					v := to_unsigned(C_AES67, 8);
				end if;
				if aes67_link = '0' then
					for k in G_AES50_PORTS - 1 downto 0 loop	-- core 0 last: it wins
						if usable(k) = '1' then
							v := to_unsigned(C_AES50 + k, 8);
						end if;
					end loop;
				end if;
			elsif sel = C_AES67 then
				v := (others => '0');
				if G_AES67 then
					v := sel;
				end if;
			elsif sel < C_AES50 + G_AES50_PORTS then
				v := sel;
			else
				v := (others => '0');
			end if;
			active <= v;

			for k in 0 to G_AES50_PORTS - 1 loop
				if v = C_AES50 + k then
					aes50_slave_o(k) <= '1';
				else
					aes50_slave_o(k) <= '0';
				end if;
			end loop;

			aes50_restart_o <= (others => '0');
			if v /= active then
				hold <= G_HOLD_CLKS;
				for k in 0 to G_AES50_PORTS - 1 loop
					if v = C_AES50 + k then
						aes50_restart_o(k) <= '1';
					end if;
				end loop;
			elsif hold /= 0 then
				hold <= hold - 1;
			end if;

			if v = C_AES67 then
				fs_follow_aes67_o <= '1';
			else
				fs_follow_aes67_o <= '0';
			end if;
		end if;
	end process;

	------------------------------------------------------------------------
	-- AES67 reference: 512 fs -> 64 fs
	------------------------------------------------------------------------
	process (aes67_clk_i)
	begin
		if rising_edge(aes67_clk_i) then
			aes67_ref_z <= aes67_ref_i;
			if aes67_ref_i = '1' and aes67_ref_z = '0' then
				aes67_div <= aes67_div + 1;
			end if;
		end if;
	end process;

	------------------------------------------------------------------------
	-- multiplexer
	------------------------------------------------------------------------
	process (active, aes67_div, aes50_ref_i)
	begin
		pll_ref_o <= '0';
		if active = C_AES67 then
			pll_ref_o <= aes67_div(2);
		end if;
		for k in 0 to G_AES50_PORTS - 1 loop
			if active = C_AES50 + k then
				pll_ref_o <= aes50_ref_i(k);
			end if;
		end loop;
	end process;
end architecture rtl;
