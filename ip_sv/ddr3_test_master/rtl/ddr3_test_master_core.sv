////////////////////////////////////////////////////////////////////////////////
// ddr3_test_master_core: the SystemVerilog variant of ip/ddr3_test_master/rtl/ddr3_test_master_core.vhd.
//
// Walks through a memory region one 32-bit word at a time. Word N holds
// PATTERN + N: in WRITE mode the master writes it, in VERIFY mode it reads the
// word back and counts the differences.
//
// An Avalon master must hold a request until a cycle with waitrequest low, and
// waitrequest says nothing while no request is active. So a request is raised
// together with the state that waits for it, never one cycle later.
////////////////////////////////////////////////////////////////////////////////

module ddr3_test_master_core import ddr3_test_master_pkg::*; (
  input  logic        clk,
  input  logic        rst,
  input  regs_sw2hw_t regs_in,
  output regs_hw2sw_t regs_out,
  output logic [31:0] avm_address,
  output logic        avm_read,
  output logic        avm_write,
  output logic [3:0]  avm_byteenable,
  output logic [31:0] avm_writedata,
  input  logic [31:0] avm_readdata,
  input  logic        avm_readdatavalid,
  input  logic        avm_waitrequest
);
  typedef enum logic [1:0] {S_IDLE, S_WRITE, S_READ, S_READ_WAIT} state_t;
  state_t state = S_IDLE;
  logic start_clear = 0, running = 0, done = 0, write_req = 0, read_req = 0;
  logic [15:0] error_count = '0;
  logic [31:0] address = '0, data = '0, remaining = '0;
  logic word_done;

  assign avm_address    = address;
  assign avm_writedata  = data;
  assign avm_byteenable = '1;
  assign avm_write      = write_req;
  assign avm_read       = read_req;

  assign regs_out.ctrl_clear.start_clear = start_clear;
  assign regs_out.ctrl_val.running       = running;
  assign regs_out.status.done            = done;
  assign regs_out.status.error           = error_count != 0;
  assign regs_out.status.error_count     = error_count;

  assign word_done = (state == S_WRITE && !avm_waitrequest) ||
                     (state == S_READ_WAIT && avm_readdatavalid);

  always_ff @(posedge clk) begin
    start_clear <= 1'b0;
    case (state)
      // START falls one cycle after start_clear, so do not see it twice.
      S_IDLE: if (regs_in.ctrl.start && !start_clear) begin
        start_clear <= 1'b1;
        error_count <= '0;
        address     <= regs_in.base_addr.value;
        data        <= regs_in.pattern.value;
        remaining   <= regs_in.length.words - 1;
        if (regs_in.length.words == 0) begin
          done <= 1'b1;
        end else begin
          done    <= 1'b0;
          running <= 1'b1;
          if (!regs_in.ctrl.mode) begin
            state     <= S_WRITE;
            write_req <= 1'b1;
          end else begin
            state    <= S_READ;
            read_req <= 1'b1;
          end
        end
      end
      // Drop the request when it is accepted, or the word is read twice.
      S_READ: if (!avm_waitrequest) begin
        read_req <= 1'b0;
        state    <= S_READ_WAIT;
      end
      S_READ_WAIT: if (avm_readdatavalid && avm_readdata != data && error_count != 16'hFFFF)
        error_count <= error_count + 1'b1;
      default: ;
    endcase

    if (word_done) begin
      if (remaining == 0) begin
        write_req <= 1'b0;
        running   <= 1'b0;
        done      <= 1'b1;
        state     <= S_IDLE;
      end else begin
        remaining <= remaining - 1;
        address   <= address + 4;
        data      <= data + 1;
        if (state == S_READ_WAIT) begin
          read_req <= 1'b1;
          state    <= S_READ;
        end
      end
    end

    if (rst) begin
      state       <= S_IDLE;
      start_clear <= 1'b0;
      write_req   <= 1'b0;
      read_req    <= 1'b0;
      running     <= 1'b0;
      done        <= 1'b0;
      error_count <= '0;
    end
  end
endmodule : ddr3_test_master_core
