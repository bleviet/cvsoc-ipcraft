////////////////////////////////////////////////////////////////////////////////
// cam_frame_writer_sim: the SystemVerilog variant of
// ip/cam_frame_writer/tb/cam_frame_writer_sim.vhd.
//
// cam_frame_writer with the three cores in its pixel path, as in the FPGA. The ports of
// the first keep their names, those of the others start with filter_, correct_ and
// enhance_. All three change nothing after the reset.
////////////////////////////////////////////////////////////////////////////////

module cam_frame_writer_sim #(
  parameter int SENSOR_WIDTH = 2592
) (
  input  logic        clk,
  input  logic        reset_n,
  input  logic [5:0]  avs_address,
  input  logic        avs_read,
  output logic [31:0] avs_readdata,
  input  logic        avs_write,
  input  logic [31:0] avs_writedata,
  output logic [31:0] avm_address,
  output logic [4:0]  avm_burstcount,
  output logic        avm_write,
  output logic [63:0] avm_writedata,
  output logic [7:0]  avm_byteenable,
  input  logic        avm_waitrequest,
  input  logic        avm_writeresponsevalid,
  input  logic [1:0]  avm_response,
  input  logic        pix_clk,
  input  logic        sample_clk,
  input  logic        xclk_in,
  output logic        pll_phase_en,
  output logic        pll_updn,
  output logic [4:0]  pll_cntsel,
  input  logic        pll_phase_done,
  input  logic        pll_locked,
  input  logic        d5m_pixclk,
  input  logic [11:0] d5m_d,
  input  logic        d5m_fval,
  input  logic        d5m_lval,
  input  logic        d5m_strobe,
  output logic        d5m_xclkin,
  output logic        d5m_reset_n,
  output logic        d5m_trigger,
  output logic        d5m_scl_oe,
  output logic        d5m_sda_oe,
  input  logic        d5m_scl_in,
  input  logic        d5m_sda_in,
  output logic [31:0] frame_addr,
  output logic [15:0] frame_width,
  output logic [15:0] frame_height,
  output logic [1:0]  frame_format,
  output logic        frame_valid,
  input  logic [3:0]  filter_avs_address = '0,
  input  logic        filter_avs_read = 1'b0,
  input  logic        filter_avs_write = 1'b0,
  input  logic [3:0]  filter_avs_byteenable = '1,
  input  logic [31:0] filter_avs_writedata = '0,
  output logic [31:0] filter_avs_readdata,
  output logic [31:0] filter_avr_address,
  output logic [4:0]  filter_avr_burstcount,
  output logic        filter_avr_read,
  input  logic [63:0] filter_avr_readdata = '0,
  input  logic        filter_avr_readdatavalid = 1'b0,
  input  logic        filter_avr_waitrequest = 1'b1,
  output logic [31:0] filter_avw_address,
  output logic [4:0]  filter_avw_burstcount,
  output logic        filter_avw_write,
  output logic [63:0] filter_avw_writedata,
  output logic [7:0]  filter_avw_byteenable,
  input  logic        filter_avw_waitrequest = 1'b1,
  input  logic        filter_avw_writeresponsevalid = 1'b0,
  input  logic [1:0]  filter_avw_response = '0,
  input  logic [3:0]  correct_avs_address = '0,
  input  logic        correct_avs_read = 1'b0,
  input  logic        correct_avs_write = 1'b0,
  input  logic [3:0]  correct_avs_byteenable = '1,
  input  logic [31:0] correct_avs_writedata = '0,
  output logic [31:0] correct_avs_readdata,
  input  logic [4:0]  enhance_avs_address = '0,
  input  logic        enhance_avs_read = 1'b0,
  input  logic        enhance_avs_write = 1'b0,
  input  logic [3:0]  enhance_avs_byteenable = '1,
  input  logic [31:0] enhance_avs_writedata = '0,
  output logic [31:0] enhance_avs_readdata
);
  logic rst;
  logic raw_start, raw_valid, raw_done;
  logic [11:0] raw_width, raw_lines, raw_data;
  logic clean_valid, clean_sof, clean_eol, clean_done;
  logic [11:0] clean_data;
  logic linear_valid, linear_sof, linear_sat, linear_done;
  logic [11:0] linear_width, linear_lines, linear_data;
  logic flat_valid, flat_sof, flat_sat, flat_xodd, flat_yodd, flat_done;
  logic [11:0] flat_data;
  logic rgb_valid, rgb_sof, rgb_eol, rgb_done;
  logic [11:0] rgb_width, rgb_lines, rgb_r, rgb_g, rgb_b;
  logic graded_valid, graded_sof, graded_eol, graded_done;
  logic [11:0] graded_r, graded_g, graded_b;

  assign rst = !reset_n;

  cam_frame_writer #(.SENSOR_WIDTH(SENSOR_WIDTH)) camera (
    .clk, .reset_n, .avs_address, .avs_read, .avs_readdata, .avs_write, .avs_writedata,
    .avm_address, .avm_burstcount, .avm_write, .avm_writedata, .avm_byteenable,
    .avm_waitrequest, .avm_writeresponsevalid, .avm_response, .pix_clk, .sample_clk,
    .xclk_in, .pll_phase_en, .pll_updn, .pll_cntsel, .pll_phase_done, .pll_locked,
    .d5m_pixclk, .d5m_d, .d5m_fval, .d5m_lval, .d5m_strobe, .d5m_xclkin, .d5m_reset_n,
    .d5m_trigger, .d5m_scl_oe, .d5m_sda_oe, .d5m_scl_in, .d5m_sda_in, .raw_start,
    .raw_width, .raw_lines, .raw_valid, .raw_data, .raw_done, .clean_valid, .clean_data,
    .clean_sof, .clean_eol, .clean_done, .linear_width, .linear_lines, .linear_valid,
    .linear_sof, .linear_sat, .linear_data, .linear_done, .flat_valid, .flat_sof,
    .flat_sat, .flat_xodd, .flat_yodd, .flat_data, .flat_done, .rgb_width, .rgb_lines,
    .rgb_valid, .rgb_sof, .rgb_eol, .rgb_r, .rgb_g, .rgb_b, .rgb_done, .graded_valid,
    .graded_sof, .graded_eol, .graded_r, .graded_g, .graded_b, .graded_done,
    .frame_addr, .frame_width, .frame_height, .frame_format, .frame_valid
  );

  temporal_denoise #(.G_MAX_WIDTH(SENSOR_WIDTH)) filter (
    .clk, .rst, .pix_clk, .avs_address(filter_avs_address), .avs_read(filter_avs_read),
    .avs_write(filter_avs_write), .avs_byteenable(filter_avs_byteenable),
    .avs_writedata(filter_avs_writedata), .avs_readdata(filter_avs_readdata),
    .avr_address(filter_avr_address), .avr_burstcount(filter_avr_burstcount),
    .avr_read(filter_avr_read), .avr_readdata(filter_avr_readdata),
    .avr_readdatavalid(filter_avr_readdatavalid),
    .avr_waitrequest(filter_avr_waitrequest), .avw_address(filter_avw_address),
    .avw_burstcount(filter_avw_burstcount), .avw_write(filter_avw_write),
    .avw_writedata(filter_avw_writedata), .avw_byteenable(filter_avw_byteenable),
    .avw_waitrequest(filter_avw_waitrequest),
    .avw_writeresponsevalid(filter_avw_writeresponsevalid),
    .avw_response(filter_avw_response), .raw_start, .raw_width, .raw_lines, .raw_valid,
    .raw_data, .raw_done, .clean_valid, .clean_data, .clean_sof, .clean_eol, .clean_done
  );

  sensor_correction correction (
    .clk, .rst, .pix_clk, .avs_address(correct_avs_address),
    .avs_read(correct_avs_read), .avs_write(correct_avs_write),
    .avs_byteenable(correct_avs_byteenable), .avs_writedata(correct_avs_writedata),
    .avs_readdata(correct_avs_readdata), .linear_width, .linear_lines, .linear_valid,
    .linear_sof, .linear_sat, .linear_data, .linear_done, .flat_valid, .flat_sof,
    .flat_sat, .flat_xodd, .flat_yodd, .flat_data, .flat_done
  );

  image_enhance enhancement (
    .clk, .rst, .pix_clk, .avs_address(enhance_avs_address),
    .avs_read(enhance_avs_read), .avs_write(enhance_avs_write),
    .avs_byteenable(enhance_avs_byteenable), .avs_writedata(enhance_avs_writedata),
    .avs_readdata(enhance_avs_readdata), .rgb_width, .rgb_lines, .rgb_valid, .rgb_sof,
    .rgb_eol, .rgb_r, .rgb_g, .rgb_b, .rgb_done, .graded_valid, .graded_sof,
    .graded_eol, .graded_r, .graded_g, .graded_b, .graded_done
  );
endmodule : cam_frame_writer_sim
