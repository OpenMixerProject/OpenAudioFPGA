--
-- OpenAudioFPGA - Behringer S16: console logic (vendor neutral)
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
-- The S16 main board is an X32 main board without i.MX25, DSPs, expansion card and
-- AUX codec: 16 inputs (two TDM8 lines from the input cards), 8 line outputs, a
-- CS4345 headphone DAC and two network ports. The control processor is an
-- STM32F103; it talks SPIBone on the control bus like the i.MX25 of the X32 and
-- cannot run a PTP stack, so the AES67 core runs PTP itself (PTP_IN_SOFTWARE = false).
--
-- Separate builds: AES67 on A, or AES50 on A (clock follower) and B (cascade).
--
-- TDM lines of the matrix (8 channels each):
--   line 0   in: inputs 1 .. 8 (AD0_DATA0, card 1)    out: line outputs 1 .. 8 (DA_DATA0)
--   line 1   in: inputs 9 .. 16 (AD0_DATA1, card 2)   out: DA_DATA1 (daughter connector)
--   line 2   in: -                                    out: channels 1 / 2 = headphones L / R
--   3 .. 6   AES67, or 3 .. 8 AES50 A and 9 .. 14 AES50 B
-- Lanes from the S16 service manual (A6 -> 8CHIN(1), B6 -> 8CHIN(2), M3 -> output DAC);
-- the slot order within a line is not measured yet.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.system_cfg_pkg.all;

entity s16_common is
	generic (
		G_AES50			: boolean := false	-- AES50-only cascade image
	);
	port (
		-- clocks and resets
		clk_16m_i		: in  std_logic;	-- 16 MHz oscillator
		clk_50m_i		: in  std_logic;	-- 50 MHz RMII clock from the DCM of the top level
		clk_100m_i		: in  std_logic;	-- 100 MHz system clock of the AES67 core
		pll_rst_o		: out std_logic;	-- reset pulse for the DCMs of the top level
		io_rst_o		: out std_logic;	-- reset pulse for the IO registers of the top level

		-- CS2000 PLL: reference from the AES67 NCO, output 1024 fs
		pll_in_o		: out std_logic;
		pll_out_i		: in  std_logic;
		pll_ncs_o		: out std_logic;
		pll_cclk_o		: out std_logic;
		pll_cdata_o		: out std_logic;

		-- audio clocks
		clk_fs256_o		: out std_logic;	-- 12.288 MHz
		fsync_o			: out std_logic;	-- 48 kHz

		-- control bus of the STM32 (SPIBone, register map in rtl/core/openaudio_core.vhd)
		spi_ncs_i		: in  std_logic;
		spi_clk_i		: in  std_logic;
		spi_mosi_i		: in  std_logic;
		spi_miso_o		: out std_logic;
		irq_o			: out std_logic;	-- AES67 Ethernet buffer interrupt

		-- input cards: UART of the STM32 (USART2 TX) to both cards, reset
		mcu_uart_tx_i	: in  std_logic;
		ad_tx_o			: out std_logic;
		conv_nrst_o		: out std_logic;

		-- converters
		ad_data0_i		: in  std_logic;
		ad_data1_i		: in  std_logic;
		da_data0_o		: out std_logic;
		da_data1_o		: out std_logic;
		hp_sclk_o		: out std_logic;
		hp_lrck_o		: out std_logic;
		hp_data_o		: out std_logic;

		-- network ports (0 = A, 1 = B), RMII behind the IO registers
		rmii_crs_dv_i	: in  std_logic_vector(1 downto 0);
		rmii_rxd_i		: in  std_logic_vector(3 downto 0);
		rmii_tx_en_o	: out std_logic_vector(1 downto 0);
		rmii_txd_o		: out std_logic_vector(3 downto 0);
		phy_rst_n_o		: out std_logic;	-- shared by both PHYs

		-- Two clock pairs per AES50 port (index 0 = port A, 1 = port B).
		aes50_clk_a_rx_i	: in  std_logic_vector(1 downto 0);
		aes50_clk_a_tx_o	: out std_logic_vector(1 downto 0);
		aes50_clk_a_tx_en_o	: out std_logic_vector(1 downto 0);
		aes50_clk_a_rx_nen_o	: out std_logic_vector(1 downto 0);
		aes50_clk_b_rx_i	: in  std_logic_vector(1 downto 0);
		aes50_clk_b_tx_o	: out std_logic_vector(1 downto 0);
		aes50_clk_b_tx_en_o	: out std_logic_vector(1 downto 0);
		aes50_clk_b_rx_nen_o	: out std_logic_vector(1 downto 0)
	);
