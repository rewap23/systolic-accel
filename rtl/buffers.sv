// ============================================================================
// buffers.sv — skew_buffer (the "staircase") and matrix_store (the operands)
// ============================================================================


// ============================================================================
// skew_buffer
//
// IN ONE SENTENCE: lane i comes out i clock cycles late.
//
// WHY: PE(i,j) must see A[i][k] and B[k][j] in the SAME cycle. A's row i has
// to travel j PEs to the right, and B's column j has to travel i PEs down.
// If row i starts i cycles late and column j starts j cycles late, both
// arrive at PE(i,j) at cycle k + i + j. Everything lines up.
//
//   lane 0: ------------------------> dout[0]   delay 0  (plain wire)
//   lane 1: --[FF]------------------> dout[1]   delay 1
//   lane 2: --[FF]--[FF]------------> dout[2]   delay 2
//   lane 3: --[FF]--[FF]--[FF]------> dout[3]   delay 3
//
//   cycle:  0    1    2    3    4    5    6
//   lane 0: x0   x1   x2   x3
//   lane 1:      x0   x1   x2   x3
//   lane 2:           x0   x1   x2   x3
//   lane 3:                x0   x1   x2   x3
//
// Flip-flop count: 0+1+2+3 = 6 stages x 8 bits = 48 data FFs
// (= SKEW_FFS in systolic_pkg), plus 6 FFs for the valid bit.
//
// Lane 0 is a wire, not a register. That keeps the count at exactly 48 and
// keeps the latency low. Every lane follows the same rule: delay = i.
//
// `en` is a shift enable. accel_top ties it to 1 (the controller never
// stalls). It is kept so the unit test and a future stall feature can use it.
// ============================================================================
module skew_buffer
  import systolic_pkg::*;
(
  input  logic                     clk,
  input  logic                     rst,
  input  logic                     en,          // 1 = shift every cycle

  input  logic [N-1:0][DATA_W-1:0] din,
  input  logic                     din_valid,

  output logic [N-1:0][DATA_W-1:0] dout,
  output logic [N-1:0]             dout_valid
);

  // Lane 0: zero delay
  assign dout[0]       = din[0];
  assign dout_valid[0] = din_valid;

  // Lanes 1..N-1: a shift register of depth i.
  // stage[0] is the first flop (nearest the input), stage[i-1] the last.
  for (genvar i = 1; i < N; i++) begin : g_lane
    logic [DATA_W-1:0] stage   [i];
    logic              stage_v [i];

    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        for (int s = 0; s < i; s++) begin
          stage[s]   <= '0;
          stage_v[s] <= 1'b0;
        end
      end else if (en) begin
        stage[0]   <= din[i];
        stage_v[0] <= din_valid;
        for (int s = 1; s < i; s++) begin
          stage[s]   <= stage[s-1];
          stage_v[s] <= stage_v[s-1];
        end
      end
    end

    assign dout[i]       = stage[i-1];
    assign dout_valid[i] = stage_v[i-1];
  end

  // ---------------------------------------------------------------------------
  // Formal (formal/skew_buffer.sby). Checked while en is held at 1.
  // ---------------------------------------------------------------------------
`ifdef FORMAL
  // Count cycles since reset (saturating) so $past(x, i) is only read when
  // i real cycles of history exist.
  logic [3:0] since_rst = '0;
  always @(posedge clk)
    if (rst)                  since_rst <= '0;
    else if (since_rst != '1) since_rst <= since_rst + 1'b1;

  always @(*) assume(en);

  // P-SK-1 / P-SK-2: lane i equals its input from exactly i cycles ago
  for (genvar i = 1; i < N; i++) begin : g_fv
    always @(posedge clk) if (!rst && since_rst >= i) begin
      assert(dout[i]       == $past(din[i],    i));
      assert(dout_valid[i] == $past(din_valid, i));
    end
  end
`endif

endmodule


// ============================================================================
// matrix_store
//
// IN ONE SENTENCE: a tiny N x N memory of int8 values. The CPU writes one
// element at a time; the array reads one whole vector (N elements) per cycle.
//
// What vector does the array need on step k?
//   A: COLUMN k  -> A[0][k], A[1][k], ..., A[N-1][k]  (one per array ROW)
//   B: ROW    k  -> B[k][0], B[k][1], ..., B[k][N-1]  (one per array COLUMN)
//
// So the same module is used twice with a parameter:
//   COL_READ = 1 (for A): rd_vec[i] = mem[i][rd_idx]
//   COL_READ = 0 (for B): rd_vec[j] = mem[rd_idx][j]
//
// The read is combinational (no clock): rd_vec changes as soon as rd_idx does.
// Storage: 16 x 8 = 128 flip-flops, reset to 0.
// ============================================================================
module matrix_store
  import systolic_pkg::*;
#(
  parameter bit COL_READ = 1'b0
)(
  input  logic                     clk,
  input  logic                     rst,

  // Write port (from the bus)
  input  logic                     we,
  input  logic [IDX_W-1:0]         waddr_row,
  input  logic [IDX_W-1:0]         waddr_col,
  input  logic [DATA_W-1:0]        wdata,

  // Read port (to the skew buffer): one full row or column
  input  logic [IDX_W-1:0]         rd_idx,
  output logic [N-1:0][DATA_W-1:0] rd_vec
);

  logic [DATA_W-1:0] mem [N][N];   // mem[row][col]

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      for (int r = 0; r < N; r++)
        for (int c = 0; c < N; c++)
          mem[r][c] <= '0;
    end else if (we) begin
      mem[waddr_row][waddr_col] <= wdata;
    end
  end

  always_comb begin
    for (int i = 0; i < N; i++)
      rd_vec[i] = COL_READ ? mem[i][rd_idx] : mem[rd_idx][i];
  end

endmodule
