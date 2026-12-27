library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cam_pkg.all;

--------------------------------------------------------------------------------
-- sharpen: unsharp mask on the brightness of an RGB image.
--
--   Y    = (R + 2 G + B) / 4
--   blur = 5 x 5 mean of Y with the weights 1 4 6 4 1 in both directions
--   edge = Y - blur, less the noise: `offset` + blur * `slope` / 256
--   add    edge * `amount` / 16, at most blur * `limit` / 256, to R, G and B
--
-- Noise grows with the brightness, so the threshold does too. The limit prevents
-- bright and dark lines along strong edges. All channels get the same amount,
-- so the colors of an edge do not change. amount = 0 leaves the image as it is.
--
-- The image comes out 2 lines, 2 pixels and LATENCY cycles later. The pixels wait in a
-- ring of 8192, so a line can have 4094 pixels at most.
--------------------------------------------------------------------------------
entity sharpen is
  port (
    clk       : in  std_logic;

    -- stable during a frame
    amount    : in  unsigned(7 downto 0);
    limit     : in  unsigned(7 downto 0);
    offset    : in  unsigned(11 downto 0);
    slope     : in  unsigned(7 downto 0);
    width     : in  unsigned(11 downto 0);
    lines     : in  unsigned(11 downto 0);

    in_valid  : in  std_logic;
    in_sof    : in  std_logic;
    in_rgb    : in  std_logic_vector(35 downto 0);   -- B, G, R

    out_valid : out std_logic;
    out_sof   : out std_logic;
    out_eol   : out std_logic;
    out_rgb   : out std_logic_vector(35 downto 0);

    luma      : out unsigned(11 downto 0);           -- of the input, one cycle later
    busy      : out std_logic
  );
end entity sharpen;

architecture rtl of sharpen is

  constant LATENCY : positive := 10;                 -- from the window to the output

  type sums_t is array (0 to 4) of unsigned(15 downto 0);
  type pairs_t is array (0 to 4) of unsigned(14 downto 0);
  type rgb_pipe_t is array (natural range <>) of std_logic_vector(35 downto 0);
  type y_pipe_t is array (natural range <>) of unsigned(11 downto 0);

  signal valid1, sof1 : std_logic := '0';
  signal rgb1     : std_logic_vector(35 downto 0) := (others => '0');
  signal y1       : unsigned(11 downto 0) := (others => '0');
  signal window_d : isp_px_t;

  signal w_valid, w_sof, w_eol : std_logic;
  signal taps     : taps_t;

  -- The pixels wait for their neighborhood
  signal wr_ptr, wr_addr, first, rd_ptr : unsigned(12 downto 0) := (others => '0');
  signal ring_q   : std_logic_vector(35 downto 0);
  signal rgb      : rgb_pipe_t(3 to LATENCY - 1) := (others => (others => '0'));
  signal valid, sof, eol : std_logic_vector(1 to LATENCY) := (others => '0');

  signal h_outer, h_inner, h_centre : pairs_t := (others => (others => '0'));   -- 1
  signal h        : sums_t := (others => (others => '0'));                      -- 2
  signal v_outer, v_inner, v_centre : unsigned(18 downto 0) := (others => '0'); -- 3
  signal blur     : unsigned(11 downto 0) := (others => '0');                   -- 4
  signal y        : y_pipe_t(1 to 4) := (others => (others => '0'));
  signal diff     : signed(12 downto 0) := (others => '0');                     -- 5
  signal noise_p, limit_p : unsigned(19 downto 0) := (others => '0');
  signal negative : std_logic_vector(6 to 9) := (others => '0');                -- 6
  signal size     : unsigned(12 downto 0) := (others => '0');
  signal noise    : unsigned(12 downto 0) := (others => '0');
  signal limit6, limit7, limit8 : unsigned(11 downto 0) := (others => '0');
  signal edge     : unsigned(11 downto 0) := (others => '0');                   -- 7
  signal scaled   : unsigned(19 downto 0) := (others => '0');                   -- 8
  signal add      : unsigned(11 downto 0) := (others => '0');                   -- 9
  signal result   : std_logic_vector(35 downto 0) := (others => '0');           -- 10

