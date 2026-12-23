"""Compare the registers of a core with its .mm.yml.

For cores with a hand-written register decoder (scaffold pack cvsoc-rtl). For the
others IPCraft generates both the decoder and its test from the same file.

    await check_register_map(csr.read, csr.write, __file__, skip=["CTRL"])

`read(word)` and `write(word, value)` access a 32-bit register by its index.
"""

import pathlib

import yaml


def load(test_file):
    core = pathlib.Path(test_file).resolve().parent.parent
    maps = yaml.safe_load((core / f"{core.name}.mm.yml").read_text())
    return maps[0]["addressBlocks"][0]["registers"]


def mask(field):
    high, low = map(int, field["bits"].strip("[]").split(":"))
    return (1 << (high + 1)) - (1 << low)


def documented(register):
    bits = 0
    for field in register["fields"]:
        bits |= mask(field)
    return bits


def field_value(field, word):
    return (word & mask(field)) // (mask(field) & -mask(field))


async def check_register_map(read, write, test_file, skip=(), reset_values=None):
    """`skip`: registers that start something when written. `reset_values`: those
    that depend on a parameter, by register name."""
    registers = load(test_file)
    index = {r["name"]: r["offset"] // 4 for r in registers}
    writable = {}
    for r in registers:
        fields = [f for f in r["fields"] if f["access"] == "read-write"]
        if fields and r["name"] not in skip:
            writable[r["name"]] = documented({"fields": fields})

    # 1. The reset values, and no bits that the map does not mention.
    for r in registers:
        if r["access"] == "write-only":
            continue
        word = await read(index[r["name"]])
        assert word & ~documented(r) == 0, f"{r['name']}: undocumented bits"
        for f in r["fields"]:
            if "resetValue" in f:
                want = (reset_values or {}).get(r["name"], f["resetValue"])
                assert field_value(f, word) == want, f"{r['name']}.{f['name']} after reset"

    # 2. Every writable field keeps what is written, and no register changes
    # another one. Some round a value to what the hardware can do, so compare
    # only that each field changes.
    async def snapshot():
        return {name: await read(index[name]) & bits for name, bits in writable.items()}

    for r in registers:
        name = r["name"]
        if name not in writable:
            continue
        before = await snapshot()
        await write(index[name], 0)
        zeros = await read(index[name])
        await write(index[name], 0xFFFFFFFF)
        ones = await read(index[name])
        assert ones & ~documented(r) == 0, f"{name}: undocumented bits"
        for f in r["fields"]:
            if f["access"] == "read-write":
                assert (zeros ^ ones) & mask(f), f"{name}.{f['name']} is not writable"
        after = await snapshot()
        others = [n for n in writable if n != name and before[n] != after[n]]
        assert not others, f"writing {name} changed {others}"
