"""Unit test: systolic_array + skew_buffer, checked against numpy.

This test plays the part of the controller: it feeds k-slices
(column k of A on the left edge, row k of B on the top edge) through two
skew buffers and then reads every PE's accumulator.
"""

import numpy as np

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

from sim_util import N, run


@cocotb.test()
async def array_random_matmul(dut):
    Clock(dut.clk, 10, unit="ns").start()
    rng = np.random.default_rng()
    A = rng.integers(-128, 128, size=(N, N))
    B = rng.integers(-128, 128, size=(N, N))
    C_ref = A @ B

    # TODO: reset, pulse clear.
    # TODO: for k in range(N): drive column k of A and row k of B (un-skewed)
    #       into the wrapper's skew buffers with valid=1; then valid=0.
    # TODO: wait the drain time you derived for ctrl_fsm (in terms of N).
    # TODO: read c_out, unpack to an NxN array, compare with C_ref.
    #       On mismatch, print both matrices — a pattern (e.g. a whole wrong
    #       column) usually points straight at the bug.
    await ClockCycles(dut.clk, 1)
    _ = C_ref


def test_systolic_array():
    # TODO: the array expects PRE-SKEWED inputs. Either drive the skew from
    #       Python, or write a tiny wrapper (tb/unit/array_wrap.sv) that
    #       instantiates two skew_buffers + systolic_array, and test that.
    run("systolic_array", ["rtl/pe.sv", "rtl/buffers.sv", "rtl/systolic_array.sv"],
        "test_systolic_array")
