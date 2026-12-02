library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ethernet_types.all;
use work.utility.all;
use work.ace_pkg.all;

-- Connect to the same Ethernet MAC client bus as AES67. The caller owns
-- arbitration; pulse start only when this client has the port and idle is high.
entity ace_tx is
    port (clk, rst, start : in std_logic;
          idle : out std_logic;
          src_mac : in t_mac_address; -- MAC internal order (first octet in bits 7:0)
          vlan : in std_logic;
          tci : in std_logic_vector(15 downto 0);
          pcm : in t_ace_pcm;
          tx_busy, tx_byte_sent : in std_logic;
          tx_enable : out std_logic;
          tx_data : out t_ethernet_data);
end entity;

architecture rtl of ace_tx is
    signal pos : natural range 0 to FRAME_BYTES-1;
    signal active, tag : std_logic;
    signal mac : t_mac_address;
    signal vid : std_logic_vector(15 downto 0);
    signal samples : t_ace_pcm;
    signal phase : unsigned(3 downto 0);
    signal slot : t_slot;
    signal lane : natural range 0 to 2;
begin
    idle <= not (active or tx_busy);
    tx_enable <= active;
    process(pos, mac, tag, vid, samples, phase, slot, lane)
    begin
        tx_data <= x"00";
        case pos is
            when 0 to 5 => tx_data <= extract_byte(BROADCAST_MAC_ADDRESS, 0);
            when 6 to 11 => tx_data <= extract_byte(mac, pos-6);
            when 12 => if tag='1' then tx_data <= x"81"; end if;
            when 14 => tx_data <= vid(15 downto 8);
            when 15 => tx_data <= vid(7 downto 0);
            when 17 => tx_data <= x"dd";
            when 20 => tx_data <= swap_nibbles("01" & std_logic_vector(phase) & "00");
            when PCM_FIRST to TUNNEL_FIRST-1 =>
                tx_data <= swap_nibbles(extract_byte(samples(channel(slot)), 2-lane));
            when others => null; -- includes the idle tunnel
        end case;
    end process;
    process(clk)
    begin
        if rising_edge(clk) then
            if rst='1' then
                active <= '0'; phase <= (others=>'0');
            elsif active='0' then
                if start='1' and tx_busy='0' then
                    active <= '1'; samples <= pcm; mac <= src_mac; tag <= vlan; vid <= tci;
                    pos <= 0; slot <= (others=>'0'); lane <= 0;
                end if;
            elsif tx_byte_sent='1' then
                if pos=FRAME_BYTES-1 then
                    active <= '0'; phase <= phase+1;
                elsif pos=12 and tag='0' then pos <= 17;
                else pos <= pos+1;
                end if;
                if pos>=PCM_FIRST and pos<TUNNEL_FIRST then
                    if lane=2 then lane <= 0; slot <= slot+1;
                    else lane <= lane+1;
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;
