////////////////////////////////////////////////////////////////////////////////
// async_fifo: the SystemVerilog variant of ip/cam_frame_writer/rtl/async_fifo.vhd.
//
// Dual-clock FIFO with a first-word-fall-through read port. The pointers cross the
// clock domains as Gray codes through two registers. The .sdc of the project names
// wgray, wgray_s1, rgray and rgray_s1. wr_full and rd_count lag the other side by a
// few cycles, to the safe side.
//
// There is no reset: the pointers start at zero when the FPGA is configured.
//
// rd_data is valid while rd_empty is 0. A pulse of rd_en drops the word; the next one
// is there in the following cycle.
////////////////////////////////////////////////////////////////////////////////

module async_fifo #(
  parameter int WIDTH      = 68,
  parameter int ADDR_WIDTH = 9     // 2**ADDR_WIDTH words
) (
  input  logic                wr_clk,
  input  logic                wr_en,
  input  logic [WIDTH-1:0]    wr_data,
  output logic                wr_full,

  input  logic                rd_clk,
  input  logic                rd_en,
  output logic [WIDTH-1:0]    rd_data,
  output logic                rd_empty,
  output logic [ADDR_WIDTH:0] rd_count   // words available to read
);
  typedef logic [ADDR_WIDTH:0] ptr_t;    // one extra bit: full or empty
  localparam ptr_t ONE = 1;

  logic [WIDTH-1:0] ram [2**ADDR_WIDTH];

  function automatic ptr_t to_gray(ptr_t b);
    return b ^ (b >> 1);
  endfunction

  function automatic ptr_t from_gray(ptr_t g);
    ptr_t b;
    b[ADDR_WIDTH] = g[ADDR_WIDTH];
    for (int i = ADDR_WIDTH - 1; i >= 0; i--) b[i] = b[i+1] ^ g[i];
    return b;
  endfunction

  // Write domain
  ptr_t wbin = '0, wgray = '0, wbin_next;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  ptr_t rgray_s1 = '0;
  ptr_t rgray_s2 = '0;
  logic full_i = 1'b0;

  // Read domain
  ptr_t rbin = '0, rgray = '0, rbin_next;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  ptr_t wgray_s1 = '0;
  ptr_t wgray_s2 = '0;
  logic [WIDTH-1:0] dout = '0;
  logic dout_valid = 1'b0;
  logic load;

  // ── Write side ────────────────────────────────────────────────────────────
  assign wbin_next = (wr_en && !full_i) ? wbin + ONE : wbin;

  always_ff @(posedge wr_clk) begin
    rgray_s1 <= rgray;
    rgray_s2 <= rgray_s1;
    if (wr_en && !full_i) ram[wbin[ADDR_WIDTH-1:0]] <= wr_data;
    wbin  <= wbin_next;
    wgray <= to_gray(wbin_next);
    // Full: the write pointer is one lap ahead of the read pointer, so the Gray codes
    // differ only in their two top bits.
    full_i <= to_gray(wbin_next) ==
              {~rgray_s2[ADDR_WIDTH:ADDR_WIDTH-1], rgray_s2[ADDR_WIDTH-2:0]};
  end

  assign wr_full = full_i;

  // ── Read side ─────────────────────────────────────────────────────────────
  // The output register holds the first word. It is refilled from the RAM when it is
  // empty or being read, so a word falls through in two cycles.
  assign load      = (!dout_valid || rd_en) && rgray != wgray_s2;
  assign rbin_next = load ? rbin + ONE : rbin;

  always_ff @(posedge rd_clk) begin
    wgray_s1 <= wgray;
    wgray_s2 <= wgray_s1;
    if (load) dout <= ram[rbin[ADDR_WIDTH-1:0]];
    if (!dout_valid || rd_en) dout_valid <= load;
    rbin  <= rbin_next;
    rgray <= to_gray(rbin_next);
  end

  assign rd_data  = dout;
  assign rd_empty = !dout_valid;
  assign rd_count = from_gray(wgray_s2) - rbin + (dout_valid ? ONE : '0);
endmodule : async_fifo
