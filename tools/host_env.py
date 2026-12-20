"""Host-side helpers shared by the card and JTAG tools"""

import os
from collections.abc import Mapping
from pathlib import Path
from typing import cast

import yaml

# This repository's root in runfiles, whether it is the main repository or a dependency
ROOT = Path(__file__).parent.parent


def runfile(name: str) -> Path:
    return ROOT / name


def default_memory_map() -> Path:
    return runfile("generated/memory_map.yaml")


def jtag_target_args(hardware: Mapping[str, str]) -> list[str]:
    """Vivado script arguments naming the hardware server, target, device and AXI core"""
    return [hardware[name] for name in ("server", "target", "device", "axi")]


def resolve_input_path(value: Path) -> Path:
    # bazel run starts in runfiles. Resolve paths from the caller's cwd
    return (Path(os.environ["BUILD_WORKING_DIRECTORY"]) / value.expanduser()).resolve()


def log_path(action: str) -> Path:
    return (
        Path(os.environ.get("BUILD_WORKSPACE_DIRECTORY", "."))
        / "build/hardware"
        / f"{action}.log"
    )


def hardware_config() -> dict[str, str]:
    return cast(
        dict[str, str], yaml.safe_load(runfile("config/hardware.yaml").read_text())
    )