end entity s16_common;

architecture rtl of s16_common is
	constant C_NET_LINE	: natural := 3;		-- after converters and headphones

	function f_aes50_ports return natural is
	begin
		if G_AES50 then
			return 2;
		end if;
		return 0;
	end function;
	constant C_AES50_PORTS	: natural := f_aes50_ports;
	function f_lines return natural is
	begin
		if G_AES50 then return C_NET_LINE + 12; end if;
		return C_NET_LINE + 4;
	end function;
	constant C_LINES : natural := f_lines;
	function f_pll_ratio return std_logic_vector is
	begin
		if G_AES50 then return x"01000000"; end if;  -- 3.072 MHz AES50 clock ×16
		return x"00200000";                         -- 24.576 MHz AES67 clock ×2
	end function;

	-- the AES67 core of the X32, but with its own PTP engine: the STM32 cannot run ptp4l
	function f_aes67_syscfg return t_global_system_cfg is
		variable cfg : t_global_system_cfg :=
			with_soc_type(with_ext_pll_mclk(global_system_cfg_x32, true), EXTERNAL_WB);
	begin
		cfg.PTP_IN_SOFTWARE := false;
		return cfg;
	end function;

	signal pll_rst			: std_logic;
	signal rst				: std_logic;
	signal online			: std_logic;

	signal clk_fs256		: std_logic;
	signal fsync			: std_logic;

	signal tdm_in			: std_logic_vector(C_LINES - 1 downto 0);
	signal tdm_out			: std_logic_vector(C_LINES - 1 downto 0);
	signal tdm_par			: std_logic_vector(C_LINES * 24 - 1 downto 0);

	signal pll_start		: std_logic;
	signal pll_busy			: std_logic;
	signal pll_address		: std_logic_vector(7 downto 0);
	signal pll_data			: std_logic_vector(7 downto 0);
	signal pll_map			: std_logic_vector(7 downto 0);

	signal hp_left			: std_logic_vector(23 downto 0);
	signal hp_right			: std_logic_vector(23 downto 0);
	signal c67_irq			: std_logic;
	signal c67_tx_en		: std_logic;
	signal c67_txd			: std_logic_vector(1 downto 0);
	signal c50_tx_en		: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_txd			: std_logic_vector(2 * C_AES50_PORTS - 1 downto 0);
	signal c50_crs_dv		: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_rxd			: std_logic_vector(2 * C_AES50_PORTS - 1 downto 0);
	signal c50_clk_a_rx		: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_clk_b_rx		: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_clk_a_tx		: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_clk_b_tx		: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_clk_a_tx_en	: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_clk_b_tx_en	: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal c50_phy_rst_n	: std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal aes50_rst		: std_logic := '1';
	signal aes50_sys_mode	: std_logic_vector(2 * C_AES50_PORTS - 1 downto 0) := (others => '0');
	constant C_AUX_TDM : std_logic_vector(C_AES50_PORTS - 1 downto 0) := (others => '0');
	signal c67_pll_ref : std_logic;
	signal c50_ref, c50_active, aux_in, aux_out : std_logic_vector(C_AES50_PORTS - 1 downto 0);
	signal status : std_logic_vector(7 downto 0);
