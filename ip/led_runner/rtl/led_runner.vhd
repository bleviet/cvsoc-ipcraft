--------------------------------------------------------------------------------
-- led_runner: moves a single light across eight LEDs.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity led_runner is
  generic (
    G_CLK_FREQ_HZ  : integer := 50000000;
    G_STEP_FREQ_HZ : integer := 2
  );
  port (
    clk : in  std_logic;
    rst : in  std_logic;
    led : out std_logic_vector(7 downto 0)
  );
end entity led_runner;

architecture rtl of led_runner is
  constant C_STEP_CYCLES : positive := G_CLK_FREQ_HZ / G_STEP_FREQ_HZ;

  signal counter : natural range 0 to C_STEP_CYCLES - 1 := 0;
  signal light   : std_logic_vector(7 downto 0) := x"01";
begin

  led <= light;

  p_run : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        counter <= 0;
        light   <= x"01";
      elsif counter = C_STEP_CYCLES - 1 then
        counter <= 0;
        light   <= light(6 downto 0) & light(7); -- rotate left
      else
        counter <= counter + 1;
      end if;
    end if;
  end process;

end architecture rtl;
