// Stands in for Altera's altsource_probe in the simulation: the test writes
// `value`, as the computer does over JTAG.

module altsource_probe #(
  parameter string sld_auto_instance_index = "YES",
  parameter string instance_id             = "",
  parameter int    probe_width             = 1,
  parameter int    source_width            = 1,
  parameter string source_initial_value    = "0",
  parameter string enable_metastability    = "NO"
) (
  input  logic [probe_width-1:0]  probe,
  output logic [source_width-1:0] source,
  input  logic                    source_clk,
  input  logic                    source_ena
);
  logic [source_width-1:0] value = '0;
  logic [source_width-1:0] meta = '0;

  always_ff @(posedge source_clk) begin
    if (source_ena) begin
      meta   <= value;
      source <= meta;
    end
  end
endmodule : altsource_probe
