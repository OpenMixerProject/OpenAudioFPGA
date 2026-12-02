--
-- OpenAudioFPGA - Behringer S16 (P0AJA main board, XC3S1400A-4FTG256C): top level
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
-- Only what is specific to the Spartan-3A board: pins (names as in s16_spartan.ucf),
-- DCMs, clock buffers, RMII IO registers and DDR clock outputs (the IP of
-- platforms/x32_spartan/ip). Everything else is consoles/s16/s16_common.vhd.
--
-- Control bus: the STM32 uses the SPI pins it shares with the configuration flash
-- (PA5 / PA7 / PA6 = R14 / P10 / T14) and SEL0_FPGA (PC0, R5) as chip select. The
-- flash is deselected by the STM32 (PA0 high) after configuration. MISO is only
-- driven while SEL0 is low.

library ieee;
use ieee.std_logic_1164.all;
library unisim;
use unisim.vcomponents.all;

entity s16_spartan is
	generic (G_AES50 : boolean := false);
	port (
		FPGACLK			: in  std_logic;	-- 16 MHz

		-- CS2000 audio PLL
		PLL_OUT			: in  std_logic;
		PLL_IN			: out std_logic;
		PLL_nCS			: out std_logic;
		PLL_CCLK		: out std_logic;
		PLL_CDATA		: out std_logic;

		-- STM32
		SPI_nCS			: in  std_logic;	-- SEL0_FPGA (PC0)
		SPI_CLK			: in  std_logic;
		SPI_MOSI		: in  std_logic;
		SPI_MISO		: out std_logic;
		MCU_UART_TX		: in  std_logic;	-- USART2 TX (PA2): gain / phantom of the input cards

		-- input cards
		AD_nRESET		: out std_logic;
		AD0_TX			: out std_logic;
		AD0_DATA0		: in  std_logic;
		AD0_DATA1		: in  std_logic;
		AD0_MCLK		: out std_logic;
		AD0_BCLK		: out std_logic;
		AD0_FSYNC		: out std_logic;

		-- output card
		DA_nRESET		: out std_logic;
		DA_DATA0		: out std_logic;
		DA_DATA1		: out std_logic;
		DA_MCLK			: out std_logic;
		DA_BCLK			: out std_logic;
		DA_FSYNC		: out std_logic;

		-- headphone DAC (CS4345)
		HP_MCLK			: out std_logic;
		HP_SCLK			: out std_logic;
		HP_LRCK			: out std_logic;
		HP_DATA			: out std_logic;

		-- Ethernet PHYs (LAN8720A)
		PHY_nRST		: out std_logic;	-- shared
		a_rmii_crs_dv	: in  std_logic;
		a_rmii_rxd_0	: in  std_logic;
		a_rmii_rxd_1	: in  std_logic;
		a_rmii_clk		: out std_logic;
		a_rmii_tx_en	: out std_logic;
		a_rmii_txd_0	: out std_logic;
		a_rmii_txd_1	: out std_logic;
		b_rmii_crs_dv	: in  std_logic;
		b_rmii_rxd_0	: in  std_logic;
		b_rmii_rxd_1	: in  std_logic;
		b_rmii_clk		: out std_logic;
		b_rmii_tx_en	: out std_logic;
		b_rmii_txd_0	: out std_logic;
		b_rmii_txd_1	: out std_logic;

		-- AES50 sync transceivers, vector index 0 = port A and 1 = port B.
		sync_a_rx, sync_b_rx : in std_logic_vector(1 downto 0);
		sync_a_tx, sync_b_tx : out std_logic_vector(1 downto 0);
		sync_a_tx_en, sync_b_tx_en : out std_logic_vector(1 downto 0);
		sync_a_rx_nen, sync_b_rx_nen : out std_logic_vector(1 downto 0)
	);
end entity s16_spartan;

