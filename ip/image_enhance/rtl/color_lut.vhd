library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--------------------------------------------------------------------------------
-- color_lut: a 3D table with 17 x 17 x 17 colors, for any change of the colors.
--
--   shaper   table 12 -> 12 bit, the same for R, G and B: spreads the dark values, where
--            the eye sees more steps
--   nodes    [11:8] of the three values name a cube of the table, [7:0] the place in it
--   result   interpolated between four corners of the cube (tetrahedral): along the
--            axis with the largest fraction first, then the second, then the third
--
-- With this interpolation greys stay grey if the nodes on the diagonal are grey. It
-- needs the colors of up to eight nodes at once. They are in eight memories, by the
-- parity of the three node numbers.
--
-- With enable = 0 the pixels pass with the same delay.
--------------------------------------------------------------------------------
entity color_lut is
  port (
    clk         : in  std_logic;
    enable      : in  std_logic;                     -- stable during a frame

    tab_clk     : in  std_logic;
    shaper_we   : in  std_logic;
    shaper_addr : in  unsigned(11 downto 0);
    shaper_data : in  std_logic_vector(11 downto 0);
    node_we     : in  std_logic;
    node_r      : in  unsigned(4 downto 0);
    node_g      : in  unsigned(4 downto 0);
    node_b      : in  unsigned(4 downto 0);
    node_data   : in  std_logic_vector(35 downto 0); -- B, G, R

    in_valid    : in  std_logic;
    in_sof      : in  std_logic;
    in_eol      : in  std_logic;
    in_rgb      : in  std_logic_vector(35 downto 0);
    out_valid   : out std_logic;
    out_sof     : out std_logic;
    out_eol     : out std_logic;
    out_rgb     : out std_logic_vector(35 downto 0)
  );
end entity color_lut;

architecture rtl of color_lut is

  constant LATENCY : positive := 10;

  subtype rgb_t is std_logic_vector(35 downto 0);
  type rgb_array_t is array (natural range <>) of rgb_t;
  subtype half_t is unsigned(3 downto 0);            -- node number / 2: 0 to 8
  type half_array_t is array (0 to 2) of half_t;
  subtype frac_t is unsigned(7 downto 0);
  type frac_array_t is array (0 to 2) of frac_t;
  subtype addr_t is unsigned(9 downto 0);
  type addr_array_t is array (0 to 7) of addr_t;
  subtype corner_t is std_logic_vector(2 downto 0);  -- 1: the upper node; B, G, R
  type diffs_t is array (0 to 2) of signed(12 downto 0);
  type products_t is array (0 to 2) of signed(21 downto 0);

  signal shaped   : rgb_t;                                                  -- 1
  signal even, odd : half_array_t := (others => (others => '0'));           -- 2
  signal frac2, frac3, frac4 : frac_array_t := (others => (others => '0'));
  signal parity2, parity3, parity4 : corner_t := "000";
  signal addr     : addr_array_t := (others => (others => '0'));            -- 3
  signal corner_a3, corner_b3, corner_a4, corner_b4 : corner_t := "000";
  signal q        : rgb_array_t(0 to 7);                                    -- 4
  signal p_0, p_a, p_b, p_1 : rgb_t := (others => '0');                     -- 5
  signal f1, f2, f3, f1_6, f2_6, f3_6 : frac_t := (others => '0');
  signal d1, d2, d3 : diffs_t := (others => (others => '0'));               -- 6
  signal m1, m2, m3 : products_t := (others => (others => '0'));            -- 7
  signal p6, p7   : rgb_t := (others => '0');
  signal sum_a, sum_b : products_t := (others => (others => '0'));          -- 8
  signal result   : rgb_t := (others => '0');                               -- 9
  signal output   : rgb_t := (others => '0');                               -- 10

  signal valid, sof, eol : std_logic_vector(1 to LATENCY) := (others => '0');
  signal passing  : rgb_array_t(1 to LATENCY - 1) := (others => (others => '0'));

  signal wr_addr  : addr_t;
  signal wr_bank  : unsigned(2 downto 0);

  -- 9 x 9 x 9 places in each memory
  function place(r, g, b : half_t) return unsigned is
    variable v : unsigned(9 downto 0);
  begin
    v := (r & "000000") + resize(r & "0000", 10) + r;                -- 81 r
    return v + resize(g & "000", 10) + g + b;                        -- + 9 g + b
  end function;

  -- `corner` of the cube is in this memory
  function memory(parity, corner : corner_t) return natural is
  begin
    return to_integer(unsigned(parity xor corner));
  end function;

