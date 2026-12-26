--------------------------------------------------------------------------------
-- denoise_filter: the pixel side of temporal_denoise.
--
--   pixel ----+----------------------> line buffer (4 lines) --+--> blend --> pixel
--             |                          ^                     |      |
--   average --+-- change per block ------|--> decision --------+      +-----> average
--   (words from the memory)              |    (per block)                 (words to the
--                                        +-- average, 4 lines                   memory)
--
-- For every block of 5 x 4 pixels the change since the average is summed up and
-- compared with the noise. That decides how much the new frame counts:
--
--   still    1 part in n + 1, where n frames are in the average, until `strength`
--   moving   up to all of it, and n starts again
--
-- The decision is known after the 4th line of a block, so the pixels leave 4 lines
-- after they came. Every incoming pixel pushes one out, with the same timing. After
-- the last line this block goes on by itself, one line in the time that a line of the
-- sensor takes: what follows could not store them faster. The sensor's blanking (9 lines
-- or more) is longer than that.
--
-- A frame that does not have width x lines pixels leaves without its last lines,
-- so cam_frame_writer sees that it is incomplete and drops it.
--
-- Memory. denoise_memory reads and writes exactly `words` words for every frame that
-- starts with `mem_start`. This block always takes and delivers that many: what
-- is missing after an incomplete frame, or after a delay of the memory, it makes
-- up at the end. A word that is not there in time makes the rest of the frame
-- pass unchanged; it starts a new average.
--
-- `enable` and `strength` are sampled at the start of a frame. While `hold` is high
-- (a reset of the memory side) both FIFOs run empty and no frame uses the memory.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.denoise_pkg.all;

entity denoise_filter is
  generic (
    G_MAX_WIDTH : positive := 2592
  );
  port (
    clk         : in  std_logic;

    hold        : in  std_logic;                         -- asynchronous
    enable      : in  std_logic;                         -- asynchronous
    strength    : in  std_logic_vector(3 downto 0);      -- quasi-static
    restart_tgl : in  std_logic;                         -- asynchronous

    raw_start   : in  std_logic;
    raw_width   : in  std_logic_vector(11 downto 0);
    raw_lines   : in  std_logic_vector(11 downto 0);
    raw_valid   : in  std_logic;
    raw_data    : in  std_logic_vector(11 downto 0);
    raw_done    : in  std_logic;

    clean_valid : out std_logic;
    clean_data  : out std_logic_vector(11 downto 0);
    clean_sof   : out std_logic;
    clean_eol   : out std_logic;
    clean_done  : out std_logic;

    -- Memory: a toggle starts a frame, another one comes back when it is stored
    mem_start   : out std_logic;
    mem_words   : out std_logic_vector(19 downto 0);
    mem_read    : out std_logic;                         -- read the average, too
    mem_done    : in  std_logic;                         -- asynchronous
    mem_error   : in  std_logic;                         -- stable when mem_done toggles
    rd_empty    : in  std_logic;
    rd_data     : in  std_logic_vector(63 downto 0);
    rd_en       : out std_logic;
    wr_full     : in  std_logic;
    wr_data     : out std_logic_vector(63 downto 0);
    wr_en       : out std_logic;

    -- Results of the last frame: stable from one toggle to the next
    st_toggle     : out std_logic;
    st_averaged   : out std_logic;
    st_motion     : out std_logic_vector(19 downto 0);
    st_noise      : out std_logic_vector(8 downto 0);
    st_read_late  : out std_logic;
    st_write_late : out std_logic
  );
end entity denoise_filter;