architecture rtl of s16_spartan is
	signal clk_49_152MHz	: std_logic;
	signal clk_50MHz		: std_logic;
	signal clk_50MHz_inv	: std_logic;
	signal clk_100MHz		: std_logic;
	signal clk_12_288MHz	: std_logic;
	signal tdm_fs			: std_logic;

	signal pripll_rst		: std_logic;
	signal rst				: std_logic;
	signal conv_nrst		: std_logic;
	signal miso				: std_logic;
	signal rmii_crs_dv		: std_logic_vector(1 downto 0);
	signal rmii_rxd			: std_logic_vector(3 downto 0);

	-- RMII: bit 0 = CRS_DV / TX_EN, bits 2 .. 1 = RXD / TXD
	signal a_rxd			: std_logic_vector(2 downto 0);
	signal a_txd			: std_logic_vector(2 downto 0);
	signal b_rxd			: std_logic_vector(2 downto 0);
	signal b_txd			: std_logic_vector(2 downto 0);

	signal rmii_tx_en		: std_logic_vector(1 downto 0);
	signal rmii_txd			: std_logic_vector(3 downto 0);
begin
	------------------------------------------------------------------------
	-- clocks
	------------------------------------------------------------------------
	u_bufg_pll_out : BUFG
		port map (
			I => PLL_OUT,
			O => clk_49_152MHz);

	-- 50 MHz RMII clock (and its inversion for the DDR registers)
	u_dcm : entity work.dcm2
		port map (
			CLKIN_IN => FPGACLK,
			RST_IN => pripll_rst,
			CLKFX_OUT => clk_50MHz,
			CLKFX180_OUT => clk_50MHz_inv,
			CLK0_OUT => open,
			LOCKED_OUT => open);

	-- 100 MHz system clock of the AES67 core
	gen_aes67_clock : if not G_AES50 generate
		u_dcm100 : entity work.dcm1
			port map (
				CLKIN_IN => FPGACLK,
				RST_IN => pripll_rst,
				CLKFX_OUT => clk_100MHz,
				CLK0_OUT => open,
				LOCKED_OUT => open);
	end generate;
	gen_no_aes67_clock : if G_AES50 generate
		clk_100MHz <= '0';
	end generate;

	------------------------------------------------------------------------
	-- RMII IO registers and clock forwarding
	------------------------------------------------------------------------
	u_rmii_rxd_a : entity work.aes50_rmii_rxd
		port map (
			clk_in => clk_50MHz,
			clk_in_inv => clk_50MHz_inv,
			reset => rst,
			rmii_crs_dv => a_rmii_crs_dv,
			rmii_rxd0 => a_rmii_rxd_0,
			rmii_rxd1 => a_rmii_rxd_1,
			q => a_rxd);

	u_rmii_txd_a : entity work.aes50_rmii_txd
		port map (
			clk_in => clk_50MHz,
			clk_in_inv => clk_50MHz_inv,
			reset => rst,
			data => a_txd,
			rmii_tx_en => a_rmii_tx_en,
			rmii_txd0 => a_rmii_txd_0,
			rmii_txd1 => a_rmii_txd_1);

	u_rmii_clk_a : entity work.oddr_clock
		port map (
			clk_in => clk_50MHz,
			clk_in_inv => clk_50MHz_inv,
			reset => rst,
			d0 => '1',
			d1 => '0',
			Q => a_rmii_clk);

	u_rmii_rxd_b : entity work.aes50_rmii_rxd
		port map (
			clk_in => clk_50MHz,
			clk_in_inv => clk_50MHz_inv,
			reset => rst,
			rmii_crs_dv => b_rmii_crs_dv,
			rmii_rxd0 => b_rmii_rxd_0,
			rmii_rxd1 => b_rmii_rxd_1,
			q => b_rxd);

	u_rmii_txd_b : entity work.aes50_rmii_txd
		port map (
			clk_in => clk_50MHz,
			clk_in_inv => clk_50MHz_inv,
			reset => rst,
			data => b_txd,
			rmii_tx_en => b_rmii_tx_en,
			rmii_txd0 => b_rmii_txd_0,
			rmii_txd1 => b_rmii_txd_1);

	u_rmii_clk_b : entity work.oddr_clock
		port map (
			clk_in => clk_50MHz,
			clk_in_inv => clk_50MHz_inv,
			reset => rst,
			d0 => '1',
			d1 => '0',
			Q => b_rmii_clk);

	rmii_crs_dv <= b_rxd(0) & a_rxd(0);
	rmii_rxd <= b_rxd(2 downto 1) & a_rxd(2 downto 1);
	a_txd <= rmii_txd(1 downto 0) & rmii_tx_en(0);
	b_txd <= rmii_txd(3 downto 2) & rmii_tx_en(1);

	------------------------------------------------------------------------
	-- console logic
	------------------------------------------------------------------------
	u_s16 : entity work.s16_common
		generic map (G_AES50 => G_AES50)
		port map (
			clk_16m_i => FPGACLK,
			clk_50m_i => clk_50MHz,
			clk_100m_i => clk_100MHz,
			pll_rst_o => pripll_rst,
			io_rst_o => rst,
			pll_in_o => PLL_IN,
			pll_out_i => clk_49_152MHz,
			pll_ncs_o => PLL_nCS,
			pll_cclk_o => PLL_CCLK,
			pll_cdata_o => PLL_CDATA,
			clk_fs256_o => clk_12_288MHz,
			fsync_o => tdm_fs,
			spi_ncs_i => SPI_nCS,
			spi_clk_i => SPI_CLK,
			spi_mosi_i => SPI_MOSI,
			spi_miso_o => miso,
			irq_o => open,			-- no free line to the STM32
			mcu_uart_tx_i => MCU_UART_TX,
			ad_tx_o => AD0_TX,
			conv_nrst_o => conv_nrst,
			ad_data0_i => AD0_DATA0,
			ad_data1_i => AD0_DATA1,
			da_data0_o => DA_DATA0,
			da_data1_o => DA_DATA1,
			hp_sclk_o => HP_SCLK,
			hp_lrck_o => HP_LRCK,
			hp_data_o => HP_DATA,
			rmii_crs_dv_i => rmii_crs_dv,
			rmii_rxd_i => rmii_rxd,
			rmii_tx_en_o => rmii_tx_en,
			rmii_txd_o => rmii_txd,
			phy_rst_n_o => PHY_nRST,
			aes50_clk_a_rx_i => sync_a_rx,
			aes50_clk_a_tx_o => sync_a_tx,
			aes50_clk_a_tx_en_o => sync_a_tx_en,
			aes50_clk_a_rx_nen_o => sync_a_rx_nen,
			aes50_clk_b_rx_i => sync_b_rx,
			aes50_clk_b_tx_o => sync_b_tx,
			aes50_clk_b_tx_en_o => sync_b_tx_en,
			aes50_clk_b_rx_nen_o => sync_b_rx_nen);

	-- the flash shares MISO: only drive it while the FPGA is selected
	SPI_MISO <= miso when SPI_nCS = '0' else 'Z';

	------------------------------------------------------------------------
	-- audio clocks and resets of the boards
	------------------------------------------------------------------------
	AD0_MCLK <= clk_12_288MHz;
	AD0_BCLK <= clk_12_288MHz;
	AD0_FSYNC <= tdm_fs;
	DA_MCLK <= clk_12_288MHz;
	DA_BCLK <= clk_12_288MHz;
	gen_aes67_dac_fsync : if not G_AES50 generate
		DA_FSYNC <= tdm_fs;
	end generate;
	gen_aes50_dac_fsync : if G_AES50 generate
		-- CS4385 TDM expects a 1–7 BCLK pulse, not a half-frame high.
		-- Keep the existing start edge and end it two BCLKs later.
		signal delayed_fs : std_logic_vector(7 downto 0) := (others => '0');
	begin
		process (clk_49_152MHz)
		begin
			if rising_edge(clk_49_152MHz) then
				delayed_fs <= delayed_fs(6 downto 0) & tdm_fs;
			end if;
		end process;
		DA_FSYNC <= tdm_fs and not delayed_fs(7);
	end generate;
	HP_MCLK <= clk_12_288MHz;
	AD_nRESET <= conv_nrst;
	DA_nRESET <= conv_nrst;
end architecture rtl;
