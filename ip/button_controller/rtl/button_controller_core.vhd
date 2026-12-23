--------------------------------------------------------------------------------
-- button_controller_core: the hand-written part of button_controller.
--
-- Each button passes two synchronizer registers and a debounce counter. When
-- its stable state changes to pressed, a pulse sets its bit in EDGE_CAPTURE.
-- The generated register file keeps that bit until software writes a 1 to it.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

use work.button_controller_pkg.all;

entity button_controller_core is
  generic (
    G_DEBOUNCE_CYCLES : integer := 500000
  );
  port (
    -- Clock and reset
    clk : in std_logic;
    rst : in std_logic;

    -- Register interface (record-based)
    regs_in  : in  t_regs_sw2hw; -- SW-writable registers (from bus wrapper)
    regs_out : out t_regs_hw2sw; -- HW status and event pulses (to bus wrapper)

    -- User ports
    button_n : in std_logic_vector(1 downto 0);

    -- Interrupts
    irq : out std_logic
  );
end entity button_controller_core;

architecture rtl of button_controller_core is

  type t_counters is array (button_n'range) of natural range 0 to G_DEBOUNCE_CYCLES - 1;

  signal sync_meta : std_logic_vector(button_n'range) := (others => '1');
  signal sync      : std_logic_vector(button_n'range) := (others => '1');
  signal counters  : t_counters := (others => 0);
  signal pressed   : std_logic_vector(button_n'range) := (others => '0');
  signal press     : std_logic_vector(button_n'range) := (others => '0');

begin

  p_debounce : process (clk)
  begin
    if rising_edge(clk) then
      sync_meta <= button_n;
      sync      <= sync_meta;
      press     <= (others => '0');

      if rst = '1' then
        counters <= (others => 0);
        pressed  <= (others => '0');
      else
        for i in button_n'range loop
          if sync(i) /= pressed(i) then
            counters(i) <= 0; -- the pin (low active) agrees with the state
          elsif counters(i) = G_DEBOUNCE_CYCLES - 1 then
            counters(i) <= 0;
            pressed(i)  <= not pressed(i);
            press(i)    <= not pressed(i);
          else
            counters(i) <= counters(i) + 1;
          end if;
        end loop;
      end if;
    end if;
  end process;

  regs_out.data.pressed                     <= pressed;
  regs_out.edge_capture_pulse.pressed_pulse <= press;

  -- Level interrupt: stays high until software has cleared every enabled bit.
  irq <= '1' when (regs_in.edge_capture.pressed and regs_in.irq_mask.enable) /= "00" else '0';

end architecture rtl;
