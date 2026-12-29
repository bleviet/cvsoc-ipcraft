////////////////////////////////////////////////////////////////////////////////
// d5m_sampler: the SystemVerilog variant of ip/cam_frame_writer/rtl/d5m_sampler.vhd,
// which explains why the camera needs it.
//
// Samples the pixel bus of the camera every 5.2 ns, on both edges of the 96 MHz clock
// `clk`, and picks for each of the 14 lines separately the sample to use. Each line
// keeps its last 12 samples. Once per pixel period, `period` cycles of `clk`, the
// line's 4-bit tap chooses one of them: 0 is the newest, each tap further is 5.2 ns
// earlier.
//
// The pixel pipeline runs on `rd_clk`, 96 MHz from the same PLL. The phase between the
// two clocks changes at run time, so the samples cross in a small dual-clock FIFO.
// rd_valid is high for one cycle per pixel.
//
// taps: line i at [4i+3:4i], lines 0..11 = DOUT[0..11], 12 = LINE_VALID,
// 13 = FRAME_VALID. taps and period stand still while they are used.
////////////////////////////////////////////////////////////////////////////////

// Keep the registers as registers: a shift register moved into a RAM block is no
// synchronizer (taps_s1/s2), and too slow here (hist).
(* altera_attribute = "-name AUTO_SHIFT_REGISTER_RECOGNITION OFF" *)
module d5m_sampler (
  input  logic        clk,       // 96 MHz, phase adjustable
  input  logic [11:0] d,
  input  logic        lval,
  input  logic        fval,
  input  logic [55:0] taps,
  input  logic [3:0]  period,    // cycles of clk per pixel

  input  logic        rd_clk,    // 96 MHz
  output logic        rd_valid,
  output logic [11:0] rd_d,
  output logic        rd_lval,
  output logic        rd_fval
);
  localparam int LINES = 14;

  logic [LINES-1:0] pad, q_rise, q_fall;
  logic [LINES-1:0] rise_r = '0, fall_r = '0;
  logic [LINES-1:0][11:0] hist = '0;            // bit 0: the newest sample
  logic [LINES-1:0][3:0] taps_s1 = '0, taps_s2 = '0;
  logic [LINES-1:0] lo = '0, mid = '0, hi = '0;
  logic [LINES-1:0][1:0] sel = '0;
  logic [3:0] per_s1 = 4'd2, per_s2 = 4'd2, count = '0;
  logic strobe = 1'b0, wr_en = 1'b0;
  logic [LINES-1:0] word = '0, rd_word;
  logic rd_empty;

  assign pad = {fval, lval, d};

  genvar k;
  generate
    for (k = 0; k < LINES; k++) begin : pins
      cam_ddr_in ddr (.clk, .pad(pad[k]), .q_rise(q_rise[k]), .q_fall(q_fall[k]));
    end
  endgenerate

  always_ff @(posedge clk) begin
    taps_s1 <= taps;
    taps_s2 <= taps_s1;
    per_s1  <= period;
    per_s2  <= per_s1;

    // One strobe per pixel period.
    if (count + 4'd1 >= per_s2) begin
      count  <= '0;
      strobe <= 1'b1;
    end else begin
      count  <= count + 4'd1;
      strobe <= 1'b0;
    end

    // A register of their own for the samples: the pins are all around the FPGA, the
    // way out of an I/O cell is slow, and the clock reaches the I/O cells 1 ns later
    // than the fabric.
    rise_r <= q_rise;
    fall_r <= q_fall;

    for (int i = 0; i < LINES; i++) begin
      // The sample of the falling edge is the earlier of each pair.
      hist[i] <= {hist[i][9:0], fall_r[i], rise_r[i]};

      // 12:1 selection in two steps: within each pixel period, then the period. Both
      // `hist` and the first step move every cycle, so the sample used is that of the
      // cycle before the word is written.
      lo[i]  <= hist[i][{2'b00, taps_s2[i][1:0]}];
      mid[i] <= hist[i][{2'b01, taps_s2[i][1:0]}];
      hi[i]  <= hist[i][{2'b10, taps_s2[i][1:0]}];
      sel[i] <= taps_s2[i][3:2];

      if (strobe) begin
        case (sel[i])
          2'b00:   word[i] <= lo[i];
          2'b01:   word[i] <= mid[i];
          default: word[i] <= hi[i];
        endcase
      end
    end

    wr_en <= strobe;
  end

  // 8 words: the read side takes a word per cycle, the write side brings at most that,
  // so it holds two or three and never fills.
  async_fifo #(.WIDTH(LINES), .ADDR_WIDTH(3)) sfifo (
    .wr_clk(clk), .wr_en, .wr_data(word), .wr_full(),
    .rd_clk, .rd_en(1'b1), .rd_data(rd_word), .rd_empty, .rd_count()
  );

  assign rd_valid = !rd_empty;
  assign {rd_fval, rd_lval, rd_d} = rd_word;
endmodule : d5m_sampler
