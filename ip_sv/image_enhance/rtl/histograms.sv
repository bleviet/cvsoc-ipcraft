////////////////////////////////////////////////////////////////////////////////
// histograms: the SystemVerilog variant of ip/image_enhance/rtl/histograms.vhd.
//
// How often each brightness occurs, in the whole image and in a metering window. 256
// bins, narrow where the image is dark, as the eye sees more steps there:
//
//   bins   0 to  63   values    0 to  255    4 values each
//   bins  64 to 159   values  256 to 1023    8 values each
//   bins 160 to 255   values 1024 to 4095   32 values each
//
// There are two banks: one counts while the other one can be read. `frame_done`
// exchanges them and clears the new one in the next 256 cycles. No pixel may come then:
// a camera pauses for several lines between two frames.
////////////////////////////////////////////////////////////////////////////////

module histograms (
  input  logic        clk,

  // the window, both limits included; stable during a frame
  input  logic [11:0] x_first,
  input  logic [11:0] x_last,
  input  logic [11:0] y_first,
  input  logic [11:0] y_last,

  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_eol,
  input  logic [11:0] in_luma,
  input  logic        frame_done,

  input  logic        rd_clk,
  input  logic        rd_bank,
  input  logic [7:0]  rd_bin,
  output logic [22:0] rd_image,
  output logic [22:0] rd_window,
  output logic        bank              // being written
);
  // Position of the next pixel, and of this one
  logic [11:0] x = '0, y = '0, px, py;
  logic w_bank = 1'b0, clearing = 1'b0;
  logic [7:0] clear_bin = '0;

  logic [4:1] valid = '0;
  logic inside1 = 1'b0, inside2 = 1'b0;
  logic [7:0] bin1 = '0, bin2 = '0, bin3 = '0, bin4 = '0;
  logic [22:0] image, image3 = '0, image4 = '0;
  logic [22:0] window, window3 = '0, window4 = '0;

  logic ram_we;
  logic [8:0] ram_wr;
  logic [45:0] ram_d, ram_q;            // window, image

  function automatic logic [7:0] bin_of(logic [11:0] v);
    if (v[11:8] == 0) return {2'b00, v[7:2]};
    if (v[11:10] == 0) return {1'b0, v[9:3]} + 8'd32;
    return {1'b0, v[11:5]} + 8'd128;
  endfunction

  assign px = in_sof ? 12'd0 : x;
  assign py = in_sof ? 12'd0 : y;

  // The two pixels before are not in the memory output yet.
  always_comb begin
    {window, image} = ram_q;
    if (valid[3] && bin3 == bin2)
      {window, image} = {window3, image3};
    else if (valid[4] && bin4 == bin2)
      {window, image} = {window4, image4};
  end

  always_ff @(posedge clk) begin
    valid <= {valid[3:1], in_valid};

    // 1: the bin
    if (in_valid) begin
      inside1 <= px >= x_first && px <= x_last && py >= y_first && py <= y_last;
      bin1    <= bin_of(in_luma);
      x       <= in_eol ? 12'd0 : px + 12'd1;
      y       <= py + 12'(in_eol);
    end

    // 2: the memory reads
    bin2    <= bin1;
    inside2 <= inside1;

    // 3: count
    image3  <= image + 23'd1;
    window3 <= window + 23'(inside2);
    bin3    <= bin2;

    image4  <= image3;
    window4 <= window3;
    bin4    <= bin3;

    if (clearing) begin
      clear_bin <= clear_bin + 8'd1;
      if (clear_bin == 8'd255) clearing <= 1'b0;
    end
    if (frame_done) begin
      w_bank    <= !w_bank;
      clearing  <= 1'b1;
      clear_bin <= '0;
    end
  end

  assign ram_we = clearing || valid[3];
  assign ram_wr = {w_bank, clearing ? clear_bin : bin3};
  assign ram_d  = clearing ? 46'd0 : {window3, image3};

  isp_ram #(.WIDTH(46), .ADDR_WIDTH(9)) counts (
    .wr_clk(clk), .wr_en(ram_we), .wr_addr(ram_wr), .wr_data(ram_d),
    .rd_clk(clk), .rd_addr({w_bank, bin1}), .rd_data(ram_q)
  );
  // a copy with a reading port for camd
  isp_ram #(.WIDTH(46), .ADDR_WIDTH(9)) reading (
    .wr_clk(clk), .wr_en(ram_we), .wr_addr(ram_wr), .wr_data(ram_d),
    .rd_clk, .rd_addr({rd_bank, rd_bin}), .rd_data({rd_window, rd_image})
  );

  assign bank = w_bank;
endmodule : histograms
