--------------------------------------------------------------------------------
-- 00_led_blinking: all eight LEDs blink once per second.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity de10_nano_top is
  port (
    fpga_clk1_50 : in  std_logic;
    led          : out std_logic_vector(7 downto 0)
  );
end entity de10_nano_top;

architecture rtl of de10_nano_top is
  signal rst : std_logic;
begin

  reset_generator_inst : entity work.reset_generator
    port map (
      clk => fpga_clk1_50,
      rst => rst
    );

  g_led : for i in led'range generate
    led_blinker_inst : entity work.led_blinker
      generic map (
        G_BLINK_FREQ_HZ => 1
      )
      port map (
        clk => fpga_clk1_50,
        rst => rst,
        led => led(i)
      );
  end generate;

end architecture rtl;
