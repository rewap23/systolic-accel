// Accelerator RTL, compile order (package first, interface second).
// Paths are relative to the repo root (the Makefile runs from there).
rtl/systolic_pkg.sv
rtl/bus_if.sv
rtl/pe.sv
rtl/buffers.sv
rtl/systolic_array.sv
rtl/ctrl_fsm.sv
rtl/accel_top.sv
rtl/cdc/sync_2ff.sv
rtl/cdc/reset_sync.sv
rtl/cdc/async_fifo.sv
rtl/cdc/bus_cdc_bridge.sv
rtl/accel_subsys.sv
