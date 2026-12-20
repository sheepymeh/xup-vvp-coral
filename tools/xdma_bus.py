"""XDMA backend of the card bus"""

import os

from tools.bus import Bus


class XdmaBus(Bus):
    """XDMA H2C/C2H character devices, file offsets are AXI addresses"""

    def __init__(self, device: str) -> None:
        self.name = device
        self.h2c = os.open(f"{device}_h2c_0", os.O_WRONLY)
        self.c2h = os.open(f"{device}_c2h_0", os.O_RDONLY)

    def close(self) -> None:
        os.close(self.h2c)
        os.close(self.c2h)

    def write(self, address: int, data: bytes) -> None:
        if os.pwrite(self.h2c, data, address) != len(data):
            raise OSError(f"Short XDMA write at 0x{address:08X}")

    def read(self, address: int, size: int) -> bytes:
        data = os.pread(self.c2h, size, address)
        if len(data) != size:
            raise OSError(f"Short XDMA read at 0x{address:08X}")
        return data
