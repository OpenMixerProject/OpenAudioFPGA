--
-- OpenAudioFPGA - stereo serializer, left justified, 64 fs (e.g. CS4345)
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
-- Clocked with 256 fs. Per frame: LRCK high = left, 32 SCLK periods per channel,
-- 24 data bits MSB first followed by zeros. The data changes with the falling SCLK
-- edge, the MSB is valid at the first rising SCLK edge after the LRCK edge
-- (Cirrus DS613 fig. 8). left_i / right_i are taken over at the start of the frame.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity lj_stereo_tx is
	port (
		clk_fs256_i	: in  std_logic;
		fsync_i		: in  std_logic;	-- rising edge = start of the frame
		left_i		: in  std_logic_vector(23 downto 0);
		right_i		: in  std_logic_vector(23 downto 0);
		sclk_o		: out std_logic;	-- 64 fs
		lrck_o		: out std_logic;	-- fs
		data_o		: out std_logic
	);
end entity lj_stereo_tx;

architecture rtl of lj_stereo_tx is
	signal cnt		: unsigned(7 downto 0) := (others => '0');	-- 256 fs clocks of the frame
	signal fsync_z	: std_logic := '0';
	signal right	: std_logic_vector(23 downto 0) := (others => '0');
	signal shift	: std_logic_vector(31 downto 0) := (others => '0');
begin
	process (clk_fs256_i)
		variable c : unsigned(7 downto 0);
	begin
		if rising_edge(clk_fs256_i) then
			fsync_z <= fsync_i;
			if fsync_i = '1' and fsync_z = '0' then
				c := (others => '0');
			else
				c := cnt + 1;
			end if;
			cnt <= c;

			-- 4 clocks per SCLK period: low in the first half, high in the second
			sclk_o <= c(1);
			lrck_o <= not c(7);
			if c(1 downto 0) = "00" then
				if c = 0 then
					right <= right_i;
					shift <= left_i & x"00";
				elsif c = 128 then
					shift <= right & x"00";
				else
					shift <= shift(30 downto 0) & '0';
				end if;
			end if;
		end if;
	end process;

	data_o <= shift(31);
end architecture rtl;
