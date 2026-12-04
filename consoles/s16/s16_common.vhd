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
-- CS4345 headphone DAC and two network ports. This file is consoles/x32/x32_common.vhd
-- reduced to that: the network ports are used as on the X32 (AES50 cores first, the
-- AES67 core on the port after them), the clock select of the core chooses
-- the audio clock (AES67 while its port receives, else the AES50 port as AES50 slave).
--
-- The control processor is an STM32F103 on the control bus (SPIBone). It runs no PTP
-- stack, so the AES67 core does PTP itself (G_AES67_HW_PTP), as on the DLS32.
--
-- TDM lines of the matrix (8 channels each):
--   line 0   in: inputs 1 .. 8 (AD0_DATA0, card 1)    out: line outputs 1 .. 8 (DA_DATA0)
--   line 1   in: inputs 9 .. 16 (AD0_DATA1, card 2)   out: DA_DATA1 (daughter connector)
--   line 2   in: -                                    out: channels 1 / 2 = headphones L / R
--   then 6 lines per AES50 core and 4 lines of the AES67 core
-- Which card is on which data line is taken from the service manual, not measured.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity s16_common is
	generic (
		G_AES50_PORTS		: natural range 0 to 2 := 1;	-- AES50 cores
		G_AES67				: boolean := true;				-- AES67 core on the port after the AES50 cores
		G_PLATFORM_ID		: natural range 0 to 255 := 0	-- CSR core_info: 3 = S16 Spartan
	);
	port (
		-- clocks and resets
		clk_16m_i			: in  std_logic;	-- 16 MHz oscillator
		clk_50m_i			: in  std_logic;	-- 50 MHz RMII clock from the DCM of the top level
		clk_100m_i			: in  std_logic := '0';	-- 100 MHz, only needed for AES67
		pll_rst_o			: out std_logic;	-- reset pulse for the DCMs of the top level
		io_rst_o			: out std_logic;	-- reset pulse for the IO registers of the top level

		-- CS2000 PLL
		pll_in_o			: out std_logic;	-- 64 fs from the clock select of the core (16 MHz without AES67)
		pll_out_i			: in  std_logic;	-- 1024 fs
		pll_ncs_o			: out std_logic;
		pll_cclk_o			: out std_logic;
		pll_cdata_o			: out std_logic;

		-- audio clocks
		clk_fs256_o			: out std_logic;	-- 12.288 MHz
		fsync_o				: out std_logic;	-- 48 kHz

		-- control bus of the STM32: SPIBone -> Wishbone, register map in
		-- rtl/core/openaudio_core.vhd and litex_soc/build/*/csr.csv
		spi_ncs_i			: in  std_logic;
		spi_clk_i			: in  std_logic;
		spi_mosi_i			: in  std_logic;
		spi_miso_o			: out std_logic;
		irq_o				: out std_logic;	-- AES67 core: frame for the MCU

		-- input cards: UART of the STM32 (gain / phantom) to both cards
		mcu_uart_tx_i		: in  std_logic;
		ad_tx_o				: out std_logic;
		conv_nrst_o			: out std_logic;

		-- converters
		ad_data0_i			: in  std_logic;
		ad_data1_i			: in  std_logic;
		da_data0_o			: out std_logic;
		da_data1_o			: out std_logic;
		hp_sclk_o			: out std_logic;
		hp_lrck_o			: out std_logic;
		hp_data_o			: out std_logic;

		-- network ports (0 = A, 1 = B), RMII behind the IO registers
		rmii_crs_dv_i		: in  std_logic_vector(1 downto 0);
		rmii_rxd_i			: in  std_logic_vector(3 downto 0);
		rmii_tx_en_o		: out std_logic_vector(1 downto 0);
		rmii_txd_o			: out std_logic_vector(3 downto 0);
		phy_rst_n_o			: out std_logic;	-- one reset line for both PHYs
		-- AES50 clock transceivers of both ports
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
	constant C_BASE_LINES	: natural := 3;		-- converters and headphones
	constant C_AES67_LINE	: natural := C_BASE_LINES + 6 * G_AES50_PORTS;
	constant C_AES67_PORT	: natural := G_AES50_PORTS;			-- network port of the AES67 core

	function f_aes67_lines return natural is
	begin
		if G_AES67 then
			return 4;
		end if;
		return 0;
	end function;
	constant C_LINES		: natural := C_AES67_LINE + f_aes67_lines;

	-- Fixed AES50 system mode of every core: "10", AES50 master. With AES67 it is only used
	-- if the host switches a core to it: G_AES50_AUTO_MODE lets the clock select decide.
	function f_aes50_sys_mode return std_logic_vector is
		variable v : std_logic_vector(2 * G_AES50_PORTS - 1 downto 0);
	begin
		for k in 0 to G_AES50_PORTS - 1 loop
			v(2 * k + 1 downto 2 * k) := "10";
		end loop;
		return v;
	end function;

	-- CS2000 ratio PLL_OUT / PLL_IN (12.20 fixed point): x3.072 from the 16 MHz oscillator,
	-- x16 from the 64 fs reference of the clock select (with AES67)
	function f_pll_ratio return std_logic_vector is
	begin
		if G_AES67 then
			return x"01000000";
		else
			return x"003126E9";
		end if;
	end function;
	constant C_PLL_RATIO	: std_logic_vector(31 downto 0) := f_pll_ratio;

	-- network cores
	signal c50_rmii_crs_dv	: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_rmii_rxd		: std_logic_vector(2 * G_AES50_PORTS - 1 downto 0);
	signal c50_rmii_tx_en	: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_rmii_txd		: std_logic_vector(2 * G_AES50_PORTS - 1 downto 0);
	signal c50_phy_rst_n	: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_clk_a_rx		: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_clk_a_tx		: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_clk_a_tx_en	: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_clk_b_rx		: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_clk_b_tx		: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c50_clk_b_tx_en	: std_logic_vector(G_AES50_PORTS - 1 downto 0);
	signal c67_rmii_crs_dv	: std_logic := '0';
	signal c67_rmii_rxd		: std_logic_vector(1 downto 0) := "00";
	signal c67_rmii_tx_en	: std_logic;
	signal c67_rmii_txd		: std_logic_vector(1 downto 0);
	signal c67_pll_ref		: std_logic;
	signal c67_irq			: std_logic;

	signal pll_rst			: std_logic;
	signal rst				: std_logic;
	signal online			: std_logic;
	signal phy_released		: std_logic := '0';
	signal aes50_rst		: std_logic;
	signal aes50_sys_mode	: std_logic_vector(2 * G_AES50_PORTS - 1 downto 0);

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
begin
	assert not G_AES67 or G_AES50_PORTS <= 1
		report "s16_common: the S16 has two network ports" severity failure;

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

	-- registered: the request is a combination of event registers
	process (clk_50m_i)
	begin
		if rising_edge(clk_50m_i) then
			irq_o <= c67_irq;
		end if;
	end process;
	conv_nrst_o <= online;

	aes50_sys_mode <= f_aes50_sys_mode;

	u_aes50_rst : entity work.aes50_rst
		port map (
			clk_i => clk_50m_i,
			start_i => online,
			rst_o => aes50_rst);

	------------------------------------------------------------------------
	-- CS2000 audio PLL
	------------------------------------------------------------------------
	u_pll_config : entity work.cs2000cp_config
		generic map (
			G_RATIO => C_PLL_RATIO)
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
			G_AES50_PORTS => G_AES50_PORTS,
			G_AES50_FIRST_LINE => C_BASE_LINES,
			G_AES50_AUTO_MODE => G_AES67,	-- without AES67 there is no clock select: fixed AES50 master
			G_AES50_UART_AUX => false,		-- no UART between the cores and the STM32
			G_AES50_TDM_AUX => true,
			G_AES67 => G_AES67,
			G_AES67_FIRST_LINE => C_AES67_LINE,
			G_AES67_HW_PTP => true,
			G_PLATFORM_ID => G_PLATFORM_ID)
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
			tdm_i => tdm_in,
			tdm_o => tdm_out,
			tdm_par_o => tdm_par,
			clk50_i => clk_50m_i,
			aes50_rst_i => aes50_rst,
			aes50_fs_mode_i => "01",
			aes50_sys_mode_i => aes50_sys_mode,
			aes50_aux_uart_sel_i => open,
			aes50_rmii_crs_dv_i => c50_rmii_crs_dv,
			aes50_rmii_rxd_i => c50_rmii_rxd,
			aes50_rmii_tx_en_o => c50_rmii_tx_en,
			aes50_rmii_txd_o => c50_rmii_txd,
			aes50_phy_rst_n_o => c50_phy_rst_n,
			aes50_clk_a_rx_i => c50_clk_a_rx,
			aes50_clk_a_tx_o => c50_clk_a_tx,
			aes50_clk_a_tx_en_o => c50_clk_a_tx_en,
			aes50_clk_b_rx_i => c50_clk_b_rx,
			aes50_clk_b_tx_o => c50_clk_b_tx,
			aes50_clk_b_tx_en_o => c50_clk_b_tx_en,
			aes50_tdm_aux_i => open,
			aes50_tdm_aux_o => open,
			aes50_uart_i => open,
			aes50_uart_o => open,
			aes50_ok_o => open,
			clk100_i => clk_100m_i,
			aes67_rst_n_i => online,
			aes67_rmii_crs_dv_i => c67_rmii_crs_dv,
			aes67_rmii_rxd_i => c67_rmii_rxd,
			aes67_rmii_tx_en_o => c67_rmii_tx_en,
			aes67_rmii_txd_o => c67_rmii_txd,
			aes67_irq_o => c67_irq,
			pll_ref_o => c67_pll_ref);

	------------------------------------------------------------------------
	-- network
	------------------------------------------------------------------------
	gen_port : for p in 0 to 1 generate
		gen_aes50 : if p < G_AES50_PORTS generate
			c50_rmii_crs_dv(p) <= rmii_crs_dv_i(p);
			c50_rmii_rxd(2 * p + 1 downto 2 * p) <= rmii_rxd_i(2 * p + 1 downto 2 * p);
			rmii_tx_en_o(p) <= c50_rmii_tx_en(p);
			rmii_txd_o(2 * p + 1 downto 2 * p) <= c50_rmii_txd(2 * p + 1 downto 2 * p);
			c50_clk_a_rx(p) <= aes50_clk_a_rx_i(p);
			c50_clk_b_rx(p) <= aes50_clk_b_rx_i(p);
			aes50_clk_a_tx_o(p) <= c50_clk_a_tx(p);
			aes50_clk_b_tx_o(p) <= c50_clk_b_tx(p);
			aes50_clk_a_tx_en_o(p) <= c50_clk_a_tx_en(p);
			aes50_clk_b_tx_en_o(p) <= c50_clk_b_tx_en(p);
			aes50_clk_a_rx_nen_o(p) <= '0';
			aes50_clk_b_rx_nen_o(p) <= '0';
		end generate;

		gen_aes67 : if G_AES67 and p = C_AES67_PORT generate
			c67_rmii_crs_dv <= rmii_crs_dv_i(p);
			c67_rmii_rxd <= rmii_rxd_i(2 * p + 1 downto 2 * p);
			rmii_tx_en_o(p) <= c67_rmii_tx_en;
			rmii_txd_o(2 * p + 1 downto 2 * p) <= c67_rmii_txd;
		end generate;

		gen_unused : if p >= G_AES50_PORTS and not (G_AES67 and p = C_AES67_PORT) generate
			rmii_tx_en_o(p) <= '0';
			rmii_txd_o(2 * p + 1 downto 2 * p) <= "00";
		end generate;

		-- no AES50 on this port: clock transceivers off
		gen_no_aes50 : if p >= G_AES50_PORTS generate
			aes50_clk_a_tx_o(p) <= '0';
			aes50_clk_b_tx_o(p) <= '0';
			aes50_clk_a_tx_en_o(p) <= '0';
			aes50_clk_b_tx_en_o(p) <= '0';
			aes50_clk_a_rx_nen_o(p) <= '1';
			aes50_clk_b_rx_nen_o(p) <= '1';
		end generate;
	end generate;

	gen_phy_rst_aes50 : if G_AES50_PORTS > 0 generate
		process (clk_50m_i)
		begin
			if rising_edge(clk_50m_i) then
				if online = '0' then
					phy_released <= '0';
				elsif c50_phy_rst_n(0) = '1' then
					phy_released <= '1';
				end if;
			end if;
		end process;
		phy_rst_n_o <= phy_released;
	end generate;

	gen_phy_rst : if G_AES50_PORTS = 0 generate
		phy_rst_n_o <= online;
	end generate;

	gen_aes67_clk : if G_AES67 generate
		pll_in_o <= c67_pll_ref;
	end generate;

	gen_no_aes67_clk : if not G_AES67 generate
		pll_in_o <= clk_16m_i;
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
