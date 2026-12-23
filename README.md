# Systolic Array Accelerator: a 4×4 matrix-multiply accelerator for a RISC-V core

![ci](https://github.com/rewap23/systolic-accel/actions/workflows/ci.yml/badge.svg)

A small matrix-multiply accelerator written in SystemVerilog. It sits
on the bus of a PicoRV32 RISC-V core, runs on its own clock, and is driven from a
C program. The central idea: **16 small multiply-add cells (PEs) are wired in a
4×4 grid, and the numbers flow through them one step per clock, so all 16 work at
the same time.** That is called a *systolic array*, the same idea used in Google's TPU. A *Systolic Array* is a memory array that is a grid of identical cells that pass directly from neighbor to neighbor. This project is small enough to simulate on a laptop, but it is not a complete or commercially realistic AI accelerator. It computes one thing:

```text
C = A × B        A, B: 4×4 signed int8      C: 4×4, 18-bit results

C[i][j] = A[i][0]·B[0][j] + A[i][1]·B[1][j] + A[i][2]·B[2][j] + A[i][3]·B[3][j]
```

**Status: in progress.** RTL is complete and simulates end to end. Verification is
being built out.

<!-- TODO: live visualizer link, like TinyGPU's -->

## Architecture

![SoC architecture](docs/1_project_architecture.png)

![4×4 systolic array](docs/2_systolic_array.png)

<!-- TODO: redraw 1_project_architecture.png to match the RTL:
     RV32IM (not RV32I); "sim console" (not UART); no CYCLES register yet;
     states IDLE→CLEAR→FEED→DRAIN→DONE; show clk_core / clk_acc and the CDC bridge. -->

## Execution & Quick Start


<!-- TODO: condensed output of `make unit`, `make formal`, `make regress` once complete -->

## How it works

1. The **CPU** (PicoRV32, running [`sw/main.c`](sw/main.c)) writes the 16 numbers of
   A and the 16 numbers of B into the accelerator's registers, over the bus.
2. The bus acts as a road between the CPU and everything else on the chip, it reads its program and data from RAM and hands matrices to the **accelerator**
3. The CPU writes `start` to the **CTRL** register.
4. The **controller** (FSM) clears all 16 accumulators.
5. For k = 0, 1, 2, 3, the controller reads **column k of A** and **row k of B** from the
   **matrix stores** and sends them into the **skew buffers**.
6. The skew buffers delay row *i* by *i* cycles and column *j* by *j* cycles (the "staircase").
7. Inside the **array**, A values move right and B values move down, one PE per clock. Every
   PE that receives a valid pair does `acc = acc + a·b`.
8. The controller waits for the last pair to reach the bottom-right PE (the **drain**), then
   sets `done`.
9. The CPU polls **STATUS** until `done = 1`, then reads the 16 results of C.

### What is a PE?

A **PE** (processing element) is one small worker. There are 16 of them in a 4×4 grid.
Each PE has:

- **An accumulator:** an 18-bit register holding its running total. PE(i,j) ends up holding C[i][j].
- **A multiplier and an adder:** computes `acc + a·b` with signed math.
- **Two forwarding registers:** pass `a` to the PE on the right and `b` to the PE below,
  one clock later.

The results stay inside the PEs (*output-stationary*); only A and B move. Each PE
reuses every number it receives by passing it on, so A and B are read from storage only once.

### Why the staircase (skew)?

PE(i,j) needs A[i][k] and B[k][j] **in the same cycle**. A[i][k] enters on the left and
has to walk *j* PEs right. B[k][j] enters on the top and has to walk *i* PEs down.

If row *i* starts *i* cycles late and column *j* starts *j* cycles late, both arrive at
PE(i,j) on cycle **k + i + j**. They always meet.

```text
cycle:   0    1    2    3    4    5    6
row 0:  a00  a01  a02  a03
row 1:       a10  a11  a12  a13
row 2:            a20  a21  a22  a23
row 3:                 a30  a31  a32  a33
```

Cost: 0 + 1 + 2 + 3 = 6 delay stages × 8 bits = **48 flip-flops** per skew buffer.

### What happens during one matrix multiply?

The controller is an FSM (finite state machine): a circuit that keeps track of
which step it is on and moves to the next step based on its inputs.

| State | Cycles | What happens |
|---|---:|---|
| IDLE | — | wait for `start` |
| CLEAR | 1 | zero all 16 accumulators |
| FEED | 4 (N) | send slice k = 0..3 of A and B into the skew buffers |
| DRAIN | 6 (2N−2) | wait for the last pair to reach PE(3,3) |
| DONE | — | results ready; `done` stays 1 until the next `start` |

**Why DRAIN = 6:** the last pair (k = 3) reaches PE(3,3) on cycle 3 + 3 + 3 = 9.
Feeding ended on cycle 3, so the controller waits cycles 4 to 9. From `start` to `done`
takes **11 accelerator cycles**. With DRAIN = 5, C[3][3] is missing exactly one product.

`done` is *sticky* (it stays 1) because software polls STATUS, and a one-cycle pulse
could be missed.

### Two clocks: crossing safely (CDC)

The CPU and the accelerator run on **different, unrelated clocks**. A signal from
another clock can change right at a clock edge, and a flip-flop can then get stuck
between 0 and 1 for a moment (**metastability**). All crossing logic lives in one
place, the bus bridge, so `accel_top` never knows there are two clocks.

```text
   clk_core domain                         clk_acc domain
   CPU ──bus──► [ core FSM ] ──► request FIFO ──► [ acc FSM ] ──► accel_top
                     ▲                                 │
                     └────────── response FIFO ◄───────┘
```

- **Async FIFO:** a queue written on one clock and read on the other. The pointers cross
  in **Gray code** (only 1 bit changes per step), so a synchronizer never sees a half-changed value.
- **2-flop synchronizer:** gives a possibly-metastable flip-flop one full clock to settle.
- **Reset synchronizer, one per clock:** reset turns on instantly, and turns off on that
  domain's own clock edge.

### Watching one multiply on the waveform

<!-- TODO: screenshot from `make uvm WAVES=1 && make waves` -> docs/matmul_waveform.png -->

| Signal | What it tells us |
|---|---|
| clk | The accelerator clock. Registers update on each rising edge. |
| state | What the controller is doing: IDLE, CLEAR, FEED, DRAIN, DONE. |
| k_idx | Which slice (column of A / row of B) is being fed, 0 to 3. |
| feed_valid | High for the 4 FEED cycles. |
| a_skew / a_skew_v | The staircase: lane *i* shows the same data *i* cycles later. |
| c_mat[3][3] | The bottom-right accumulator. It changes last, on cycle 9. |
| busy / done | What the CPU sees in STATUS. |

## Register map

The accelerator lives at `0x1000_0000`. All registers are 32 bits and word-aligned.
The map is defined in [`rtl/systolic_pkg.sv`](rtl/systolic_pkg.sv) and mirrored in
[`sw/accel.h`](sw/accel.h).

| Offset | Name | Access | Meaning |
|---:|---|:---:|---|
| `0x00` | CTRL | W | bit 0 = start one multiply |
| `0x04` | STATUS | R | bit 0 = busy, bit 1 = done |
| `0x40` | A[16] | W | A[row][col] at `0x40 + 4·(4·row + col)`, low 8 bits used |
| `0x80` | B[16] | W | same layout |
| `0xC0` | C[16] | R | C[row][col], sign-extended from 18 to 32 bits |

Writes to A or B while busy are ignored. Unmapped offsets read as 0.

### SoC memory map

| Address | What |
|---|---|
| `0x0000_0000` | RAM, 64 KiB (code + data, CPU starts here) |
| `0x1000_0000` | accelerator |
| `0x2000_0000` | simulation console: `+0x0` print a character, `+0x4` end the test (0 = PASS) |

## Firmware

| File | What it does |
|---|---|
| [`sw/start.S`](sw/start.S) | sets up the stack, zeroes `.bss`, calls `main`, reports the result |
| [`sw/main.c`](sw/main.c) | multiplies random matrices in software and on the accelerator, and compares |
| [`sw/accel.h`](sw/accel.h) | register addresses for C |

Using the accelerator from C:

```c
for (int i = 0; i < 4; i++)
    for (int j = 0; j < 4; j++) {
        ACCEL_A(i, j) = (uint32_t)(int32_t)A[i][j];   // keep the sign
        ACCEL_B(i, j) = (uint32_t)(int32_t)B[i][j];
    }
ACCEL_CTRL = CTRL_START;
while (!(ACCEL_STATUS & STATUS_DONE)) { }             // poll
for (int i = 0; i < 4; i++)
    for (int j = 0; j < 4; j++)
        C[i][j] = (int32_t)ACCEL_C(i, j);
```

<!-- TODO: cycle counts, hardware vs software (rdcycle), and the speedup -->

## Verification

| Testbench | What it checks | Status |
|---|---|---|
| [`tb/unit/test_pe.py`](tb/unit/test_pe.py) | random MAC, clear, forwarding, −128·−128 ×4 = 65536 | in progress |
| [`tb/unit/test_skew_buffer.py`](tb/unit/test_skew_buffer.py) | lane *i* is delayed exactly *i* cycles | in progress |
| [`tb/unit/test_systolic_array.py`](tb/unit/test_systolic_array.py) | random matrices vs numpy `A @ B` | in progress |
| [`formal/`](formal/) | SymbiYosys proofs: PE, skew buffer, FSM, bus protocol, async FIFO (all clock ratios) | in progress |
| [`tb/uvm/`](tb/uvm/) | UVM agent + scoreboard + coverage, same tests on one clock and on two | in progress |
| [`tb/soc/tb_soc.sv`](tb/soc/tb_soc.sv) | end to end: RISC-V C program vs accelerator | passes |

Formal properties, assumptions and results are tracked in
[docs/formal_test_plan.md](docs/formal_test_plan.md).

<!-- TODO: final numbers, e.g. "N properties proven", "M tests x S seeds", "coverage X%" -->

## Synthesis results

<!-- TODO: run yosys synth + stat per module and fill in the Cells column -->

| Module | Copies | Flip-flops each (by design) | Cells each | Notes |
|---|---:|---:|---:|---|
| pe | 16 | 35 | TBD | 18 accumulator + 8 + 8 + 1 forwarding |
| skew_buffer | 2 | 54 | TBD | 48 data + 6 valid |
| matrix_store | 2 | 128 | TBD | 16 × 8 bits |
| ctrl_fsm | 1 | 6 | TBD | 3 state + 3 counter |
| async_fifo | 2 | TBD | TBD | |
| **Total** | | | **TBD** | |

## Source files and components

| File | What it is | What it does |
|---|---|---|
| [`rtl/systolic_pkg.sv`](rtl/systolic_pkg.sv) | Package | Sizes (N, widths), types, register map and FSM states, shared by every file. |
| [`rtl/pe.sv`](rtl/pe.sv) | Processing Element | One multiply-add cell; forwards `a` right and `b` down. |
| [`rtl/buffers.sv`](rtl/buffers.sv) | Skew buffer + matrix store | Holds A and B; delays lane *i* by *i* cycles to form the staircase. |
| [`rtl/systolic_array.sv`](rtl/systolic_array.sv) | Systolic Array | Wires 16 PEs into a 4×4 grid. |
| [`rtl/ctrl_fsm.sv`](rtl/ctrl_fsm.sv) | Controller | Runs clear → feed → drain → done. |
| [`rtl/bus_if.sv`](rtl/bus_if.sv) | Bus interface | The valid/ready bus between the CPU and peripherals, and its rules. |
| [`rtl/accel_top.sv`](rtl/accel_top.sv) | Accelerator top | Register decode plus all the blocks above, as one bus slave. |
| [`rtl/cdc/sync_2ff.sv`](rtl/cdc/sync_2ff.sv) | Synchronizer | Brings a 1-bit (or Gray-coded) signal into another clock domain. |
| [`rtl/cdc/reset_sync.sv`](rtl/cdc/reset_sync.sv) | Reset synchronizer | Async assert, sync release, one per clock domain. |
| [`rtl/cdc/async_fifo.sv`](rtl/cdc/async_fifo.sv) | Async FIFO | Queue between two clocks with Gray-coded pointers. |
| [`rtl/cdc/bus_cdc_bridge.sv`](rtl/cdc/bus_cdc_bridge.sv) | Bus CDC bridge | Carries each bus request across clocks and the answer back. |
| [`rtl/accel_subsys.sv`](rtl/accel_subsys.sv) | Accelerator subsystem | Reset syncs + bridge + `accel_top`. |
| [`rtl/soc/sim_ram.sv`](rtl/soc/sim_ram.sv) | RAM | 64 KiB program/data memory, loaded from `firmware.hex`. |
| [`rtl/soc_top.sv`](rtl/soc_top.sv) | SoC top | CPU + RAM + accelerator + address decoder. |

For a beginner-friendly walk through every module, see
[docs/RTL_EXPLAINED.md](docs/RTL_EXPLAINED.md).

## Future additions
- [ ] Finish formal proofs, UVM regression and unit tests (see [ROADMAP](docs/ROADMAP.md))
- [ ] Cycle counter register + measured speedup vs software
- [ ] Sweep clock ratios in the CDC regression
- [ ] Parameterize N beyond 4 (8×8, 16×16)
- [ ] Tiling: multiply matrices larger than the array
- [ ] Utilizing OpenROAD to see physical layout
