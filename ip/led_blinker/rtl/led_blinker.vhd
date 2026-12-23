--------------------------------------------------------------------------------
-- led_blinker: toggles one LED at a fixed frequency.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity led_blinker is
  generic (
    G_CLK_FREQ_HZ   : integer := 50000000;
    G_BLINK_FREQ_HZ : integer := 1
  );
  port (
    clk : in  std_logic;
    rst : in  std_logic;
    led : out std_logic
  );
end entity led_blinker;

architecture rtl of led_blinker is
  -- The LED changes twice per blink period.
  constant C_HALF_PERIOD : positive := G_CLK_FREQ_HZ / (2 * G_BLINK_FREQ_HZ);

  signal counter : natural range 0 to C_HALF_PERIOD - 1 := 0;
  signal led_reg : std_logic := '0';
begin

  led <= led_reg;

  p_blink : process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        counter <= 0;
        led_reg <= '0';
      elsif counter = C_HALF_PERIOD - 1 then
        counter <= 0;
        led_reg <= not led_reg;
      else
        counter <= counter + 1;
      end if;
    end if;
  end process;

end architecture rtl;
