--------------------------------------------------------------------------------
-- 04_nios2_led: Nios II/e system from Platform Designer,
-- the firmware drives the LEDs.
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

  -- Generated from qsys/system.tcl, in a library of its own.
  component nios2_system is
    port (
      clk_clk         : in  std_logic;
      reset_reset     : in  std_logic;
      led_led         : out std_logic_vector(7 downto 0)
    );
  end component nios2_system;

  signal rst : std_logic;

begin

  reset_generator_inst : entity work.reset_generator
    port map (
      clk => fpga_clk1_50,
      rst => rst
    );

  nios2_system_inst : nios2_system
    port map (
      clk_clk         => fpga_clk1_50,
      reset_reset     => rst,
      led_led         => led
    );

end architecture rtl;
