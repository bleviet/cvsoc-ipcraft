--------------------------------------------------------------------------------
-- reset_generator: power-on reset.
--
-- After configuration the FPGA's registers hold their initial values, so
-- `active` is 1 from the first clock edge and falls after G_RESET_CYCLES.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity reset_generator is
  generic (
    G_RESET_CYCLES : integer := 50000
  );
  port (
    clk : in  std_logic;
    rst : out std_logic
  );
end entity reset_generator;

architecture rtl of reset_generator is
  signal counter : natural range 0 to G_RESET_CYCLES := 0;
  signal active  : std_logic := '1';
begin

  rst <= active;

  p_count : process (clk)
  begin
    if rising_edge(clk) then
      if counter = G_RESET_CYCLES then
        active <= '0';
      else
        counter <= counter + 1;
      end if;
    end if;
  end process;

end architecture rtl;
