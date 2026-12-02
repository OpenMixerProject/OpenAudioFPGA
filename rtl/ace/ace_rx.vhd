library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ethernet_types.all;
use work.crc32.all;
use work.ace_pkg.all;

-- AES67's framing entity forwards FCS octets and reports a late rx_error.
-- Publish only after rx_frame falls; do not calculate another CRC here.
entity ace_rx is
    port (clk, rst, rx_frame, rx_byte_received, rx_error : in std_logic;
          rx_data : in t_ethernet_data;
          frame_valid, frame_error : out std_logic;
          phase : out std_logic_vector(3 downto 0);
          pcm : out t_ace_pcm);
end entity;

architecture rtl of ace_rx is
    constant END_POS : natural := FRAME_BYTES + CRC32_BYTES;
    signal pos : natural range 0 to END_POS;
    signal receiving, bad : std_logic;
    signal pending_phase : std_logic_vector(3 downto 0);
    signal samples : t_ace_pcm;
    signal slot : t_slot;
    signal lane : natural range 0 to 2;
    signal prefix : std_logic_vector(15 downto 0);
begin
    process(clk)
        variable octet : t_ethernet_data;
    begin
        if rising_edge(clk) then
            frame_valid <= '0'; frame_error <= '0';
            if rst='1' or rx_frame='0' then
                if rst='0' and receiving='1' then
                    if bad='0' and rx_error='0' and pos=END_POS then
                        pcm <= samples; phase <= pending_phase; frame_valid <= '1';
                    else frame_error <= '1';
                    end if;
                end if;
                receiving <= '0'; bad <= '0'; pos <= 0; slot <= (others=>'0'); lane <= 0;
            else
                receiving <= '1';
                if rx_error='1' then bad <= '1'; end if;
                if rx_byte_received='1' then
                    octet := swap_nibbles(rx_data);
                    if pos=12 and rx_data=x"00" then pos <= 17;
                    elsif pos=END_POS then bad <= '1';
                    else pos <= pos+1;
                    end if;
                    case pos is
                        when 0 to 5 => if rx_data/=x"ff" then bad <= '1'; end if;
                        when 12 => if rx_data/=x"81" and rx_data/=x"00" then bad <= '1'; end if;
                        when 13 | 16 | 18 | 19 => if rx_data/=x"00" then bad <= '1'; end if;
                        when 17 => if rx_data/=x"dd" then bad <= '1'; end if;
                        when 20 =>
                            if (octet and x"c3")/=x"40" then bad <= '1'; end if;
                            pending_phase <= octet(5 downto 2);
                        when PCM_FIRST to TUNNEL_FIRST-1 =>
                            prefix <= prefix(7 downto 0) & octet;
                            if lane=2 then
                                samples(channel(slot)) <= prefix & octet;
                                lane <= 0; slot <= slot+1;
                            else lane <= lane+1;
                            end if;
                        when others => null;
                    end case;
                end if;
            end if;
        end if;
    end process;
end architecture;