begin

  window_d <= '0' & std_logic_vector(y1);
  window_inst : entity work.isp_window
    generic map (FLUSH_EVERY => 2)
    port map (
      clk => clk, width => width, height => lines,
      in_valid => valid1, in_sof => sof1, in_data => window_d,
      out_valid => w_valid, out_sof => w_sof, out_eol => w_eol,
      out_xodd => open, out_yodd => open, out_taps => taps, busy => busy
    );

  wr_addr <= wr_ptr;
  ring : entity work.isp_ram
    generic map (WIDTH => 36, ADDR_WIDTH => 13)
    port map (clk, valid1, wr_addr, rgb1, clk, rd_ptr, ring_q);

  process (clk)
    variable sum   : unsigned(13 downto 0);
    variable total : unsigned(19 downto 0);
    variable value : unsigned(12 downto 0);
  begin
    if rising_edge(clk) then
      valid1 <= in_valid;
      sof1   <= in_sof;
      rgb1   <= in_rgb;
      sum := resize(unsigned(in_rgb(11 downto 0)), 14) +
             (unsigned(in_rgb(23 downto 12)) & '0') + unsigned(in_rgb(35 downto 24));
      y1 <= sum(13 downto 2);

      -- The ring: the pixels come out in the order in which they went in.
      if valid1 = '1' then
        wr_ptr <= wr_ptr + 1;
        if sof1 = '1' then
          first <= wr_ptr;
        end if;
      end if;
      if w_valid = '1' then
        if w_sof = '1' then
          rd_ptr <= first;                           -- 1
        else
          rd_ptr <= rd_ptr + 1;
        end if;
      end if;
      rgb(3) <= ring_q;                              -- 2 is the output of the memory
      rgb(4 to rgb'high) <= rgb(3 to rgb'high - 1);

      valid <= w_valid & valid(1 to LATENCY - 1);
      sof   <= w_sof & sof(1 to LATENCY - 1);
      eol   <= w_eol & eol(1 to LATENCY - 1);

      -- 1, 2: the five rows; 3, 4: their sum
      for r in 0 to 4 loop
        h_outer(r)  <= resize(unsigned(taps(5 * r)(11 downto 0)), 15) +
                       unsigned(taps(5 * r + 4)(11 downto 0));
        h_inner(r)  <= resize(unsigned(taps(5 * r + 1)(11 downto 0)), 15) +
                       unsigned(taps(5 * r + 3)(11 downto 0));
        h_centre(r) <= resize(unsigned(taps(5 * r + 2)(11 downto 0)) & "00", 15) +
                       (unsigned(taps(5 * r + 2)(11 downto 0)) & '0');
        h(r) <= resize(h_outer(r), 16) + (h_inner(r)(13 downto 0) & "00") + h_centre(r);
      end loop;
      v_outer  <= resize(h(0), 19) + h(4);
      v_inner  <= resize(h(1), 19) + h(3);
      v_centre <= resize(h(2) & "00", 19) + (h(2) & '0');
      total := resize(v_outer, 20) + (v_inner(17 downto 0) & "00") + v_centre + 128;
      blur  <= total(19 downto 8);
      y     <= unsigned(taps(12)(11 downto 0)) & y(1 to 3);

      -- 5, 6, 7: the edge, less the noise
      diff    <= signed('0' & y(4)) - signed('0' & blur);
      noise_p <= blur * slope;
      limit_p <= blur * limit;

      negative <= diff(12) & negative(6 to 8);
      size     <= unsigned(abs(diff));
      noise    <= resize(noise_p(19 downto 8), 13) + offset;
      limit6   <= limit_p(19 downto 8);

      edge   <= (others => '0');
      if size > noise then
        edge <= resize(size - noise, 12);
      end if;
      limit7 <= limit6;

      -- 8, 9, 10: amplify, limit, add
      scaled <= edge * amount;
      limit8 <= limit7;
      if scaled(19 downto 4) > limit8 then
        add <= limit8;
      else
        add <= scaled(15 downto 4);
      end if;

      for c in 0 to 2 loop
        value := resize(unsigned(rgb(9)(12 * c + 11 downto 12 * c)), 13);
        if negative(9) = '0' then
          value := value + add;
          if value(12) = '1' then
            value := (others => '1');
          end if;
        elsif value > add then
          value := value - add;
        else
          value := (others => '0');
        end if;
        result(12 * c + 11 downto 12 * c) <= std_logic_vector(value(11 downto 0));
      end loop;
    end if;
  end process;

  luma      <= y1;
  out_valid <= valid(LATENCY);
  out_sof   <= sof(LATENCY);
  out_eol   <= eol(LATENCY);
  out_rgb   <= result;

end architecture rtl;
