// ============================================================================
// reset_sync.sv — Reset synchronizer: asynchronous assert, synchronous release
//
// IN ONE SENTENCE: reset turns ON instantly, but turns OFF only on this
// domain's clock edge, so every flop in the domain leaves reset together.
//
//   rst_async_in ──┬─────────────┐   (async preset on every stage)
//                  ▼             ▼
//         1'b0 ──► [FF0] ──────► [FF1] ──► rst_sync_out
//                   ▲ clk         ▲ clk
//
//   chain = all 1s while reset is held.
//   When reset is released, a 0 enters FF0 and moves one stage per clock.
//   When the 0 reaches the last stage, rst_sync_out drops.
//
//   rst_async_in ‾‾‾‾‾‾‾‾\_______________________
//   clk          _/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_
//   chain[0]     ‾‾‾‾‾‾‾‾‾‾‾‾\____________        (first edge after release)
//   rst_sync_out ‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾\________        (second edge: STAGES = 2)
//
// WHY: if a raw reset is released right at a clock edge, some flops leave
// reset this cycle and others the next (a "recovery/removal" violation),
// and an FSM can wake up in a nonsense state. Releasing on the clock edge
// fixes that. FF0 may go metastable at release; FF1 gives it time to settle.
//
// You need ONE of these PER CLOCK DOMAIN, because the release has to line
// up with THAT domain's clock.
// ============================================================================
module reset_sync #(
  parameter int STAGES = 2
)(
  input  logic clk,
  input  logic rst_async_in,   // active-high, asynchronous, from the outside world
  output logic rst_sync_out    // active-high, use as `rst` for this clk's domain
);

  // Lint warns that `chain` is reset asynchronously AND shifted
  // synchronously. For a reset synchronizer that is exactly the point.
  /* verilator lint_off SYNCASYNCNET */
  (* ASYNC_REG = "TRUE" *) logic [STAGES-1:0] chain;
  /* verilator lint_on SYNCASYNCNET */

  always_ff @(posedge clk or posedge rst_async_in) begin
    if (rst_async_in) chain <= '1;                          // assert: instantly
    else              chain <= {chain[STAGES-2:0], 1'b0};   // release: shift a 0 in
  end

  assign rst_sync_out = chain[STAGES-1];

endmodule
