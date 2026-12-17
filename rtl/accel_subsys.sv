// ============================================================================
// accel_subsys.sv — The accelerator in its OWN clock domain, as seen by the
//                   core: reset synchronizers + bus CDC bridge + accel_top.
//
//                       clk_core domain   │   clk_acc domain
//   rst_async ──► [reset_sync] rst_core   │   [reset_sync] rst_acc ◄── rst_async
//                                         │
//   bus (core) ──────► [ bus_cdc_bridge ] ═══► acc_bus ──► [ accel_top ]
//                                         │
//
// accel_top is the SAME single-clock design you verified in Phase 1-3: it has
// no idea there's a clock crossing. That's the point of putting all CDC in
// one bridge.
//
// This file is mostly wiring and is provided complete. The interesting logic
// lives in reset_sync, async_fifo and bus_cdc_bridge.
// ============================================================================
module accel_subsys (
  input  logic clk_core,
  input  logic clk_acc,
  input  logic rst_async,     // active-high raw reset (button / testbench / POR)
  bus_if.slave bus            // core-domain bus
);

  logic rst_core, rst_acc;

  // One reset synchronizer PER clock domain (RDC).
  reset_sync u_rst_core (.clk(clk_core), .rst_async_in(rst_async), .rst_sync_out(rst_core));
  reset_sync u_rst_acc  (.clk(clk_acc),  .rst_async_in(rst_async), .rst_sync_out(rst_acc));

  bus_if acc_bus ();

  bus_cdc_bridge u_bridge (
    .clk_core (clk_core), .rst_core (rst_core), .s (bus),
    .clk_acc  (clk_acc),  .rst_acc  (rst_acc),  .m (acc_bus.master)
  );

  accel_top u_accel (
    .clk (clk_acc),
    .rst (rst_acc),
    .bus (acc_bus.slave)
  );

endmodule
