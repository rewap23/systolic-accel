// ============================================================================
// ctrl_fsm.sv — The controller for one matrix multiply (finite state machine)
//
// IN ONE SENTENCE: on start, clear the array, feed it N slices of data,
// wait for the last product to land, then say "done".
//
//            start                         cnt==N-1          cnt==DRAIN-1
//   IDLE ──────────► CLEAR ──(1 cycle)──► FEED ──────────► DRAIN ──────────► DONE
//    ▲                 ▲                  (N cycles)       (DRAIN cycles)     │
//    │                 └───────────────────── start ──────────────────────────┤
//    └────────────────────────────────── (stays in DONE until next start) ◄───┘
//
// Outputs depend only on the state (Moore FSM), so they never glitch
// from an input change:
//   array_clear = (state == CLEAR)
//   feed_valid  = (state == FEED),  k_idx = cnt   (k = 0, 1, ..., N-1)
//   busy        = CLEAR or FEED or DRAIN
//   done        = (state == DONE)   -> "sticky": stays 1 until the next start,
//                                      so software polling STATUS can't miss it.
//
// ---------------------------------------------------------------------------
// How long is DRAIN?  (call the first FEED cycle "cycle 0")
//   * Slice k is read from matrix_store and enters the skew buffers on cycle k.
//     Store read and skew lane 0 are both combinational, so A[i][k] reaches
//     the left edge of row i on cycle k + i (lane i is i flops deep).
//   * Each PE hop is 1 flop, so A[i][k] reaches PE(i,j) on cycle k + i + j.
//     (B[k][j] reaches it on the same cycle: k + j + i.)
//   * The very last pair is k = N-1 at PE(N-1, N-1): cycle 3(N-1) = 9 for N=4.
//     The PE adds it at the END of that cycle, so all results are final from
//     cycle 3N-2 = 10.
//   * FEED covers cycles 0..N-1. DRAIN must cover cycles N..3N-3,
//     which is 2(N-1) = 6 cycles. DONE starts on cycle 3N-2. ✔
// So:  start -> CLEAR (1) -> FEED (N=4) -> DRAIN (6) -> DONE: 11 cycles total.
// ---------------------------------------------------------------------------
//
// start: accel_top drives a one-cycle pulse (one bus write = one cycle).
// start is only accepted in IDLE or DONE. A start while busy is ignored.
// ============================================================================
module ctrl_fsm
  import systolic_pkg::*;
(
  input  logic                 clk,
  input  logic                 rst,

  // From register block
  input  logic                 start,       // 1-cycle pulse

  // To datapath
  output logic                 array_clear,
  output logic                 feed_valid,  // operands presented to skew buffers this cycle
  output logic [IDX_W-1:0]     k_idx,       // which column of A / row of B to feed

  // To register block
  output logic                 busy,
  output logic                 done
);

  localparam int FEED_CYCLES  = N;
  localparam int DRAIN_CYCLES = 2*(N-1);
  // Counter must reach max(FEED, DRAIN) - 1. 2N-1 >= both, so $clog2(2N) bits.
  localparam int CW = $clog2(2*N);

  state_t        state, state_n;
  logic [CW-1:0] cnt,   cnt_n;

  // ---- State + counter registers ----
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      state <= S_IDLE;
      cnt   <= '0;
    end else begin
      state <= state_n;
      cnt   <= cnt_n;
    end
  end

  // ---- Next-state logic ----
  // cnt counts cycles inside FEED and inside DRAIN; it is 0 on entry to each.
  always_comb begin
    state_n = state;
    cnt_n   = '0;
    unique case (state)
      S_IDLE:  if (start) state_n = S_CLEAR;
      S_CLEAR: state_n = S_FEED;
      S_FEED:  if (cnt == CW'(FEED_CYCLES - 1))  state_n = S_DRAIN;
               else                              cnt_n   = cnt + 1'b1;
      S_DRAIN: if (cnt == CW'(DRAIN_CYCLES - 1)) state_n = S_DONE;
               else                              cnt_n   = cnt + 1'b1;
      S_DONE:  if (start) state_n = S_CLEAR;
      default: state_n = S_IDLE;     // illegal encoding -> recover
    endcase
  end

  // ---- Outputs (Moore) ----
  assign array_clear = (state == S_CLEAR);
  assign feed_valid  = (state == S_FEED);
  assign k_idx       = cnt[IDX_W-1:0];
  assign busy        = (state == S_CLEAR) || (state == S_FEED) || (state == S_DRAIN);
  assign done        = (state == S_DONE);

  // ---------------------------------------------------------------------------
  // Formal (formal/ctrl_fsm.sby)
  // ---------------------------------------------------------------------------
`ifdef FORMAL
  // Cycles since start was accepted (saturating). Used for P-FSM-3/4.
  logic [4:0] job_cyc;
  logic [3:0] feeds;
  always @(posedge clk or posedge rst)
    if (rst) begin
      job_cyc <= '0;
      feeds   <= '0;
    end else if ((state == S_IDLE || state == S_DONE) && start) begin
      job_cyc <= 5'd1;
      feeds   <= '0;
    end else begin
      if (busy && job_cyc != '1) job_cyc <= job_cyc + 1'b1;
      if (feed_valid)            feeds   <= feeds + 1'b1;
    end

  always @(*) if (!rst) begin
    // P-FSM-1: never busy and done together
    assert(!(busy && done));
    // P-FSM-2: always a legal state
    assert(state inside {S_IDLE, S_CLEAR, S_FEED, S_DRAIN, S_DONE});
    // Counter stays in range (also needed so k-induction can't start from junk)
    if (state == S_FEED)  assert(cnt <= CW'(FEED_CYCLES - 1));
    if (state == S_DRAIN) assert(cnt <= CW'(DRAIN_CYCLES - 1));
    if (state == S_IDLE || state == S_CLEAR || state == S_DONE) assert(cnt == '0);
    // P-FSM-3: a job finishes in exactly 1 + N + DRAIN cycles
    if (busy) assert(job_cyc <= 5'(1 + FEED_CYCLES + DRAIN_CYCLES));
    // P-FSM-4: feed_valid is high exactly N times per job
    if (busy) assert(feeds <= 4'(FEED_CYCLES));
    if (done && job_cyc != '0) assert(feeds == 4'(FEED_CYCLES));
  end

  // C-FSM-1: two jobs back to back (DONE, then start again)
  logic seen_done = 1'b0;
  always @(posedge clk) if (done) seen_done <= 1'b1;
  always @(posedge clk) cover(seen_done && done && start);
`endif

endmodule
