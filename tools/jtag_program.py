"""Program the FPGA over JTAG"""

import argparse
import subprocess
import time
from collections.abc import Mapping
from pathlib import Path

from tools.host_env import (
    default_memory_map,
    hardware_config,
    jtag_target_args,
    log_path,
    resolve_input_path,
    runfile,
)

RESCAN_RETRY_S = 10


def program(
    bit: Path,
    hardware: Mapping[str, str] | None = None,
    memory_map: Path | None = None,
    log: Path | None = None,
) -> None:
    """Program bit and its sibling LTX when present. Defaults to this build's memory map and
    config/hardware.yaml, log is the Vivado log
    """
    if bit.suffix != ".bit":
        raise ValueError(f"Expected .bit file: {bit}")
    if not bit.is_file():
        raise FileNotFoundError(bit)

    probes = bit.with_suffix(".ltx")
    hardware = hardware or hardware_config()
    memory_map = memory_map or default_memory_map()
    log = log or log_path("program")
    # Cards without pcie_bdf are not in this host
    bdf = hardware.get("pcie_bdf")
    remove_path = Path(f"/sys/bus/pci/devices/{bdf}/remove")
    if bdf and remove_path.exists():
        print(f"Removing PCIe endpoint {bdf}", flush=True)
        remove_path.write_text("1\n")
    try:
        log.parent.mkdir(parents=True, exist_ok=True)
        print(f"JTAG program (log: {log})", flush=True)
        command = [
            "vivado",
            "-mode",
            "batch",
            "-nojournal",
            "-nolog",
            "-source",
            str(runfile("tcl/post_build/jtag_program.tcl")),
            "-tclargs",
            str(memory_map.with_suffix(".tcl")),
            *jtag_target_args(hardware),
            str(bit),
            *([str(probes)] if probes.is_file() else []),
        ]
        with log.open("w") as output:
            subprocess.run(
                command,
                cwd=log.parent,
                check=True,
                timeout=180,
                stdout=output,
                stderr=subprocess.STDOUT,
            )
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        raise RuntimeError(f"JTAG operation failed. See {log}") from error
    finally:
        if bdf:
            rescan(bdf)
    # The endpoint can miss the first rescan right after Vivado exits
    if bdf and has_pcie(bit) and not remove_path.exists():
        print(
            f"PCIe endpoint {bdf} missing, retrying in {RESCAN_RETRY_S} s", flush=True
        )
        time.sleep(RESCAN_RETRY_S)
        rescan(bdf)
        if not remove_path.exists():
            raise RuntimeError(f"PCIe endpoint {bdf} missing after programming")
    print(f"Programmed {bit}. Core remains stopped")


def rescan(bdf: str) -> None:
    bus = bdf.rsplit(":", 1)[0]
    print(f"Rescanning PCIe bus {bus}", flush=True)
    Path(f"/sys/class/pci_bus/{bus}/rescan").write_text("1\n")


def has_pcie(bit: Path) -> bool:
    """From reports/build_configuration.txt beside bit, assuming the --//:pcie default without it"""
    configuration = bit.parent / "reports/build_configuration.txt"
    return (
        not configuration.is_file()
        or "pcie=none" not in configuration.read_text().split()
    )


def main() -> None:
    cli = argparse.ArgumentParser(description="Program a BIT file and its sibling LTX")
    cli.add_argument("bitstream", type=Path)
    args = cli.parse_args()

    try:
        program(resolve_input_path(args.bitstream))
    except (OSError, ValueError, RuntimeError) as error:
        cli.exit(1, f"program: {error}\n")


if __name__ == "__main__":
    main()
