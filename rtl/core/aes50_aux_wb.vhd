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
-- Aux channel of one AES50 core on the control bus, for hosts without a UART
-- to the FPGA: sits on the aux UART of aes50_core (same bit time) with a byte
-- FIFO per direction.
--
-- Registers (Wishbone, word addresses inside the 64 words of the core's slot,
-- classic cycles, one wait state, never err):
--   4         status (ro)  bits 10 .. 0:  received bytes waiting
--                          bits 26 .. 16: free bytes in the send FIFO
--                          bit 28: received bytes were lost (FIFO full), bit 29: written
--                            bytes were lost; both stay until the next write to status
--                          bit 31: '1' (the registers exist; the words read 0 without them)
--             write        bit 0: drop the received bytes, bit 1: drop the bytes to send
--   16 .. 63  data         read:  bit 8 = '1' with the next received byte in bits 7 .. 0,
--                                 '0' = nothing waiting
--                          write: bits 7 .. 0 = next byte to send
--             All 48 words are the same register, so that bursts work.
--
-- The core sends what arrives without a pause of uart_timeout_clks_i as one aux packet:
-- write the bytes of a message in one go and wait for the FIFO to drain plus that
-- timeout before the next one. Received packets come out back to back; their borders
-- are up to the protocol.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity aes50_aux_wb is
	generic (
		G_FIFO_AW			: natural := 11			-- FIFOs: 2**n - 1 bytes, at most 11
	);
	port (
		-- Wishbone slave
		wb_clk_i			: in  std_logic;
		wb_adr_i			: in  std_logic_vector(29 downto 0);	-- word address, bits 5 .. 0 are used
		wb_dat_i			: in  std_logic_vector(31 downto 0);
		wb_dat_o			: out std_logic_vector(31 downto 0);
		wb_cyc_i			: in  std_logic;
		wb_stb_i			: in  std_logic;
		wb_we_i				: in  std_logic;
		wb_ack_o			: out std_logic;
		wb_err_o			: out std_logic;

		-- aux UART of the AES50 core
		clks_per_bit_i		: in  natural range 0 to 65535;
		uart_rx_i			: in  std_logic;		-- uart_o of the core
		uart_tx_o			: out std_logic			-- uart_i of the core
	);
end entity aes50_aux_wb;

architecture rtl of aes50_aux_wb is
	signal ack			: std_logic := '0';
	signal is_data		: std_logic;

	signal rx_valid		: std_logic;
	signal rx_byte		: std_logic_vector(7 downto 0);
	signal rx_pop		: std_logic := '0';
	signal rx_settle	: std_logic := '0';
	signal rx_ready		: std_logic := '0';		-- the FIFO output (one clock behind its pointers) is the next byte
	signal rx_q			: std_logic_vector(7 downto 0);
	signal rx_count		: unsigned(G_FIFO_AW - 1 downto 0);
	signal rx_ovf		: std_logic;
	signal rx_lost		: std_logic := '0';
	signal rx_flush		: std_logic := '0';

	signal tx_push		: std_logic := '0';
	signal tx_d			: std_logic_vector(7 downto 0) := (others => '0');
	signal tx_pop		: std_logic := '0';
	signal tx_settle	: std_logic := '0';
	signal tx_ready		: std_logic := '0';
	signal tx_q			: std_logic_vector(7 downto 0);
	signal tx_empty		: std_logic;
	signal tx_count		: unsigned(G_FIFO_AW - 1 downto 0);
	signal tx_ovf		: std_logic;
	signal tx_lost		: std_logic := '0';
	signal tx_flush		: std_logic := '0';
	signal tx_busy		: std_logic;
begin
	is_data <= '1' when wb_adr_i(5 downto 4) /= "00" else '0';

	u_rx : entity work.aes50_uart_rx
		port map (
			clk_i => wb_clk_i,
			rx_i => uart_rx_i,
			clks_per_bit_i => clks_per_bit_i,
			valid_o => rx_valid,
			data_o => rx_byte);

	u_rx_fifo : entity work.aes50_fifo
		generic map (
			G_AW => G_FIFO_AW,
			G_DW => 8)
		port map (
			clk_i => wb_clk_i,
			rst_i => rx_flush,
			wr_en_i => rx_valid,
			wr_data_i => rx_byte,
			rd_en_i => rx_pop,
			rd_data_o => rx_q,
			empty_o => open,
			count_o => rx_count,
			overflow_o => rx_ovf);

	u_tx_fifo : entity work.aes50_fifo
		generic map (
			G_AW => G_FIFO_AW,
			G_DW => 8)
		port map (
			clk_i => wb_clk_i,
			rst_i => tx_flush,
			wr_en_i => tx_push,
			wr_data_i => tx_d,
			rd_en_i => tx_pop,
			rd_data_o => tx_q,
			empty_o => tx_empty,
			count_o => tx_count,
			overflow_o => tx_ovf);

	u_tx : entity work.aes50_uart_tx
		port map (
			clk_i => wb_clk_i,
			clks_per_bit_i => clks_per_bit_i,
			start_i => tx_pop,
			data_i => tx_q,
			busy_o => tx_busy,
			tx_o => uart_tx_o);

	process (wb_clk_i)
	begin
		if rising_edge(wb_clk_i) then
			-- send FIFO -> UART: start the byte at the output, then step to the next one
			tx_pop <= '0';
			tx_settle <= tx_pop;
			tx_ready <= not tx_empty and not tx_pop and not tx_flush;
			if tx_ready = '1' and tx_busy = '0' and tx_pop = '0' and tx_settle = '0' and tx_flush = '0' then
				tx_pop <= '1';
			end if;
			if rx_count /= 0 and rx_pop = '0' and rx_flush = '0' then
				rx_ready <= '1';
			else
				rx_ready <= '0';
			end if;

			if rx_ovf = '1' then rx_lost <= '1'; end if;
			if tx_ovf = '1' then tx_lost <= '1'; end if;

			ack <= '0';
			rx_pop <= '0';
			rx_settle <= rx_pop;
			tx_push <= '0';
			rx_flush <= '0';
			tx_flush <= '0';
			if wb_cyc_i = '1' and wb_stb_i = '1' and ack = '0' and rx_pop = '0' and rx_settle = '0' then
				ack <= '1';
				wb_dat_o <= (others => '0');
				if is_data = '1' then
					if wb_we_i = '1' then
						tx_push <= '1';
						tx_d <= wb_dat_i(7 downto 0);
					elsif rx_ready = '1' then
						wb_dat_o(8) <= '1';
						wb_dat_o(7 downto 0) <= rx_q;
						rx_pop <= '1';
					end if;
				elsif wb_we_i = '1' then
					rx_flush <= wb_dat_i(0);
					tx_flush <= wb_dat_i(1);
					rx_lost <= '0';
					tx_lost <= '0';
				else
					wb_dat_o(G_FIFO_AW - 1 downto 0) <= std_logic_vector(rx_count);
					wb_dat_o(16 + G_FIFO_AW - 1 downto 16) <= std_logic_vector(2 ** G_FIFO_AW - 1 - tx_count);
					wb_dat_o(28) <= rx_lost;
					wb_dat_o(29) <= tx_lost;
					wb_dat_o(31) <= '1';
				end if;
			end if;
		end if;
	end process;

	wb_ack_o <= ack;
	wb_err_o <= '0';
end architecture rtl;
