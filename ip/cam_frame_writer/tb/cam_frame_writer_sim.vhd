--------------------------------------------------------------------------------
-- cam_frame_writer_sim: cam_frame_writer with the three cores in its pixel path, as in
-- the FPGA: temporal_denoise, sensor_correction and image_enhance. The ports of the
-- first keep their names, those of the others start with filter_, correct_ and
-- enhance_. All three change nothing after the reset.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity cam_frame_writer_sim is
  generic (
    SENSOR_WIDTH : positive := 2592
  );
  port (
    clk           : in    std_logic;
    reset_n       : in    std_logic;
    avs_address   : in    std_logic_vector(5 downto 0);
    avs_read      : in    std_logic;
    avs_readdata  : out   std_logic_vector(31 downto 0);
    avs_write     : in    std_logic;
    avs_writedata : in    std_logic_vector(31 downto 0);
    avm_address            : out   std_logic_vector(31 downto 0);
    avm_burstcount         : out   std_logic_vector(4 downto 0);
    avm_write              : out   std_logic;
    avm_writedata          : out   std_logic_vector(63 downto 0);
    avm_byteenable         : out   std_logic_vector(7 downto 0);
    avm_waitrequest        : in    std_logic;
    avm_writeresponsevalid : in    std_logic;
    avm_response           : in    std_logic_vector(1 downto 0);
    pix_clk        : in    std_logic;
    sample_clk     : in    std_logic;
    xclk_in        : in    std_logic;
    pll_phase_en   : out   std_logic;
    pll_updn       : out   std_logic;
    pll_cntsel     : out   std_logic_vector(4 downto 0);
    pll_phase_done : in    std_logic;
    pll_locked     : in    std_logic;
    d5m_pixclk    : in    std_logic;
    d5m_d         : in    std_logic_vector(11 downto 0);
    d5m_fval      : in    std_logic;
    d5m_lval      : in    std_logic;
    d5m_strobe    : in    std_logic;
    d5m_xclkin    : out   std_logic;
    d5m_reset_n   : out   std_logic;
    d5m_trigger   : out   std_logic;
    d5m_scl_oe    : out   std_logic;
    d5m_sda_oe    : out   std_logic;
    d5m_scl_in    : in    std_logic;
    d5m_sda_in    : in    std_logic;
    frame_addr    : out   std_logic_vector(31 downto 0);
    frame_width   : out   std_logic_vector(15 downto 0);
    frame_height  : out   std_logic_vector(15 downto 0);
    frame_format  : out   std_logic_vector(1 downto 0);
    frame_valid   : out   std_logic;

    filter_avs_address    : in  std_logic_vector(3 downto 0) := (others => '0');
    filter_avs_read       : in  std_logic := '0';
    filter_avs_write      : in  std_logic := '0';
    filter_avs_byteenable : in  std_logic_vector(3 downto 0) := (others => '1');
    filter_avs_writedata  : in  std_logic_vector(31 downto 0) := (others => '0');
    filter_avs_readdata   : out std_logic_vector(31 downto 0);
    filter_avr_address    : out std_logic_vector(31 downto 0);
    filter_avr_burstcount : out std_logic_vector(4 downto 0);
    filter_avr_read       : out std_logic;
    filter_avr_readdata   : in  std_logic_vector(63 downto 0) := (others => '0');
    filter_avr_readdatavalid      : in  std_logic := '0';
    filter_avr_waitrequest        : in  std_logic := '1';
    filter_avw_address    : out std_logic_vector(31 downto 0);
    filter_avw_burstcount : out std_logic_vector(4 downto 0);
    filter_avw_write      : out std_logic;
    filter_avw_writedata  : out std_logic_vector(63 downto 0);
    filter_avw_byteenable : out std_logic_vector(7 downto 0);
    filter_avw_waitrequest        : in  std_logic := '1';
    filter_avw_writeresponsevalid : in  std_logic := '0';
    filter_avw_response           : in  std_logic_vector(1 downto 0) := "00";

    correct_avs_address    : in  std_logic_vector(3 downto 0) := (others => '0');
    correct_avs_read       : in  std_logic := '0';
    correct_avs_write      : in  std_logic := '0';
    correct_avs_byteenable : in  std_logic_vector(3 downto 0) := (others => '1');
    correct_avs_writedata  : in  std_logic_vector(31 downto 0) := (others => '0');
    correct_avs_readdata   : out std_logic_vector(31 downto 0);

    enhance_avs_address    : in  std_logic_vector(4 downto 0) := (others => '0');
    enhance_avs_read       : in  std_logic := '0';
    enhance_avs_write      : in  std_logic := '0';
    enhance_avs_byteenable : in  std_logic_vector(3 downto 0) := (others => '1');
    enhance_avs_writedata  : in  std_logic_vector(31 downto 0) := (others => '0');
    enhance_avs_readdata   : out std_logic_vector(31 downto 0)
  );
