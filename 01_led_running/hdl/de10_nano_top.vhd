--------------------------------------------------------------------------------
-- 01_led_running: a single light moves across the LEDs, two steps per second.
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

  led_runner_inst : entity work.led_runner
    generic map (
      G_STEP_FREQ_HZ => 2
    )
    port map (
      clk => fpga_clk1_50,
      rst => rst,
      led => led
    );

end architecture rtl;
