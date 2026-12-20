"""Load, start, stop and inspect CoralNPU on the XUP-VVP card over XDMA"""

import argparse
from pathlib import Path

from tools.card_controller import open_card
from tools.host import print_status, resolve_input_path


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--device", default="/dev/xdma0", help="XDMA device prefix")
    commands = cli.add_subparsers(dest="command", required=True)
    for command, help_text in (
        ("load", "Load/verify an RV32 ELF"),
        ("run", "Load/verify/start an RV32 ELF"),
        ("stop", "Hold the core in reset with its clock gated"),
        ("status", "Decode shell and core status"),
    ):
        parser = commands.add_parser(command, help=help_text)
        if command in ("load", "run"):
            parser.add_argument("elf", type=Path)
    args = cli.parse_args()

    try:
        elf = resolve_input_path(args.elf) if args.command in ("load", "run") else None
        card = open_card(args.device)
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
