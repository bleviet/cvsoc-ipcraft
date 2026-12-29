////////////////////////////////////////////////////////////////////////////////
// button_controller_core: the SystemVerilog variant of ip/button_controller/rtl/button_controller_core.vhd.
//
// Each button passes two synchronizer registers and a debounce counter. When
// its stable state changes to pressed, a pulse sets its bit in EDGE_CAPTURE.
// The generated register file keeps that bit until software writes a 1 to it.
////////////////////////////////////////////////////////////////////////////////

module button_controller_core import button_controller_pkg::*; #(
  parameter int G_DEBOUNCE_CYCLES = 500000
) (
  input  logic        clk,
  input  logic        rst,
  input  regs_sw2hw_t regs_in,
  output regs_hw2sw_t regs_out,
  input  logic [1:0]  button_n,
  output logic        irq
);
  localparam int C_BITS = G_DEBOUNCE_CYCLES > 1 ? $clog2(G_DEBOUNCE_CYCLES) : 1;

  logic [1:0] sync_meta = '1, sync = '1, pressed = '0, press = '0;
  logic [C_BITS-1:0] counters [2] = '{default: '0};

  always_ff @(posedge clk) begin
    sync_meta <= button_n;
    sync      <= sync_meta;
    press     <= '0;
    if (rst) begin
      counters <= '{default: '0};
      pressed  <= '0;
    end else begin
      for (int i = 0; i < 2; i++) begin
        if (sync[i] != pressed[i]) begin
          counters[i] <= '0; // the pin (low active) agrees with the state
        end else if (counters[i] == C_BITS'(G_DEBOUNCE_CYCLES - 1)) begin
          counters[i] <= '0;
          pressed[i]  <= ~pressed[i];
          press[i]    <= ~pressed[i];
        end else begin
          counters[i] <= counters[i] + 1'b1;
        end
      end
    end
  end

  assign regs_out.data.pressed                     = pressed;
  assign regs_out.edge_capture_pulse.pressed_pulse = press;

  // Level interrupt: stays high until software has cleared every enabled bit.
  assign irq = |(regs_in.edge_capture.pressed & regs_in.irq_mask.enable);
endmodule : button_controller_core
