"""Unit test: skew_buffer (buffers.sv).

Property: dout[i] at cycle t == din[i] at cycle t - i   (lane i delayed i cycles)
"""

import random
from collections import deque

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

from sim_util import DATA_W, N, pack, run


@cocotb.test()
async def skew_staircase(dut):
    Clock(dut.clk, 10, unit="ns").start()
    dut.rst.value = 1
    dut.en.value = 1
    dut.din.value = 0
    dut.din_valid.value = 0
    await ClockCycles(dut.clk, 3)
    dut.rst.value = 0

    history = deque(maxlen=N + 1)  # what was driven on each past cycle
    for _ in range(20):
        vec = [random.randint(-128, 127) for _ in range(N)]
        dut.din.value = pack(vec, DATA_W)
        dut.din_valid.value = 1
        history.appendleft(vec)
        await RisingEdge(dut.clk)
        # TODO: for each lane i with len(history) > i, compare the DUT's
        #       dout lane i with history[i][i] (adjust by 1 if your lane 0 is
        #       registered instead of combinational — see the TODO in RTL).
        #       Use unpack_signed(dut.dout.value.to_unsigned(), N, DATA_W).


# TODO: skew_valid — dout_valid[i] follows the same staircase as the data.


def test_skew_buffer():
    run("skew_buffer", ["rtl/buffers.sv"], "test_skew_buffer")
