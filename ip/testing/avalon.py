"""Avalon-MM helpers for the behavior tests: a register master and a memory."""

import json
import os
import pathlib
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge


async def start(dut):
    """Start the 50 MHz clock and reset the core."""
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    dut.rst.value = 1
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst.value = 0
    await RisingEdge(dut.clk)


class Registers:
    """Access the `csr` interface by the names in the memory map.

    await regs.write("CTRL", START=1, MODE=1)
    status = await regs.read("STATUS")        # {"DONE": 1, "ERROR": 0, ...}
    """

    def __init__(self, dut):
        self.dut = dut
        # The simulation runs in tb/, where IPCraft puts the manifest.
        manifest = json.loads(pathlib.Path(os.getcwd(), "verification_manifest.json").read_text())
        self.registers = {reg["name"]: reg for reg in manifest["registers"]}
        dut.avs_read.value = 0
        dut.avs_write.value = 0
        dut.avs_byteenable.value = 0xF

    async def write(self, name, **fields):
        reg = self.registers[name]
        by_name = {field["name"]: field for field in reg["fields"]}
        value = 0
        for field, bits in fields.items():
            value |= bits << by_name[field]["bitOffset"]
        await FallingEdge(self.dut.clk)
        self.dut.avs_address.value = reg["offset"] >> 2
        self.dut.avs_writedata.value = value
        self.dut.avs_write.value = 1
        await FallingEdge(self.dut.clk)
        self.dut.avs_write.value = 0

    async def read(self, name):
        reg = self.registers[name]
        await FallingEdge(self.dut.clk)
        self.dut.avs_address.value = reg["offset"] >> 2
        self.dut.avs_read.value = 1
        await FallingEdge(self.dut.clk)
        self.dut.avs_read.value = 0
        word = int(self.dut.avs_readdata.value)
        return {
            field["name"]: (word & field["mask"]) >> field["bitOffset"]
            for field in reg["fields"]
        }


class Memory:
    """A memory behind the `avm_` master port, with random wait states.

    Checks that a request does not change while waitrequest is high, and that
    the master ends a read request when it is accepted.
    """

    def __init__(self, dut, seed=1, max_wait=3, max_latency=5):
        self.dut = dut
        self.words = {}
        self.writes = 0
        self.reads = 0
        self.random = random.Random(seed)
        self.max_wait = max_wait
        self.max_latency = max_latency
        dut.avm_waitrequest.value = 1
        dut.avm_readdatavalid.value = 0
        dut.avm_readdata.value = 0
        cocotb.start_soon(self._serve())

    def _request(self):
        dut = self.dut
        return tuple(int(s.value) for s in (
            dut.avm_read, dut.avm_write, dut.avm_address, dut.avm_writedata))

    async def _serve(self):
        dut = self.dut
        while True:
            await FallingEdge(dut.clk)
            if not (int(dut.avm_read.value) or int(dut.avm_write.value)):
                # An idle slave may show either level.
                dut.avm_waitrequest.value = self.random.randint(0, 1)
                continue
            dut.avm_waitrequest.value = 1
            request = self._request()
            for _ in range(self.random.randint(0, self.max_wait)):
                await FallingEdge(dut.clk)
                assert self._request() == request, "request changed during waitrequest"
            dut.avm_waitrequest.value = 0
            read, _, address, data = request
            await RisingEdge(dut.clk)
            if not read:
                self.words[address] = data
                self.writes += 1
                continue
            self.reads += 1
            await FallingEdge(dut.clk)
            # One read at a time: do not accept the next one before the answer.
            dut.avm_waitrequest.value = 1
            for _ in range(self.random.randint(0, self.max_latency)):
                assert not int(dut.avm_read.value), "read request kept after it was accepted"
                await FallingEdge(dut.clk)
            dut.avm_readdata.value = self.words.get(address, 0)
            dut.avm_readdatavalid.value = 1
            await FallingEdge(dut.clk)
            dut.avm_readdatavalid.value = 0
