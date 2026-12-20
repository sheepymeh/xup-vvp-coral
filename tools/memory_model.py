"""External memory profiles from config/memory_models, converted to shell delay and rate"""

from dataclasses import dataclass
from typing import Final

import yaml

from tools.host_env import runfile

# Delay register is 8 bits, the rate limit never exceeds the 128-bit external bus
MAX_DELAY: Final = 255
BUS_BITS: Final = 128


@dataclass(frozen=True)
class MemoryModel:
    """Physical memory parameters, independent of the core clock"""

    latency_ns: float
    mts: float
    bus_bits: int
    efficiency: float
    itcm_cycles: int
    dtcm_cycles: int

    def delay(self, core_mhz: float) -> int:
        """External delay in fabric cycles, each standing for one core cycle"""
        cycles = round(self.latency_ns * core_mhz / 1000)
        if cycles > MAX_DELAY:
            raise ValueError(
                f"{cycles} cycles of latency exceed the {MAX_DELAY} cycle delay"
            )
        return cycles

    def rate(self, core_mhz: float) -> int:
        """External rate in bits per fabric cycle, at 128 reads and writes share one beat per cycle"""
        rate = round(self.mts * self.bus_bits * self.efficiency / core_mhz)
        if rate == 0:
            raise ValueError(f"Bandwidth is below 1 bit per cycle at {core_mhz} MHz")
        return min(rate, BUS_BITS)


def load_memory_model(name: str) -> MemoryModel:
    """Read config/memory_models/<name>.yaml"""
    return MemoryModel(
        **yaml.safe_load(runfile(f"config/memory_models/{name}.yaml").read_text())
    )
