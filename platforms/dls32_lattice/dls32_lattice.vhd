--
-- OpenAudioFPGA - Behringer S32 / Midas DL32 with the Lattice ECP5 (LFE5U-25F-8BG381)
-- Copyright 2026 OpenMixerProject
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
-- The PLLs and IO registers are the Clarity Designer modules of platforms/x32_lattice/ip.

library ieee;
use ieee.std_logic_1164.all;

entity dls32_lattice is
	generic (
		G_AES50_PORTS			: natural range 0 to 1 := 1		-- AES50 core on port A
	);
	port (
		fpgaclk					: in  std_logic;	-- 16 MHz oscillator

		-- CS2000 audio PLL
		PLL_OUT					: in  std_logic;	-- CLK_OUT, 49.152 MHz
		PLL_AUX					: in  std_logic;	-- AUX_OUT
		PLL_IN					: out std_logic;	-- CLK_IN
		PLL_nCS					: out std_logic;
		PLL_CCLK				: out std_logic;
		PLL_CDATA				: out std_logic;

		-- MCU (GD32F303)
		SPI_nCS					: in  std_logic;	-- PC0: control bus (SPIBone)
		SPI_CLK					: in  std_logic;	-- PA5
		SPI_MOSI				: in  std_logic;	-- PA7
		SPI_MISO				: out std_logic;	-- PA6
		MCU_PLL_nCS				: in  std_logic;	-- PC1: CS2000 chip select of the stock firmware, unused
		MCU_PA4					: in  std_logic;	-- unused
		MCU_PA2					: in  std_logic;	-- USART2 TX, unused

		-- AD boards (XLR in 1 - 32, 4 x TDM8)
		AD_MCLK					: out std_logic;
		AD_BCLK					: out std_logic;
		AD_FSYNC				: out std_logic;
		AD_DATA0				: in  std_logic;
		AD_DATA1				: in  std_logic;
		AD_DATA2				: in  std_logic;
		AD_DATA3				: in  std_logic;
		AD_nRESET				: out std_logic;

		-- DA board (XLR out 1 - 16, 2 x TDM8)
		DA_MCLK					: out std_logic;
		DA_BCLK					: out std_logic;
		DA_FSYNC				: out std_logic;
		DA_DATA0				: out std_logic;
		DA_DATA1				: out std_logic;
		DA_nRESET				: out std_logic;

		-- digital outputs behind the 74LVC245
		P16_A_TXP				: out std_logic;
		P16_A_TXM				: out std_logic;
		P16_B_TXP				: out std_logic;
		P16_B_TXM				: out std_logic;
		AES3_A_TXP				: out std_logic;
		AES3_A_TXM				: out std_logic;
		AES3_B_TXP				: out std_logic;
		AES3_B_TXM				: out std_logic;
		ADAT1_TX				: out std_logic;
		ADAT2_TX				: out std_logic;

		-- PHYs (LAN8720A), management and reset are shared
		phy_rst_n_out			: out std_logic;
		phy_mdc_out				: out std_logic;
		phy_mdio				: in  std_logic;

		-- port "AES50 A": AES50
		aes50a_rmii_crs_dv_in	: in  std_logic;
		aes50a_rmii_rxd_0_in	: in  std_logic;
		aes50a_rmii_rxd_1_in	: in  std_logic;
		aes50a_rmii_clk_out		: out std_logic;
		aes50a_rmii_tx_en_out	: out std_logic;
		aes50a_rmii_txd_0_out	: out std_logic;
		aes50a_rmii_txd_1_out	: out std_logic;
		aes50a_clk1_rx_in		: in  std_logic;
		aes50a_clk1_rx_nen_out	: out std_logic;
		aes50a_clk1_tx_en_out	: out std_logic;
		aes50a_clk1_tx_out		: out std_logic;
		aes50a_clk2_rx_in		: in  std_logic;
		aes50a_clk2_rx_nen_out	: out std_logic;
		aes50a_clk2_tx_en_out	: out std_logic;
		aes50a_clk2_tx_out		: out std_logic;

		-- port "AES50 B": AES67
		aes50b_rmii_crs_dv_in	: in  std_logic;
		aes50b_rmii_rxd_0_in	: in  std_logic;
		aes50b_rmii_rxd_1_in	: in  std_logic;
		aes50b_rmii_clk_out		: out std_logic;
		aes50b_rmii_tx_en_out	: out std_logic;
		aes50b_rmii_txd_0_out	: out std_logic;
		aes50b_rmii_txd_1_out	: out std_logic;
		aes50b_clk1_rx_in		: in  std_logic;
		aes50b_clk1_rx_nen_out	: out std_logic;
		aes50b_clk1_tx_en_out	: out std_logic;
		aes50b_clk1_tx_out		: out std_logic;
		aes50b_clk2_rx_in		: in  std_logic;
		aes50b_clk2_rx_nen_out	: out std_logic;
		aes50b_clk2_tx_en_out	: out std_logic;
		aes50b_clk2_tx_out		: out std_logic
	);
