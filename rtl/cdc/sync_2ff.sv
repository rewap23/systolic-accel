// ============================================================================
// sync_2ff.sv — Flip-flop synchronizer (default 2 stages)
//
// IN ONE SENTENCE: brings a signal from another clock domain into this one
// safely, by passing it through 2 flip-flops in a row.
//
//   d (other clock) ──► [FF1] ──► [FF2] ──► q (clk_dst)
//                         ▲
//                         FF1 may go "metastable" (stuck halfway between 0
//                         and 1) if d changes right at the clock edge. It
//                         gets one whole clock period to settle before FF2
//                         samples it, so q is (almost) always a clean 0 or 1.
//
// Cost: q is 2 clk_dst cycles late. That's the price of safety.
//
// RULES:
//   * Only for SINGLE-BIT signals, or multi-bit buses where at most ONE bit
//     changes at a time (Gray-coded pointers in async_fifo). If several bits
//     change, each settles on its own and q can be a value that never existed.
//   * d must stay stable long enough for clk_dst to see it. A 1-cycle pulse
//     from a faster clock can be missed completely.
//   * d must come straight from a flip-flop (no logic in between), or a
//     glitch could get captured.
//
// Reset: active-high, from this domain's reset_sync. All stages reset to 0.
// ============================================================================
module sync_2ff #(
  parameter int WIDTH  = 1,
  parameter int STAGES = 2      // 2 is standard; 3 for very fast clocks
)(
  input  logic             clk_dst,
  input  logic             rst_dst,
  input  logic [WIDTH-1:0] d,
  output logic [WIDTH-1:0] q
);

  // ASYNC_REG tells FPGA tools: these are synchronizer flops, keep them
  // together and don't optimise them away.
  (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] stage [STAGES];

  always_ff @(posedge clk_dst or posedge rst_dst) begin
    if (rst_dst) begin
      for (int i = 0; i < STAGES; i++) stage[i] <= '0;
    end else begin
      stage[0] <= d;
      for (int i = 1; i < STAGES; i++) stage[i] <= stage[i-1];
    end
  end

  assign q = stage[STAGES-1];

endmodule
