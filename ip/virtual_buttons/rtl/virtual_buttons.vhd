--------------------------------------------------------------------------------
-- virtual_buttons: the computer presses the buttons of the board over JTAG.
--
-- altsource_probe is Altera's "In-System Sources and Probes": registers that
-- Quartus writes over the USB-Blaster. A source bit of 1 presses the button. The
-- real buttons keep working, and without a USB-Blaster the sources stay 0.
-- The computer finds the instance by its name, BTNS.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity virtual_buttons is
  port (
    clk      : in  std_logic;
    pin_n    : in  std_logic_vector(1 downto 0);
    button_n : out std_logic_vector(1 downto 0)
  );
end entity virtual_buttons;

architecture rtl of virtual_buttons is

  component altsource_probe is
    generic (
      sld_auto_instance_index : string;
      instance_id             : string;
      probe_width             : natural;
      source_width            : natural;
      source_initial_value    : string;
      enable_metastability    : string
    );
    port (
      probe      : in  std_logic_vector(probe_width - 1 downto 0);
      source     : out std_logic_vector(source_width - 1 downto 0);
      source_clk : in  std_logic;
      source_ena : in  std_logic
    );
  end component altsource_probe;

  signal pressed : std_logic_vector(button_n'range);
  signal level_n : std_logic_vector(button_n'range);

begin

  altsource_probe_inst : altsource_probe
    generic map (
      sld_auto_instance_index => "YES",
      instance_id             => "BTNS",
      probe_width             => 2,
      source_width            => 2,
      source_initial_value    => "0",
      enable_metastability    => "YES" -- two registers in the domain of source_clk
    )
    port map (
      probe      => level_n,
      source     => pressed,
      source_clk => clk,
      source_ena => '1'
    );

  level_n  <= pin_n and not pressed;
  button_n <= level_n;

end architecture rtl;
