library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--------------------------------------------------------------------------------
-- isp_columns — column correction and black level.
--
-- Each column of the sensor has an amplifier with a small offset of its own.
-- At a high gain these offsets show as vertical lines, the same in every frame.
-- camd measures them in the dark and writes one value per column to the table,
-- separately for even and odd rows, whose pixels have other colors:
--
--   out = in - (table[row mod 2][column] * scale of the color) - black
--
-- rounded, and limited to 0..4095. The table is signed, in 1/4 of a 12-bit
-- step. The scale (1/256) follows the sensor's gain, so a change of the gain
-- needs no new table; 0 switches the correction off.
--
-- A saturated pixel (top 8 bits all 1) gets no column correction: its value
-- does not contain the offset, and white areas would get lines.
--
-- One pixel per clock at most, 6 cycles of latency.
--------------------------------------------------------------------------------
entity isp_columns is
  port (
    clk       : in  std_logic;

    -- stable during a frame
    black     : in  unsigned(11 downto 0);
    scale_r   : in  unsigned(11 downto 0);
    scale_g   : in  unsigned(11 downto 0);
    scale_b   : in  unsigned(11 downto 0);

    -- table, written in another clock domain
    tab_clk   : in  std_logic;
    tab_we    : in  std_logic;
    tab_addr  : in  unsigned(12 downto 0);           -- odd row, column
    tab_data  : in  std_logic_vector(9 downto 0);

    in_valid  : in  std_logic;
    in_sof    : in  std_logic;
    in_eol    : in  std_logic;
    in_data   : in  std_logic_vector(11 downto 0);

    out_valid : out std_logic;
    out_sof   : out std_logic;
    out_sat   : out std_logic;
    out_xodd  : out std_logic;
    out_yodd  : out std_logic;
    out_data  : out unsigned(11 downto 0)
  );
end entity isp_columns;

architecture rtl of isp_columns is

  -- What travels with a pixel
  type px_t is record
    valid, sof, sat, xodd, yodd : std_logic;
    data : unsigned(11 downto 0);
  end record;
  constant PX_NONE : px_t := (data => (others => '0'), others => '0');
  type px_array_t is array (natural range <>) of px_t;

  -- Position of the next pixel
  signal x : unsigned(11 downto 0) := (others => '0');
  signal y : std_logic := '0';

  signal p     : px_array_t(1 to 6) := (others => PX_NONE);
  signal addr  : unsigned(12 downto 0) := (others => '0');            -- with p(1)
  signal q     : std_logic_vector(9 downto 0);                        -- with p(2)
  signal value : signed(9 downto 0) := (others => '0');               -- with p(3)
  signal scale : unsigned(11 downto 0) := (others => '0');            -- with p(3)
  signal prod  : signed(22 downto 0) := (others => '0');              -- with p(4)
  signal total : signed(13 downto 0) := (others => '0');              -- with p(5)

begin

  table_inst : entity work.isp_ram
    generic map (WIDTH => 10, ADDR_WIDTH => 13)
    port map (tab_clk, tab_we, tab_addr, tab_data, clk, addr, q);

  process (clk)
    variable px  : unsigned(11 downto 0);
    variable py  : std_logic;
    variable rnd : signed(22 downto 0);
    variable v   : signed(14 downto 0);
  begin
    if rising_edge(clk) then
      p(2 to 6) <= p(1 to 5);

      -- 1: position and address
      p(1).valid <= in_valid;
      p(1).sof   <= in_sof;
      if in_valid = '1' then
        px := x;
        py := y;
        if in_sof = '1' then
          px := (others => '0');
          py := '0';
        end if;
        addr      <= py & px;
        p(1).xodd <= px(0);
        p(1).yodd <= py;
        p(1).data <= unsigned(in_data);
        p(1).sat  <= '0';
        if in_data(11 downto 4) = x"FF" then
          p(1).sat <= '1';
        end if;
        if in_eol = '1' then
          x <= (others => '0');
          y <= not py;
        else
          x <= px + 1;
          y <= py;
        end if;
      end if;

      -- 2: the RAM reads; 3: value and factor
      value <= signed(q);
      if p(2).sat = '1' then
        scale <= (others => '0');
      elsif p(2).xodd = p(2).yodd then
        scale <= scale_g;
      elsif p(2).yodd = '0' then
        scale <= scale_r;
      else
        scale <= scale_b;
      end if;

      -- 4: value x factor, in 1/1024 of a 12-bit step; 5: rounded, plus black
      prod  <= value * signed('0' & scale);
      rnd   := prod + 512;
      total <= resize(rnd(22 downto 10), 14) + signed("00" & black);

      -- 6: subtract
      v := signed("000" & p(5).data) - resize(total, 15);
      if v < 0 then
        p(6).data <= (others => '0');
      elsif v > 4095 then
        p(6).data <= (others => '1');
      else
        p(6).data <= unsigned(v(11 downto 0));
      end if;
    end if;
  end process;

  out_valid <= p(6).valid;
  out_sof   <= p(6).sof;
  out_sat   <= p(6).sat;
  out_xodd  <= p(6).xodd;
  out_yodd  <= p(6).yodd;
  out_data  <= p(6).data;

end architecture rtl;
