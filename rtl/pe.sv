// ============================================================================
// pe.sv — Processing Element: ONE multiply-accumulate (MAC) cell
//
// IN ONE SENTENCE: every clock, if the inputs are valid, add a*b to a running
// total, and pass a and b on to the neighbours.
//
//              b_in
//               |
//               v
//   a_in --> [  PE  ] --> a_out      a goes RIGHT (to the next column)
//               |                    b goes DOWN  (to the next row)
//               v
//              b_out
//
// What's inside (all flip-flops, all updated on the rising clock edge):
//   acc       : the running total (ACC_W = 18 bits, signed)
//   a_out     : copy of a_in from last cycle  ┐ these make operands "march"
//   b_out     : copy of b_in from last cycle  │ one PE per clock, which is
//   valid_out : copy of valid_in              ┘ the whole idea of a systolic array
//
// Decisions:
//   * Reset: active-high, asynchronous (`posedge rst`). Project-wide rule.
//   * Signed math: operands are int8. $signed() makes -1 * -1 = +1.
//     Without it Verilog treats them as 255 * 255 = 65025. Wrong!
//   * clear AND valid_in in the same cycle -> acc = a*b ("clear, then add").
//     So a new job can start on the same cycle the old total is thrown away.
//   * Operands are forwarded EVERY cycle, even when valid_in = 0. That's
//     cheaper (no enable mux) and harmless: valid_out tells the next PE to
//     ignore them.
// ============================================================================
module pe
  import systolic_pkg::*;
(
  input  logic              clk,
  input  logic              rst,        // active-high, async assert

  input  logic              clear,      // zero the accumulator
  input  logic              valid_in,   // a_in/b_in are real data this cycle
  output logic              valid_out,

  input  logic [DATA_W-1:0] a_in,
  input  logic [DATA_W-1:0] b_in,
  output logic [DATA_W-1:0] a_out,
  output logic [DATA_W-1:0] b_out,

  output logic [ACC_W-1:0]  acc_out
);

  acc_t acc;

  // 8b x 8b signed = 16b signed product. Sign-extend it to ACC_W before adding
  // (assigning a signed value to a wider signed variable copies the sign bit).
  logic signed [2*DATA_W-1:0] product;
  acc_t                       product_ext;

  assign product     = $signed(a_in) * $signed(b_in);
  assign product_ext = acc_t'(product);

  // ---- Accumulator ----
  always_ff @(posedge clk or posedge rst) begin
    if (rst)            acc <= '0;
    else if (clear)     acc <= valid_in ? product_ext : '0;   // clear, then add
    else if (valid_in)  acc <= acc + product_ext;
  end

  // ---- Forwarding registers (one cycle delay to the neighbours) ----
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      a_out     <= '0;
      b_out     <= '0;
      valid_out <= 1'b0;
    end else begin
      a_out     <= a_in;
      b_out     <= b_in;
      valid_out <= valid_in;
    end
  end

  assign acc_out = acc;

  // ---------------------------------------------------------------------------
  // Formal properties (SymbiYosys: formal/pe.sby). They also run in any
  // simulation compiled with +define+FORMAL.
  // ---------------------------------------------------------------------------
`ifdef FORMAL
  logic past_valid = 1'b0;
  always @(posedge clk) past_valid <= 1'b1;

  always @(posedge clk) if (past_valid && !rst && !$past(rst)) begin
    // P-PE-2: clear without valid -> acc is 0
    if ($past(clear) && !$past(valid_in)) assert(acc == '0);
    // clear AND valid -> acc is just the new product ("clear, then add")
    if ($past(clear) && $past(valid_in))
      assert(acc == acc_t'($signed($past(a_in)) * $signed($past(b_in))));
    // P-PE-3: valid (no clear) -> acc = old acc + a*b
    if (!$past(clear) && $past(valid_in))
      assert(acc == $past(acc) + acc_t'($signed($past(a_in)) * $signed($past(b_in))));
    // P-PE-4: forwarding is exactly one cycle
    assert(a_out     == $past(a_in));
    assert(b_out     == $past(b_in));
    assert(valid_out == $past(valid_in));
  end

  // P-PE-1: acc is 0 on the first cycle after reset is released
  always @(posedge clk) if (past_valid && !rst && $past(rst)) assert(acc == '0);

  // C-PE-1: the extreme value is reachable (proves ACC_W isn't too small)
  always @(posedge clk) cover(acc == acc_t'(65536));
`endif

endmodule
