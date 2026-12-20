"""Upstream's stock cores, and vector cores with highmem or optional features built from hdl/chisel"""

load("@coralnpu_hw//hdl/chisel/src/coralnpu:flags.bzl", "RVV_CORE_MINI_AXI_COMMON_GEN_FLAGS", "VME_CORE_MINI_AXI_COMMON_GEN_FLAGS")

# 1 MiB ITCM and DTCM, Chisel appends Highmem to the module name
HIGHMEM_GEN_FLAGS = [
    "--memoryMap=highmem",
    "--itcmSizeKBytes=1024",
    "--dtcmSizeKBytes=1024",
]

# Optional features by build setting: module name part and gen flags, in module name order
# hpm and tcm_latency need a CoralNPU checkout with them
CORE_FEATURES = {
    "dma": ("Dma", ["--enableDma=True"]),
    # All programmable counters, mhpmcounter3-31
    "hpm": ("Hpm", ["--numProgrammableHpmCounters=29", "--enableHpmEvents=True"]),
    "tcm_latency": ("TcmLat", ["--tcmMaxExtraLatency=15"]),
}

# Upstream's production vector cores: module name prefix and gen flags
_VECTOR_CORES = {
    "rvv": ("RvvCoreMini", ["--enableAxiInstructionFetch=False"] + RVV_CORE_MINI_AXI_COMMON_GEN_FLAGS),
    "vme": ("VmeCoreMini", ["--enableAxiInstructionFetch=False"] + VME_CORE_MINI_AXI_COMMON_GEN_FLAGS),
}

def _variant(core, module, label, highmem = False, features = [], gen_flags = None):
    return struct(
        core = core,
        module = module,
        label = label,
        highmem = highmem,
        features = features,
        gen_flags = gen_flags,
    )

def core_variants():
    """One module per core variant

    Returns:
      Structs with --//:core value, module, RTL label, highmem, CORE_FEATURES, and gen_flags
    """
    variants = [
        _variant(core, module, "@coralnpu_hw//hdl/chisel/src/coralnpu/prod:" + module)
        for core, module in [("scalar", "CoreMiniAxi"), ("rvv", "RvvCoreMiniAxi"), ("vme", "VmeCoreMiniAxi")]
    ]
    features = list(CORE_FEATURES)

    # Bit 0 is highmem, the rest select features, 0 is the stock core above
    for mask in range(1, 2 << len(features)):
        highmem = bool(mask & 1)
        chosen = [feature for i, feature in enumerate(features) if mask & (2 << i)]
        for core, (prefix, core_flags) in _VECTOR_CORES.items():
            name = prefix + "".join([CORE_FEATURES[feature][0] for feature in chosen])
            gen_flags = ["--moduleName=" + name] + core_flags
            if highmem:
                gen_flags += HIGHMEM_GEN_FLAGS
            for feature in chosen:
                gen_flags += CORE_FEATURES[feature][1]
            module = name + ("Highmem" if highmem else "") + "Axi"
            variants.append(_variant(core, module, "//hdl/chisel:" + module, highmem, chosen, gen_flags))
    return variants
