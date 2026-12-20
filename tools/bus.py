"""Host access to the card's AXI address space, implemented by tools/xdma_bus.py and tools/jtag_bus.py"""

from abc import ABC, abstractmethod


class Bus(ABC):
    """Reads and writes at AXI addresses, all addresses and sizes are word-aligned"""

    name: str

    @abstractmethod
    def read(self, address: int, size: int) -> bytes: ...

    @abstractmethod
    def write(self, address: int, data: bytes) -> None: ...

    @abstractmethod
    def close(self) -> None: ...
