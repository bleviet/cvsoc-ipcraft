"""A serial port (UART) with 8 data bits, no parity and 1 stop bit, on Windows and Linux.

Needs no packages, like the rest of the viewer. Knows nothing about what is sent.
Everything that goes wrong is an OSError; its text is for the user.
"""

import glob
import os
import sys

READ_WAIT = 0.02            # seconds that read() waits for the first byte
WRITE_WAIT = 1              # seconds for one write()

if sys.platform == "win32":
    import ctypes
    import winreg
    from ctypes import wintypes

    _k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    _k32.CreateFileW.restype = wintypes.HANDLE
    _k32.CreateFileW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                                 wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE)
    _READ_WRITE, _OPEN_EXISTING = 0xC0000000, 3
    _INVALID = wintypes.HANDLE(-1).value
    _FOREVER = 0xFFFFFFFF
    _FILE_NOT_FOUND, _ACCESS_DENIED = 2, 5

    class _Dcb(ctypes.Structure):
        _fields_ = [("DCBlength", wintypes.DWORD), ("BaudRate", wintypes.DWORD), ("Flags", wintypes.DWORD),
                    ("wReserved", wintypes.WORD), ("XonLim", wintypes.WORD), ("XoffLim", wintypes.WORD),
                    ("ByteSize", ctypes.c_ubyte), ("Parity", ctypes.c_ubyte), ("StopBits", ctypes.c_ubyte),
                    ("Chars", ctypes.c_char * 5), ("wReserved1", wintypes.WORD)]
    # Binary, and DTR and RTS on. No flow control: the board has only TXD and RXD.
    _FLAGS = 1 << 0 | 1 << 4 | 1 << 12

    class _Timeouts(ctypes.Structure):
        _fields_ = [(name, wintypes.DWORD) for name in
                    ("ReadInterval", "ReadMultiplier", "ReadConstant", "WriteMultiplier", "WriteConstant")]

    for _name, *_types in (("GetCommState", ctypes.POINTER(_Dcb)), ("SetCommState", ctypes.POINTER(_Dcb)),
                           ("SetCommTimeouts", ctypes.POINTER(_Timeouts)),
                           ("SetupComm", wintypes.DWORD, wintypes.DWORD),
                           ("ClearCommError", ctypes.POINTER(wintypes.DWORD), wintypes.LPVOID),
                           ("ReadFile", wintypes.LPVOID, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD),
                            wintypes.LPVOID),
                           ("WriteFile", wintypes.LPCVOID, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD),
                            wintypes.LPVOID),
                           ("CloseHandle",)):
        getattr(_k32, _name).argtypes = (wintypes.HANDLE, *_types)
        getattr(_k32, _name).restype = wintypes.BOOL

    def ports():
        """The names of the ports, those with a chip of FTDI first: the board has one."""
        found = []
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\DEVICEMAP\SERIALCOMM") as key:
                for i in range(winreg.QueryInfoKey(key)[1]):
                    driver, name, _ = winreg.EnumValue(key, i)
                    found.append((r"\VCP" not in driver, len(name), name))
        except OSError:                    # the key exists only if there was a port
            pass
        return [name for *_, name in sorted(found)]

    class SerialPort:
        def __init__(self, name, baud):
            self._handle = _k32.CreateFileW(rf"\\.\{name}", _READ_WRITE, 0, None, _OPEN_EXISTING, 0, None)
            if self._handle == _INVALID:
                code = ctypes.get_last_error()
                if code == _ACCESS_DENIED:
                    raise OSError(f"{name} is in use by another program, for example PuTTY. Close it there first.")
                if code == _FILE_NOT_FOUND:
                    raise OSError(f"{name} does not exist. Is the USB cable plugged in?")
                raise ctypes.WinError(code)
            try:
                self._call("SetupComm", 1 << 16, 1 << 14)
                dcb = _Dcb(DCBlength=ctypes.sizeof(_Dcb))
                self._call("GetCommState", dcb)
                dcb.BaudRate, dcb.Flags, dcb.ByteSize, dcb.Parity, dcb.StopBits = baud, _FLAGS, 8, 0, 0
                self._call("SetCommState", dcb)
                # These values mean: what is there at once, otherwise wait for the first byte.
                self._call("SetCommTimeouts", _Timeouts(_FOREVER, _FOREVER, int(READ_WAIT * 1000),
                                                        0, WRITE_WAIT * 1000))
            except OSError:
                self.close()
                raise
            self._buffer = ctypes.create_string_buffer(4096)

        def _call(self, name, *args):
            if not getattr(_k32, name)(self._handle, *args):
                raise ctypes.WinError(ctypes.get_last_error())

        def read(self):
            n = wintypes.DWORD()
            self._call("ReadFile", self._buffer, len(self._buffer), n, None)
            if not n.value:                # a cable that was pulled can look like silence
                self._call("ClearCommError", wintypes.DWORD(), None)
            return self._buffer.raw[:n.value]

        def write(self, data):
            """Returns how many bytes the port has taken."""
            n = wintypes.DWORD()
            self._call("WriteFile", data, len(data), n, None)
            return n.value

        def close(self):
            _k32.CloseHandle(self._handle)

else:
    import errno
    import fcntl
    import select
    import termios

    def ports():
        """The names of the ports, those with a chip of FTDI first: the board has one."""
        names = glob.glob("/dev/ttyUSB*") + glob.glob("/dev/ttyACM*")
        ftdi = {os.path.realpath(link) for link in glob.glob("/dev/serial/by-id/*FTDI*")}
        return sorted(names, key=lambda name: (name not in ftdi, len(name), name))

    class SerialPort:
        def __init__(self, name, baud):
            speed = getattr(termios, f"B{baud}")
            try:
                self._fd = os.open(name, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
            except OSError as e:
                raise OSError({
                    errno.EACCES: f"You may not open {name}. Join its group: sudo usermod -aG dialout $USER, "
                                  "then log in again.",
                    errno.ENOENT: f"{name} does not exist. Is the USB cable plugged in?",
                    errno.EBUSY: f"{name} is in use by another program."}.get(e.errno, str(e))) from None
            try:
                fcntl.flock(self._fd, fcntl.LOCK_EX | fcntl.LOCK_NB)       # picocom and others ask for it
            except OSError:
                os.close(self._fd)
                raise OSError(f"{name} is in use by another program, for example picocom. "
                              "Close it there first.") from None
            try:
                attributes = termios.tcgetattr(self._fd)
                attributes[0:4] = (0, 0, termios.CS8 | termios.CREAD | termios.CLOCAL, 0)
                attributes[4] = attributes[5] = speed
                termios.tcsetattr(self._fd, termios.TCSANOW, attributes)
            except termios.error as e:                 # not an OSError
                self.close()
                raise OSError(f"{name} is not a serial port: {e}") from None

        def read(self):
            if not select.select([self._fd], [], [], READ_WAIT)[0]:
                return b""
            data = os.read(self._fd, 4096)
            if not data:
                raise OSError("the port is gone")
            return data

        def write(self, data):
            """Returns how many bytes the port has taken."""
            if not select.select([], [self._fd], [], WRITE_WAIT)[1]:
                return 0
            return os.write(self._fd, data)

        def close(self):
            os.close(self._fd)
