"""SoC memory map types and loader"""

from pathlib import Path
from typing import TypedDict, cast

import yaml


class MemoryRegion(TypedDict):
    name: str
    base: int
    size: int
    loadable: bool
    executable: bool


class MemoryMap(TypedDict):
    regions: list[MemoryRegion]
    core_csr: dict[str, int]
    shell_registers: dict[str, int]


class MapError(ValueError):
    pass


def validate_integer(
    value: object, label: str, minimum: int = 0, maximum: int = 0xFFFFFFFF
) -> int:
    if isinstance(value, bool) or not isinstance(value, int):
        raise MapError(f"{label} must be an integer")
    if not minimum <= value <= maximum:
        raise MapError(f"{label} outside [{minimum}, {maximum}]")
    return value


# Shell register sizes in bytes, status_regs.v decodes all of them
SHELL_REGISTERS = {
    "heartbeat": 4,
    "readiness": 4,
    "features": 4,
    "fault": 4,
    "extmem_delay": 4,
    "extmem_rate": 4,
    "extmem_counters": 64,
}


def external_window(region: MemoryRegion) -> tuple[int, int]:
    """Aligned power-of-two window, at least 4 KiB, through which managers see external memory"""
    size = 4096
    while (region["base"] & -size) + size < region["base"] + region["size"]:
        size *= 2
    return region["base"] & -size, size


def validate_map(memory_map: object) -> MemoryMap:
    if not isinstance(memory_map, dict):
        raise MapError("map must be a YAML mapping")
    regions = memory_map.get("regions")
    if not isinstance(regions, list) or not regions:
        raise MapError("regions must be a nonempty list")

    by_name: dict[str, MemoryRegion] = {}
    for region in regions:
        name = region.get("name")
        if not isinstance(name, str) or not name.isidentifier() or name in by_name:
            raise MapError("region names must be unique identifiers")
        base = validate_integer(region.get("base"), f"{name}.base")
        size = validate_integer(region.get("size"), f"{name}.size", minimum=1)
        if base % 4 or size % 4:
            raise MapError(f"{name} base and size must be word-aligned")
        if base + size > 1 << 32:
            raise MapError(f"{name} wraps the address space")

        for field in ("loadable", "executable"):
            if not isinstance(region.get(field), bool):
                raise MapError(f"{name}.{field} must be a boolean")
        if region["executable"] and not region["loadable"]:
            raise MapError(f"executable region {name} must be loadable")
        by_name[name] = region

    for name in ("itcm", "dtcm"):
        if by_name[name]["size"] % 1024:
            raise MapError(
                f"upstream {name.upper()} size must be a whole KiB for firmware linking"
            )

    previous: MemoryRegion | None = None
    for region in sorted(regions, key=lambda item: item["base"]):
        if previous and region["base"] < previous["base"] + previous["size"]:
            raise MapError(f"regions {previous['name']} and {region['name']} overlap")
        previous = region

    window_base, window_size = external_window(by_name["external"])
    for region in regions:
        if (
            region["name"] != "external"
            and region["base"] < window_base + window_size
            and window_base < region["base"] + region["size"]
        ):
            raise MapError(f"external window overlaps {region['name']}")

    shell = memory_map["shell_registers"]
    if not isinstance(shell, dict) or shell.keys() != SHELL_REGISTERS.keys():
        raise MapError(f"shell_registers must define {sorted(SHELL_REGISTERS)}")
    for label, blocks, aperture in (
        (
            "core_csr",
            [
                (memory_map["core_csr"][name], 4)
                for name in ("control_offset", "start_pc_offset", "status_offset")
            ],
            by_name["core_csr"],
        ),
        (
            "shell_registers",
            [(shell[name], size) for name, size in SHELL_REGISTERS.items()],
            by_name["shell"],
        ),
    ):
        for offset, _ in blocks:
            validate_integer(offset, label)
        end = 0
        for offset, size in sorted(blocks):
            if offset % 4 or offset + size > aperture["size"]:
                raise MapError(f"{label} offset is unaligned or outside its aperture")
            if offset < end:
                raise MapError(f"{label} overlap")
            end = offset + size

    contract = memory_map["core_csr"]
    validate_integer(contract["reset_bit"], "reset_bit", maximum=31)
    validate_integer(contract["reset_value"], "reset_value", minimum=1)
    if not contract["reset_value"] & (1 << contract["reset_bit"]):
        raise MapError("reset_value must assert reset_bit")
    return cast(MemoryMap, memory_map)


def load_map(path: str | Path) -> MemoryMap:
    try:
        memory_map = yaml.safe_load(Path(path).read_text(encoding="utf-8"))
        return validate_map(memory_map)
    except (OSError, yaml.YAMLError, AttributeError, TypeError, KeyError) as error:
        raise MapError(f"cannot read map: {error}") from error
