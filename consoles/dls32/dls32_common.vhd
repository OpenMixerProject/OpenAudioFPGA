library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dls32_common is
	generic (
		G_AES67_HW_PTP		: boolean := true;				-- PTP stack in the FPGA
		G_PLATFORM_ID		: natural range 0 to 255 := 0	-- CSR core_info: 4 = DLS32 Lattice (S32 / DL32)
	);
	port (
		-- clocks and resets
		clk_16m_i			: in  std_logic;	-- 16 MHz oscillator
		clk_50m_i			: in  std_logic;	-- 50 MHz RMII clock from the PLL of the top level
		clk_100m_i			: in  std_logic;	-- 100 MHz system clock of the AES67 core
		pll_rst_o			: out std_logic;	-- reset pulse for the PLLs of the top level
		io_rst_o			: out std_logic;	-- reset pulse for the IO registers of the top level
		online_o			: out std_logic;	-- '1' after the startup sequence

		-- CS2000 PLL
		pll_in_o			: out std_logic;	-- CLK_IN: 24.576 MHz from the AES67 core
		pll_out_i			: in  std_logic;	-- CLK_OUT: 1024 fs
		pll_ncs_o			: out std_logic;
		pll_cclk_o			: out std_logic;
		pll_cdata_o			: out std_logic;

		-- audio clocks
		clk_fs512_o			: out std_logic;	-- 24.576 MHz
		clk_fs256_o			: out std_logic;	-- 12.288 MHz
		fsync_o				: out std_logic;	-- 48 kHz

		-- control bus of the MCU: SPIBone -> Wishbone, register map in
		-- rtl/core/openaudio_core.vhd and litex_soc/build/*/csr.csv
		spi_ncs_i			: in  std_logic;
		spi_clk_i			: in  std_logic;
		spi_mosi_i			: in  std_logic;
		spi_miso_o			: out std_logic;
		irq_o				: out std_logic;	-- AES67 core: frame for the MCU

		-- TDM8 data
		ad_data_i			: in  std_logic_vector(3 downto 0);	-- lines 0 .. 3
		da_data_o			: out std_logic_vector(1 downto 0);	-- lines 0 .. 1
		ad_nrst_o			: out std_logic;
		da_nrst_o			: out std_logic;

		-- UltraNet
		p16_a_txp_o			: out std_logic;
		p16_a_txm_o			: out std_logic;
		p16_b_txp_o			: out std_logic;
		p16_b_txm_o			: out std_logic;

		-- network port of the AES67 core, RMII behind the IO registers
		rmii_crs_dv_i		: in  std_logic;
		rmii_rxd_i			: in  std_logic_vector(1 downto 0);
		rmii_tx_en_o		: out std_logic;
		rmii_txd_o			: out std_logic_vector(1 downto 0);
		phy_rst_n_o			: out std_logic
	);
end entity dls32_common;

architecture rtl of dls32_common is
	constant C_AES67_LINE	: natural := 4;
	constant C_LINES		: natural := C_AES67_LINE + 4;

	signal pll_rst			: std_logic;
	signal rst				: std_logic;
	signal online			: std_logic;

	signal clk_fs512		: std_logic;
	signal clk_fs256		: std_logic;
	signal fsync			: std_logic;

	signal tdm_in			: std_logic_vector(C_LINES - 1 downto 0);
	signal tdm_out			: std_logic_vector(C_LINES - 1 downto 0);
	signal tdm_par			: std_logic_vector(C_LINES * 24 - 1 downto 0);
	signal cfg_bits			: std_logic_vector(7 downto 0);
	signal aes67_irq		: std_logic;

	signal pll_start		: std_logic;
	signal pll_busy			: std_logic;
	signal pll_address		: std_logic_vector(7 downto 0);
	signal pll_data			: std_logic_vector(7 downto 0);
	signal pll_map			: std_logic_vector(7 downto 0);

	type t_ultranet_ch is array (1 to 8) of std_logic_vector(23 downto 0);
	signal p16_a_ch			: t_ultranet_ch;
	signal p16_b_ch			: t_ultranet_ch;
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
	online_o <= online;
	phy_rst_n_o <= online;

	process (clk_50m_i)
	begin
		if rising_edge(clk_50m_i) then
			irq_o <= aes67_irq;
			ad_nrst_o <= cfg_bits(0);
			da_nrst_o <= cfg_bits(1);
		end if;
	end process;

	------------------------------------------------------------------------
	-- CS2000 audio PLL: 49.152 MHz = 2 x CLK_IN
	------------------------------------------------------------------------
	u_pll_config : entity work.cs2000cp_config
		generic map (
			G_RATIO => x"00200000")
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
	-- audio core
	------------------------------------------------------------------------
	tdm_in(3 downto 0) <= ad_data_i;
	tdm_in(C_LINES - 1 downto C_AES67_LINE) <= (others => '0');
	da_data_o <= tdm_out(1 downto 0);

	u_core : entity work.openaudio_core
		generic map (
			G_TDM_LINES_IN => C_LINES,
			G_TDM_LINES_OUT => C_LINES,
			G_AES50_PORTS => 0,
			G_AES67 => true,
			G_AES67_FIRST_LINE => C_AES67_LINE,
			G_AES67_HW_PTP => G_AES67_HW_PTP,
			G_PLATFORM_ID => G_PLATFORM_ID)
		port map (
			clk_fs1024_i => pll_out_i,
			fs_sync_i => '0',
			clk_fs512_o => clk_fs512,
			clk_fs256_o => clk_fs256,
			fsync_o => fsync,
			spi_ncs_i => spi_ncs_i,
			spi_clk_i => spi_clk_i,
			spi_mosi_i => spi_mosi_i,
			spi_miso_o => spi_miso_o,
			cfg_bits_o => cfg_bits,
			tdm_i => tdm_in,
			tdm_o => tdm_out,
			tdm_par_o => tdm_par,
			clk50_i => clk_50m_i,
			aes50_rst_i => '1',
			aes50_fs_mode_i => "01",
			aes50_sys_mode_i => open,
			aes50_aux_uart_sel_i => open,
			aes50_rmii_crs_dv_i => open,
			aes50_rmii_rxd_i => open,
			aes50_rmii_tx_en_o => open,
			aes50_rmii_txd_o => open,
			aes50_phy_rst_n_o => open,
			aes50_clk_a_rx_i => open,
			aes50_clk_a_tx_o => open,
			aes50_clk_a_tx_en_o => open,
			aes50_clk_b_rx_i => open,
			aes50_clk_b_tx_o => open,
			aes50_clk_b_tx_en_o => open,
			aes50_tdm_aux_i => open,
			aes50_tdm_aux_o => open,
			aes50_uart_i => open,
			aes50_uart_o => open,
			aes50_ok_o => open,
			clk100_i => clk_100m_i,
			aes67_rst_n_i => online,
			aes67_rmii_crs_dv_i => rmii_crs_dv_i,
			aes67_rmii_rxd_i => rmii_rxd_i,
			aes67_rmii_tx_en_o => rmii_tx_en_o,
			aes67_rmii_txd_o => rmii_txd_o,
			aes67_irq_o => aes67_irq,
			aes67_pll_ref_o => pll_in_o);

	clk_fs512_o <= clk_fs512;
	clk_fs256_o <= clk_fs256;
	fsync_o <= fsync;

	------------------------------------------------------------------------
	-- UltraNet: lines 2 and 3
	------------------------------------------------------------------------
	u_p16_a_demux : entity work.tdm_demux
		port map (
			bclk => clk_fs256,
			fsync => fsync,
			data_in => tdm_par(3 * 24 - 1 downto 2 * 24),
			ch1_out => p16_a_ch(1),
			ch2_out => p16_a_ch(2),
			ch3_out => p16_a_ch(3),
			ch4_out => p16_a_ch(4),
			ch5_out => p16_a_ch(5),
			ch6_out => p16_a_ch(6),
			ch7_out => p16_a_ch(7),
			ch8_out => p16_a_ch(8));

	u_p16_a : entity work.ultranet_tx
		port map (
			bit_clock => clk_fs512,
			ch1 => p16_a_ch(1),
			ch2 => p16_a_ch(2),
			ch3 => p16_a_ch(3),
			ch4 => p16_a_ch(4),
			ch5 => p16_a_ch(5),
			ch6 => p16_a_ch(6),
			ch7 => p16_a_ch(7),
			ch8 => p16_a_ch(8),
			ultranet_out_p => p16_a_txp_o,
			ultranet_out_m => p16_a_txm_o);

	u_p16_b_demux : entity work.tdm_demux
		port map (
			bclk => clk_fs256,
			fsync => fsync,
			data_in => tdm_par(4 * 24 - 1 downto 3 * 24),
			ch1_out => p16_b_ch(1),
			ch2_out => p16_b_ch(2),
			ch3_out => p16_b_ch(3),
			ch4_out => p16_b_ch(4),
			ch5_out => p16_b_ch(5),
			ch6_out => p16_b_ch(6),
			ch7_out => p16_b_ch(7),
			ch8_out => p16_b_ch(8));

	u_p16_b : entity work.ultranet_tx
		port map (
			bit_clock => clk_fs512,
			ch1 => p16_b_ch(1),
			ch2 => p16_b_ch(2),
			ch3 => p16_b_ch(3),
			ch4 => p16_b_ch(4),
			ch5 => p16_b_ch(5),
			ch6 => p16_b_ch(6),
			ch7 => p16_b_ch(7),
			ch8 => p16_b_ch(8),
			ultranet_out_p => p16_b_txp_o,
			ultranet_out_m => p16_b_txm_o);
end architecture rtl;
