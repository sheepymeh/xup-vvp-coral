"""Run a CoralFlow test module's nexus_fpga target on the XUP card"""

import os
import runpy
from pathlib import Path

from coralnpu_test_utils.sim_backends import fpga_test_fixture

from tools.xup_fixture import XupFixture

# CoralFlow's runner looks the class up in this module when it creates a nexus_fpga fixture
fpga_test_fixture.FpgaTestFixture = XupFixture  # type: ignore[assignment, misc]

# Path in the runfiles tree, not Rlocation's: its manifest entries point outside the tree, where
# the test's own Rlocation calls fail to find their repository
main = Path(__file__).parents[2] / os.environ["XUP_CORALFLOW_MAIN"]
if not main.is_file():
    raise FileNotFoundError(main)
runpy.run_path(str(main), run_name="__main__")
