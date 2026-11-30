"""Host-side helpers shared by JTAG/XDMA core control"""

import argparse
import os
from pathlib import Path

from python.runfiles import runfiles

from tools.generate_memory_map import MemoryMap, load_map


def runfile(name: str) -> Path:
    return Path(runfiles.Create().Rlocation("xup_vvp/" + name))


def resolve_input_path(value: Path) -> Path:
    # bazel run starts in runfiles. Resolve paths from the caller's cwd
    return (Path(os.environ["BUILD_WORKING_DIRECTORY"]) / value.expanduser()).resolve()


def memory_map() -> MemoryMap:
    return load_map(runfile("generated/memory_map.yaml"))


def add_core_commands(
    commands: "argparse._SubParsersAction[argparse.ArgumentParser]",
) -> None:
    for command, help_text in (
        ("load", "Load/verify an RV32 ELF"),
        ("run", "Load/verify/start an RV32 ELF"),
    ):
        commands.add_parser(command, help=help_text).add_argument("elf", type=Path)
    commands.add_parser("stop")
    commands.add_parser("status")


def print_result(action: str, elf: Path | None) -> None:
    match action:
        case "load" | "run":
            state = "execution started" if action == "run" else "core remains stopped"
            print(f"Loaded {elf}: {state}")
        case "stop":
            print("Core stopped: reset asserted, clock gated")


def print_status(registers: dict[str, int], reset_bit: int) -> None:
    """Decode shell readiness/features/fault and core control/status registers"""
    features = registers["features"]
    control = registers["control"]
    status = registers["status"]
    kind = "VME" if features & 4 else "RVV" if features & 2 else "scalar"
    print(f"Core: {kind}")
    print(f"Reset: {'asserted' if control & (1 << reset_bit) else 'released'}")
    print(f"Clock: {'gated' if control & 2 else 'running'}")
    print(
        f"Memory: {'ready' if registers['readiness'] & 2 else 'waiting for readiness'}"
    )
    print(f"Execution: {'halted' if status & 1 else 'not halted'}")
    print(f"Fault: {'asserted' if registers['fault'] or status & 2 else 'clear'}")
    print(
        f"Registers: readiness={registers['readiness']} features={features} "
        f"control=0x{control:08x} status=0x{status:08x}"
    )
