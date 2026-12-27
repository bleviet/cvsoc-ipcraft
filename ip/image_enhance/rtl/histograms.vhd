library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--------------------------------------------------------------------------------
-- histograms: how often each brightness occurs, in the whole image and in a
-- metering window.
--
-- 256 bins. They are narrow where the image is dark, as the eye sees more steps there:
--
--   bins   0 to  63   values    0 to  255    4 values each
--   bins  64 to 159   values  256 to 1023    8 values each
--   bins 160 to 255   values 1024 to 4095   32 values each
--
-- There are two banks: one counts while the other one can be read. `frame_done`
-- exchanges them and clears the new one in the next 256 cycles. No pixel may come
-- then: a camera pauses for several lines between two frames.
--------------------------------------------------------------------------------
entity histograms is
  port (
    clk        : in  std_logic;

    -- the window, both limits included; stable during a frame
    x_first    : in  unsigned(11 downto 0);
    x_last     : in  unsigned(11 downto 0);
    y_first    : in  unsigned(11 downto 0);
    y_last     : in  unsigned(11 downto 0);

    in_valid   : in  std_logic;
    in_sof     : in  std_logic;
    in_eol     : in  std_logic;
    in_luma    : in  unsigned(11 downto 0);
    frame_done : in  std_logic;

    rd_clk     : in  std_logic;
    rd_bank    : in  std_logic;
    rd_bin     : in  unsigned(7 downto 0);
    rd_image   : out std_logic_vector(22 downto 0);
    rd_window  : out std_logic_vector(22 downto 0);
    bank       : out std_logic                       -- being written
  );
end entity histograms;

architecture rtl of histograms is

  subtype bin_t is unsigned(7 downto 0);
  subtype count_t is unsigned(22 downto 0);

  signal x, y       : unsigned(11 downto 0) := (others => '0');
  signal w_bank     : std_logic := '0';
  signal clearing   : std_logic := '0';
  signal clear_bin  : bin_t := (others => '0');

  signal valid      : std_logic_vector(1 to 4) := "0000";
  signal inside1, inside2 : std_logic := '0';
  signal bin1, bin2, bin3, bin4 : bin_t := (others => '0');
  signal image3, image4, window3, window4 : count_t := (others => '0');

  signal ram_we     : std_logic;
  signal ram_wr, ram_rd, ram_out : unsigned(8 downto 0);
  signal ram_d, ram_q, read_q : std_logic_vector(45 downto 0);

  function bin_of(v : unsigned(11 downto 0)) return bin_t is
  begin
    if v(11 downto 8) = 0 then
      return "00" & v(7 downto 2);
    elsif v(11 downto 10) = 0 then
      return resize(v(9 downto 3), 8) + 32;
    end if;
    return resize(v(11 downto 5), 8) + 128;
  end function;

begin

  process (clk)
    variable px, py : unsigned(11 downto 0);
    variable image, window : count_t;
  begin
    if rising_edge(clk) then
      valid <= in_valid & valid(1 to 3);

      -- 1: the bin
      if in_valid = '1' then
        px := x;
        py := y;
        if in_sof = '1' then
          px := (others => '0');
          py := (others => '0');
        end if;
        inside1 <= '0';
        if px >= x_first and px <= x_last and py >= y_first and py <= y_last then
          inside1 <= '1';
        end if;
        bin1 <= bin_of(in_luma);
        x    <= px + 1;
        y    <= py;
        if in_eol = '1' then
          x <= (others => '0');
          y <= py + 1;
        end if;
      end if;

      -- 2: the memory reads
      bin2    <= bin1;
      inside2 <= inside1;

      -- 3: count. The two pixels before are not in the memory output yet.
      image  := unsigned(ram_q(22 downto 0));
      window := unsigned(ram_q(45 downto 23));
      if valid(3) = '1' and bin3 = bin2 then
        image  := image3;
        window := window3;
      elsif valid(4) = '1' and bin4 = bin2 then
        image  := image4;
        window := window4;
      end if;
      if inside2 = '1' then
        window := window + 1;
      end if;
      image3  <= image + 1;
      window3 <= window;
      bin3    <= bin2;

      image4  <= image3;
      window4 <= window3;
      bin4    <= bin3;

      if clearing = '1' then
        clear_bin <= clear_bin + 1;
        if clear_bin = 255 then
          clearing <= '0';
        end if;
      end if;
      if frame_done = '1' then
        w_bank    <= not w_bank;
        clearing  <= '1';
        clear_bin <= (others => '0');
      end if;
    end if;
  end process;

  ram_we <= clearing or valid(3);
  ram_wr <= w_bank & clear_bin when clearing = '1' else w_bank & bin3;
  ram_d  <= (others => '0') when clearing = '1' else
            std_logic_vector(window3) & std_logic_vector(image3);
  ram_rd  <= w_bank & bin1;
  ram_out <= rd_bank & rd_bin;

  counts : entity work.isp_ram
    generic map (WIDTH => 46, ADDR_WIDTH => 9)
    port map (clk, ram_we, ram_wr, ram_d, clk, ram_rd, ram_q);
  reading : entity work.isp_ram                      -- a copy with a reading port for camd
    generic map (WIDTH => 46, ADDR_WIDTH => 9)
    port map (clk, ram_we, ram_wr, ram_d, rd_clk, ram_out, read_q);

  rd_image  <= read_q(22 downto 0);
  rd_window <= read_q(45 downto 23);
  bank      <= w_bank;

end architecture rtl;
