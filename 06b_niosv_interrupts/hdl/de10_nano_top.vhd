--------------------------------------------------------------------------------
-- 06b_niosv_interrupts: Nios V/m system from Platform Designer,
-- the buttons interrupt the processor, which drives the LEDs.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity de10_nano_top is
  port (
    fpga_clk1_50 : in  std_logic;
    key          : in  std_logic_vector(1 downto 0); -- low while pressed
    led          : out std_logic_vector(7 downto 0)
  );
end entity de10_nano_top;

architecture rtl of de10_nano_top is

  -- Generated from qsys/system.tcl, in a library of its own.
  component niosv_system is
    port (
      clk_clk         : in  std_logic;
      reset_reset     : in  std_logic;
      led_led         : out std_logic_vector(7 downto 0);
      button_button_n : in  std_logic_vector(1 downto 0)
    );
  end component niosv_system;

  signal rst      : std_logic;
  signal button_n : std_logic_vector(1 downto 0);

begin

  reset_generator_inst : entity work.reset_generator
    port map (
      clk => fpga_clk1_50,
      rst => rst
    );

  -- The buttons, which the workbench can also press over the USB-Blaster
  virtual_buttons_inst : entity work.virtual_buttons
    port map (
      clk      => fpga_clk1_50,
      pin_n    => key,
      button_n => button_n
    );

  niosv_system_inst : niosv_system
    port map (
      clk_clk         => fpga_clk1_50,
      reset_reset     => rst,
      led_led         => led,
      button_button_n => button_n
    );

end architecture rtl;
