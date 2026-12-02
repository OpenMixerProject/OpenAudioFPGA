library ieee;
use ieee.std_logic_1164.all;
use work.ethernet_types.all;
use work.ace_pkg.all;

-- Insert at ethernet_top's client side of entity ethernet, after its TX
-- arbiter/aggregator and before ethernet_receive. One MAC/PHY per port.
-- Select a protocol while both domains are in reset; hold it during traffic.
entity ace_mac_port is
    port (ace_mode : in std_logic;
          tx_clk, tx_rst, rx_clk, rx_rst : in std_logic;
          mac_busy, mac_sent, mac_rx_frame, mac_received, mac_error : in std_logic;
          mac_rx_data : in t_ethernet_data;
          mac_enable : out std_logic;
          mac_tx_data : out t_ethernet_data;
          aes67_enable : in std_logic;
          aes67_tx_data : in t_ethernet_data;
          aes67_busy, aes67_sent, aes67_rx_frame, aes67_received, aes67_error : out std_logic;
          -- AES67 RX data is the unchanged mac_rx_data bus.
          start, vlan : in std_logic;
          tci : in std_logic_vector(15 downto 0);
          src_mac : in t_mac_address;
          tx_pcm : in std_logic_vector(64*24-1 downto 0);
          idle, frame_valid, frame_error : out std_logic;
          phase : out std_logic_vector(3 downto 0);
          rx_pcm : out std_logic_vector(64*24-1 downto 0));
end entity;

architecture rtl of ace_mac_port is
    signal ace_enable, ace_idle : std_logic;
    signal ace_data : t_ethernet_data;
    signal tx_samples, rx_samples : t_ace_pcm;
begin
    -- Same packed channel slices as AES67 audio_tx_module.audio_i; wiring only.
    channels : for c in 0 to 63 generate
        tx_samples(c) <= tx_pcm(24*c+23 downto 24*c);
        rx_pcm(24*c+23 downto 24*c) <= rx_samples(c);
    end generate;
    mac_enable <= ace_enable when ace_mode='1' else aes67_enable;
    mac_tx_data <= ace_data when ace_mode='1' else aes67_tx_data;
    aes67_busy <= mac_busy or ace_mode;
    aes67_sent <= mac_sent and not ace_mode;
    aes67_rx_frame <= mac_rx_frame and not ace_mode;
    aes67_received <= mac_received and not ace_mode;
    aes67_error <= mac_error and not ace_mode;
    idle <= ace_idle and ace_mode;

    tx : entity work.ace_tx port map (
        clk => tx_clk, rst => tx_rst, start => start and ace_mode, idle => ace_idle,
        src_mac => src_mac, vlan => vlan, tci => tci, pcm => tx_samples,
        tx_busy => mac_busy, tx_byte_sent => mac_sent, tx_enable => ace_enable, tx_data => ace_data);
    decoder : entity work.ace_rx port map (
        clk => rx_clk, rst => rx_rst, rx_frame => mac_rx_frame and ace_mode,
        rx_byte_received => mac_received, rx_error => mac_error, rx_data => mac_rx_data,
        frame_valid => frame_valid, frame_error => frame_error, phase => phase, pcm => rx_samples);
end architecture;