architecture rtl of denoise_filter is

  -- Cycles for the last block's decision, and at least between lines at the end of a frame
  constant C_SETTLE : natural := 31;

  constant C_SPREAD   : t_table(0 to 31) := spread_table;
  constant C_UNSPREAD : t_table(0 to 31) := unspread_table;

  constant C_MAX_BLOCKS : positive := (G_MAX_WIDTH + C_BLOCK - 1) / C_BLOCK;

  -- ── Configuration and control ─────────────────────────────────────────────
  signal enable_s1, enable_s2 : std_logic := '0';
  signal restart_s            : std_logic_vector(1 downto 0) := "00";
  signal restart_seen         : std_logic := '0';
  signal done_s, hold_s       : std_logic_vector(1 downto 0) := "00";

  signal setup     : std_logic_vector(2 downto 0) := (others => '0');
  signal width     : unsigned(11 downto 0) := (others => '0');
  signal lines     : unsigned(11 downto 0) := (others => '0');
  signal per_line  : unsigned(9 downto 0) := (others => '0');       -- words
  signal words     : unsigned(19 downto 0) := (others => '0');
  signal limit     : unsigned(3 downto 0) := to_unsigned(1, 4);     -- strength, 1 to 15

  type t_state is (IDLE, PIXELS, SETTLE, FLUSH, GAP, FINISH);
  signal state     : t_state := IDLE;
  signal timer     : unsigned(4 downto 0) := (others => '0');
  signal line_age  : unsigned(15 downto 0) := (others => '0');       -- clocks since a line began
  signal line_time : unsigned(15 downto 0) := (others => '0');       -- from one to the next
  signal complete  : std_logic := '0';                   -- width x lines pixels came
  signal excess    : std_logic := '0';                   -- and more
  signal x, y      : unsigned(11 downto 0) := (others => '0');       -- of the next step
  signal st_tgl    : std_logic := '0';
  signal px        : unsigned(2 downto 0) := (others => '0');        -- x mod 5
  signal block_x   : unsigned(9 downto 0) := (others => '0');        -- x / 5
  signal slot      : unsigned(13 downto 0) := (others => '0');       -- in the line buffer

  signal averaging : std_logic := '0';                   -- there is an average for this frame
  signal late      : std_logic := '0';                   -- ... but not in time

  -- ── The memory ────────────────────────────────────────────────────────────
  type t_tail is (T_IDLE, T_FRAME, T_PAD, T_STORE);
  signal tail       : t_tail := T_IDLE;
  signal begin_run  : std_logic := '0';                  -- this frame uses the memory
  signal end_run    : std_logic := '0';                  -- its pixels are through
  signal forget     : std_logic := '0';
  signal frame_good : std_logic := '0';
  signal good       : std_logic := '0';
  signal run_words  : unsigned(19 downto 0) := (others => '0');
  signal run_read   : std_logic := '0';
  signal pushed     : unsigned(19 downto 0) := (others => '0');
  signal popped     : unsigned(19 downto 0) := (others => '0');
  signal lost       : std_logic := '0';                  -- a word found the FIFO full
  signal skipped    : std_logic := '0';                  -- the frame before was not stored yet
  signal have_avg   : std_logic := '0';                  -- a complete average is stored
  signal avg_width  : unsigned(11 downto 0) := (others => '0');
  signal avg_lines  : unsigned(11 downto 0) := (others => '0');
  signal start_tgl  : std_logic := '0';
  signal done_seen  : std_logic := '0';
  signal store_error : std_logic := '0';
  signal pop, put   : std_logic;

  -- ── Pipeline ──────────────────────────────────────────────────────────────
  -- a: the step. b: line buffer read. c, d, e: blend. The sums of the blocks
  -- branch off at b.
  signal a_step, a_in, a_out, a_sof, a_eol, a_first, a_fresh : std_logic := '0';
  signal a_px     : unsigned(2 downto 0) := (others => '0');
  signal a_block  : unsigned(9 downto 0) := (others => '0');
  signal a_row    : unsigned(1 downto 0) := (others => '0');
  signal a_last_line : std_logic := '0';
  signal a_bank_o, a_bank_i : std_logic := '0';          -- of the decisions: out, in
  signal a_slot   : unsigned(13 downto 0) := (others => '0');
  signal a_new    : unsigned(11 downto 0) := (others => '0');
  signal a_avg    : unsigned(11 downto 0) := (others => '0');
  signal a_count  : unsigned(3 downto 0) := (others => '0');

  signal b_in, b_out, b_sof, b_eol, b_fresh, b_last_line, b_bank_i : std_logic := '0';
  signal b_px     : unsigned(2 downto 0) := (others => '0');
  signal b_block  : unsigned(9 downto 0) := (others => '0');
  signal b_row    : unsigned(1 downto 0) := (others => '0');
  signal b_slot   : unsigned(13 downto 0) := (others => '0');
  signal b_new, b_avg : unsigned(11 downto 0) := (others => '0');
  signal b_count  : unsigned(3 downto 0) := (others => '0');

  type t_lines is array (0 to C_ROWS * G_MAX_WIDTH - 1) of std_logic_vector(23 downto 0);
  signal line_ram : t_lines := (others => (others => '0'));
  signal line_q   : std_logic_vector(23 downto 0) := (others => '0');

  type t_decisions is array (0 to 2 * 1024 - 1) of std_logic_vector(12 downto 0);
  signal decision_ram : t_decisions := (others => (others => '0'));
  signal decision_q   : std_logic_vector(12 downto 0) := (others => '0');

  signal c_out, c_sof, c_eol : std_logic := '0';
  signal c_px     : unsigned(2 downto 0) := (others => '0');
  signal c_avg    : unsigned(11 downto 0) := (others => '0');
  signal c_diff   : signed(12 downto 0) := (others => '0');
  signal c_share  : unsigned(8 downto 0) := (others => '0');
  signal c_count  : unsigned(3 downto 0) := (others => '0');
  signal d_out, d_sof, d_eol : std_logic := '0';
  signal d_px     : unsigned(2 downto 0) := (others => '0');
  signal d_avg    : unsigned(11 downto 0) := (others => '0');
  signal d_prod   : signed(22 downto 0) := (others => '0');
  signal d_count  : unsigned(3 downto 0) := (others => '0');
  signal e_out, e_eol : std_logic := '0';
  signal e_px     : unsigned(2 downto 0) := (others => '0');
  signal e_data   : unsigned(11 downto 0) := (others => '0');
  signal e_count  : unsigned(3 downto 0) := (others => '0');
  signal e_word   : std_logic_vector(47 downto 0) := (others => '0');  -- pixels 0 to 3
  signal random   : std_logic_vector(15 downto 0) := x"ACE1";
  signal push     : std_logic := '0';
  signal push_data : std_logic_vector(63 downto 0) := (others => '0');

  -- ── Sums of a block ───────────────────────────────────────────────────────
  signal s_valid, s_end, s_new_block, s_partial, s_pair : std_logic := '0';
  signal s_fresh, s_last_line, s_bank : std_logic := '0';
  signal s_block  : unsigned(9 downto 0) := (others => '0');
  signal s_row    : unsigned(1 downto 0) := (others => '0');
  signal s_count  : unsigned(3 downto 0) := (others => '0');
  signal s_change, s_beside, s_level : unsigned(11 downto 0) := (others => '0');
  signal new_1, new_2 : unsigned(11 downto 0) := (others => '0');    -- pixels before

  signal l_change, l_level : unsigned(16 downto 0) := (others => '0');  -- of this line
  signal l_beside : unsigned(16 downto 0) := (others => '0');
  signal l_end, l_partial, l_fresh, l_last_line, l_bank : std_logic := '0';
  signal l_block  : unsigned(9 downto 0) := (others => '0');
  signal l_row    : unsigned(1 downto 0) := (others => '0');
  signal l_count  : unsigned(3 downto 0) := (others => '0');

  -- Sums of the lines above: change, level, beside, fresh
  type t_sums is array (0 to 1023) of std_logic_vector(51 downto 0);
  signal sum_ram : t_sums := (others => (others => '0'));
  signal sum_q   : std_logic_vector(51 downto 0) := (others => '0');

  -- ── Decision: one block every 5 cycles goes through these stages ─────────
  type t_flags is record
    valid, write, partial, fresh, short, bank : std_logic;
    at     : unsigned(9 downto 0);         -- block in its row
    count  : unsigned(3 downto 0);         -- frames in the average
    row    : unsigned(1 downto 0);
    level  : unsigned(3 downto 0);
  end record;
  constant C_NONE : t_flags := ('0', '0', '0', '0', '0', '0', (others => '0'), (others => '0'),
                                (others => '0'), (others => '0'));
  type t_stages is array (2 to 8) of t_flags;
  signal f1        : t_flags := C_NONE;
  signal f         : t_stages := (others => C_NONE);
  signal k1_change, k1_level : unsigned(16 downto 0) := (others => '0');
  signal k1_beside : unsigned(16 downto 0) := (others => '0');
  signal k2_change, k3_change, k4_change, k5_change, k6_change : unsigned(16 downto 0) := (others => '0');
  signal k2_beside : unsigned(16 downto 0) := (others => '0');
  signal k2_level  : unsigned(3 downto 0) := (others => '0');
  signal k2_index  : unsigned(4 downto 0) := (others => '0');
  signal k3_spread : unsigned(6 downto 0) := (others => '0');
  signal k3_unspread : unsigned(10 downto 0) := (others => '0');
  signal k2_n      : unsigned(3 downto 0) := (others => '0');
  signal k3_beside : unsigned(16 downto 0) := (others => '0');
  signal k3_noise  : unsigned(8 downto 0);
  signal k4_usual  : unsigned(15 downto 0) := (others => '0');
  signal k4_time   : unsigned(27 downto 0) := (others => '0');
  signal k4_space  : unsigned(27 downto 0) := (others => '0');
  signal k5_usual  : unsigned(18 downto 0) := (others => '0');       -- x 5
  type t_limits is array (0 to 7) of unsigned(24 downto 0);
  signal k6_limits : t_limits := (others => (others => '0'));
  signal k7_over   : std_logic_vector(7 downto 0) := (others => '0');
  signal k8_motion : unsigned(3 downto 0) := (others => '0');
  signal k8_frames : unsigned(3 downto 0) := (others => '0');
  signal k9_valid, k9_bank : std_logic := '0';
  signal k9_at     : unsigned(9 downto 0) := (others => '0');
  signal k9_share  : unsigned(8 downto 0) := to_unsigned(256, 9);
  signal k9_count  : unsigned(3 downto 0) := to_unsigned(1, 4);

  signal n_valid, n_time   : std_logic := '0';
  signal n_level           : unsigned(3 downto 0) := (others => '0');
  signal n_space_bin, n_time_bin : unsigned(6 downto 0) := (others => '0');
  signal n_finish          : std_logic := '0';
  signal n_typical         : unsigned(8 downto 0);
  signal motion            : unsigned(19 downto 0) := (others => '0');

  type t_shares is array (0 to 255) of std_logic_vector(12 downto 0);   -- worth, share
  function share_table return t_shares is
    variable t : t_shares := (others => (others => '0'));
  begin
    for n in 0 to 15 loop
      for m in 0 to 8 loop
        t(16 * n + m) := std_logic_vector(to_unsigned(worth_of(n, m), 4)) &
                         std_logic_vector(to_unsigned(share_of(n, m), 9));
      end loop;
    end loop;
    return t;
  end function;
  constant C_SHARES : t_shares := share_table;

  attribute ramstyle : string;
  attribute ramstyle of line_ram, decision_ram, sum_ram : signal is "no_rw_check";

  attribute altera_attribute : string;
  attribute altera_attribute of enable_s1, restart_s, done_s : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";

  function distance(a, b : unsigned(11 downto 0)) return unsigned is
  begin
    if a > b then
      return a - b;
    end if;
    return b - a;
  end function;

  function at_least_1(v : std_logic_vector(3 downto 0)) return unsigned is
  begin
    if v = "0000" then
      return "0001";
    end if;
    return unsigned(v);
  end function;

  -- Pixel i of a word
  function pixel_of(w : std_logic_vector(63 downto 0); i : unsigned(2 downto 0)) return unsigned is
  begin
    case to_integer(i) is
      when 0      => return unsigned(w(11 downto 0));
      when 1      => return unsigned(w(23 downto 12));
      when 2      => return unsigned(w(35 downto 24));
      when 3      => return unsigned(w(47 downto 36));
      when others => return unsigned(w(59 downto 48));
    end case;
  end function;

