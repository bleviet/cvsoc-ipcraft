"""Files on the camera, over its GigE Vision connection.

The features FileAccessControl of the GenICam standard: open a file, move its bytes through a
buffer, close it. firmware.py and color_table.py use this.
"""

import contextlib

import gev

FIRMWARE_UPDATE, FIRMWARE_STATUS, COLOR_TABLE = 0, 1, 2     # FileSelector
OPEN, CLOSE, READ, WRITE = range(4)            # FileOperationSelector
MODE_READ, MODE_WRITE = 0, 1                   # FileOpenMode
BUFFER_SIZE = 1 << 16                          # length of FileAccessBuffer


class FileError(Exception):
    """A message for the user."""


class Files:
    """The features FileAccessControl. `lock` is held for one operation at a time, so that
    other threads can use the control channel between them."""

    def __init__(self, gvcp, lock=None):
        self.gvcp, self.lock = gvcp, lock or contextlib.nullcontext()

    def _execute(self, file, operation, *more):
        """Returns (worked, FileOperationResult, FileSize)."""
        reg = gev.REG
        self.gvcp.write_regs((reg["FILE_SELECTOR"], file), (reg["FILE_OPERATION"], operation),
                             *more, (reg["FILE_EXECUTE"], 1))
        status, result, size = self.gvcp.read_regs(reg["FILE_STATUS"], reg["FILE_RESULT"],
                                                   reg["FILE_SIZE"])
        return status == 0, result, size

    def open(self, file, mode):
        """Returns False if the camera cannot open the file."""
        with self.lock:
            return self._execute(file, OPEN, (gev.REG["FILE_OPEN_MODE"], mode))[0]

    def close(self, file):
        with self.lock:
            return self._execute(file, CLOSE)[0]

    def write(self, file, data, progress=lambda done: None):
        for start in range(0, len(data), BUFFER_SIZE):
            part = data[start:start + BUFFER_SIZE]
            with self.lock:
                self.gvcp.write_mem(gev.REG["FILE_BUFFER"], part + b"\0" * (-len(part) % 4))
                worked, count, _ = self._execute(file, WRITE, (gev.REG["FILE_OFFSET"], start),
                                                 (gev.REG["FILE_LENGTH"], len(part)))
            if not worked or count != len(part):
                raise FileError("the camera could not store the file")
            progress(start + len(part))

    def read(self, file):
        data = b""
        while True:
            with self.lock:
                worked, count, _ = self._execute(file, READ, (gev.REG["FILE_OFFSET"], len(data)),
                                                 (gev.REG["FILE_LENGTH"], BUFFER_SIZE))
                if not worked:
                    raise FileError("the camera could not read the file")
                if not count:
                    return data
                data += self.gvcp.read_mem(gev.REG["FILE_BUFFER"], count)
