"""Check the external bandwidth limit's rate, sharing and AXI valid stability"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

BEAT = 128  # Tokens per 16-byte beat, rate is in tokens per cycle


async def start(dut, rate):
    """Clock and reset with the given rate"""
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset(dut, rate)


async def reset(dut, rate):
    """Reset with the given rate and idle inputs"""
    dut.rate.value = rate
    dut.read_valid.value = 0
    dut.write_valid.value = 0
    dut.read_fire.value = 0
    dut.write_fire.value = 0
    dut.resetn.value = 0
    await RisingEdge(dut.clk)
    await RisingEdge(dut.clk)
    dut.resetn.value = 1


async def step(dut, read=False, write=False, read_ready=True, write_ready=True):
    """Offer beats for one cycle, return (read, write) grants and handshakes"""
    await FallingEdge(dut.clk)
    dut.read_valid.value = read
    dut.write_valid.value = write
    await Timer(1, unit="ns")
    grants = (bool(dut.read_grant.value), bool(dut.write_grant.value))
    read_fire = read and grants[0] and read_ready
    write_fire = write and grants[1] and write_ready
    dut.read_fire.value = read_fire
    dut.write_fire.value = write_fire
    await RisingEdge(dut.clk)
    return grants, (read_fire, write_fire)


async def stream(dut, cycles, read=True, write=False):
    """Offer beats every cycle, return the (reads, writes) that handshook"""
    reads = writes = 0
    for _ in range(cycles):
        _, (read_fire, write_fire) = await step(dut, read, write)
        reads += read_fire
        writes += write_fire
    return reads, writes


@cocotb.test()
async def unlimited_test(dut):
    await start(dut, 0)
    assert await stream(dut, 100, write=True) == (100, 100)


@cocotb.test()
async def rate_test(dut):
    cycles = 1000
    await start(dut, 0)
    for rate in (1, 16, 50, 64, 127, 128, 1000):
        await reset(dut, rate)
        reads, _ = await stream(dut, cycles)
        # The bucket starts with one beat
        expected = min(cycles, 1 + (cycles - 1) * rate // BEAT)
        assert abs(reads - expected) <= 1, (rate, reads, expected)


@cocotb.test()
async def shared_test(dut):
    await start(dut, 64)
    reads, writes = await stream(dut, 1000, write=True)
    assert reads + writes in (500, 501), (reads, writes)
    assert abs(reads - writes) <= 1, (reads, writes)


@cocotb.test()
async def idle_banks_no_burst_test(dut):
    await start(dut, 32)
    await stream(dut, 1000, read=False)
    # One beat waits in the bucket, the next needs four cycles of tokens
    fired = [(await step(dut, read=True))[1][0] for _ in range(5)]
    assert fired == [True, False, False, False, True], fired


@cocotb.test()
async def held_grant_test(dut):
    await start(dut, 32)
    # A stalled read keeps its grant and blocks writes until its handshake
    for _ in range(10):
        grants, _ = await step(dut, read=True, write=True, read_ready=False)
        assert grants == (True, False), grants
    _, fires = await step(dut, read=True, write=True)
    assert fires == (True, False), fires