end entity dls32_lattice;

architecture rtl of dls32_lattice is
	------------------------------------------------------------------------
	-- Lattice IP (Clarity Designer, Verilog), see ../x32_lattice/ip/
	------------------------------------------------------------------------
	-- 16 MHz -> 100 MHz
	component lattice_pll
		port (
			CLKI	: in  std_logic;
			RST		: in  std_logic;
			CLKOP	: out std_logic;
			CLKOS	: out std_logic);
	end component;

	-- 16 MHz -> 50 MHz
	component lattice_pll_phy
		port (
			CLKI	: in  std_logic;
			RST		: in  std_logic;
			CLKOP	: out std_logic;
			CLKOS	: out std_logic);
	end component;

	-- input registers in the IO cells (falling edge)
	component aes50_rmii_rxd
		port (
			clkin	: in  std_logic;
			reset	: in  std_logic;
			datain	: in  std_logic_vector(2 downto 0);
			sclk	: out std_logic;
			q		: out std_logic_vector(2 downto 0));
	end component;

	-- output registers in the IO cells
	component aes50_rmii_txd
		port (
			refclk	: in  std_logic;
			reset	: in  std_logic;
			data	: in  std_logic_vector(2 downto 0);
			clkout	: out std_logic;
			dout	: out std_logic_vector(2 downto 0));
	end component;

	-- DDR output register: forwards the 50 MHz clock to the PHY
	component aes50_clk_ddr
		port (
			refclk	: in  std_logic;
			reset	: in  std_logic;
			data	: in  std_logic_vector(1 downto 0);
			clkout	: out std_logic;
			dout	: out std_logic_vector(0 to 0));
	end component;

	signal clk_16MHz		: std_logic;
	signal clk_50MHz		: std_logic;
	signal clk_100MHz		: std_logic;
	signal clk_24_576MHz	: std_logic;
	signal clk_12_288MHz	: std_logic;
	signal tdm_fs			: std_logic;

	signal pripll_rst		: std_logic;
	signal rst				: std_logic;

	-- RMII at the IO registers: bit 0 = CRS_DV / TX_EN, bits 2 .. 1 = RXD / TXD
	signal rmii_a_rxd_in	: std_logic_vector(2 downto 0);
	signal rmii_a_rxd_reg	: std_logic_vector(2 downto 0);
	signal rmii_a_txd_reg	: std_logic_vector(2 downto 0);
	signal rmii_a_txd_out	: std_logic_vector(2 downto 0);
	signal rmii_b_rxd_in	: std_logic_vector(2 downto 0);
	signal rmii_b_rxd_reg	: std_logic_vector(2 downto 0);
	signal rmii_b_txd_reg	: std_logic_vector(2 downto 0);
	signal rmii_b_txd_out	: std_logic_vector(2 downto 0);
	signal rmii_crs_dv		: std_logic_vector(1 downto 0);
	signal rmii_rxd			: std_logic_vector(3 downto 0);
	signal rmii_tx_en		: std_logic_vector(1 downto 0);
	signal rmii_txd			: std_logic_vector(3 downto 0);
	signal phy_clk_data		: std_logic_vector(1 downto 0);
	signal phy_a_clk		: std_logic_vector(0 to 0);
	signal phy_b_clk		: std_logic_vector(0 to 0);

	signal ad_data			: std_logic_vector(3 downto 0);
	signal da_data			: std_logic_vector(1 downto 0);
