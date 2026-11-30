"""Load/start/inspect CoralNPU over XDMA, mirroring the JTAG loader"""

import argparse
import os
import time

from tools.elf_image import ElfImage, load_size, read_image
from tools.generate_memory_map import MemoryMap
from tools.host import (
    add_core_commands,
    memory_map,
    print_result,
    print_status,
    resolve_input_path,
)

# Shell readiness bits: fabric reset released, external memory ready
READY = 3
READY_TIMEOUT_S = 30


class Xdma:
    """XDMA H2C/C2H character devices, file offsets are AXI addresses"""

    def __init__(self, device: str) -> None:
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

    def write_verified(self, address: int, data: bytes, context: str) -> None:
        self.write(address, data)
        observed = self.read(address, len(data))
        if observed != data:
            offset = next(i for i, (a, b) in enumerate(zip(data, observed)) if a != b)
            raise RuntimeError(f"{context} mismatch at 0x{address + offset:08X}")


class Core:
    def __init__(self, xdma: Xdma, core_map: MemoryMap) -> None:
        self.xdma = xdma
        self.csr = core_map["core_csr"]
        self.shell = core_map["shell_registers"]
        bases = {region["name"]: region["base"] for region in core_map["regions"]}
        self.csr_base = bases["core_csr"]
        self.shell_base = bases["shell"]

    def read32(self, address: int) -> int:
        return int.from_bytes(self.xdma.read(address, 4), "little")

    def read_csr(self, offset: int) -> int:
        return self.read32(self.csr_base + offset)

    def read_shell(self, name: str) -> int:
        return self.read32(self.shell_base + self.shell[name])

    def write_csr(self, offset: int, value: int) -> None:
        self.xdma.write_verified(
            self.csr_base + offset, value.to_bytes(4, "little"), "CSR readback"
        )

    def wait_ready(self) -> None:
        deadline = time.monotonic() + READY_TIMEOUT_S
        while (readiness := self.read_shell("readiness")) & READY != READY:
            if time.monotonic() >= deadline:
                raise RuntimeError(
                    f"Timed out waiting for core to become ready: got {readiness}, required {READY}"
                )
            time.sleep(0.1)

    def stop(self) -> None:
        self.write_csr(self.csr["control_offset"], self.csr["reset_value"])

    def load(self, image: ElfImage) -> None:
        self.wait_ready()
        self.stop()
        for segment in image["segments"]:
            size = load_size(segment)
            if size:
                data = segment["data"][:size].ljust(size, b"\0")
                self.xdma.write_verified(
                    segment["address"], data, "PT_LOAD/BSS readback"
                )
        self.write_csr(self.csr["start_pc_offset"], image["entry_point"])

    def start(self) -> None:
        # Ungate under reset so the upstream reset synchronizer can run
        self.write_csr(self.csr["control_offset"], 1 << self.csr["reset_bit"])
        self.write_csr(self.csr["control_offset"], 0)

    def status(self) -> None:
        registers = {
            name: self.read_shell(name) for name in ("readiness", "features", "fault")
        }
        registers["control"] = self.read_csr(self.csr["control_offset"])
        registers["status"] = self.read_csr(self.csr["status_offset"])
        print_status(registers, self.csr["reset_bit"])


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--device", default="/dev/xdma0", help="XDMA device prefix")
    add_core_commands(cli.add_subparsers(dest="command", required=True))
    args = cli.parse_args()

    try:
        core_map = memory_map()
        elf = None
        image = None
        if args.command in ("load", "run"):
            elf = resolve_input_path(args.elf)
            image = read_image(elf.read_bytes(), core_map)
        xdma = Xdma(args.device)
        try:
            core = Core(xdma, core_map)
            match args.command:
                case "load" | "run":
                    assert image is not None
                    core.load(image)
                    if args.command == "run":
                        core.start()
                case "stop":
                    core.stop()
                case "status":
                    core.status()
        finally:
            xdma.close()
        print_result(args.command, elf)
    except (OSError, ValueError, RuntimeError) as error:
        cli.exit(1, f"{args.command}: {error}\n")


if __name__ == "__main__":
    main()
