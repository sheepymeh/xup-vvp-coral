"""Upstream CoralFlow tests on the XUP card"""

load("@rules_python//python:defs.bzl", "py_binary")

def _runfiles_path(label):
    return "/".join([label.repo_name, label.package, label.name])

def xup_coralflow_test(name, test, src, elf = None, **kwargs):
    """Run an upstream coralflow_test's nexus_fpga target on the card

    Args:
      name: py_binary name, run with bazel run like CoralFlow's <name>_nexus_fpga
      test: Upstream coralflow_test label, its <name>_nexus_fpga target supplies sources and ELFs
      src: Test's main source, relative to its package, or a //package:file label in its repo
      elf: The coralflow_test's elf, relative to its package, passed as CORALFLOW_ELF
      **kwargs: Passed to py_binary
    """
    label = Label(test)
    if src.startswith("//"):
        main = Label("@@" + label.repo_name + src)
    else:
        main = label.same_package_label(src)
    env = {
        "CORALFLOW_HIGHMEM": "1",
        "CORALFLOW_SUITE": name,
        "CORALFLOW_TARGET": "nexus_fpga",
        "XUP_CORALFLOW_MAIN": _runfiles_path(main),
    }
    if elf:
        env["CORALFLOW_ELF"] = _runfiles_path(label.same_package_label(elf))
    py_binary(
        name = name,
        srcs = ["//tools:coralflow.py"],
        main = "//tools:coralflow.py",
        data = [label.same_package_label(label.name + "_nexus_fpga")],
        env = env,
        tags = ["manual"],
        deps = [
            "//tools:xup_fixture",
        ],
        **kwargs
    )
