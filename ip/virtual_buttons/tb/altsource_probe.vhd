--------------------------------------------------------------------------------
-- Stands in for Altera's altsource_probe in the simulation: the test writes
-- `value`, as the computer does over JTAG.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity altsource_probe is
  generic (
    sld_auto_instance_index : string  := "YES";
    instance_id             : string  := "";
    probe_width             : natural := 1;
    source_width            : natural := 1;
    source_initial_value    : string  := "0";
    enable_metastability    : string  := "NO"
  );
  port (
    probe      : in  std_logic_vector(probe_width - 1 downto 0);
    source     : out std_logic_vector(source_width - 1 downto 0);
    source_clk : in  std_logic;
    source_ena : in  std_logic
  );
end entity altsource_probe;

architecture sim of altsource_probe is
  signal value : std_logic_vector(source_width - 1 downto 0) := (others => '0');
  signal meta  : std_logic_vector(source_width - 1 downto 0) := (others => '0');
begin

  p_synchronize : process (source_clk)
  begin
    if rising_edge(source_clk) and source_ena = '1' then
      meta   <= value;
      source <= meta;
    end if;
  end process;

end architecture sim;
