library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.ethernet_types.all;

package ace_pkg is
    type t_ace_pcm is array (63 downto 0) of std_logic_vector(23 downto 0);
    subtype t_slot is unsigned(5 downto 0);
    -- Use tagged offsets internally. Untagged clients skip offsets 13..16.
    constant PCM_FIRST : natural := 21;
    constant TUNNEL_FIRST : natural := PCM_FIRST + 64 * 3;
    constant FRAME_BYTES : natural := TUNNEL_FIRST + 26;
    function channel(slot : t_slot) return natural;
    function swap_nibbles(b : t_ethernet_data) return t_ethernet_data;
end package;

package body ace_pkg is
    function channel(slot : t_slot) return natural is
    begin
        return to_integer(slot(2 downto 0) & slot(5 downto 3));
    end;
    function swap_nibbles(b : t_ethernet_data) return t_ethernet_data is
    begin
        return b(3 downto 0) & b(7 downto 4);
    end;
end package body;
