"""Load, start, stop and inspect CoralNPU on the XUP-VVP card over XDMA or JTAG"""

import argparse
from pathlib import Path

from tools.card_controller import FAULT, HALTED, Transport, open_card
from tools.host_env import resolve_input_path


def print_status(registers: dict[str, int], reset_bit: int) -> None:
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
    print(f"Execution: {'halted' if status & HALTED else 'not halted'}")
    print(f"Fault: {'asserted' if registers['fault'] or status & FAULT else 'clear'}")
    print(
        f"Registers: readiness={registers['readiness']} features={features} "
        f"control=0x{control:08x} status=0x{status:08x}"
    )


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest="command", required=True)
    for command, help_text in (
        ("load", "Load/verify an RV32 ELF"),
        ("run", "Load/verify/start an RV32 ELF"),
        ("stop", "Hold the core in reset with its clock gated"),
        ("status", "Decode shell and core status"),
    ):
        parser = commands.add_parser(command, help=help_text)
        parser.add_argument(
            "--transport",
            type=Transport,
            choices=list(Transport),
            help="default is XDMA when the image exposes it, else JTAG",
        )
        parser.add_argument("--device", default="/dev/xdma0", help="XDMA device prefix")
        if command in ("load", "run"):
            parser.add_argument("elf", type=Path)
    args = cli.parse_args()

    try:
        elf = resolve_input_path(args.elf) if args.command in ("load", "run") else None
        card = open_card(args.transport, args.device)
        try:
            match args.command:
                case "load" | "run":
                    assert elf is not None
                    run = args.command == "run"
                    card.load_elf(elf, start_core=run, verify=True)
                    state = "execution started" if run else "core remains stopped"
                    print(f"Loaded {elf}: {state}")
                case "stop":
                    card.soft_reset()
                    print("Core stopped: reset asserted, clock gated")
                case "status":
                    print_status(card.status(), card.csr["reset_bit"])
        finally:
            card.close()
    except (OSError, ValueError, RuntimeError) as error:
        cli.exit(1, f"{args.command}: {error}\n")


if __name__ == "__main__":
    main()