end entity cam_frame_writer_sim;

architecture sim of cam_frame_writer_sim is

  signal rst : std_logic;
  signal raw_start, raw_valid, raw_done : std_logic;
  signal raw_width, raw_lines, raw_data : std_logic_vector(11 downto 0);
  signal clean_valid, clean_sof, clean_eol, clean_done : std_logic;
  signal clean_data : std_logic_vector(11 downto 0);
  signal linear_valid, linear_sof, linear_sat, linear_done : std_logic;
  signal linear_width, linear_lines, linear_data : std_logic_vector(11 downto 0);
  signal flat_valid, flat_sof, flat_sat, flat_xodd, flat_yodd, flat_done : std_logic;
  signal flat_data : std_logic_vector(11 downto 0);
  signal rgb_valid, rgb_sof, rgb_eol, rgb_done : std_logic;
  signal rgb_width, rgb_lines, rgb_r, rgb_g, rgb_b : std_logic_vector(11 downto 0);
  signal graded_valid, graded_sof, graded_eol, graded_done : std_logic;
  signal graded_r, graded_g, graded_b : std_logic_vector(11 downto 0);

begin

  rst <= not reset_n;

  camera : entity work.cam_frame_writer
    generic map (SENSOR_WIDTH => SENSOR_WIDTH)
    port map (
      clk => clk, reset_n => reset_n,
      avs_address => avs_address, avs_read => avs_read, avs_readdata => avs_readdata,
      avs_write => avs_write, avs_writedata => avs_writedata,
      avm_address => avm_address, avm_burstcount => avm_burstcount, avm_write => avm_write,
      avm_writedata => avm_writedata, avm_byteenable => avm_byteenable,
      avm_waitrequest => avm_waitrequest, avm_writeresponsevalid => avm_writeresponsevalid,
      avm_response => avm_response,
      pix_clk => pix_clk, sample_clk => sample_clk, xclk_in => xclk_in,
      pll_phase_en => pll_phase_en, pll_updn => pll_updn, pll_cntsel => pll_cntsel,
      pll_phase_done => pll_phase_done, pll_locked => pll_locked,
      d5m_pixclk => d5m_pixclk, d5m_d => d5m_d, d5m_fval => d5m_fval, d5m_lval => d5m_lval,
      d5m_strobe => d5m_strobe, d5m_xclkin => d5m_xclkin, d5m_reset_n => d5m_reset_n,
      d5m_trigger => d5m_trigger, d5m_scl_oe => d5m_scl_oe, d5m_sda_oe => d5m_sda_oe,
      d5m_scl_in => d5m_scl_in, d5m_sda_in => d5m_sda_in,
      raw_start => raw_start, raw_width => raw_width, raw_lines => raw_lines,
      raw_valid => raw_valid, raw_data => raw_data, raw_done => raw_done,
      clean_valid => clean_valid, clean_data => clean_data, clean_sof => clean_sof,
      clean_eol => clean_eol, clean_done => clean_done,
      linear_width => linear_width, linear_lines => linear_lines, linear_valid => linear_valid,
      linear_sof => linear_sof, linear_sat => linear_sat, linear_data => linear_data,
      linear_done => linear_done, flat_valid => flat_valid, flat_sof => flat_sof,
      flat_sat => flat_sat, flat_xodd => flat_xodd, flat_yodd => flat_yodd,
      flat_data => flat_data, flat_done => flat_done, rgb_width => rgb_width,
      rgb_lines => rgb_lines, rgb_valid => rgb_valid, rgb_sof => rgb_sof, rgb_eol => rgb_eol,
      rgb_r => rgb_r, rgb_g => rgb_g, rgb_b => rgb_b, rgb_done => rgb_done,
      graded_valid => graded_valid, graded_sof => graded_sof, graded_eol => graded_eol,
      graded_r => graded_r, graded_g => graded_g, graded_b => graded_b,
      graded_done => graded_done,
      frame_addr => frame_addr, frame_width => frame_width, frame_height => frame_height,
      frame_format => frame_format, frame_valid => frame_valid
    );

  filter : entity work.temporal_denoise
    generic map (G_MAX_WIDTH => SENSOR_WIDTH)
    port map (
      clk => clk, rst => rst, pix_clk => pix_clk,
      avs_address => filter_avs_address, avs_read => filter_avs_read,
      avs_write => filter_avs_write, avs_byteenable => filter_avs_byteenable,
      avs_writedata => filter_avs_writedata, avs_readdata => filter_avs_readdata,
      avr_address => filter_avr_address, avr_burstcount => filter_avr_burstcount,
      avr_read => filter_avr_read, avr_readdata => filter_avr_readdata,
      avr_readdatavalid => filter_avr_readdatavalid,
      avr_waitrequest => filter_avr_waitrequest,
      avw_address => filter_avw_address, avw_burstcount => filter_avw_burstcount,
      avw_write => filter_avw_write, avw_writedata => filter_avw_writedata,
      avw_byteenable => filter_avw_byteenable, avw_waitrequest => filter_avw_waitrequest,
      avw_writeresponsevalid => filter_avw_writeresponsevalid,
      avw_response => filter_avw_response,
      raw_start => raw_start, raw_width => raw_width, raw_lines => raw_lines,
      raw_valid => raw_valid, raw_data => raw_data, raw_done => raw_done,
      clean_valid => clean_valid, clean_data => clean_data, clean_sof => clean_sof,
      clean_eol => clean_eol, clean_done => clean_done
    );

  correction : entity work.sensor_correction
    port map (
      clk => clk, rst => rst, pix_clk => pix_clk,
      avs_address => correct_avs_address, avs_read => correct_avs_read,
      avs_write => correct_avs_write, avs_byteenable => correct_avs_byteenable,
      avs_writedata => correct_avs_writedata, avs_readdata => correct_avs_readdata,
      linear_width => linear_width, linear_lines => linear_lines, linear_valid => linear_valid,
      linear_sof => linear_sof, linear_sat => linear_sat, linear_data => linear_data,
      linear_done => linear_done, flat_valid => flat_valid, flat_sof => flat_sof,
      flat_sat => flat_sat, flat_xodd => flat_xodd, flat_yodd => flat_yodd,
      flat_data => flat_data, flat_done => flat_done
    );

  enhancement : entity work.image_enhance
    port map (
      clk => clk, rst => rst, pix_clk => pix_clk,
      avs_address => enhance_avs_address, avs_read => enhance_avs_read,
      avs_write => enhance_avs_write, avs_byteenable => enhance_avs_byteenable,
      avs_writedata => enhance_avs_writedata, avs_readdata => enhance_avs_readdata,
      rgb_width => rgb_width, rgb_lines => rgb_lines, rgb_valid => rgb_valid,
      rgb_sof => rgb_sof, rgb_eol => rgb_eol, rgb_r => rgb_r, rgb_g => rgb_g, rgb_b => rgb_b,
      rgb_done => rgb_done, graded_valid => graded_valid, graded_sof => graded_sof,
      graded_eol => graded_eol, graded_r => graded_r, graded_g => graded_g,
      graded_b => graded_b, graded_done => graded_done
    );

end architecture sim;
