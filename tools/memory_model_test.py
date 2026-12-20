"""Check profile conversion to shell delay and rate, and that every shipped profile loads"""

import pytest

from tools.host_env import runfile
from tools.memory_model import BUS_BITS, MAX_DELAY, MemoryModel, load_memory_model

DDR4 = MemoryModel(55, 2400, 64, 0.85, 1, 1)


def test_ddr4_at_1600_mhz() -> None:
    assert DDR4.delay(1600) == 88
    assert DDR4.rate(1600) == 82


def test_rate_caps_at_bus_width() -> None:
    assert DDR4.rate(1000) == BUS_BITS


def test_slow_memory_rate_below_one_bit() -> None:
    with pytest.raises(ValueError, match="below 1 bit"):
        MemoryModel(105, 133, 4, 0.7, 1, 1).rate(1000)


def test_delay_range() -> None:
    assert DDR4.delay(0) == 0
    with pytest.raises(ValueError, match="exceed"):
        DDR4.delay(5000)
    assert DDR4.delay(4637) == MAX_DELAY


def test_shipped_profiles_load() -> None:
    names = [path.stem for path in runfile("config/memory_models").glob("*.yaml")]
    assert {"psram", "ddr3-1600", "ddr4-2400", "lpddr4-4266"} <= set(names)
    for name in names:
        model = load_memory_model(name)
        assert (model.itcm_cycles, model.dtcm_cycles) == (1, 1)
        assert 0 < model.efficiency <= 1
        model.delay(200)
        model.rate(200)
