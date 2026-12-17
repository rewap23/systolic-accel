// ============================================================================
// bus_cdc_bridge.sv — Carries bus requests from the core clock to the
//                     accelerator clock, and carries the answer back.
//
// IN ONE SENTENCE: the core's request goes into one async FIFO, the
// accelerator side pops it and runs it, and the answer comes back through
// a second async FIFO.
//
//   clk_core domain                     |               clk_acc domain
//                                       |
//   core bus ──s──► [core FSM] ──push──► req FIFO ──pop──► [acc FSM] ──m──► accel_top
//   (slave port)         ▲              | {addr,wdata,wstrb}      │  (master port)
//                        │              |                         │
//                        └──pop─── resp FIFO ◄──push──────────────┘
//                                       |      {rdata}
//
// One request in flight at a time. (The core waits for ready anyway.)
//
// Core side (clk_core), 2 states:
//   IDLE: core has a request (s.valid) -> push it into req FIFO -> WAIT
//   WAIT: answer arrives (!resp_empty) -> pop it, drive s.rdata, pulse
//         s.ready for one cycle -> IDLE
//   WAIT exists because the core holds s.valid high until ready. Without
//   it we would push the same request again every cycle.
//
// Acc side (clk_acc), 2 states:
//   IDLE: a request is waiting (!req_empty) -> pop it into a holding
//         register -> BUSY. (We must copy it: after the pop, the FIFO
//         output shows the next slot, not our request.)
//   BUSY: drive m.valid/addr/wdata/wstrb from the holding register. When
//         m.ready, push m.rdata into resp FIFO -> IDLE.
//
// Why the FIFOs can never be full: only one request is ever in flight, so
// each FIFO holds at most 1 entry (DEPTH = 4). We still check !full to be safe.
//
// The ONLY signals that cross between the two domains are inside the two
// async FIFOs. Every always_ff below uses exactly one clock.
// ============================================================================
module bus_cdc_bridge (
  // ---- core side ----
  input  logic clk_core,
  input  logic rst_core,
  bus_if.slave s,

  // ---- accelerator side ----
  input  logic clk_acc,
  input  logic rst_acc,
  bus_if.master m
);

  localparam int REQ_W = 32 + 32 + 4;   // addr + wdata + wstrb

  // --------------------------------------------------------------------------
  // Request FIFO: core -> acc
  // --------------------------------------------------------------------------
  logic             req_push, req_full;
  logic [REQ_W-1:0] req_wdata;
  logic             req_pop, req_empty;
  logic [REQ_W-1:0] req_rdata;

  async_fifo #(.WIDTH(REQ_W), .DEPTH(4)) u_req_fifo (
    .wclk (clk_core), .wrst (rst_core), .winc (req_push), .wdata (req_wdata), .wfull (req_full),
    .rclk (clk_acc),  .rrst (rst_acc),  .rinc (req_pop),  .rdata (req_rdata), .rempty(req_empty)
  );

  // --------------------------------------------------------------------------
  // Response FIFO: acc -> core
  // --------------------------------------------------------------------------
  logic        resp_push, resp_full;
  logic [31:0] resp_wdata;
  logic        resp_pop, resp_empty;
  logic [31:0] resp_rdata;

  async_fifo #(.WIDTH(32), .DEPTH(4)) u_resp_fifo (
    .wclk (clk_acc),  .wrst (rst_acc),  .winc (resp_push), .wdata (resp_wdata), .wfull (resp_full),
    .rclk (clk_core), .rrst (rst_core), .rinc (resp_pop),  .rdata (resp_rdata), .rempty(resp_empty)
  );

  // --------------------------------------------------------------------------
  // Core-side FSM (clk_core / rst_core)
  // --------------------------------------------------------------------------
  typedef enum logic {C_IDLE, C_WAIT} core_state_t;
  core_state_t cst;

  assign req_wdata = {s.addr, s.wdata, s.wstrb};
  assign req_push  = (cst == C_IDLE) && s.valid && !req_full;
  assign resp_pop  = (cst == C_WAIT) && !resp_empty;
  assign s.ready   = resp_pop;          // one-cycle pulse
  assign s.rdata   = resp_rdata;

  always_ff @(posedge clk_core or posedge rst_core) begin
    if (rst_core)      cst <= C_IDLE;
    else if (req_push) cst <= C_WAIT;
    else if (resp_pop) cst <= C_IDLE;
  end

  // --------------------------------------------------------------------------
  // Acc-side FSM (clk_acc / rst_acc)
  // --------------------------------------------------------------------------
  typedef enum logic {A_IDLE, A_BUSY} acc_state_t;
  acc_state_t ast;

  logic [31:0] h_addr, h_wdata;
  logic [3:0]  h_wstrb;

  assign req_pop    = (ast == A_IDLE) && !req_empty;
  assign m.valid    = (ast == A_BUSY);
  assign m.addr     = h_addr;
  assign m.wdata    = h_wdata;
  assign m.wstrb    = h_wstrb;
  assign resp_push  = (ast == A_BUSY) && m.ready && !resp_full;
  assign resp_wdata = m.rdata;

  always_ff @(posedge clk_acc or posedge rst_acc) begin
    if (rst_acc) begin
      ast     <= A_IDLE;
      h_addr  <= '0;
      h_wdata <= '0;
      h_wstrb <= '0;
    end else if (req_pop) begin
      ast                        <= A_BUSY;
      {h_addr, h_wdata, h_wstrb} <= req_rdata;   // copy before the FIFO moves on
    end else if (resp_push) begin
      ast <= A_IDLE;
    end
  end

endmodule
