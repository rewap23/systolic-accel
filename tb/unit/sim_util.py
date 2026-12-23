"""Shared helpers for the cocotb unit tests (Phase 1).

Each test_*.py file has:
  * cocotb tests (async functions decorated with @cocotb.test()) — they run
    INSIDE the simulator and poke the DUT.  NOTE: don't start their names with
    "test_", or pytest will try to run them as normal Python tests.
  * one plain `test_<block>()` function — pytest runs it; it compiles the RTL
    with Verilator and launches the cocotb tests above.

Run:  make unit            (all blocks)
      make unit BLOCK=pe   (just one file: tb/unit/test_pe.py)
Waves land in build/unit/<top>/ — open the .fst with gtkwave or surfer.
"""

import os
from pathlib import Path

from cocotb_tools.runner import get_runner

REPO = Path(__file__).resolve().parents[2]
PKG = REPO / "rtl" / "systolic_pkg.sv"

# Must match systolic_pkg.sv
N = 4
DATA_W = 8


def run(top: str, sources: list[str], test_module: str, parameters: dict | None = None):
    """Compile `sources` (repo-relative) with Verilator and run `test_module`."""
    sim = os.getenv("SIM", "verilator")
    build_dir = REPO / "build" / "unit" / top
    runner = get_runner(sim)
    runner.build(
        sources=[PKG] + [REPO / s for s in sources],
        hdl_toplevel=top,
        build_dir=build_dir,
        parameters=parameters or {},
        build_args=["-Wno-fatal", "-Wno-lint", "-Wno-style"],
        timescale=("1ns", "1ps"),
        waves=True,
        always=True,
    )
    runner.test(
        hdl_toplevel=top,
        test_module=test_module,
        build_dir=build_dir,
        test_dir=build_dir,
        waves=True,
    )


def pack(values, width):
    """Pack a list of signed ints into one integer for a packed-array port.

    Element 0 goes in the LEAST significant bits, matching
    `logic [N-1:0][DATA_W-1:0] x;` where x[0] is bits [DATA_W-1:0].
    """
    mask = (1 << width) - 1
    out = 0
    for i, v in enumerate(values):
        out |= (v & mask) << (i * width)
    return out


def unpack_signed(value: int, count: int, width: int):
    """Inverse of pack(): split an integer into `count` signed fields."""
    out = []
    for i in range(count):
        f = (value >> (i * width)) & ((1 << width) - 1)
        if f >> (width - 1):
            f -= 1 << width
        out.append(f)
    return out
