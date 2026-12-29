////////////////////////////////////////////////////////////////////////////////
// isp_ram: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_ram.vhd.
//
// Simple dual-port RAM with a registered read (block RAM). The ports may use different
// clocks. Reading an address in the cycle it is written returns the old or the new
// data: the ISP never does that.
////////////////////////////////////////////////////////////////////////////////

module isp_ram #(
  parameter int WIDTH      = 13,
  parameter int ADDR_WIDTH = 12
) (
  input  logic                  wr_clk,
  input  logic                  wr_en,
  input  logic [ADDR_WIDTH-1:0] wr_addr,
  input  logic [WIDTH-1:0]      wr_data,
  input  logic                  rd_clk,
  input  logic [ADDR_WIDTH-1:0] rd_addr,
  output logic [WIDTH-1:0]      rd_data
);
  (* ramstyle = "no_rw_check" *)
  logic [WIDTH-1:0] ram [2**ADDR_WIDTH] = '{default: '0};

  always_ff @(posedge wr_clk) if (wr_en) ram[wr_addr] <= wr_data;
  always_ff @(posedge rd_clk) rd_data <= ram[rd_addr];
endmodule : isp_ram
