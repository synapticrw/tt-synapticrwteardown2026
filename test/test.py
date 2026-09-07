import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

# ui_in bits, see project.v
SPIKE_IN = 1 << 0
def WEIGHT(w):    return (w & 0xF) << 1
def LEAK(sel):    return (sel & 0x3) << 5
THRESH_LO = 1 << 7          # threshold 64 instead of 128

SEG = [0x3F,0x06,0x5B,0x4F,0x66,0x6D,0x7D,0x07,0x7F,0x6F,0x77,0x7C,0x39,0x5E,0x79,0x71]


async def reset(dut):
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def pulse(dut, cfg):
    # one input spike. takes ~3 clocks to land because of the sync flops
    dut.ui_in.value = cfg | SPIKE_IN
    await ClockCycles(dut.clk, 3)
    dut.ui_in.value = cfg
    await ClockCycles(dut.clk, 3)


def vmem(dut):
    return int(dut.uio_out.value)


@cocotb.test()
async def test_reset_and_outputs(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="us").start())
    await reset(dut)
    assert int(dut.uio_oe.value) == 0xFF, "uio should be all outputs"
    assert vmem(dut) == 0
    assert int(dut.uo_out.value) == SEG[0], "7-seg should show 0 after reset"


@cocotb.test()
async def test_integrate(dut):
    # leak off, each spike should add exactly weight
    cocotb.start_soon(Clock(dut.clk, 10, units="us").start())
    await reset(dut)
    cfg = WEIGHT(10) | LEAK(0)
    dut.ui_in.value = cfg
    for i in range(1, 4):
        await pulse(dut, cfg)
        assert vmem(dut) == 10 * i, f"after {i} spikes expected {10*i}, got {vmem(dut)}"
    # 7-seg shows top nibble: 30 = 0x1E -> '1'
    assert int(dut.uo_out.value) & 0x7F == SEG[1]
    assert int(dut.uo_out.value) >> 7 == 0, "no spike yet"


@cocotb.test()
async def test_leak(dut):
    # leak on, no input, should drain to 0
    cocotb.start_soon(Clock(dut.clk, 10, units="us").start())
    await reset(dut)
    dut.ui_in.value = WEIGHT(15) | LEAK(0)
    await pulse(dut, WEIGHT(15) | LEAK(0))
    await pulse(dut, WEIGHT(15) | LEAK(0))
    v0 = vmem(dut)
    assert v0 == 30
    dut.ui_in.value = WEIGHT(15) | LEAK(2)   # leak 2 per tick
    await ClockCycles(dut.clk, 5)
    v1 = vmem(dut)
    assert 0 < v1 < v0, f"expected decay, {v0} -> {v1}"
    await ClockCycles(dut.clk, 20)
    assert vmem(dut) == 0, "should have fully decayed"


@cocotb.test()
async def test_fire_and_refractory(dut):
    # cross threshold -> spike, v resets, input ignored for a bit
    cocotb.start_soon(Clock(dut.clk, 10, units="us").start())
    await reset(dut)
    cfg = WEIGHT(15) | LEAK(0) | THRESH_LO   # threshold 64 -> 5 spikes of 15
    dut.ui_in.value = cfg
    fired = False
    for _ in range(4):
        await pulse(dut, cfg)
        assert int(dut.uo_out.value) >> 7 == 0, "fired too early"
    assert vmem(dut) == 60
    # 5th spike crosses 64
    dut.ui_in.value = cfg | SPIKE_IN
    for _ in range(6):
        await ClockCycles(dut.clk, 1)
        if int(dut.uo_out.value) >> 7:
            fired = True
            break
    assert fired, "neuron never fired"
    assert vmem(dut) == 0, "membrane should reset on fire"
    dut.ui_in.value = cfg
    # spike output held through the refractory window
    await ClockCycles(dut.clk, 2)
    assert int(dut.uo_out.value) >> 7 == 1, "spike should be held during refractory"
    await ClockCycles(dut.clk, 6)
    assert int(dut.uo_out.value) >> 7 == 0, "spike should clear after refractory"
    assert vmem(dut) == 0
