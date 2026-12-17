// ============================================================================
// bus_if.sv — The bus between the RISC-V core (master) and peripherals (slaves)
//
// IN ONE SENTENCE: a bundle of 6 wires with a simple "valid / ready"
// handshake, the same as PicoRV32's native memory interface.
//
//   master (CPU)                         slave (RAM, accelerator)
//     valid  ───────────────────────────►   "I have a request"
//     addr   ───────────────────────────►   byte address
//     wdata  ───────────────────────────►   data to write
//     wstrb  ───────────────────────────►   which bytes to write (0000 = READ)
//     ready  ◄───────────────────────────   "done, request finished"
//     rdata  ◄───────────────────────────   read data (valid when ready = 1)
//
// HANDSHAKE RULES (every module and the formal harness rely on these):
//   1. The master raises `valid` together with addr/wdata/wstrb and holds ALL
//      of them stable until it sees `ready`.
//   2. The slave raises `ready` for exactly ONE cycle to finish the request.
//      For a read, `rdata` is valid in that same cycle.
//   3. wstrb == 4'b0000 means READ. Anything else is a WRITE, and each set
//      bit enables one byte (bit 0 = wdata[7:0], ..., bit 3 = wdata[31:24]).
//   4. `ready` may be high in the SAME cycle `valid` first rises (zero wait
//      states). accel_top and sim_ram both do this.
//   5. A slave may stall (keep ready low) as long as it likes. The CDC bridge
//      stalls for several cycles. The formal harness checks a bounded wait.
//
//   One read with zero wait states:
//     clk    _/‾\_/‾\_/‾\_
//     valid  ___/‾‾‾\_____
//     ready  ___/‾‾‾\_____      the transfer happens on the edge where
//     rdata  ---< D >-----      valid && ready are both 1
//
// Modports: `master` = the side that asks, `slave` = the side that answers.
//
// Formal: an interface has no clock, so the rules above are checked as
// assume/assert in formal/accel_bus_fv.sv, not here.
// ============================================================================
interface bus_if;

  logic        valid;   // master has a request
  logic        ready;   // slave completes it
  logic [31:0] addr;
  logic [31:0] wdata;
  logic [3:0]  wstrb;   // 0000 = read, otherwise byte-enable write
  logic [31:0] rdata;

  // CPU side
  modport master (
    output valid, addr, wdata, wstrb,
    input  ready, rdata
  );

  // Peripheral side (accelerator, RAM, ...)
  modport slave (
    input  valid, addr, wdata, wstrb,
    output ready, rdata
  );

endinterface
