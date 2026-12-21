// ============================================================================
// systolic_array.sv — N x N grid of PEs
//
// IN ONE SENTENCE: 16 PEs wired so A values flow right, B values flow down,
// and PE(i,j) ends up holding C[i][j] = sum over k of A[i][k] * B[k][j].
//
//            b_col[0] b_col[1] b_col[2] b_col[3]
//               |        |        |        |
//   a_row[0] -> PE00 --> PE01 --> PE02 --> PE03 --> (unused)
//               |        |        |        |
//   a_row[1] -> PE10 --> PE11 --> PE12 --> PE13 --> (unused)
//               |        |        |        |
//   a_row[2] -> PE20 --> PE21 --> PE22 --> PE23 --> (unused)
//               |        |        |        |
//   a_row[3] -> PE30 --> PE31 --> PE32 --> PE33 --> (unused)
//               |                           |
//            (unused)                    (unused)
//
// Inputs must ALREADY be skewed (skew_buffer does that).
//
// Wiring trick: one extra column / row of wires.
//   a_link[r][c]   = the A value going INTO PE(r,c) from the left.
//                    a_link[r][0] is the left edge = a_row[r].
//                    a_link[r][c+1] is PE(r,c)'s a_out.
//   b_link[r][c]   = the B value going INTO PE(r,c) from above.
//                    b_link[0][c] is the top edge = b_col[c].
// So the edge PEs and the inside PEs use the exact same code.
//
// Valid: each PE has one valid_in but receives two operands. We use the
// A-side valid, flowing right with the A data. That is safe because the
// skew lines up the A and B wavefronts exactly: at every PE, A-valid and
// B-valid are high on the same cycles. So b_valid carries no extra
// information and is left unused.
// ============================================================================
module systolic_array
  import systolic_pkg::*;
(
  input  logic                          clk,
  input  logic                          rst,
  input  logic                          clear,

  // Left edge: one A operand per row
  input  logic [N-1:0][DATA_W-1:0]      a_row,
  input  logic [N-1:0]                  a_valid,

  // Top edge: one B operand per column
  input  logic [N-1:0][DATA_W-1:0]      b_col,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [N-1:0]                  b_valid,   // unused: see header ("Valid")
  /* verilator lint_on UNUSEDSIGNAL */

  // Results: every PE's accumulator
  output logic [N-1:0][N-1:0][ACC_W-1:0] c_out
);

  // The last column of a_link/v_link and the last row of b_link are PE
  // outputs that leave the array and go nowhere. That's expected.
  /* verilator lint_off UNUSEDSIGNAL */
  logic [DATA_W-1:0] a_link [N][N+1];   // horizontal
  logic              v_link [N][N+1];   // valid, travels with A
  logic [DATA_W-1:0] b_link [N+1][N];   // vertical
  /* verilator lint_on UNUSEDSIGNAL */

  // Edges
  for (genvar r = 0; r < N; r++) begin : g_left
    assign a_link[r][0] = a_row[r];
    assign v_link[r][0] = a_valid[r];
  end
  for (genvar c = 0; c < N; c++) begin : g_top
    assign b_link[0][c] = b_col[c];
  end

  // The grid
  for (genvar r = 0; r < N; r++) begin : g_row
    for (genvar c = 0; c < N; c++) begin : g_col
      pe u_pe (
        .clk       (clk),
        .rst       (rst),
        .clear     (clear),
        .valid_in  (v_link[r][c]),
        .valid_out (v_link[r][c+1]),
        .a_in      (a_link[r][c]),
        .a_out     (a_link[r][c+1]),
        .b_in      (b_link[r][c]),
        .b_out     (b_link[r+1][c]),
        .acc_out   (c_out[r][c])
      );
    end
  end

endmodule
