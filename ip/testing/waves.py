"""Waveforms of the simulations, in the formats that WAVES names.

    make test CORE=led_controller WAVES=1          # .ghw
    make test CORE=led_controller WAVES=ghw,vcd    # both, from the same run

GHW has all signals. VCD has no enumerations and no records, but nearly every viewer
reads it. FST is the smallest; GHDL 6.0.0-dev crashes if it writes FST and GHW together.
"""

import os

OPTIONS = {"ghw": "--wave", "vcd": "--vcd", "fst": "--fst"}


def wave_args(path):
    """The arguments for GHDL. `path` names the files, without the ending."""
    waves = os.environ.get("SIM_WAVES", "0")
    formats = {"0": [], "1": ["ghw"]}.get(waves, waves.split(","))
    unknown = set(formats) - set(OPTIONS)
    if unknown or {"ghw", "fst"} <= set(formats):
        raise ValueError(f"WAVES={waves}: use 0, 1 or a list of {', '.join(OPTIONS)}, not ghw and fst together")
    return [f"{OPTIONS[f]}={path}.{f}" for f in formats]