begin

	------------------------------------------------------------------------
	-- startup sequence
	------------------------------------------------------------------------
	u_reset : entity work.reset
		port map (
			clk => clk_16m_i,
			o_pripll_rst => pll_rst,
			o_secpll_rst => open,
			o_global_rst => rst,
			o_online => online);

	pll_rst_o <= pll_rst;
	io_rst_o <= rst;
	conv_nrst_o <= online;

	process (clk_50m_i)
	begin
		if rising_edge(clk_50m_i) then
			irq_o <= c67_irq;
		end if;
	end process;

	------------------------------------------------------------------------
	-- CS2000 follows the selected transport (12.20 fixed-point ratio).
	------------------------------------------------------------------------
	u_pll_config : entity work.cs2000cp_config
		generic map (
			G_RATIO => f_pll_ratio)
		port map (
			clk => clk_16m_i,
			i_start => pll_rst,
			i_txbusy => pll_busy,
			o_address => pll_address,
			o_map => pll_map,
			o_data => pll_data,
			o_start => pll_start);

	u_pll_spi : entity work.spi_tx
		port map (
			clk => clk_16m_i,
			i_address => pll_address,
			i_map => pll_map,
			i_data => pll_data,
			i_start => pll_start,
			o_nCS => pll_ncs_o,
			o_cclk => pll_cclk_o,
			o_cdata => pll_cdata_o,
			o_busy => pll_busy);

	------------------------------------------------------------------------
	-- input cards: gain / phantom commands of the STM32 go straight to the cards
	------------------------------------------------------------------------
	ad_tx_o <= mcu_uart_tx_i;

	------------------------------------------------------------------------
	-- audio core
	------------------------------------------------------------------------
	tdm_in(0) <= ad_data0_i;
	tdm_in(1) <= ad_data1_i;
	tdm_in(C_LINES - 1 downto 2) <= (others => '0');

	da_data0_o <= tdm_out(0);
	da_data1_o <= tdm_out(1);

	u_core : entity work.openaudio_core
		generic map (
			G_TDM_LINES_IN => C_LINES,
			G_TDM_LINES_OUT => C_LINES,
			G_AES50_PORTS => C_AES50_PORTS,
			G_AES50_FIRST_LINE => C_NET_LINE,
			G_AES50_UART_AUX => false,
			G_AES50_TDM_AUX => G_AES50,
			G_AES67 => not G_AES50,
			G_AES67_FIRST_LINE => C_NET_LINE,
			G_AES67_SYSCFG => f_aes67_syscfg,
			G_PLATFORM_ID => 3)
		port map (
			clk_fs1024_i => pll_out_i,
			fs_sync_i => '0',
			clk_fs512_o => open,
			clk_fs256_o => clk_fs256,
			fsync_o => fsync,
			spi_ncs_i => spi_ncs_i,
			spi_clk_i => spi_clk_i,
			spi_mosi_i => spi_mosi_i,
			spi_miso_o => spi_miso_o,
			cfg_bits_o => open,
			status_i => status,
			tdm_i => tdm_in,
			tdm_o => tdm_out,
			tdm_par_o => tdm_par,
			clk50_i => clk_50m_i,
			aes50_rst_i => aes50_rst,
			aes50_fs_mode_i => "01",
			aes50_sys_mode_i => aes50_sys_mode,
			aes50_aux_uart_sel_i => C_AUX_TDM,
			aes50_rmii_crs_dv_i => c50_crs_dv,
			aes50_rmii_rxd_i => c50_rxd,
			aes50_rmii_tx_en_o => c50_tx_en,
			aes50_rmii_txd_o => c50_txd,
			aes50_phy_rst_n_o => c50_phy_rst_n,
			aes50_clk_a_rx_i => c50_clk_a_rx,
			aes50_clk_a_tx_o => c50_clk_a_tx,
			aes50_clk_a_tx_en_o => c50_clk_a_tx_en,
			aes50_clk_b_rx_i => c50_clk_b_rx,
			aes50_clk_b_tx_o => c50_clk_b_tx,
			aes50_clk_b_tx_en_o => c50_clk_b_tx_en,
			aes50_tdm_aux_i => aux_in,
			aes50_tdm_aux_o => aux_out,
			aes50_uart_o => open,
			aes50_ok_o => open,
			aes50_active_o => c50_active,
			aes50_pll_ref_o => c50_ref,
			clk100_i => clk_100m_i,
			aes67_rst_n_i => online,
			aes67_rmii_crs_dv_i => rmii_crs_dv_i(0),
			aes67_rmii_rxd_i => rmii_rxd_i(1 downto 0),
			aes67_rmii_tx_en_o => c67_tx_en,
			aes67_rmii_txd_o => c67_txd,
			aes67_irq_o => c67_irq,
			aes67_pll_ref_o => c67_pll_ref);

	------------------------------------------------------------------------
	-- Transport-specific PHY and clock wiring.
	------------------------------------------------------------------------
	gen_aes67_only : if not G_AES50 generate
		rmii_tx_en_o <= '0' & c67_tx_en;
		rmii_txd_o <= "00" & c67_txd;
		phy_rst_n_o <= online;
		pll_in_o <= c67_pll_ref;
		status <= (others => '0');
		aes50_clk_a_tx_o <= (others => 'Z');
		aes50_clk_b_tx_o <= (others => 'Z');
		aes50_clk_a_tx_en_o <= (others => 'Z');
		aes50_clk_b_tx_en_o <= (others => 'Z');
		aes50_clk_a_rx_nen_o <= (others => 'Z');
		aes50_clk_b_rx_nen_o <= (others => 'Z');
	end generate;

	gen_aes50 : if G_AES50 generate
		signal fs_samples : std_logic_vector(2 downto 0) := "000";
		signal fs_watchdog : natural range 0 to 2047 := 0;
		attribute ASYNC_REG : string;
		attribute ASYNC_REG of fs_samples : signal is "TRUE";
	begin
		u_aes50_rst : entity work.aes50_rst
			port map (
				clk_i => clk_50m_i,
				start_i => online,
				rst_o => aes50_rst);

		-- A follows the console. B sources sync from the same recovered clock,
		-- aligned to the shared matrix's TDM frame clock.
		aes50_sys_mode <= "10" & "00";
		pll_in_o <= c50_ref(0);
		phy_rst_n_o <= c50_phy_rst_n(0) and c50_phy_rst_n(1);
		c50_crs_dv <= rmii_crs_dv_i;
		c50_rxd <= rmii_rxd_i;
		rmii_tx_en_o <= c50_tx_en;
		rmii_txd_o <= c50_txd;
		c50_clk_a_rx <= aes50_clk_a_rx_i;
		c50_clk_b_rx <= aes50_clk_b_rx_i;
		aes50_clk_a_tx_o <= c50_clk_a_tx;
		aes50_clk_b_tx_o <= c50_clk_b_tx;
		aes50_clk_a_tx_en_o <= c50_clk_a_tx_en;
		aes50_clk_b_tx_en_o <= c50_clk_b_tx_en;
		aes50_clk_a_rx_nen_o <= (others => '0');
		aes50_clk_b_rx_nen_o <= (others => '0');
		aux_in <= aux_out(0) & aux_out(1);

		-- CS2000 lock isn't wired on P0AJA. Check the returned frame clock
		-- as well as link activity before the MCU unmutes the analog outputs.
		process (clk_50m_i)
		begin
			if rising_edge(clk_50m_i) then
				fs_samples <= fs_samples(1 downto 0) & fsync;
				if aes50_rst = '1' then
					fs_watchdog <= 0;
				elsif fs_samples(2 downto 1) = "01" then
					fs_watchdog <= 2047;
				elsif fs_watchdog /= 0 then
					fs_watchdog <= fs_watchdog - 1;
				end if;
			end if;
		end process;
		status <= "000000" & c50_active when fs_watchdog /= 0 else (others => '0');
	end generate;

	clk_fs256_o <= clk_fs256;
	fsync_o <= fsync;

	------------------------------------------------------------------------
	-- headphones (CS4345): channels 1 / 2 of line 2
	------------------------------------------------------------------------
	u_hp_demux : entity work.tdm_demux
		port map (
			bclk => clk_fs256,
			fsync => fsync,
			data_in => tdm_par(3 * 24 - 1 downto 2 * 24),
			ch1_out => hp_left,
			ch2_out => hp_right,
			ch3_out => open,
			ch4_out => open,
			ch5_out => open,
			ch6_out => open,
			ch7_out => open,
			ch8_out => open);

	u_hp : entity work.lj_stereo_tx
		port map (
			clk_fs256_i => clk_fs256,
			fsync_i => fsync,
			left_i => hp_left,
			right_i => hp_right,
			sclk_o => hp_sclk_o,
			lrck_o => hp_lrck_o,
			data_o => hp_data_o);
end architecture rtl;
