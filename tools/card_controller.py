"""Load, start, stop and inspect CoralNPU on the XUP-VVP card over XDMA or JTAG"""

import argparse
import time
from collections.abc import Mapping
from enum import StrEnum
from os import PathLike
from pathlib import Path
from typing import Any

from tools.bus import Bus
from tools.elf_image import load_size, read_image
from tools.host_env import default_memory_map, hardware_config, log_path
from tools.jtag_bus import JtagBus
from tools.memory_map import MemoryMap, load_map
from tools.xdma_bus import XdmaBus

# Shell readiness bits: fabric reset released, external memory ready
READY = 3
READY_TIMEOUT_S = 30
# TODO: take HALTED, FAULT, TCM_LATENCY_OFFSET and card_cli's clock-gate bit from the memory map's
# core_csr, validated like the other CSR fields
HALTED = 1
FAULT = 2
# Core CSR with extra ITCM cycles in [3:0], DTCM in [7:4]
TCM_LATENCY_OFFSET = 0x0C
EXTMEM_COUNTERS = 8
POLL_S = 0.01


class Transport(StrEnum):
    XDMA = "xdma"
    JTAG = "jtag"


class CoreFault(RuntimeError):
    pass


class CardController:
    """Core control, implements the FtdiSpiMaster methods CoralFlow's FpgaTestFixture calls"""

    def __init__(self, bus: Bus, memory_map: MemoryMap) -> None:
        self.bus = bus
        self.memory_map = memory_map
        self.csr = memory_map["core_csr"]
        bases = {region["name"]: region["base"] for region in memory_map["regions"]}
        self.csr_base = bases["core_csr"]
        self.shell_base = bases["shell"]

    def close(self) -> None:
        self.bus.close()

    def read_data(
        self, address: int, size: int, verbose: bool = True, timeout: Any = None
    ) -> bytearray:
        start = address & ~3
        end = (address + size + 3) & ~3
        data = self.bus.read(start, end - start)
        return bytearray(data[address - start : address - start + size])

    def load_data(self, data: bytes, address: int, timeout: Any = None) -> None:
        """Write bytes at any alignment, merging partial words at the ends"""
        start = address & ~3
        end = (address + len(data) + 3) & ~3
        if (start, end) != (address, address + len(data)):
            merged = bytearray(end - start)
            merged[:4] = self.bus.read(start, 4)
            merged[-4:] = self.bus.read(end - 4, 4)
            merged[address - start : address - start + len(data)] = data
            data = bytes(merged)
        if data:
            self.bus.write(start, data)

    def read_word(self, address: int) -> int:
        return int.from_bytes(self.bus.read(address, 4), "little")

    def write_word(self, address: int, data: int) -> None:
        self.bus.write(address, (data & 0xFFFFFFFF).to_bytes(4, "little"))

    def load_elf(
        self,
        elf_file: str | PathLike[str],
        start_core: bool = True,
        verify: bool = False,
        **_: Any,
    ) -> None:
        """Load PT_LOAD segments with the core held in reset"""
        image = read_image(Path(elf_file).read_bytes(), self.memory_map)
        self.wait_ready()
        self.soft_reset()
        for segment in image["segments"]:
            size = load_size(segment)
            if size:
                data = segment["data"][:size].ljust(size, b"\0")
                self.load_data(data, segment["address"])
                if verify and self.read_data(segment["address"], size) != data:
                    raise RuntimeError(
                        f"PT_LOAD readback mismatch at 0x{segment['address']:08X}"
                    )
        self.set_entry_point(image["entry_point"])
        if start_core:
            self.start_core()

    def set_entry_point(self, entry_point: int) -> None:
        self.write_csr("start_pc_offset", entry_point)

    def start_core(self) -> None:
        # Ungate under reset so the upstream reset synchronizer can run
        self.write_csr("control_offset", 1 << self.csr["reset_bit"])
        self.write_csr("control_offset", 0)

    def poll_for_halt(self, timeout: float = 10.0, **_: Any) -> bool:
        """True once halted, False on timeout. Raises CoreFault on a fault"""
        deadline = time.monotonic() + timeout
        while True:
            status = self.read_word(self.csr_base + self.csr["status_offset"])
            if status & FAULT:
                raise CoreFault(f"Core faulted, status 0x{status:08X}")
            if status & HALTED:
                return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(POLL_S)

    def soft_reset(self) -> None:
        """Hold the core in reset with its clock gated"""
        self.write_csr("control_offset", self.csr["reset_value"])

    def write_csr(self, field: str, value: int) -> None:
        self.write_verified(self.csr_base + self.csr[field], value)

    def write_verified(
        self, address: int, value: int, expected: int | None = None
    ) -> None:
        """Write a register and read it back, failing if it does not take the value"""
        self.write_word(address, value)
        observed = self.read_word(address)
        if observed != (value if expected is None else expected):
            raise RuntimeError(
                f"Register 0x{address:08X} reads 0x{observed:08X} after 0x{value:08X}"
            )

    def shell(self, name: str) -> int:
        return self.shell_base + self.memory_map["shell_registers"][name]

    def wait_ready(self) -> None:
        deadline = time.monotonic() + READY_TIMEOUT_S
        while (readiness := self.read_word(self.shell("readiness"))) & READY != READY:
            if time.monotonic() >= deadline:
                raise RuntimeError(
                    f"Timed out waiting for core to become ready: got {readiness}, required {READY}"
                )
            time.sleep(0.1)

    def status(self) -> dict[str, int]:
        registers = {
            name: self.read_word(self.shell(name))
            for name in ("readiness", "features", "fault")
        }
        registers["control"] = self.read_word(
            self.csr_base + self.csr["control_offset"]
        )
        registers["status"] = self.read_word(self.csr_base + self.csr["status_offset"])
        return registers

    def set_external(self, delay: int, rate: int) -> None:
        """External memory delay in cycles and rate limit in bits per cycle, 0 unlimited
        A new delay comes into force once external traffic stops, so hold the core in reset
        """
        self.write_verified(self.shell("extmem_delay"), delay, delay | delay << 8)
        self.write_verified(self.shell("extmem_rate"), rate)

    def set_tcm_latency(self, itcm: int, dtcm: int) -> None:
        self.write_verified(self.csr_base + TCM_LATENCY_OFFSET, itcm | dtcm << 4)

    def extmem_counters(self) -> tuple[int, ...]:
        base = self.shell("extmem_counters")
        # Low word first, it latches the high word
        words = [self.read_word(base + 4 * i) for i in range(2 * EXTMEM_COUNTERS)]
        return tuple(low | high << 32 for low, high in zip(words[::2], words[1::2]))


def open_card(
    transport: Transport | None = None,
    device: str = "/dev/xdma0",
    hardware: Mapping[str, str] | None = None,
    memory_map: Path | None = None,
    log: Path | None = None,
) -> CardController:
    """Defaults to this build's memory map and config/hardware.yaml, log is the JTAG session log"""
    memory_map = memory_map or default_memory_map()
    core_map = load_map(memory_map)
    if transport is None:
        xdma = Path(f"{device}_h2c_0").exists()
        transport = Transport.XDMA if xdma else Transport.JTAG
    match transport:
        case Transport.XDMA:
            bus: Bus = XdmaBus(device)
        case Transport.JTAG:
            bus = JtagBus(
                hardware or hardware_config(), memory_map, log or log_path("jtag")
            )
    return CardController(bus, core_map)


def add_card_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument(
        "--transport",
        type=Transport,
        choices=list(Transport),
        help="default is XDMA when the image exposes it, else JTAG",
    )
    parser.add_argument("--device", default="/dev/xdma0", help="XDMA device prefix")