begin

  -- ── Control: one step for each pixel, then for 4 more lines ───────────────
  p_control : process (clk)
    variable step     : boolean;
    variable has_avg  : boolean;
    variable eol      : boolean;
  begin
    if rising_edge(clk) then
      enable_s1  <= enable;
      enable_s2  <= enable_s1;
      restart_s  <= restart_s(0) & restart_tgl;
      hold_s     <= hold_s(0) & hold;
      setup      <= setup(1 downto 0) & '0';
      clean_done <= '0';
      n_finish   <= '0';
      begin_run  <= '0';
      end_run    <= '0';
      forget     <= '0';
      a_step     <= '0';
      a_in       <= '0';
      step       := false;

      case state is
        when IDLE => null;

        when PIXELS =>
          if raw_valid = '1' then
            if complete = '1' then
              excess <= '1';
            else
              step := true;
            end if;
          end if;
          if raw_done = '1' then
            timer <= (others => '0');
            state <= SETTLE;
          end if;

        when SETTLE | GAP =>
          if timer /= C_SETTLE then
            timer <= timer + 1;
          elsif line_age >= line_time or complete = '0' or y = lines + C_ROWS then
            if complete = '1' and excess = '0' and y /= lines + C_ROWS then
              state <= FLUSH;
            else
              state <= FINISH;
            end if;
          end if;

        when FLUSH =>
          step := true;
          if x = width - 1 then
            timer <= (others => '0');
            state <= GAP;
          end if;

        when FINISH =>
          clean_done    <= '1';
          n_finish      <= '1';
          end_run       <= '1';
          frame_good    <= complete and not excess;
          st_tgl        <= not st_tgl;
          st_averaged   <= averaging and not late;
          st_motion     <= std_logic_vector(motion);
          st_noise      <= std_logic_vector(n_typical);
          st_read_late  <= late;
          st_write_late <= lost or skipped or store_error;
          state         <= IDLE;
      end case;

      -- ── One step ──────────────────────────────────────────────────────────
      eol := x = width - 1;
      if line_age /= x"FFFF" then
        line_age <= line_age + 1;
      end if;
      if step and x = 0 then
        line_age <= (others => '0');
        if state = PIXELS and y /= 0 then
          line_time <= line_age;
        end if;
      end if;
      if step then
        x    <= x + 1;
        slot <= slot + 1;
        if px = C_BLOCK - 1 then
          px      <= (others => '0');
          block_x <= block_x + 1;
        else
          px <= px + 1;
        end if;
        if eol then
          x       <= (others => '0');
          px      <= (others => '0');
          block_x <= (others => '0');
          y       <= y + 1;
          if y(1 downto 0) = 3 then
            slot <= (others => '0');
          end if;
          if y = lines - 1 then
            complete <= '1';
          end if;
        end if;
        a_step <= '1';
        if state = PIXELS then
          a_in <= '1';
          if averaging = '1' and rd_empty = '1' then
            late <= '1';
          end if;
        end if;
      end if;

      -- The average of this pixel. A word stays at the head of the FIFO for all
      -- its pixels. Without an average the pixel takes its place.
      has_avg := averaging = '1' and late = '0' and rd_empty = '0';
      a_new   <= unsigned(raw_data);
      a_avg   <= unsigned(raw_data);
      a_count <= to_unsigned(1, 4);
      a_fresh <= '1';
      if has_avg then
        a_avg   <= pixel_of(rd_data, px);
        a_count <= unsigned(rd_data(63 downto 60));
        a_fresh <= '0';
      end if;
      a_px        <= px;
      a_block     <= block_x;
      a_row       <= y(1 downto 0);
      a_slot      <= slot;
      a_bank_i    <= y(2);
      a_bank_o    <= not y(2);                           -- the row of blocks above
      a_out       <= '0';
      a_sof       <= '0';
      a_eol       <= '0';
      a_last_line <= '0';
      if y >= C_ROWS then
        a_out <= '1';
      end if;
      if y = C_ROWS and x = 0 then
        a_sof <= '1';
      end if;
      if eol then
        a_eol <= '1';
      end if;
      if y = lines - 1 then
        a_last_line <= '1';
      end if;

      -- ── Frame start ───────────────────────────────────────────────────────
      if raw_start = '1' then
        state     <= PIXELS;
        width     <= unsigned(raw_width);
        lines     <= unsigned(raw_lines);
        limit     <= at_least_1(strength);
        x         <= (others => '0');
        y         <= (others => '0');
        px        <= (others => '0');
        block_x   <= (others => '0');
        slot      <= (others => '0');
        complete  <= '0';
        excess    <= '0';
        line_time <= (others => '0');
        late      <= '0';
        averaging <= '0';
        skipped   <= '0';
        setup     <= "001";
      end if;
      if setup(0) = '1' then                             -- (width + 4) / 5
        per_line <= resize(shift_right((resize(width, 13) + 4) * to_unsigned(3277, 12), 14), 10);
      end if;
      if setup(1) = '1' then
        words <= resize(per_line * lines(10 downto 0), 20);
      end if;
      if setup(2) = '1' then
        if enable_s2 = '0' then
          forget       <= '1';
          restart_seen <= restart_s(1);
        elsif tail /= T_IDLE or hold_s(1) = '1' then     -- the frame before is not stored yet
          skipped <= '1';
        else
          begin_run    <= '1';
          restart_seen <= restart_s(1);
          if have_avg = '1' and avg_width = width and avg_lines = lines and
             restart_s(1) = restart_seen then
            averaging <= '1';
          end if;
        end if;
      end if;
    end if;
  end process;
  st_toggle <= st_tgl;

  -- ── The memory: as many words in and out as denoise_memory expects ────────
  p_memory : process (clk)
  begin
    if rising_edge(clk) then
      done_s <= done_s(0) & mem_done;
      if put = '1' then
        pushed <= pushed + 1;
      end if;
      if pop = '1' then
        popped <= popped + 1;
      end if;
      if push = '1' and tail = T_FRAME and wr_full = '1' then
        lost <= '1';
      end if;

      case tail is
        when T_IDLE =>
          if begin_run = '1' then
            tail        <= T_FRAME;
            run_words   <= words;
            run_read    <= averaging;
            start_tgl   <= not start_tgl;
            avg_width   <= width;
            avg_lines   <= lines;
            have_avg    <= '0';
            pushed      <= (others => '0');
            popped      <= (others => '0');
            lost        <= '0';
          end if;

        when T_FRAME =>
          good <= frame_good and not lost;
          if end_run = '1' then
            tail <= T_PAD;
          elsif raw_start = '1' then                     -- a frame without an end
            good <= '0';
            tail <= T_PAD;
          end if;

        when T_PAD =>
          if pushed = run_words and (popped = run_words or run_read = '0') then
            tail <= T_STORE;
          end if;

        when T_STORE =>
          if done_s(1) /= done_seen then
            done_seen   <= done_s(1);
            have_avg    <= good and not mem_error;
            store_error <= mem_error;
            tail        <= T_IDLE;
          end if;
      end case;

      if forget = '1' then
        have_avg <= '0';
        good     <= '0';
      end if;
      if hold_s(1) = '1' then
        tail      <= T_IDLE;
        have_avg  <= '0';
        done_seen <= done_s(1);
      end if;
    end if;
  end process;

  mem_start <= start_tgl;
  mem_words <= std_logic_vector(run_words);
  mem_read  <= run_read;

  -- Take a word with its last pixel; at the end take the ones that are left.
  pop <= '1' when rd_empty = '0' and
                  ((state = PIXELS and raw_valid = '1' and complete = '0' and averaging = '1' and
                    late = '0' and (px = C_BLOCK - 1 or x = width - 1)) or
                   (tail = T_PAD and run_read = '1' and popped /= run_words) or
                   hold_s(1) = '1')
         else '0';
  rd_en <= pop;

  put <= '1' when wr_full = '0' and hold_s(1) = '0' and
                  ((tail = T_FRAME and push = '1') or
                   (tail = T_PAD and pushed /= run_words))
         else '0';
  wr_en   <= put;
  wr_data <= push_data;

  -- ── Line buffer, decisions, blend ─────────────────────────────────────────
  p_rams : process (clk)
  begin
    if rising_edge(clk) then
      line_q     <= line_ram(to_integer(a_slot));
      decision_q <= decision_ram(to_integer(a_bank_o & a_block));
      sum_q      <= sum_ram(to_integer(s_block));
      if b_in = '1' then
        line_ram(to_integer(b_slot)) <= std_logic_vector(b_avg) & std_logic_vector(b_new);
      end if;
      if k9_valid = '1' then
        decision_ram(to_integer(k9_bank & k9_at)) <= std_logic_vector(k9_count) & std_logic_vector(k9_share);
      end if;
      if f1.write = '1' then
        sum_ram(to_integer(f1.at)) <= f1.fresh & std_logic_vector(k1_beside) &
                                        std_logic_vector(k1_level) & std_logic_vector(k1_change);
      end if;
    end if;
  end process;

  p_blend : process (clk)
    variable total : unsigned(22 downto 0);
    variable word  : std_logic_vector(59 downto 0);
  begin
    if rising_edge(clk) then
      b_in   <= a_step and a_in;
      b_out  <= a_step and a_out;
      b_sof  <= a_sof;
      b_eol  <= a_eol;
      b_px   <= a_px;
      b_slot <= a_slot;
      b_new  <= a_new;
      b_avg  <= a_avg;

      c_out   <= b_out;
      c_sof   <= b_sof;
      c_eol   <= b_eol;
      c_px    <= b_px;
      c_avg   <= unsigned(line_q(23 downto 12));
      c_diff  <= signed('0' & line_q(11 downto 0)) - signed('0' & line_q(23 downto 12));
      c_share <= unsigned(decision_q(8 downto 0));
      c_count <= unsigned(decision_q(12 downto 9));

      d_out   <= c_out;
      d_sof   <= c_sof;
      d_eol   <= c_eol;
      d_px    <= c_px;
      d_avg   <= c_avg;
      d_prod  <= c_diff * signed('0' & c_share);
      d_count <= c_count;

      -- average + share * difference. What is behind the point is not cut off or
      -- rounded, but decides how often the result is one higher: a small difference
      -- would have no effect otherwise.
      total := unsigned(signed(shift_left(resize(d_avg, 23), 8)) + d_prod +
                        signed(resize(unsigned(random(7 downto 0)), 23)));
      if d_out = '1' then
        random <= random(14 downto 0) & (random(15) xor random(13) xor random(12) xor random(10));
      end if;
      e_out       <= d_out;
      e_eol       <= d_out and d_eol;
      e_px        <= d_px;
      e_data      <= total(19 downto 8);
      e_count     <= d_count;
      clean_sof   <= d_out and d_sof;

      -- Words for the memory
      push <= '0';
      if e_out = '1' then
        word := x"000" & e_word;
        case to_integer(e_px) is
          when 0      => word(11 downto 0)  := std_logic_vector(e_data);
          when 1      => word(23 downto 12) := std_logic_vector(e_data);
          when 2      => word(35 downto 24) := std_logic_vector(e_data);
          when 3      => word(47 downto 36) := std_logic_vector(e_data);
          when others => word(59 downto 48) := std_logic_vector(e_data);
        end case;
        e_word <= word(47 downto 0);
        if e_px = C_BLOCK - 1 or e_eol = '1' then
          push      <= '1';
          push_data <= std_logic_vector(e_count) & word;
          e_word    <= (others => '0');
        end if;
      end if;
      if raw_start = '1' then
        e_word <= (others => '0');
      end if;
    end if;
  end process;
  clean_valid <= e_out;
  clean_eol   <= e_eol;
  clean_data  <= std_logic_vector(e_data);

  -- ── Sums over a block ─────────────────────────────────────────────────────
  p_sums : process (clk)
    variable change, level : unsigned(16 downto 0);
    variable beside        : unsigned(16 downto 0);
    variable fresh         : std_logic;
  begin
    if rising_edge(clk) then
      -- One pixel
      s_valid     <= a_step and a_in;
      s_new_block <= '0';
      s_end       <= '0';
      s_partial   <= '0';
      if a_px = 0 then
        s_new_block <= '1';
      end if;
      if a_px = C_BLOCK - 1 or a_eol = '1' then
        s_end <= '1';
      end if;
      if a_px /= C_BLOCK - 1 then
        s_partial <= '1';
      end if;
      s_block     <= a_block;
      s_row       <= a_row;
      s_bank      <= a_bank_i;
      s_last_line <= a_last_line;
      s_count     <= a_count;
      s_fresh     <= a_fresh;
      s_level     <= a_avg;
      s_change    <= distance(a_new, a_avg);
      s_beside    <= (others => '0');
      if a_px >= 2 then
        s_beside <= distance(a_new, new_2);
      end if;
      if a_step = '1' then
        new_1 <= a_new;
        new_2 <= new_1;
      end if;

      -- The pixels of one line
      l_end       <= s_valid and s_end;
      l_partial   <= s_partial;
      l_block     <= s_block;
      l_row       <= s_row;
      l_bank      <= s_bank;
      l_last_line <= s_last_line;
      l_count     <= s_count;
      if s_valid = '1' then
        if s_new_block = '1' then
          l_change <= resize(s_change, 17);
          l_level  <= resize(s_level, 17);
          l_beside <= resize(s_beside, 17);
          l_fresh  <= s_fresh;
        else
          l_change <= l_change + s_change;
          l_level  <= l_level + s_level;
          l_beside <= l_beside + s_beside;
          l_fresh  <= l_fresh or s_fresh;
        end if;
      end if;

      -- The lines of the block. sum_q was read together with the last pixel.
      change := unsigned(sum_q(16 downto 0));
      level  := unsigned(sum_q(33 downto 17));
      beside := unsigned(sum_q(50 downto 34));
      fresh  := sum_q(51);
      if l_row = 0 then
        change := (others => '0');
        level  := (others => '0');
        beside := (others => '0');
        fresh  := '0';
      end if;
      f1.write   <= l_end;
      f1.valid   <= '0';
      if l_row = C_ROWS - 1 or l_last_line = '1' then
        f1.valid <= l_end;
      end if;
      f1.short   <= '0';
      if l_row /= C_ROWS - 1 then
        f1.short <= '1';
      end if;
      f1.partial <= l_partial;
      f1.fresh   <= l_fresh or fresh;
      f1.bank    <= l_bank;
      f1.at      <= l_block;
      f1.count   <= l_count;
      f1.row     <= l_row;
      k1_change    <= l_change + change;
      k1_level     <= l_level + level;
      k1_beside    <= l_beside + beside;
    end if;
  end process;

  -- ── Decision ──────────────────────────────────────────────────────────────
  noise_inst : entity work.denoise_noise
    port map (
      clk => clk,
      block_valid => n_valid, block_level => n_level,
      space_bin => n_space_bin, time_valid => n_time, time_bin => n_time_bin,
      finish => n_finish,
      level => f(2).level, noise => k3_noise, typical => n_typical
    );

  p_decision : process (clk)
    variable twice   : natural range 0 to 2;
    variable level   : unsigned(22 downto 0);
    variable n       : unsigned(3 downto 0);
    variable count   : unsigned(3 downto 0);
    variable entry   : std_logic_vector(12 downto 0);
  begin
    if rising_edge(clk) then
      f(2) <= f1;
      for i in 3 to 8 loop
        f(i) <= f(i - 1);
      end loop;

      -- 2: as if the block had all 4 lines; brightness 0 to 15, sum / 20 / 256;
      -- the frames in the average, not more than the limit
      case to_integer(f1.row) is
        when 0      => twice := 2;
        when 3      => twice := 0;
        when others => twice := 1;
      end case;
      k2_change <= shift_left(k1_change, twice);
      k2_beside <= shift_left(k1_beside, twice);
      level := shift_left(k1_level, twice) * to_unsigned(51, 6);
      f(2).level <= level(21 downto 18);
      if level(22) = '1' then
        f(2).level <= "1111";
      end if;
      if f1.count >= limit then
        f(2).count <= limit;
        k2_index   <= (limit & '0') - 1;
      else
        f(2).count <= f1.count;
        k2_index   <= '0' & f1.count;
      end if;

      -- 3: tables, and the noise at this brightness (from noise_inst)
      k3_change   <= k2_change;
      k3_beside   <= k2_beside;
      k3_spread   <= to_unsigned(C_SPREAD(to_integer(k2_index)), 7);
      k3_unspread <= to_unsigned(C_UNSPREAD(to_integer(k2_index)), 11);

      -- 4: the usual change of a pixel, and the bins for the noise measurement:
      -- change / (40 * spread) and beside / (24 * sqrt(2)), x 2**16
      k4_change <= k3_change;
      k4_usual  <= k3_noise * k3_spread;
      k4_time   <= k3_change * k3_unspread;
      k4_space  <= k3_beside * to_unsigned(1931, 11);

      -- 5
      k5_change  <= k4_change;
      k5_usual   <= resize(k4_usual, 19) + shift_left(resize(k4_usual, 19), 2);
      n_valid    <= f(4).valid and not f(4).partial and not f(4).short;
      n_time     <= not f(4).fresh;
      n_level    <= f(4).level;
      n_time_bin <= k4_time(22 downto 16);
      if k4_time(27 downto 23) /= 0 then
        n_time_bin <= (others => '1');
      end if;
      n_space_bin <= k4_space(22 downto 16);
      if k4_space(27 downto 23) /= 0 then
        n_space_bin <= (others => '1');
      end if;

      -- 6, 7: change / 20 > noise * spread/64 * limit/16, for 8 limits
      k6_change <= k5_change;
      for i in 0 to 7 loop
        k6_limits(i) <= k5_usual * to_unsigned(C_MOTION(i), 6);
        k7_over(i)   <= '0';
        if (k6_change & x"00") > k6_limits(i) then
          k7_over(i) <= '1';
        end if;
      end loop;

      -- 8: motion 0 to 8, and the frames in the average with this one
      count := (others => '0');
      for i in 0 to 7 loop
        if k7_over(i) = '1' then
          count := count + 1;
        end if;
      end loop;
      k8_motion <= count;
      n := f(7).count;
      if n /= limit then
        n := n + 1;
      end if;
      k8_frames <= n;

      -- 9: the part of the new frame. A block cut off by the right edge does as
      -- its neighbour, which came just before.
      k9_valid <= f(8).valid;
      k9_bank  <= f(8).bank;
      k9_at    <= f(8).at;
      if f(8).valid = '1' and f(8).partial = '0' then
        entry    := C_SHARES(to_integer(k8_frames & k8_motion));
        k9_count <= unsigned(entry(12 downto 9));
        k9_share <= unsigned(entry(8 downto 0));
        if f(8).fresh = '1' then
          k9_count <= to_unsigned(1, 4);
          k9_share <= to_unsigned(256, 9);
        elsif k8_motion /= 0 then
          motion <= motion + 1;
        end if;
      end if;
      if raw_start = '1' then
        motion <= (others => '0');
      end if;
    end if;
  end process;

end architecture rtl;
