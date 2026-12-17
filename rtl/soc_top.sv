// ============================================================================
// soc_top.sv — The whole chip: RISC-V core + RAM + accelerator on one bus
//
// IN ONE SENTENCE: the CPU runs the C program from RAM, and an address
// decoder sends each memory access to RAM, the accelerator, or the
// simulation console, depending on the address.
//
//                                         addr[31:28]
//   [ PicoRV32 ] ──cpu_bus──► [ decoder ] ──0x0──► [ sim_ram ]       (program + data)
//     clk_core                            ──0x1──► [ accel_subsys ]  (own clock: clk_acc)
//                                         ──0x2──► [ sim regs ]      (print char / end sim)
//                                         ──else─► answers 0         (so the CPU never hangs)
//
// MEMORY MAP
//   0x0000_0000  RAM, 64 KiB (program starts at 0)
//   0x1000_0000  accelerator (ACCEL_BASE, register map in systolic_pkg)
//   0x2000_0000  +0x0 SIM_CONSOLE: write a char  -> printed in the simulator
//                +0x4 SIM_TOHOST : write a value -> sim_done pulse, sim_code = value
//
// The decoder in 3 rules:
//   1. Only the selected slave sees valid = 1.
//   2. ready and rdata come back from the selected slave.
//   3. Unmapped addresses get ready = 1 and rdata = 0, so a wild pointer
//      can't freeze the CPU forever.
//
// Clocks/resets: the CPU, RAM and decoder run on clk_core with their own
// reset_sync. accel_subsys has its own two reset_syncs and the CDC bridge.
// PicoRV32's reset is ACTIVE-LOW (resetn), so it gets !rst_core.
// ============================================================================
module soc_top
  import systolic_pkg::*;
(
  input  logic        clk_core,
  input  logic        clk_acc,
  input  logic        rst,          // raw, active-high, asynchronous
  output logic        sim_done,     // 1-cycle pulse: CPU wrote SIM_TOHOST
  output logic [31:0] sim_code      // value written; 0 = PASS
);

  // --------------------------------------------------------------------------
  // Core-domain reset
  // --------------------------------------------------------------------------
  logic rst_core;
  reset_sync u_rst_core (.clk(clk_core), .rst_async_in(rst), .rst_sync_out(rst_core));

  // --------------------------------------------------------------------------
  // Bus instances
  // --------------------------------------------------------------------------
  bus_if cpu_bus ();   // core    -> decoder
  bus_if ram_bus ();   // decoder -> RAM
  bus_if acc_bus ();   // decoder -> accelerator

  // --------------------------------------------------------------------------
  // RISC-V core (PicoRV32, native memory interface == bus_if)
  // --------------------------------------------------------------------------
  logic trap;

  /* verilator lint_off PINCONNECTEMPTY */
  picorv32 #(
    .ENABLE_MUL     (1),             // C's `*` becomes a `mul` instruction
    .PROGADDR_RESET (32'h0000_0000),
    .STACKADDR      (32'h0001_0000)  // top of RAM (start.S sets sp anyway)
  ) u_cpu (
    .clk          (clk_core),
    .resetn       (!rst_core),
    .trap         (trap),

    .mem_valid    (cpu_bus.valid),
    .mem_instr    (),
    .mem_ready    (cpu_bus.ready),
    .mem_addr     (cpu_bus.addr),
    .mem_wdata    (cpu_bus.wdata),
    .mem_wstrb    (cpu_bus.wstrb),
    .mem_rdata    (cpu_bus.rdata),

    // Unused features: look-ahead interface, co-processor, IRQs, trace
    .mem_la_read  (), .mem_la_write (), .mem_la_addr (), .mem_la_wdata (), .mem_la_wstrb (),
    .pcpi_valid   (), .pcpi_insn (), .pcpi_rs1 (), .pcpi_rs2 (),
    .pcpi_wr      (1'b0), .pcpi_rd (32'h0), .pcpi_wait (1'b0), .pcpi_ready (1'b0),
    .irq          (32'h0), .eoi (),
    .trace_valid  (), .trace_data ()
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // --------------------------------------------------------------------------
  // Address decoder
  // --------------------------------------------------------------------------
  logic [3:0] region;
  logic       sel_ram, sel_acc, sel_sim, sel_none;

  assign region   = cpu_bus.addr[31:28];
  assign sel_ram  = (region == 4'h0);
  assign sel_acc  = (region == ACCEL_BASE[31:28]);
  assign sel_sim  = (region == 4'h2);
  assign sel_none = !(sel_ram || sel_acc || sel_sim);

  // Request: everyone sees addr/wdata/wstrb, only the selected slave sees valid
  assign ram_bus.valid = cpu_bus.valid && sel_ram;
  assign ram_bus.addr  = cpu_bus.addr;
  assign ram_bus.wdata = cpu_bus.wdata;
  assign ram_bus.wstrb = cpu_bus.wstrb;

  assign acc_bus.valid = cpu_bus.valid && sel_acc;
  assign acc_bus.addr  = cpu_bus.addr;
  assign acc_bus.wdata = cpu_bus.wdata;
  assign acc_bus.wstrb = cpu_bus.wstrb;

  // Simulation registers and unmapped space answer immediately
  logic sim_ready;
  assign sim_ready = cpu_bus.valid && (sel_sim || sel_none);

  // Response mux
  always_comb begin
    if (sel_ram) begin
      cpu_bus.ready = ram_bus.ready;
      cpu_bus.rdata = ram_bus.rdata;
    end else if (sel_acc) begin
      cpu_bus.ready = acc_bus.ready;
      cpu_bus.rdata = acc_bus.rdata;
    end else begin
      cpu_bus.ready = sim_ready;
      cpu_bus.rdata = '0;
    end
  end

  // --------------------------------------------------------------------------
  // RAM (program + data)
  // --------------------------------------------------------------------------
  sim_ram u_ram (.clk(clk_core), .rst(rst_core), .bus(ram_bus.slave));

  // --------------------------------------------------------------------------
  // Accelerator (in its own clock domain)
  // --------------------------------------------------------------------------
  accel_subsys u_accel (
    .clk_core  (clk_core),
    .clk_acc   (clk_acc),
    .rst_async (rst),
    .bus       (acc_bus.slave)
  );

  // --------------------------------------------------------------------------
  // Simulation registers: console and "tohost" (end of test)
  // --------------------------------------------------------------------------
  logic sim_wr;
  assign sim_wr = cpu_bus.valid && sel_sim && (|cpu_bus.wstrb);

  always_ff @(posedge clk_core or posedge rst_core) begin
    if (rst_core) begin
      sim_done <= 1'b0;
      sim_code <= '0;
    end else begin
      sim_done <= 1'b0;
      if (sim_wr && cpu_bus.addr[3:0] == 4'h4) begin
        sim_done <= 1'b1;
        sim_code <= cpu_bus.wdata;
      end else if (trap) begin
        // CPU hit an illegal instruction / misaligned access: end the sim
        // now with a non-zero code instead of waiting for the watchdog.
        sim_done <= 1'b1;
        sim_code <= 32'hDEAD_0001;
      end
    end
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk_core) begin
    if (sim_wr && cpu_bus.addr[3:0] == 4'h0) $write("%c", cpu_bus.wdata[7:0]);
    if (trap && !rst_core) $display("[soc_top] CPU TRAP");
  end
`endif

endmodule
