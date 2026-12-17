// ============================================================================
// sim_ram.sv — Simulation RAM holding the RISC-V program and its data
//
// IN ONE SENTENCE: 64 KiB of memory that answers every bus request in the
// same cycle, loaded with the compiled C program at time 0.
//
// Addressing: the bus uses BYTE addresses, the memory array stores 32-bit
// WORDS. Word index = addr / 4 = addr[ADDR_W+1:2]. Higher bits are ignored,
// so the 64 KiB repeats ("aliases") through the address range.
//
// Writes honour wstrb: only the bytes whose strobe bit is 1 change. That is
// how `sb` (store byte) and `sh` (store half) work.
//
// Loaded from MEMFILE (one 32-bit hex word per line, made by sw/Makefile).
// ============================================================================
module sim_ram #(
  parameter int    WORDS   = 16384,              // 64 KiB
  parameter string MEMFILE = "sw/build/firmware.hex"
)(
  input  logic clk,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic rst,                              // memory contents aren't reset
  /* verilator lint_on UNUSEDSIGNAL */
  bus_if.slave bus
);

  localparam int ADDR_W = $clog2(WORDS);

  logic [31:0] mem [WORDS];

  initial begin
    int fd;
    fd = $fopen(MEMFILE, "r");
    if (fd == 0) begin
      $display("[sim_ram] ERROR: cannot open %s. Run `make sw` first.", MEMFILE);
    end else begin
      $fclose(fd);
      $readmemh(MEMFILE, mem);
    end
  end

  logic [ADDR_W-1:0] word;
  assign word = bus.addr[ADDR_W+1:2];

  // Single-cycle: answer in the same cycle as the request.
  assign bus.ready = bus.valid;
  assign bus.rdata = mem[word];

  always_ff @(posedge clk) begin
    if (bus.valid) begin
      if (bus.wstrb[0]) mem[word][ 7: 0] <= bus.wdata[ 7: 0];
      if (bus.wstrb[1]) mem[word][15: 8] <= bus.wdata[15: 8];
      if (bus.wstrb[2]) mem[word][23:16] <= bus.wdata[23:16];
      if (bus.wstrb[3]) mem[word][31:24] <= bus.wdata[31:24];
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic unused;
  assign unused = ^{bus.addr[31:ADDR_W+2], bus.addr[1:0]};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule
