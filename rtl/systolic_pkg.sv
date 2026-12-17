package systolic_pkg;

  // ---------------- Array geometry ----------------
  localparam int N      = 4;                       // 4x4 array
  localparam int DATA_W = 8;                       // int8 operands

  // Product of two DATA_W-bit numbers needs 2*DATA_W bits.
  // Summing N of them can grow by log2(N) more bits.
  localparam int ACC_W  = 2*DATA_W + $clog2(N);    // = 18 for N=4, DATA_W=8

  // ---------------- Skew buffers ----------------
  // Lane i is delayed i cycles -> 0+1+...+(N-1) = N(N-1)/2 stages per buffer.
  localparam int SKEW_STAGES = N*(N-1)/2;          // = 6
  localparam int SKEW_FFS    = SKEW_STAGES*DATA_W; // = 48

  // ---------------- Counters ----------------
  localparam int IDX_W = $clog2(N);                // index 0..N-1
  localparam int CNT_W = 8;                        // FSM cycle counter (plenty for N=4)

  // ---------------- Types ----------------
  typedef logic signed [DATA_W-1:0] data_t;        // one operand
  typedef logic signed [ACC_W-1:0]  acc_t;         // one accumulator
  typedef data_t [N-1:0]            vec_t;         // one row/column of operands
  typedef acc_t  [N-1:0][N-1:0]     acc_mat_t;     // full NxN result

  // ---------------- Register map ----------------
  localparam logic [31:0] ACCEL_BASE = 32'h1000_0000; // RAM lives at 0x0

  // Byte offsets from ACCEL_BASE (32-bit registers, word-aligned)
  localparam logic [7:0] REG_CTRL   = 8'h00;  // W: bit0 = start
  localparam logic [7:0] REG_STATUS = 8'h04;  // R: bit0 = busy, bit1 = done
  localparam logic [7:0] A_BASE     = 8'h40;  // W: 16 words, A[row][col] at A_BASE + 4*(row*N + col)
  localparam logic [7:0] B_BASE     = 8'h80;  // W: 16 words, same layout
  localparam logic [7:0] C_BASE     = 8'hC0;  // R: 16 words, sign-extended to 32 bits

  localparam int CTRL_START_BIT  = 0;
  localparam int STATUS_BUSY_BIT = 0;
  localparam int STATUS_DONE_BIT = 1;

  // ---------------- Controller states ----------------
  typedef enum logic [2:0] {
    S_IDLE,    // waiting for start
    S_CLEAR,   // zero all PE accumulators
    S_FEED,    // stream k = 0..N-1 into the skew buffers
    S_DRAIN,   // wait for data to reach the bottom-right PE
    S_DONE     // results valid; wait for next start
  } state_t;

endpackage