begin
	------------------------------------------------------------------------
	-- clocks
	------------------------------------------------------------------------
	clk_16MHz <= fpgaclk;

	-- 100 MHz system clock of the AES67 core
	b2v_inst_pll : lattice_pll
		port map (
			CLKI => clk_16MHz,
			RST => pripll_rst,
			CLKOP => open,
			CLKOS => clk_100MHz);

	-- 50 MHz RMII clock
	b2v_inst_pll_phy : lattice_pll_phy
		port map (
			CLKI => clk_16MHz,
			RST => pripll_rst,
			CLKOP => open,
			CLKOS => clk_50MHz);

	------------------------------------------------------------------------
	-- RMII IO registers and clock forwarding
	------------------------------------------------------------------------
	phy_clk_data <= "10";

	rmii_a_rxd_in <= aes50a_rmii_rxd_1_in & aes50a_rmii_rxd_0_in & aes50a_rmii_crs_dv_in;

	b2v_inst_rmii_rxd : aes50_rmii_rxd
		port map (
			clkin => clk_50MHz,
			reset => rst,
			datain => rmii_a_rxd_in,
			sclk => open,
			q => rmii_a_rxd_reg);

	rmii_a_txd_reg <= rmii_txd(1 downto 0) & rmii_tx_en(0);

	b2v_inst_rmii_txd : aes50_rmii_txd
		port map (
			refclk => clk_50MHz,
			reset => rst,
			data => rmii_a_txd_reg,
			clkout => open,
			dout => rmii_a_txd_out);

	aes50a_rmii_tx_en_out <= rmii_a_txd_out(0);
	aes50a_rmii_txd_0_out <= rmii_a_txd_out(1);
	aes50a_rmii_txd_1_out <= rmii_a_txd_out(2);

	rmii_b_rxd_in <= aes50b_rmii_rxd_1_in & aes50b_rmii_rxd_0_in & aes50b_rmii_crs_dv_in;

	b2v_inst_rmii_rxd_b : aes50_rmii_rxd
		port map (
			clkin => clk_50MHz,
			reset => rst,
			datain => rmii_b_rxd_in,
			sclk => open,
			q => rmii_b_rxd_reg);

	rmii_b_txd_reg <= rmii_txd(3 downto 2) & rmii_tx_en(1);

	b2v_inst_rmii_txd_b : aes50_rmii_txd
		port map (
			refclk => clk_50MHz,
			reset => rst,
			data => rmii_b_txd_reg,
			clkout => open,
			dout => rmii_b_txd_out);

	aes50b_rmii_tx_en_out <= rmii_b_txd_out(0);
	aes50b_rmii_txd_0_out <= rmii_b_txd_out(1);
	aes50b_rmii_txd_1_out <= rmii_b_txd_out(2);

	rmii_crs_dv <= rmii_b_rxd_reg(0) & rmii_a_rxd_reg(0);
	rmii_rxd <= rmii_b_rxd_reg(2 downto 1) & rmii_a_rxd_reg(2 downto 1);

	b2v_inst_phy_a_clk : aes50_clk_ddr
		port map (
			refclk => clk_50MHz,
			reset => rst,
			data => phy_clk_data,
			clkout => open,
			dout => phy_a_clk);

	b2v_inst_phy_b_clk : aes50_clk_ddr
		port map (
			refclk => clk_50MHz,
			reset => rst,
			data => phy_clk_data,
			clkout => open,
			dout => phy_b_clk);

	aes50a_rmii_clk_out <= phy_a_clk(0);
	aes50b_rmii_clk_out <= phy_b_clk(0);

	-- the PHYs keep their strapped configuration
	phy_mdc_out <= '0';

	------------------------------------------------------------------------
	-- AES50 clock transceivers of port B: drivers and receivers off
	------------------------------------------------------------------------
	aes50b_clk1_tx_out <= '0';
	aes50b_clk1_tx_en_out <= '0';
	aes50b_clk1_rx_nen_out <= '1';
	aes50b_clk2_tx_out <= '0';
	aes50b_clk2_tx_en_out <= '0';
	aes50b_clk2_rx_nen_out <= '1';

	------------------------------------------------------------------------
	-- console logic
	------------------------------------------------------------------------
	u_dls32 : entity work.dls32_common
		generic map (
			G_AES50_PORTS => G_AES50_PORTS,
			G_AES67_HW_PTP => true,
			G_PLATFORM_ID => 4)
		port map (
			clk_16m_i => clk_16MHz,
			clk_50m_i => clk_50MHz,
			clk_100m_i => clk_100MHz,
			pll_rst_o => pripll_rst,
			io_rst_o => rst,
			online_o => open,
			pll_in_o => PLL_IN,
			pll_out_i => PLL_OUT,
			pll_ncs_o => PLL_nCS,
			pll_cclk_o => PLL_CCLK,
			pll_cdata_o => PLL_CDATA,
			clk_fs512_o => clk_24_576MHz,
			clk_fs256_o => clk_12_288MHz,
			fsync_o => tdm_fs,
			spi_ncs_i => SPI_nCS,
			spi_clk_i => SPI_CLK,
			spi_mosi_i => SPI_MOSI,
			spi_miso_o => SPI_MISO,
			irq_o => open,
			ad_data_i => ad_data,
			da_data_o => da_data,
			ad_nrst_o => AD_nRESET,
			da_nrst_o => DA_nRESET,
			p16_a_txp_o => P16_A_TXP,
			p16_a_txm_o => P16_A_TXM,
			p16_b_txp_o => P16_B_TXP,
			p16_b_txm_o => P16_B_TXM,
			rmii_crs_dv_i => rmii_crs_dv,
			rmii_rxd_i => rmii_rxd,
			rmii_tx_en_o => rmii_tx_en,
			rmii_txd_o => rmii_txd,
			phy_rst_n_o => phy_rst_n_out,
			aes50_clk_a_rx_i => aes50a_clk1_rx_in,
			aes50_clk_a_tx_o => aes50a_clk1_tx_out,
			aes50_clk_a_tx_en_o => aes50a_clk1_tx_en_out,
			aes50_clk_a_rx_nen_o => aes50a_clk1_rx_nen_out,
			aes50_clk_b_rx_i => aes50a_clk2_rx_in,
			aes50_clk_b_tx_o => aes50a_clk2_tx_out,
			aes50_clk_b_tx_en_o => aes50a_clk2_tx_en_out,
			aes50_clk_b_rx_nen_o => aes50a_clk2_rx_nen_out);

	ad_data <= AD_DATA3 & AD_DATA2 & AD_DATA1 & AD_DATA0;
	DA_DATA0 <= da_data(0);
	DA_DATA1 <= da_data(1);

	------------------------------------------------------------------------
	-- audio clocks of the converter boards
	------------------------------------------------------------------------
	AD_MCLK <= clk_12_288MHz;
	AD_BCLK <= clk_12_288MHz;
	AD_FSYNC <= tdm_fs;
	DA_MCLK <= clk_12_288MHz;
	DA_BCLK <= clk_12_288MHz;
	DA_FSYNC <= tdm_fs;

	------------------------------------------------------------------------
	-- outputs without function yet
	------------------------------------------------------------------------
	AES3_A_TXP <= '0';
	AES3_A_TXM <= '0';
	AES3_B_TXP <= '0';
	AES3_B_TXM <= '0';
	ADAT1_TX <= '0';
	ADAT2_TX <= '0';
end architecture rtl;
