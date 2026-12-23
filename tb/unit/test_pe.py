"""Unit test: pe.sv (one multiply-accumulate cell).

Reference model: acc += a*b on every valid cycle, acc = 0 on clear.
"""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

from sim_util import run


async def reset(dut):
    dut.rst.value = 1
    dut.clear.value = 0
    dut.valid_in.value = 0
    dut.a_in.value = 0
    dut.b_in.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst.value = 0
    await RisingEdge(dut.clk)


@cocotb.test()
async def pe_reset_clears_acc(dut):
    """Provided example: after reset the accumulator reads 0."""
    Clock(dut.clk, 10, unit="ns").start()
    await reset(dut)
    assert dut.acc_out.value.to_signed() == 0, "acc not 0 after reset"


@cocotb.test()
async def pe_random_mac(dut):
    """Feed random signed operand pairs and compare to a Python accumulator."""
    Clock(dut.clk, 10, unit="ns").start()
    await reset(dut)
    expected = 0
    for _ in range(4):  # N=4 products per dot product — the real use case
        a, b = random.randint(-128, 127), random.randint(-128, 127)
        # TODO: drive a_in/b_in/valid_in, wait a clock edge, update `expected`.
        #       Watch the latency: on WHICH edge does acc_out reflect this pair?
        #       Hint: cocotb sees values right after the edge — add
        #       `await ReadOnly()` (cocotb.triggers) before sampling if needed.
        _ = (a, b)
    # TODO: assert dut.acc_out.value.to_signed() == expected


# TODO: pe_clear          — accumulate, pulse clear, check acc == 0
# TODO: pe_forwarding     — a_out/b_out/valid_out are last cycle's inputs
# TODO: pe_clear_and_valid — both high on the same cycle: does the result
#                            match the priority you documented in pe.sv?
# TODO: pe_extremes       — -128 * -128 four times: does ACC_W hold 65536?


def test_pe():
    run("pe", ["rtl/pe.sv"], "test_pe")
