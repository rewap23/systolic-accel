// ============================================================================
// accel_top.sv — The whole accelerator, as one bus slave (single clock)
//
// IN ONE SENTENCE: the CPU writes A and B into registers, writes "start",
// waits for "done", then reads C. This module turns those bus accesses
// into signals for the blocks below and wires the blocks together.
//
//   bus ──► [ register decode ] ──start──► [ ctrl_fsm ]
//              │ A/B writes                 │ k_idx, feed_valid, clear
//              ▼                            ▼
//   [ matrix_store A ] ─column k─► [ skew_buffer A ] ──┐
//   [ matrix_store B ] ─row k────► [ skew_buffer B ] ──┼─► [ systolic_array ]
//                                                      │          │ c_out
//   bus ◄── [ read mux: STATUS / C ] ◄─────────────────┴──────────┘
//
// REGISTER MAP (offsets from ACCEL_BASE, defined in systolic_pkg):
//   0x00 CTRL    W  bit0 = start (a write with bit0=1 starts one job)
//   0x04 STATUS  R  bit0 = busy, bit1 = done
//   0x40 A       W  16 words, A[row][col] at 0x40 + 4*(row*4 + col), low byte used
//   0x80 B       W  16 words, same layout
//   0xC0 C       R  16 words, C[row][col], sign-extended 18 -> 32 bits
//   Anything else: writes ignored, reads return 0.
//
// Decisions:
//   * Only addr[7:0] is decoded. The SoC's address decoder already picked
//     this slave, so the upper bits don't matter here.
//   * Single-cycle response: ready = valid. Simplest legal slave (bus rule 4).
//   * Writes to A/B while busy are IGNORED, so a job always works on the
//     matrices that were there when start was written.
//   * C reads while busy return the partial sums (meaningless). Software
//     should wait for done.
// ============================================================================
module accel_top
  import systolic_pkg::*;
(
  input  logic clk,
  input  logic rst,
  bus_if.slave bus
);

  // The A/B/C windows are N*N words of 4 bytes each = 64 bytes for N=4.
  // The decode below assumes each window fits in its 64-byte slot.
  if (N*N*4 > 64) begin : g_bad_n
    $error("accel_top: register windows assume N*N <= 16");
  end

  // --------------------------------------------------------------------------
  // Internal signals
  // --------------------------------------------------------------------------
  logic                           start, busy, done;
  logic                           array_clear, feed_valid;
  logic [IDX_W-1:0]               k_idx;

  logic [N-1:0][DATA_W-1:0]       a_vec, b_vec;           // un-skewed slice k
  logic [N-1:0][DATA_W-1:0]       a_skew, b_skew;         // staircase
  logic [N-1:0]                   a_skew_v, b_skew_v;
  logic [N-1:0][N-1:0][ACC_W-1:0] c_mat;

  // --------------------------------------------------------------------------
  // Register block / address decode
  // --------------------------------------------------------------------------
  logic [7:0]         off;        // byte offset inside the accelerator
  logic [1:0]         window;     // which 64-byte slot: 0=regs, 1=A, 2=B, 3=C
  logic [IDX_W-1:0]   row, col;   // element inside the A/B/C window
  logic               is_write;

  assign off      = bus.addr[7:0];
  assign window   = off[7:6];
  assign row      = off[2+IDX_W +: IDX_W];   // off[5:4] for N=4
  assign col      = off[2       +: IDX_W];   // off[3:2] for N=4
  assign is_write = |bus.wstrb;

  // Write strobes: one bus write lasts exactly one cycle (ready = valid),
  // so these are naturally one-cycle pulses.
  logic wr_a, wr_b;
  assign wr_a  = bus.valid && is_write && (window == A_BASE[7:6]) && !busy;
  assign wr_b  = bus.valid && is_write && (window == B_BASE[7:6]) && !busy;
  assign start = bus.valid && is_write && (off == REG_CTRL) && bus.wdata[CTRL_START_BIT];

  // Read mux (combinational, valid in the same cycle as ready)
  always_comb begin
    bus.rdata = '0;
    if (bus.valid && !is_write) begin
      if (off == REG_STATUS) begin
        bus.rdata[STATUS_BUSY_BIT] = busy;
        bus.rdata[STATUS_DONE_BIT] = done;
      end else if (window == C_BASE[7:6]) begin
        bus.rdata = 32'($signed(c_mat[row][col]));   // sign-extend ACC_W -> 32
      end
    end
  end

  assign bus.ready = bus.valid;

  // --------------------------------------------------------------------------
  // Operand storage: A gives a COLUMN per step, B gives a ROW per step
  // --------------------------------------------------------------------------
  matrix_store #(.COL_READ(1'b1)) u_a_store (
    .clk (clk), .rst (rst),
    .we (wr_a), .waddr_row (row), .waddr_col (col), .wdata (bus.wdata[DATA_W-1:0]),
    .rd_idx (k_idx), .rd_vec (a_vec)
  );

  matrix_store #(.COL_READ(1'b0)) u_b_store (
    .clk (clk), .rst (rst),
    .we (wr_b), .waddr_row (row), .waddr_col (col), .wdata (bus.wdata[DATA_W-1:0]),
    .rd_idx (k_idx), .rd_vec (b_vec)
  );

  // --------------------------------------------------------------------------
  // Skew buffers (48 data FFs each)
  // --------------------------------------------------------------------------
  // Both get the same feed_valid, so their valid staircases are identical.
  skew_buffer u_a_skew (
    .clk (clk), .rst (rst), .en (1'b1),
    .din (a_vec), .din_valid (feed_valid),
    .dout (a_skew), .dout_valid (a_skew_v)
  );

  skew_buffer u_b_skew (
    .clk (clk), .rst (rst), .en (1'b1),
    .din (b_vec), .din_valid (feed_valid),
    .dout (b_skew), .dout_valid (b_skew_v)
  );

  // --------------------------------------------------------------------------
  // Systolic array
  // --------------------------------------------------------------------------
  systolic_array u_array (
    .clk (clk), .rst (rst), .clear (array_clear),
    .a_row (a_skew), .a_valid (a_skew_v),
    .b_col (b_skew), .b_valid (b_skew_v),
    .c_out (c_mat)
  );

  // --------------------------------------------------------------------------
  // Controller
  // --------------------------------------------------------------------------
  ctrl_fsm u_ctrl (
    .clk (clk), .rst (rst),
    .start (start),
    .array_clear (array_clear), .feed_valid (feed_valid), .k_idx (k_idx),
    .busy (busy), .done (done)
  );

  // Bits of the bus we deliberately don't look at
  /* verilator lint_off UNUSEDSIGNAL */
  logic unused;
  assign unused = ^{bus.addr[31:8], bus.wdata[31:DATA_W], off[1:0]};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule
