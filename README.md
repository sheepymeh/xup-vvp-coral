# CoralNPU on BittWare XUP-VVP

Custom shell for CoralNPU with the BittWare XUP-VVP/CVP-13.

<details>
<summary><strong>Architecture overview</strong></summary>

Bazel exports the chosen core and board sources to FuseSoC, then uses Vivado.
The shell provides JTAG AXI access, XDMA, and external memory behind a latency and bandwidth
model with traffic counters.

```mermaid
flowchart LR
    JTAG[JTAG AXI<br/>32-bit] --> JMUX[JTAG SmartConnect]
    JMUX --> STATUS[Status registers]
    JMUX --> CW[32-to-128-bit converter]
    CW --> CA[Core access SmartConnect]
    CA --> CORE[CoralNPU core<br/>ITCM/DTCM/CSR]
    JMUX --> EMUX[External memory SmartConnect]
    CORE -->|M_AXI| EMUX
    EMUX -->|Registers| DMA[TileLink DMA<br/>with AXI adapter]
    DMA -->|M_AXI| DM[DMA memory SmartConnect]
    DM --> CA
    DM --> EMUX
    DM -->|XDMA only| STATUS
    XDMA[Optional XDMA] --> PCIECONV[Width conversion when needed]
    PCIECONV --> DM
    EMUX --> DELAY[Latency and bandwidth<br/>model, counters]
    STATUS <-->|Delay, rate, counters| DELAY
    DELAY --> BMUX[Bank SmartConnect<br/>with several banks]
    BMUX --> MEM[External memory banks]
```

SmartConnect connects the core, DMA, JTAG, and XDMA to external memory.
JTAG and XDMA can also access status registers and the core's AXI slave.
All memory addresses are global.

The DDR4 MIG has its own UI clock domain, bridged to the fabric using an
AXI clock converter.

### AXI widths and address limits

The core external AXI master is 128-bit data, 32-bit byte address, with six-bit transaction IDs.
JTAG AXI is 32-bit data and uses a width converter to access the core's internal AXI slave.
The JTAG loader splits memory transfers at 256 32-bit words, 4 KiB boundaries,
and memory-region ends.

</details>

## Requirements

- Bazelisk or Bazel 9.1.0
- CoralNPU source checkout at `../coralnpu` (tested against `15573b6929f587fa3ef51b4e4cc2017c850f7e3b`)
- `--//:hpm` and `--//:tcm_latency` need a CoralNPU checkout with programmable HPM counters, HPM
  events and runtime TCM latency