begin

  wr_addr <= place(node_r(4 downto 1), node_g(4 downto 1), node_b(4 downto 1));
  wr_bank <= node_b(0) & node_g(0) & node_r(0);

  channels : for c in 0 to 2 generate
    shaper : entity work.isp_ram
      generic map (WIDTH => 12, ADDR_WIDTH => 12)
      port map (tab_clk, shaper_we, shaper_addr, shaper_data,
                clk, unsigned(in_rgb(12 * c + 11 downto 12 * c)), shaped(12 * c + 11 downto 12 * c));
  end generate;

  memories : for i in 0 to 7 generate
    signal we : std_logic;
  begin
    we <= '1' when node_we = '1' and wr_bank = i else '0';
    nodes : entity work.isp_ram
      generic map (WIDTH => 36, ADDR_WIDTH => 10)
      port map (tab_clk, we, wr_addr, node_data, clk, addr(i), q(i));
  end generate;

  process (clk)
    variable value : unsigned(11 downto 0);
    variable h     : half_array_t;
    variable r_g, g_b, r_b : boolean;
    variable total : signed(21 downto 0);
  begin
    if rising_edge(clk) then
      valid <= in_valid & valid(1 to LATENCY - 1);
      sof   <= in_sof & sof(1 to LATENCY - 1);
      eol   <= in_eol & eol(1 to LATENCY - 1);
      passing(1) <= in_rgb;
      passing(2 to LATENCY - 1) <= passing(1 to LATENCY - 2);

      -- 2: the cube. Of the two nodes of an axis one is even and one is odd.
      for c in 0 to 2 loop
        value := unsigned(shaped(12 * c + 11 downto 12 * c));
        even(c)    <= resize(shift_right(resize(value(11 downto 8), 5) + 1, 1), 4);
        odd(c)     <= '0' & value(11 downto 9);
        parity2(c) <= value(8);
        frac2(c)   <= value(7 downto 0);
      end loop;

      -- 3: the places in the memories, and the way through the cube
      for i in 0 to 7 loop
        for c in 0 to 2 loop
          if to_unsigned(i, 3)(c) = '0' then
            h(c) := even(c);
          else
            h(c) := odd(c);
          end if;
        end loop;
        addr(i) <= place(h(0), h(1), h(2));
      end loop;
      parity3 <= parity2;
      frac3   <= frac2;
      r_g := frac2(0) >= frac2(1);
      g_b := frac2(1) >= frac2(2);
      r_b := frac2(0) >= frac2(2);
      if r_g and r_b then
        corner_a3 <= "001";
        if g_b then corner_b3 <= "011"; else corner_b3 <= "101"; end if;
      elsif g_b and not r_g then
        corner_a3 <= "010";
        if r_b then corner_b3 <= "011"; else corner_b3 <= "110"; end if;
      else
        corner_a3 <= "100";
        if r_g then corner_b3 <= "101"; else corner_b3 <= "110"; end if;
      end if;

      -- 4: the memories read
      parity4   <= parity3;
      frac4     <= frac3;
      corner_a4 <= corner_a3;
      corner_b4 <= corner_b3;

      -- 5: the four corners, and the fractions in their order
      p_0 <= q(memory(parity4, "000"));
      p_a <= q(memory(parity4, corner_a4));
      p_b <= q(memory(parity4, corner_b4));
      p_1 <= q(memory(parity4, "111"));
      case corner_a4 is
        when "001"  => f1 <= frac4(0);
        when "010"  => f1 <= frac4(1);
        when others => f1 <= frac4(2);
      end case;
      case corner_a4 xor corner_b4 is
        when "001"  => f2 <= frac4(0);
        when "010"  => f2 <= frac4(1);
        when others => f2 <= frac4(2);
      end case;
      case corner_b4 is
        when "110"  => f3 <= frac4(0);
        when "101"  => f3 <= frac4(1);
        when others => f3 <= frac4(2);
      end case;

      -- 6 to 9: 256 p_0 + (p_a - p_0) f1 + (p_b - p_a) f2 + (p_1 - p_b) f3
      f1_6 <= f1;
      f2_6 <= f2;
      f3_6 <= f3;
      p6   <= p_0;
      p7   <= p6;
      for c in 0 to 2 loop
        d1(c) <= signed('0' & p_a(12 * c + 11 downto 12 * c)) - signed('0' & p_0(12 * c + 11 downto 12 * c));
        d2(c) <= signed('0' & p_b(12 * c + 11 downto 12 * c)) - signed('0' & p_a(12 * c + 11 downto 12 * c));
        d3(c) <= signed('0' & p_1(12 * c + 11 downto 12 * c)) - signed('0' & p_b(12 * c + 11 downto 12 * c));
        m1(c) <= d1(c) * signed('0' & f1_6);
        m2(c) <= d2(c) * signed('0' & f2_6);
        m3(c) <= d3(c) * signed('0' & f3_6);
        sum_a(c) <= signed(std_logic_vector'("00" & p7(12 * c + 11 downto 12 * c) & x"80")) + m1(c);
        sum_b(c) <= m2(c) + m3(c);
        total := sum_a(c) + sum_b(c);
        result(12 * c + 11 downto 12 * c) <= std_logic_vector(total(19 downto 8));
      end loop;

      output <= passing(LATENCY - 1);
      if enable = '1' then
        output <= result;
      end if;
    end if;
  end process;

  out_valid <= valid(LATENCY);
  out_sof   <= sof(LATENCY);
  out_eol   <= eol(LATENCY);
  out_rgb   <= output;

end architecture rtl;
