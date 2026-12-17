// ============================================================================
// async_fifo.sv — Dual-clock FIFO with Gray-coded pointers
//
// IN ONE SENTENCE: a small queue where one clock writes and a different
// clock reads, and neither side ever overflows, underflows or reads
// half-written data.
//
// Reference: C. Cummings, "Simulation and Synthesis Techniques for
// Asynchronous FIFO Design", SNUG 2002.
//
//         wclk domain                    |             rclk domain
//                                        |
//  wdata --> [ mem[DEPTH] ] -------------+-------------------------> rdata
//  winc  --> wbin -> wgray --------[sync_2ff]--> rq2_wgray --+
//                                        |                   +--> rempty
//  wfull <---+-- wq2_rgray <-------[sync_2ff]------ rgray <- rbin <-- rinc
//
// HOW IT WORKS, in 4 ideas:
//
//  1. Two pointers. The writer has a write pointer, the reader a read
//     pointer. Each is AW+1 bits: the low AW bits pick a memory slot, the
//     extra top bit flips every time the pointer wraps around.
//        pointers equal                 -> EMPTY (reader caught up)
//        equal except the top bit       -> FULL  (writer is one lap ahead)
//
//  2. Each side needs to see the OTHER side's pointer, which lives in the
//     other clock domain. A multi-bit binary count can change many bits at
//     once (0111 -> 1000), and a synchronizer could catch a mix of old and
//     new bits. So pointers cross in GRAY CODE, where only ONE bit changes
//     per step. A synchronizer then sees either the old or the new value,
//     never junk.  bin -> gray:  g = b ^ (b >> 1)
//
//  3. The pointer you see from the other side is always 2-3 cycles OLD.
//     That's safe, because it only makes you more careful:
//       writer sees an old read ptr  -> thinks the FIFO is fuller  -> waits
//       reader sees an old write ptr -> thinks the FIFO is emptier -> waits
//
//  4. The data itself (mem) is NOT synchronized. The reader only reads a
//     slot after the (synchronized, 2+ cycles late) write pointer says it
//     was written, so the data has been sitting still for 2+ cycles.
//
// FULL in Gray code: "equal except the top bit" in binary becomes "the top
// TWO bits inverted, the rest equal" in Gray (because of the b ^ (b >> 1)).
// Example, DEPTH=4 (AW=2): binary 000 vs 100 -> Gray 000 vs 110.
//
// rdata is "first-word fall-through": it already shows the head of the
// queue whenever rempty = 0. Asserting rinc moves to the next item.
//
// DEPTH must be a power of 2 and >= 4.
// ============================================================================
module async_fifo #(
  parameter int WIDTH = 32,
  parameter int DEPTH = 4
)(
  // ---- write side (wclk domain) ----
  input  logic             wclk,
  input  logic             wrst,      // active-high, from wclk's reset_sync
  input  logic             winc,      // push; IGNORED when wfull
  input  logic [WIDTH-1:0] wdata,
  output logic             wfull,

  // ---- read side (rclk domain) ----
  input  logic             rclk,
  input  logic             rrst,      // active-high, from rclk's reset_sync
  input  logic             rinc,      // pop; IGNORED when rempty
  output logic [WIDTH-1:0] rdata,
  output logic             rempty
);

  localparam int AW = $clog2(DEPTH);

  if (DEPTH < 4 || (1 << AW) != DEPTH) begin : g_bad_depth
    $error("async_fifo: DEPTH must be a power of 2 and >= 4");
  end

  // Binary pointers (local use) and Gray pointers (the ones that cross)
  logic [AW:0] wbin, wgray, wbin_next, wgray_next;
  logic [AW:0] rbin, rgray, rbin_next, rgray_next;

  // Gray pointers after synchronizing into the OTHER domain
  logic [AW:0] wq2_rgray;   // read ptr, as seen by the writer
  logic [AW:0] rq2_wgray;   // write ptr, as seen by the reader

  logic [WIDTH-1:0] mem [DEPTH];

  function automatic logic [AW:0] bin2gray(input logic [AW:0] b);
    return b ^ (b >> 1);
  endfunction

  // --------------------------------------------------------------------------
  // Memory: written in wclk, read combinationally by the read side
  // --------------------------------------------------------------------------
  always_ff @(posedge wclk) begin
    if (winc && !wfull) mem[wbin[AW-1:0]] <= wdata;
  end

  assign rdata = mem[rbin[AW-1:0]];

  // --------------------------------------------------------------------------
  // Write side (wclk)
  // --------------------------------------------------------------------------
  assign wbin_next  = wbin + (AW+1)'(winc && !wfull);
  assign wgray_next = bin2gray(wbin_next);

  always_ff @(posedge wclk or posedge wrst) begin
    if (wrst) begin
      wbin  <= '0;
      wgray <= '0;
      wfull <= 1'b0;
    end else begin
      wbin  <= wbin_next;
      wgray <= wgray_next;
      wfull <= (wgray_next == {~wq2_rgray[AW:AW-1], wq2_rgray[AW-2:0]});
    end
  end

  sync_2ff #(.WIDTH(AW+1)) u_sync_r2w (
    .clk_dst (wclk), .rst_dst (wrst), .d (rgray), .q (wq2_rgray)
  );

  // --------------------------------------------------------------------------
  // Read side (rclk)
  // --------------------------------------------------------------------------
  assign rbin_next  = rbin + (AW+1)'(rinc && !rempty);
  assign rgray_next = bin2gray(rbin_next);

  always_ff @(posedge rclk or posedge rrst) begin
    if (rrst) begin
      rbin   <= '0;
      rgray  <= '0;
      rempty <= 1'b1;
    end else begin
      rbin   <= rbin_next;
      rgray  <= rgray_next;
      rempty <= (rgray_next == rq2_wgray);
    end
  end

  sync_2ff #(.WIDTH(AW+1)) u_sync_w2r (
    .clk_dst (rclk), .rst_dst (rrst), .d (wgray), .q (rq2_wgray)
  );

  // --------------------------------------------------------------------------
  // Single-domain sanity checks. The two-clock properties (overflow,
  // underflow, data integrity) live in formal/async_fifo_fv.sv.
  // --------------------------------------------------------------------------
`ifdef FORMAL
  // P-FF-4: Gray pointers change by at most one bit per clock
  always @(posedge wclk) if (!wrst && !$past(wrst)) assert($countones(wgray ^ $past(wgray)) <= 1);
  always @(posedge rclk) if (!rrst && !$past(rrst)) assert($countones(rgray ^ $past(rgray)) <= 1);
  // Gray and binary pointers always agree
  always @(*) if (!wrst) assert(wgray == bin2gray(wbin));
  always @(*) if (!rrst) assert(rgray == bin2gray(rbin));
`endif

endmodule