- Vivado 2025.2
- JTAG via Vivado hardware server
- [XDMA reference driver](https://github.com/Xilinx/dma_ip_drivers)

## Build

The default build is RVV, Gen2 x4 PCIe, BRAM, and the release profile:

```sh
bazel build //:build_bitstream
```

Save the routed checkpoint for future incremental builds:

```sh
bazel run //:save_checkpoint
```

For example, build a VME image with no PCIe endpoint:

```sh
bazel build //:build_bitstream --config=vme --config=jtag
bazel run //:save_checkpoint
```

Available build settings are

| Setting | Values | Default |
| --- | --- | --- |
| `--//:core` | `scalar`, `rvv`, `vme` | `rvv` |
| `--//:pcie` | `none`, `gen2x4`, `gen3x16` | `gen2x4` |
| `--//:ext_mem` | `bram`, `uram`, `dram` | `bram` |
| `--//:memory_map` | Bazel label of a memory map YAML | Depends on `--//:ext_mem` and `--//:highmem` |
| `--//:profile` | `debug`, `release` | `release` |
| `--//:incremental` | `true`, `false` | `true` |
| `--//:highmem` | `true`, `false` | `false` |
| `--//:dma` | `true`, `false` | `false` |
| `--//:hpm` | `true`, `false` | `false` |
| `--//:tcm_latency` | `true`, `false` | `false` |
| `--//:ip_cache` | Shared Xilinx IP synthesis dir, absolute or under `~`, leave empty to disable | `~/.cache/xup-vvp-coral/ip-cache` |

Presets in [`.bazelrc`](.bazelrc) include `scalar`, `rvv`, `vme`, `jtag`, `debug`,
`release`, `uram`, `dram`, `highmem`, `dma`, `hpm`, and `tcm_latency`.

The vector cores take highmem and optional features independently:

| Preset | Core change |
| --- | --- |
| `highmem` | 1 MiB ITCM and DTCM |
| `dma` | DmaCore at CSR base + `0x2000` |
| `hpm` | 29 programmable HPM counters with HPM events |
| `tcm_latency` | Runtime TCM latency, up to 15 extra cycles |

Without them the build uses upstream's production core. Otherwise
[`integration/cores.bzl`](integration/cores.bzl) builds a core named after its features, such as
`VmeCoreMiniDmaHpmTcmLatHighmemAxi`, with its own incremental checkpoint. Highmem external memory is
URAM with
[`config/memory_maps/highmem.yaml`](config/memory_maps/highmem.yaml) or the DIMM with
[`config/memory_maps/highmem_dram.yaml`](config/memory_maps/highmem_dram.yaml), BRAM is too small:

```sh
bazel build //:build_bitstream --config=highmem --config=uram
```

<details>
<summary><strong>Build stages</strong></summary>

| Target | Result |
| --- | --- |
| `//:generated_memory_map` | Generate memory map Tcl and SystemVerilog constants |
| `//:build_elab` | Create the project and elaborate RTL/block design |
| `//:build_synth` | Synthesize and expose synthesis checkpoint |
| `//:build_bitstream` | From synthesized checkpoint, implement design, run build checks, and produce bitstream |

</details>

<details>
<summary><strong>Build outputs</strong></summary>

The bitstream build exposes `xup_coral.bit`, `xup_coral.ltx`,
`xup_coral_routed.dcp`, reports, and the Vivado project in Bazel output groups.

Incremental implementation uses the saved reference of the core module in
`incremental/<module>/latest.dcp`, e.g. `incremental/RvvCoreMiniAxi/latest.dcp`.
Save a new checkpoint with `bazel run //:save_checkpoint`.

</details>

<details>
<summary><strong>Core variants</strong></summary>

| Core | RTL module | Fabric clock | Feature register bit |
| --- | --- | --- | --- |
| `scalar` | `CoreMiniAxi` | 60 MHz | 0 |
| `rvv` | `RvvCoreMiniAxi` | 40 MHz | 1 |
| `vme` | `VmeCoreMiniAxi` | 30 MHz | 2 |

Highmem and feature variants keep their core's fabric clock and feature bit.

RVV and VME use VLEN 128

</details>

## Memory map

[`config/memory_maps/onchip.yaml`](config/memory_maps/onchip.yaml) generates
address constants used by RTL, Tcl, and the generated firmware linker script.
`--//:ext_mem=dram` selects [`config/memory_maps/dram.yaml`](config/memory_maps/dram.yaml)
instead, `--//:highmem` the `highmem` maps in the same folder.

Use `--//:memory_map` to override, for example
`--//:memory_map=//config:memory_maps/custom.yaml` for
`config/memory_maps/custom.yaml`. The defaults are:

| Region | Base | Default size | Access/use |
| --- | --- | --- | --- |
| ITCM | `0x00000000` | 8 KiB | Loadable and executable firmware |
| DTCM | `0x00010000` | 32 KiB | Loadable data and stack |
| Core CSR | `0x00030000` | 4 KiB | Core control and status registers |
| Shell registers | `0x40000000` | 64 KiB | Board status, external memory delay, bandwidth limit and counters |
| DMA registers | `0x40050000` | 4 KiB | DMA control and status |
| External memory | `0x80000000` | 256 KiB | Loadable data for the selected backend |

<details>
<summary><strong>External memory backend</strong></summary>

The default external window ends at `0x8003ffff`, configurable with `external.size`.
The largest contiguous window addressable by the core is 2 GiB, used with DRAM.

Every build passes external memory traffic through a latency and bandwidth model with traffic
counters, see the shell status registers. With delay and rate 0 it passes requests straight through.

Only one backend is selected per build. The on-chip backends require a
4 KiB-aligned base and a capacity divisible by 4 KiB. The DRAM backend uses a single
window. Managers see external memory through the smallest aligned power-of-two window holding it,
which must not overlap other regions.

</details>

<details>
<summary><strong>Core CSR registers</strong></summary>

Offsets relative to the core CSR base, `0x00030000` or `0x00200000` with highmem:

| Offset | Register | Definition |
| --- | --- | --- |
| `0x00` | Control | Bit 0 asserts reset, bit 1 gates the core clock. Reset value is `3` |
| `0x04` | Start PC | Entry point used when starting the core |
| `0x08` | Status | Bit 0 indicates halted; bit 1 indicates fatal fault |
| `0x0c` | TCM latency | Highmem core only, extra ITCM cycles in bits [3:0], DTCM in [7:4] |

The loader writes complete aligned 32-bit CSR words. It loads with control
`3`, writes the start PC, then writes control `1` to ungate the clock while
reset is asserted, followed by control `0` to release reset.

</details>

<details>
<summary><strong>Shell status registers</strong></summary>

Offsets relative to `0x40000000`:

| Offset | Register | Definition |
| --- | --- | --- |
| `0x0c` | Heartbeat | Fabric-clock counter |
| `0x10` | Readiness | Bit 0: fabric reset released. Bit 1: external memory ready |
| `0x18` | Features | Core feature bits listed above |
| `0x1c` | Fault | Core fatal-fault signal |
| `0x20` | External delay | Requested delay in [7:0] (writable), delay in force in [15:8] |
| `0x24` | External rate | Bandwidth limit in [15:0] (writable), bits per fabric cycle, 0 disables it |
| `0x40`-`0x7c` | External counters | Eight 64-bit counters as low/high words: cycles, read requests, read beats, read occupancy, read busy cycles, write requests, write occupancy, write busy cycles |

Other offsets read as zero and reject writes.

The external delay holds every external read address and write response for that many fabric
cycles, outstanding requests still overlap. A new delay comes into force once no external read
address or write response is held or in flight. Any nonzero delay adds at least the latency
of its FIFOs, a few cycles, delay 0 passes requests straight through.

The external rate limits read and write data beats together, every beat costs 16 bytes whatever
its size or strobes, so `128` allows one beat per cycle and `32` one every four cycles. It applies
at once. Idle time banks no more than one beat, so a limited link passes beats like a narrower
bus, and reads and writes take turns when both wait.

The bus moves at most 128 bits per cycle, so any rate from `128` up never limits.

[`config/memory_models`](config/memory_models) holds profiles (`psram`, `ddr3-1600`, `ddr4-2400`,
`lpddr4-4266`) with latency, transfer rate, bus width and efficiency, each file explains its
values. `tools.memory_model` converts one for the core clock a fabric cycle stands in for,
`--core-mhz` in CoralFlow tests. It defaults to 1000, a 1 GHz ASIC core, and the numbers below
assume it unless stated:

```text
delay = round(latency_ns * core_mhz / 1000)
rate  = min(128, round(mts * bus_bits * efficiency / core_mhz))
```

DDR4-2400 behind a 1600 MHz core gives `55 * 1.6 = 88` cycles and
`2400 * 64 * 0.85 / 1600 = 82` bits per cycle. At 1 GHz the rate is 131, capped to 128 so reads
and writes share one beat per cycle. For the DRAM profiles, `latency_ns` is a row miss (tRP +
tRCD + CL) plus 15 ns assumed for controller and PHY, and `efficiency` is an assumed 0.85 for
sequential traffic after refresh and bank stalls, neither is measured. The conversion rejects a
delay above 255 and a bandwidth below 1 bit per cycle, such as PSRAM behind a 1 GHz core. A profile
also sets ITCM and DTCM latency to 1 on highmem cores.

The counters run from fabric reset and observe the managers' side, so they include the delay and
every manager. A read is open from address accept to its last data beat, a write from address
accept to its response, write data sent ahead of the address is not counted. Occupancy sums the
open requests every cycle, so occupancy over requests is the mean latency and occupancy over
cycles the mean number open. Busy counts cycles with at least one open request. Reading a
counter's low word latches its high word, read low then high for a consistent value.

Readiness value `3` means the fabric reset is released and external memory is ready (including MIG calibration for DRAM builds).
The loader waits up to 30 seconds for readiness `3` before loading.
The `status` command can inspect status before readiness
reaches `3`, and `stop` can assert reset without waiting for memory.

</details>

## PCIe and XDMA

XDMA exposes the shell status registers, ITCM, DTCM, core CSRs, and external
memory window via one H2C and one C2H channel.

| Setting | Link | XDMA AXI interface | Remarks |
| --- | --- | --- | --- |
| `none` | None | None | Select with `--config=jtag` |
| `gen2x4` | 5.0 GT/s, 4 lanes | 128 bits @ 125 MHz | Default |
| `gen3x16` | 8.0 GT/s, 16 lanes | 512 bits @ 250 MHz, converted to core 128-bit fabric | Fails to route with VME |

Wait for readiness `3` before accessing external memory. Transfers can be done via

```sh
dma_to_device -d /dev/xdma0_h2c_0 -f input.bin -a 0x80000000 -s 1024
dma_from_device -d /dev/xdma0_c2h_0 -f output.bin -a 0x80000000 -s 1024
```

The `load`, `run`, `stop`, and `status` commands use XDMA when the image exposes it.
`--device` selects the XDMA device prefix, defaulting to `/dev/xdma0`.

```sh
bazel run //:status -- --device /dev/xdma1
```

PCIe builds replicate the PHY's final reset distribution register before routing to improve WNS.

## DIMM setup

Select the DIMM backend with `--config=dram`. [`constraints/dimm.xdc`](constraints/dimm.xdc) and and the MIG pblock in
[`tcl/implementation/macros.tcl`](tcl/implementation/macros.tcl) select DIMM1 (J13).

The profile in [`config/dimm_mig.tcl`](config/dimm_mig.tcl) and
[`config/dimm_parts/UDIMM4G1R-2400.csv`](config/dimm_parts/UDIMM4G1R-2400.csv) describes a generic
4 GiB single-rank 64-bit x8 UDIMM at DDR4-2400 15-16-16-39. Larger single-rank modules expose
their lower 4 GiB.

`dimm_part` in [`config/board.yaml`](config/board.yaml) selects the DIMM profile.
Profiles are stored as `config/dimm_parts/<part>.csv`, where `<part>` matches the CSV's
`Part name` column. To add a DIMM, export its
CSV from the MIG custom part editor, rename, and set `dimm_part`.

<details>
<summary><strong>DIMM bring-up</strong></summary>

The DRAM memory map exposes the lower 2 GiB of the DIMM due to Coral's memory
address space, from `0x80000000` to the top of the 32-bit address space.
This is controlled by `external.size` in
[`config/memory_maps/dram.yaml`](config/memory_maps/dram.yaml).

Before using a DIMM image, run `bazel run //:status` to confirm readiness `3`
before loading firmware or issuing PCIe DMA to external memory.

If readiness remains `1`, the fabric reset is released but external memory is
not done calibrating. If this persists, calibration may be failing.

</details>

## JTAG and FPGA programming

Configure [`config/hardware.yaml`](config/hardware.yaml), then program a bitstream with:

```sh
bazel run //:program -- "$(realpath bazel-bin/build_bitstream/xup_coral.bit)"
```

The programmer uses a sibling `.ltx` file when available.

If XDMA is enabled, stop all host DMA clients before programming.
The programmer removes the configured PCIe endpoint before programming
and rescans the PCI bus after.

## DMA AXI adapter

`hdl/chisel/DmaAxi.scala` wraps CoralNPU's TileLink DMA engine with a 32-bit
AXI control port and a 128-bit AXI memory port, both with 6-bit transaction IDs.
DMA registers occupy `0x40050000` through `0x40050FFF`. Its memory port can
access ITCM, DTCM and external memory through the board AXI fabric.

```sh
bazel build //hdl/chisel:DmaAxi.sv
bazel test //tests/dma:dma_axi_test --jobs=4
bazel build --config=scalar --config=jtag //:build_bitstream //firmware:dma_copy_test.elf
```

## Firmware build

`integration/firmware.bzl` provides the linker `xup_firmware_binary`, which
links the upstream CoralNPU CRT and generates a linker script from the memory map.

The linker reserves a stack in DTCM (default 2 KiB) and maps external
data sections into the configured external window.

The loader writes file-backed segments and clears external BSS, verifying each
transfer by readback. CRT clears TCM BSS at startup, heap and stack are not cleared.

Add the application source and target to `firmware/`. For example:

```c
int main(void) {
    return 0;
}
```

```starlark
load("//integration:firmware.bzl", "xup_firmware_binary")

package(default_visibility = ["//visibility:public"])

xup_firmware_binary(
    name = "app",
    core = "rvv",
    srcs = ["main.c"],
    stack_size_bytes = 2048,
    copts = ["-Os", "-ffunction-sections", "-fdata-sections"],
)
```

<details>
<summary><strong>Firmware target</strong></summary>

`core` attribute selects the firmware ISA and must be aligned with the FPGA.

| Firmware core | Source compilation ISA |
| --- | --- |
| `scalar` | `rv32im_zicsr_zifencei` |
| `rvv`/`vme` | `rv32imf_zve32f_zicsr_zifencei_zbb_zfbfmin_zvfbfmin_zvfbfwma` |

The ABI is `ilp32`. The DTTM stack size must be a multiple of 16 bytes.
The linker generator requires ITCM to begin at address zero, retains and sorts
constructor/destructor entries, and aligns the BSS end for the CRT's word-based
clearing routine.

</details>

## Executing firmware

The macro exposes `bazel-bin/firmware/app.elf` and `app.bin`.
Build and load the ELF after programming a compatible FPGA image:

```sh
firmware_target=//firmware:app.elf
bazel build "$firmware_target"
firmware_elf=$(bazel cquery "$firmware_target" --output=files)
bazel run //:run -- "$firmware_elf"
bazel run //:status
```

The loader accepts little-endian RV32 RISC-V ELF files and holds the core in reset while
loading. Commands use XDMA when the image exposes it and a JTAG session otherwise,
`--transport` selects one.

To load without starting:

```sh
bazel run //:load -- "$firmware_elf"
```

To start the loaded ELF:

```sh
bazel run //:run
```

After `run`, check `status` for halted and fault state. The status interface
does not provide a console or application-specific output inspection.

To stop execution and hold the core in reset with its clock gated:

```sh
bazel run //:stop
```

## CoralFlow

[`tools/card_controller.py`](tools/card_controller.py) implements the transfer and control methods
CoralFlow's `FpgaTestFixture` calls on the Nexus board's FTDI SPI master, and
[`tools/xup_fixture.py`](tools/xup_fixture.py) wraps it as `XupFixture`, so CoralFlow tests run on
the card unchanged. It takes CoralFlow's AXI bus fixture arguments within what the shell
models: equal read and write delays, `ext_bus_width_bits` for the external rate, no `max_tx`.
Tests take CoralFlow's `--lowmem` on lowmem images, and `--transport` and `--device` like the
commands above. `--memory-model <profile>` and `--core-mhz <MHz>` (default 1000) apply a
[memory model](config/memory_models), a delay or bus width the test passes overrides the model's.

[`integration/coralflow.bzl`](integration/coralflow.bzl) wraps the `nexus_fpga` target of an
upstream `coralflow_test` in a public package, [`tests/coralflow`](tests/coralflow/BUILD.bazel)
lists the highmem ones:

```sh
bazel run //tests/coralflow:rvv_matmul
bazel run //tests/coralflow:conv -- --testcase=<testcase> --transport jtag
```
