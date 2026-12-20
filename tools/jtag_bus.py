"""JTAG backend of the card bus"""

import os
import queue
import signal
import subprocess
import threading
from collections.abc import Mapping
from pathlib import Path

from tools.bus import Bus
from tools.host_env import jtag_target_args, runfile
from tools.memory_map import load_map

# Connecting, and the largest request: CHUNK_BYTES at JTAG-to-AXI rates
REPLY_TIMEOUT_S = 300
CHUNK_BYTES = 64 * 1024


class JtagBus(Bus):
    """Access through one Vivado session running tcl/post_build/jtag_bus.tcl, loadable regions
    transfer in bursts and others word by word
    """

    def __init__(
        self, hardware: Mapping[str, str], memory_map: Path, log: Path
    ) -> None:
        self.name = hardware["target"]
        self.regions = load_map(memory_map)["regions"]
        self.log_path = log
        log.parent.mkdir(parents=True, exist_ok=True)
        self.log = log.open("w")
        command = [
            "vivado",
            "-mode",
            "tcl",
            "-nojournal",
            "-nolog",
            "-notrace",
            "-source",
            str(runfile("tcl/post_build/jtag_bus.tcl")),
            "-tclargs",
            *jtag_target_args(hardware),
        ]
        self.process = subprocess.Popen(
            command,
            cwd=log.parent,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=self.log,
            text=True,
            process_group=0,
        )
        self.replies: queue.Queue[str | None] = queue.Queue()
        threading.Thread(target=self._read_replies, daemon=True).start()
        try:
            self._reply()
        except BaseException:
            self.close()
            raise

    def _read_replies(self) -> None:
        assert self.process.stdout is not None
        for line in self.process.stdout:
            if line.startswith("XUP_"):
                self.replies.put(line.rstrip("\n"))
            else:
                self.log.write(line)
                self.log.flush()
        self.replies.put(None)

    def _reply(self) -> str:
        try:
            line = self.replies.get(timeout=REPLY_TIMEOUT_S)
        except queue.Empty:
            raise RuntimeError(
                f"No JTAG reply in {REPLY_TIMEOUT_S} s, see {self.log_path}"
            )
        if line is None:
            raise RuntimeError(f"JTAG session ended, see {self.log_path}")
        kind, _, payload = line.partition(" ")
        if kind == "XUP_ERROR":
            raise RuntimeError(f"JTAG: {payload}")
        return payload

    def _request(self, request: str) -> str:
        assert self.process.stdin is not None
        self.process.stdin.write(request + "\n")
        self.process.stdin.flush()
        return self._reply()

    def _bounds(self, address: int, size: int) -> tuple[int, int]:
        """Burst bounds of the loadable region holding the range, (0, 0) for registers"""
        for region in self.regions:
            if (
                region["base"] <= address
                and address + size <= region["base"] + region["size"]
            ):
                return (
                    (region["base"], region["size"]) if region["loadable"] else (0, 0)
                )
        raise ValueError(f"0x{address:08X}+{size:#x} is outside the memory map")

    def read(self, address: int, size: int) -> bytes:
        base, region_size = self._bounds(address, size)
        data = bytearray()
        for offset in range(0, size, CHUNK_BYTES):
            words = min(CHUNK_BYTES, size - offset) // 4
            reply = self._request(
                f"read {address + offset} {words} {base} {region_size}"
            )
            data += bytes.fromhex(reply)
        return bytes(data)

    def write(self, address: int, data: bytes) -> None:
        base, region_size = self._bounds(address, len(data))
        for offset in range(0, len(data), CHUNK_BYTES):
            chunk = data[offset : offset + CHUNK_BYTES].hex()
            self._request(f"write {address + offset} {base} {region_size} {chunk}")

    def close(self) -> None:
        if self.process.stdin:
            self.process.stdin.close()
        try:
            self.process.wait(timeout=30)
        except subprocess.TimeoutExpired:
            # vivado is a wrapper script, the binary holding the JTAG session is a grandchild
            os.killpg(self.process.pid, signal.SIGKILL)
            self.process.wait()
        self.log.close()
