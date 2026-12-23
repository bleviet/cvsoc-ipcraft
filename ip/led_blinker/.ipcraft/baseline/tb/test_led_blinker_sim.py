"""cocotb tests for led_blinker, wrapped as individual pytest functions.

Each function here maps 1-to-1 to a @cocotb.test() in led_blinker_test.py,
so VS Code's Testing panel and ``pytest tb/`` both show them as separate tests.

Run all tests:            pytest tb/
Run one test:             pytest tb/ -k test_register_semantics
Use a different simulator: SIM=icarus pytest tb/

The HDL is compiled once by the ``sim_runner`` fixture in conftest.py.
"""


def test_basic_smoke(sim_runner):
    """Verify the DUT clocks and resets cleanly for 20 cycles."""
    sim_runner("test_basic_smoke")

