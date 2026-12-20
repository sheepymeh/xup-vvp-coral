"""CoralFlow's FPGA test fixture on the XUP-VVP card"""

import argparse
from typing import Any

from coralnpu_test_utils.coralflow.base_fixture import BaseCoralNPUFixture
from coralnpu_test_utils.sim_backends.fpga_test_fixture import FpgaTestFixture

from tools.card_controller import FAULT, CardController, add_card_args, open_card
from tools.memory_model import load_memory_model


class XupFixture(FpgaTestFixture):
    """CoralFlow's FPGA fixture on the card, taking AXI kwargs within what the shell models:
    one delay for reads and writes, bandwidth as external bus width, no transaction limit
    The test's command line may select a memory model for a core clock, delay and bus width
    kwargs the test passes override the model's
    """

    def __init__(
        self,
        card: CardController | None = None,
        highmem: bool = True,
        verify: bool = False,
        read_delay_cycles: int | None = None,
        write_delay_cycles: int | None = None,
        max_tx: int | None = None,
        ext_bus_width_bits: int | None = None,
        **_kwargs: Any,
    ) -> None:
        if read_delay_cycles != write_delay_cycles or max_tx is not None:
            raise ValueError(
                "Shell delays reads and writes alike and has no transaction limit"
            )
        BaseCoralNPUFixture.__init__(self)
        model_name = None
        core_mhz = 1000.0
        if card is None:
            # CoralFlow's create passes no card, take the transport from the test's command line
            parser = argparse.ArgumentParser(add_help=False)
            add_card_args(parser)
            parser.add_argument(
                "--memory-model", help="Profile in config/memory_models"
            )
            parser.add_argument("--core-mhz", type=float, default=core_mhz)
            args, _ = parser.parse_known_args()
            card = open_card(args.transport, args.device)
            model_name, core_mhz = args.memory_model, args.core_mhz
        # Not FpgaTestFixture.__init__, it starts the Nexus loader
        self.usb_serial = card.bus.name
        self.highmem = highmem
        self.verify = verify
        self.csr_base_addr = card.csr_base
        self.spi_master = card  # type: ignore[assignment]
        self.card = card
        card.soft_reset()
        delay, rate = 0, 0
        if model_name:
            model = load_memory_model(model_name)
            delay, rate = model.delay(core_mhz), model.rate(core_mhz)
            if highmem:
                card.set_tcm_latency(model.itcm_cycles, model.dtcm_cycles)
        if read_delay_cycles is not None:
            delay = read_delay_cycles
        if ext_bus_width_bits is not None:
            rate = ext_bus_width_bits
        card.set_external(delay, rate)
        self.axi_config: dict[str, int | None] = {
            "read_delay_cycles": read_delay_cycles,
            "write_delay_cycles": write_delay_cycles,
            "max_tx": None,
            "ext_bus_width_bits": ext_bus_width_bits,
        }

    def fault(self) -> bool:
        registers = self.card.status()
        return bool(registers["fault"] or registers["status"] & FAULT)

    def get_axi_config(self) -> dict[str, int | None]:
        return self.axi_config
