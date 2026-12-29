////////////////////////////////////////////////////////////////////////////////
// virtual_buttons: the SystemVerilog variant of ip/virtual_buttons/rtl/virtual_buttons.vhd.
//
// The computer presses the buttons of the board over JTAG. altsource_probe is
// Altera's "In-System Sources and Probes": registers that Quartus writes over the
// USB-Blaster. A source bit of 1 presses the button. The real buttons keep working,
// and without a USB-Blaster the sources stay 0. The computer finds the instance by
// its name, BTNS.
////////////////////////////////////////////////////////////////////////////////

module virtual_buttons (
  input  logic       clk,
  input  logic [1:0] pin_n,
  output logic [1:0] button_n
);
  logic [1:0] pressed;
  logic [1:0] level_n;

  altsource_probe #(
    .sld_auto_instance_index ("YES"),
    .instance_id             ("BTNS"),
    .probe_width             (2),
    .source_width            (2),
    .source_initial_value    ("0"),
    .enable_metastability    ("YES")  // two registers in the domain of source_clk
  ) altsource_probe_inst (
    .probe      (level_n),
    .source     (pressed),
    .source_clk (clk),
    .source_ena (1'b1)
  );

  assign level_n  = pin_n & ~pressed;
  assign button_n = level_n;
endmodule : virtual_buttons
