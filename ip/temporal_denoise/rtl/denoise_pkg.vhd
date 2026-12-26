--------------------------------------------------------------------------------
-- denoise_pkg: what the blocks of temporal_denoise share: sizes and tables.
--
-- The picture is divided into blocks of 5 x 4 pixels. A word of the memory holds
-- one line of a block:
--
--   [59:0]   5 pixels of the average, 12 bits each, the left one in [11:0]
--   [63:60]  how many frames are in this average, 1 to 15
--
-- A line starts with a new word, so its last word may have unused pixels.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package denoise_pkg is

  constant C_BLOCK : positive := 5;           -- pixels of a line in a block
  constant C_ROWS  : positive := 4;           -- lines in a block
  constant C_BURST : positive := 16;          -- words per burst, 128 bytes

  type t_table is array (natural range <>) of natural;

  -- How much larger a change is than the noise of one frame, in 1/64, because the
  -- average of n frames has noise too: sqrt(1 + 1/n). An average that is full
  -- forgets, which makes it worth 2 * strength - 1 frames.
  function spread_table return t_table;

  -- 2**16 / (40 * spread) for the sum of 20 changes: bins of 2 steps per pixel
  function unspread_table return t_table;

  -- The part of the new frame in 1/256, and the frames that the result is worth.
  -- frames: in the average with the new one, 1 to 15. motion: 0 (still) to 8.
  function share_of(frames, motion : natural) return natural;
  function worth_of(frames, motion : natural) return natural;

  -- A change is motion from 1.5 times the noise on, and nothing but motion from
  -- 2.3 times on. These are the 8 steps between the two, in 1/16.
  constant C_MOTION : t_table(0 to 7) := (25, 26, 28, 29, 31, 33, 34, 36);

end package denoise_pkg;

package body denoise_pkg is

  function sqrt_of(value : natural) return natural is    -- rounded
    variable r : natural := 0;
  begin
    while (r + 1) * r < value loop                       -- (r + 1/2)**2 = r * (r + 1) + 1/4
      r := r + 1;
    end loop;
    return r;
  end function;

  function spread_table return t_table is
    variable t : t_table(0 to 31);
  begin
    for n in t'range loop
      if n = 0 then
        t(n) := sqrt_of(4096 * 2);
      else
        t(n) := sqrt_of(4096 + 4096 / n);
      end if;
    end loop;
    return t;
  end function;

  function unspread_table return t_table is
    constant s : t_table(0 to 31) := spread_table;
    variable t : t_table(0 to 31);
  begin
    for n in t'range loop
      t(n) := (65536 * 64 / 40 + s(n) / 2) / s(n);
    end loop;
    return t;
  end function;

  -- share = 1/f + (1 - 1/f) * m/8 = (8 + (f - 1) * m) / (8 * f)
  function share_of(frames, motion : natural) return natural is
    variable f : positive := 1;
  begin
    if frames > 1 then
      f := frames;
    end if;
    return (256 * (8 + (f - 1) * motion) + 4 * f) / (8 * f);
  end function;

  function worth_of(frames, motion : natural) return natural is
    variable f, part : positive := 1;
  begin
    if frames > 1 then
      f := frames;
    end if;
    part := 8 + (f - 1) * motion;
    return (16 * f + part) / (2 * part);                 -- 1 / share, rounded
  end function;

end package body denoise_pkg;
