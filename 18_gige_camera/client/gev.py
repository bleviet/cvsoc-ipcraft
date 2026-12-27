#!/usr/bin/env python3
"""Minimal GigE Vision client: GVCP control and a GVSP frame receiver.

Used by the camd tests and as a debugging tool. It is not a replacement for
Aravis, which is the M1 acceptance client.

  python3 client/gev.py discover                       # search every interface
  python3 client/gev.py --host 127.0.0.1 discover
  python3 client/gev.py --host 127.0.0.1 xml > camera.xml
  python3 client/gev.py --host 192.168.1.100 registers temporal_denoise
  python3 client/gev.py --host 127.0.0.1 grab --frames 3 --save frame.pgm
"""

import argparse
import select
import socket
import struct
import sys
import time

GVCP_PORT = 3956
DISCOVERY, READREG, WRITEREG, READMEM, WRITEMEM = 0x0002, 0x0080, 0x0082, 0x0084, 0x0086

SUCCESS = 0x0000
NOT_IMPLEMENTED = 0x8001
INVALID_PARAMETER = 0x8002
INVALID_ADDRESS = 0x8003
WRITE_PROTECT = 0x8004
BAD_ALIGNMENT = 0x8005
ACCESS_DENIED = 0x8006
BUSY = 0x8007
ERROR = 0x8FFF

BS_CCP, BS_HEARTBEAT, BS_FIRST_URL = 0x0A00, 0x0938, 0x0200
BS_SCP0, BS_SCPS0, BS_SCDA0, BS_SCSP0 = 0x0D00, 0x0D04, 0x0D18, 0x0D1C
SCPS_FIRE, SCPS_DO_NOT_FRAGMENT, SCPS_SIZE = 1 << 31, 1 << 30, 0xFFFF   # bits of SCPS
PACKET_SIZE = 1500                                 # fits everywhere
IP_UDP_OVERHEAD = 28                               # counted in the packet size
CCP_CONTROL = 0x2
MAX_WRITEMEM = 536                                 # bytes in one packet
# Some frames of the largest size, for moments in which the program does not get to read
# (the viewer also sends the images to the browser)
RECEIVE_BUFFER = 64 << 20

REG = dict(WIDTH_MAX=0x10000, HEIGHT_MAX=0x10004, WIDTH=0x10008, HEIGHT=0x1000C,
           OFFSET_X=0x10010, OFFSET_Y=0x10014, PIXEL_FORMAT=0x10018,
           PAYLOAD_SIZE=0x1001C, ACQ_MODE=0x10020, ACQ_START=0x10024,
           ACQ_STOP=0x10028, FRAME_RATE=0x1002C, TEST_PATTERN=0x10030,
           TL_PARAMS_LOCKED=0x10034, FRAMES_SENT=0x10038, FRAME_RATE_MAX=0x1003C,
           CAPTURE_OVERFLOWS=0x10040, CAPTURE_BAD_FRAMES=0x10044,
           BINNING=0x10048, BINNING_SKIP_ROWS=0x1004C,
           SENSOR_WIDTH=0x10050, SENSOR_HEIGHT=0x10054,
           DIGITAL_BINNING=0x10058, COLOR_CORRECTION=0x1005C, GAMMA_SRGB=0x10060,
           NOISE_REDUCTION=0x10064, EXPOSURE_AUTO=0x10068, EXPOSURE_TIME=0x1006C,
           EXPOSURE_TIME_MAX=0x10070, GAIN=0x10074, EXPOSURE_AUTO_TARGET=0x10078,
           BALANCE_WHITE_AUTO=0x1007C, BALANCE_RATIO_RED=0x10080, BALANCE_RATIO_BLUE=0x10084,
           HDMI_MODE=0x10088, HDMI_LINEAR=0x1008C, HDMI_MIRROR=0x10090, FOCUS_AID=0x10094,
           FOCUS_MEASURE=0x10098, SENSOR_PIXEL_CLOCK=0x1009C, FPGA_AVAILABLE=0x100A0,
           CAPTURE_FRAMES=0x100A4,
           FILE_SELECTOR=0x100A8, FILE_OPERATION=0x100AC, FILE_EXECUTE=0x100B0,
           FILE_OPEN_MODE=0x100B4, FILE_OFFSET=0x100B8, FILE_LENGTH=0x100BC,
           FILE_STATUS=0x100C0, FILE_RESULT=0x100C4, FILE_SIZE=0x100C8,
           FIRMWARE_INSTALL=0x100CC, COLUMN_CORRECTION=0x100D0,
           DEFECT_CORRECTION=0x100D4, DEFECT_PIXELS=0x100D8, VIGNETTING_CORRECTION=0x100DC,
           VIGNETTING_CALIBRATE=0x100E0, VIGNETTING_STATUS=0x100E4, SHARPNESS=0x100E8,
           TONE_MAPPING=0x100EC, COLOR_TABLE=0x100F0, COLOR_TABLE_LOADED=0x100F4,
           EXPOSURE_METERING=0x100F8, BALANCE_METHOD=0x100FC, COLOR_TEMPERATURE=0x10100,
           HISTOGRAM=0x60000,
           FILE_BUFFER=0x40000)   # used by firmware.py

# The names of the settings in the GenICam description: name -> (register, type, unit)
FEATURES = {
    "PixelFormat": ("PIXEL_FORMAT", int, ""), "TestPattern": ("TEST_PATTERN", int, ""),
    "Width": ("WIDTH", int, ""), "Height": ("HEIGHT", int, ""),
    "OffsetX": ("OFFSET_X", int, ""), "OffsetY": ("OFFSET_Y", int, ""),
    "BinningHorizontal": ("BINNING", int, ""), "BinningSkipRows": ("BINNING_SKIP_ROWS", int, ""),
    "DigitalBinning": ("DIGITAL_BINNING", int, ""),
    "ColorCorrectionEnable": ("COLOR_CORRECTION", int, ""), "GammaSRGB": ("GAMMA_SRGB", int, ""),
    "ColumnCorrection": ("COLUMN_CORRECTION", int, ""),
    "NoiseReduction": ("NOISE_REDUCTION", int, ""),
    "DefectCorrection": ("DEFECT_CORRECTION", int, ""), "DefectPixels": ("DEFECT_PIXELS", int, ""),
    "VignettingCorrection": ("VIGNETTING_CORRECTION", int, ""),
    "VignettingCalibrate": ("VIGNETTING_CALIBRATE", int, ""),
    "VignettingStatus": ("VIGNETTING_STATUS", int, ""),
    "Sharpness": ("SHARPNESS", int, ""), "ToneMapping": ("TONE_MAPPING", int, ""),
    "ColorTable": ("COLOR_TABLE", int, ""), "ColorTableLoaded": ("COLOR_TABLE_LOADED", int, ""),
    "AcquisitionFrameRate": ("FRAME_RATE", float, "Hz"),
    "ExposureAuto": ("EXPOSURE_AUTO", int, ""),
    "ExposureAutoTarget": ("EXPOSURE_AUTO_TARGET", int, ""),
    "ExposureAutoMetering": ("EXPOSURE_METERING", int, ""),
    "ExposureTime": ("EXPOSURE_TIME", float, "us"), "Gain": ("GAIN", float, ""),
    "BalanceWhiteAuto": ("BALANCE_WHITE_AUTO", int, ""),
    "BalanceWhiteAutoMethod": ("BALANCE_METHOD", int, ""),
    "ColorTemperature": ("COLOR_TEMPERATURE", float, "K"),
    "BalanceRatioRed": ("BALANCE_RATIO_RED", float, ""),
    "BalanceRatioBlue": ("BALANCE_RATIO_BLUE", float, ""),
    "HdmiMode": ("HDMI_MODE", int, ""), "HdmiLinear": ("HDMI_LINEAR", int, ""),
    "HdmiMirror": ("HDMI_MIRROR", int, ""), "FocusAid": ("FOCUS_AID", int, ""),
    "FocusMeasure": ("FOCUS_MEASURE", float, ""),
    "SensorPixelClock": ("SENSOR_PIXEL_CLOCK", float, "Hz"),
}

MONO8, BAYER_GR8, RGB8 = 0x01080001, 0x01080008, 0x02180014


class GevError(Exception):
    def __init__(self, status, what):
        super().__init__(f"{what}: status 0x{status:04x}")
        self.status = status


def cstr(raw):
    return raw.split(b"\0", 1)[0].decode(errors="replace")


def parse_discovery(data):
    """Fields of a discovery ack payload (bootstrap registers 0 to 0xF8)."""
    version, mode, mac_hi, mac_lo = struct.unpack(">IIII", data[0:16])
    return {
        "version": f"{version >> 16}.{version & 0xFFFF}",
        "device_mode": mode,
        "mac": f"{mac_hi:04x}{mac_lo:08x}",
        "ip": socket.inet_ntoa(data[0x24:0x28]),
        "mask": socket.inet_ntoa(data[0x34:0x38]),
        "manufacturer": cstr(data[0x48:0x68]),
        "model": cstr(data[0x68:0x88]),
        "device_version": cstr(data[0x88:0xA8]),
        "info": cstr(data[0xA8:0xD8]),
        "serial": cstr(data[0xD8:0xE8]),
        "user_name": cstr(data[0xE8:0xF8]),
    }


def local_ips():
    """IPv4 addresses of this PC's network interfaces (best effort, no loopback)."""
    ips = set()
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ips.add(info[4][0])
    except OSError:
        pass
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("192.0.2.1", 9))           # no packet is sent
        ips.add(probe.getsockname()[0])
    except OSError:
        pass
    finally:
        probe.close()
    return sorted(ip for ip in ips if not ip.startswith("127.") and ip != "0.0.0.0")


def discover_all(port=GVCP_PORT, timeout=1.0):
    """Broadcast a discovery command on every interface.

    Returns one dict per camera (see parse_discovery) with two more keys:
    "addr", the address the ack came from, and "local_ip", the interface it
    arrived on ("" if unknown). A camera only shows up if its address is in
    the subnet of one of this PC's interfaces.
    """
    pkt = struct.pack(">BBHHH", 0x42, 0x11, DISCOVERY, 0, 0xFFFF)
    socks = []
    for ip in [""] + local_ips():
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            s.bind((ip, 0))
            s.sendto(pkt, ("255.255.255.255", port))
            socks.append((ip, s))
        except OSError:
            s.close()
    found = {}
    deadline = time.monotonic() + timeout
    try:
        while socks:
            left = deadline - time.monotonic()
            if left <= 0:
                break
            ready, _, _ = select.select([s for _, s in socks], [], [], left)
            for ip, s in socks:
                if s not in ready:
                    continue
                try:
                    data, addr = s.recvfrom(2048)
                except OSError:
                    continue
                if len(data) < 8 + 0xF8 or struct.unpack(">HH", data[:4]) != (SUCCESS, DISCOVERY + 1):
                    continue
                cam = parse_discovery(data[8:])
                cam.update(addr=addr[0], local_ip=ip)
                if ip or addr[0] not in found:
                    found[addr[0]] = cam
    finally:
        for _, s in socks:
            s.close()
    return list(found.values())


class Gvcp:
    """GVCP client bound to one local UDP port (the control channel identity)."""

    def __init__(self, host, port=GVCP_PORT, timeout=0.5):
        self.addr = (host, port)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("0.0.0.0", 0))
        self.sock.settimeout(timeout)
        self.req_id = 0

    def close(self):
        self.sock.close()

    def command(self, cmd, payload=b"", retries=3):
        """Send a command and return (status, ack payload)."""
        self.req_id = self.req_id % 0xFFFF + 1
        pkt = struct.pack(">BBHHH", 0x42, 0x01, cmd, len(payload), self.req_id) + payload
        for _ in range(retries):
            self.sock.sendto(pkt, self.addr)
            try:
                while True:
                    data, _ = self.sock.recvfrom(2048)
                    status, ack_cmd, alen, ack_id = struct.unpack(">HHHH", data[:8])
                    if ack_id == self.req_id and ack_cmd == cmd + 1:
                        return status, data[8:8 + alen]
            except socket.timeout:
                continue
        raise TimeoutError(f"no ack for command 0x{cmd:04x}")

    def discover(self):
        status, data = self.command(DISCOVERY)
        if status != SUCCESS:
            raise GevError(status, "discovery")
        return parse_discovery(data)

    def read_regs(self, *addrs):
        status, data = self.command(READREG, b"".join(struct.pack(">I", a) for a in addrs))
        if status != SUCCESS:
            raise GevError(status, f"READREG {[hex(a) for a in addrs]}")
        return list(struct.unpack(f">{len(addrs)}I", data))

    def read_reg(self, addr):
        return self.read_regs(addr)[0]

    def write_reg(self, addr, value):
        status, _ = self.command(WRITEREG, struct.pack(">II", addr, value & 0xFFFFFFFF))
        if status != SUCCESS:
            raise GevError(status, f"WRITEREG 0x{addr:x}")

    def write_regs(self, *pairs):
        """Several (address, value) in one packet, written in this order."""
        status, _ = self.command(WRITEREG, b"".join(struct.pack(">II", *p) for p in pairs))
        if status != SUCCESS:
            raise GevError(status, f"WRITEREG {[hex(a) for a, _ in pairs]}")

    def read_float(self, addr):
        return struct.unpack(">f", struct.pack(">I", self.read_reg(addr)))[0]

    def write_float(self, addr, value):
        self.write_reg(addr, struct.unpack(">I", struct.pack(">f", value))[0])

    def get(self, feature):
        reg, kind, _ = FEATURES[feature]
        return (self.read_float if kind is float else self.read_reg)(REG[reg])

    def set(self, feature, value):
        reg, kind, _ = FEATURES[feature]
        (self.write_float if kind is float else self.write_reg)(REG[reg], kind(value))

    def read_mem(self, addr, count):
        out = b""
        while len(out) < count:
            n = min(512, count - len(out))
            n4 = (n + 3) & ~3
            status, data = self.command(READMEM, struct.pack(">IHH", addr + len(out), 0, n4))
            if status != SUCCESS:
                raise GevError(status, f"READMEM 0x{addr + len(out):x}")
            out += data[4:4 + n]
        return out

    def write_mem(self, addr, data):
        for start in range(0, len(data), MAX_WRITEMEM):
            status, _ = self.command(WRITEMEM, struct.pack(">I", addr + start) +
                                     data[start:start + MAX_WRITEMEM])
            if status != SUCCESS:
                raise GevError(status, f"WRITEMEM 0x{addr + start:x}")

    def take_control(self):
        self.write_reg(BS_CCP, CCP_CONTROL)

    def release(self):
        self.write_reg(BS_CCP, 0)

    def xml(self):
        """Fetch the GenICam XML named by the first URL ("Local:name;addr;len")."""
        url = cstr(self.read_mem(BS_FIRST_URL, 512))
        if not url.lower().startswith("local:"):
            raise ValueError(f"unsupported XML URL {url!r}")
        name, addr, length = url[6:].split(";")
        return name, self.read_mem(int(addr, 16), int(length, 16))

    def fpga_cores(self):
        """The FPGA cores whose registers this camera shows (see genicam.py), or []."""
        import genicam                     # not above: Python on the board has no XML
        try:
            if not self.read_reg(REG["FPGA_AVAILABLE"]):
                return []
        except GevError as e:
            if e.status != INVALID_ADDRESS:
                raise
            return []                                  # camd from before these registers
        return genicam.fpga_cores(self.xml()[1])


class Gvsp:
    """Receives GVSP blocks on a local UDP port."""

    def __init__(self, bind_ip="0.0.0.0", timeout=2.0):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, RECEIVE_BUFFER)
        self.sock.bind((bind_ip, 0))
        self.sock.settimeout(timeout)
        self.port = self.sock.getsockname()[1]

    def close(self):
        self.sock.close()

    def recv_raw(self):
        return self.sock.recv(65536)

    def frames(self, count, timeout=10.0):
        """Return `count` complete frames as dicts (leader fields + data)."""
        done, cur = [], None
        deadline = time.monotonic() + timeout
        while len(done) < count:
            if time.monotonic() > deadline:
                raise TimeoutError(f"received {len(done)} of {count} frames")
            try:
                pkt = self.sock.recv(65536)
            except socket.timeout:
                continue
            status, block, info = struct.unpack(">HHI", pkt[:8])
            fmt, pid = info >> 24, info & 0xFFFFFF
            if fmt == 1:                                   # leader
                (_, ptype, ts_hi, ts_lo, pixfmt, w, h, ox, oy, _, _) = struct.unpack(
                    ">HHIIIIIIIHH", pkt[8:44])
                cur = dict(block_id=block, payload_type=ptype, timestamp=ts_hi << 32 | ts_lo,
                           pixel_format=pixfmt, width=w, height=h, offset_x=ox,
                           offset_y=oy, packets={}, status=status)
            elif cur is None or block != cur["block_id"]:
                continue                                   # joined mid-frame
            elif fmt == 3:                                 # payload
                cur["packets"][pid] = pkt[8:]
            elif fmt == 2:                                 # trailer
                ids = sorted(cur["packets"])
                cur["trailer_packet_id"] = pid
                cur["trailer_height"] = struct.unpack(">HHI", pkt[8:16])[2]
                cur["complete"] = ids == list(range(1, pid))
                cur["packet_sizes"] = [len(cur["packets"][i]) for i in ids]
                cur["data"] = b"".join(cur["packets"][i] for i in ids)
                del cur["packets"]
                done.append(cur)
                cur = None
        return done


def open_firewall(gvcp, gvsp):
    """One packet to the port that the stream comes from lets the stream in
    through a stateful firewall (Windows Defender, NAT)."""
    source_port = gvcp.read_reg(BS_SCSP0) & 0xFFFF
    if source_port:                                    # 0: a camd that does not tell
        try:
            gvsp.sock.sendto(b"\0" * 8, (gvcp.addr[0], source_port))
        except OSError:
            pass


def find_packet_size(gvcp, dest_ip, tries=3):
    """The camera's largest packet if one arrives here in one piece, else 1500. That
    depends on the MTU of the camera, of this PC's adapter and of a switch between them.
    Not while a stream is running."""
    gvcp.write_reg(BS_SCPS0, SCPS_SIZE)                    # the camera takes its largest
    largest = gvcp.read_reg(BS_SCPS0) & SCPS_SIZE
    found = min(largest, PACKET_SIZE)
    rx = Gvsp(timeout=0.2)
    try:
        gvcp.write_reg(BS_SCDA0, struct.unpack(">I", socket.inet_aton(dest_ip))[0])
        gvcp.write_reg(BS_SCP0, rx.port)
        open_firewall(gvcp, rx)
        for _ in range(tries if largest > found else 0):   # one may get lost
            gvcp.write_reg(BS_SCPS0, SCPS_FIRE | SCPS_DO_NOT_FRAGMENT | largest)
            try:
                if len(rx.recv_raw()) == largest - IP_UDP_OVERHEAD:
                    found = largest
                    break
            except OSError:                                # timeout
                pass
    finally:
        rx.close()
        gvcp.write_reg(BS_SCP0, 0)
        gvcp.write_reg(BS_SCPS0, found)
    return found


def start_stream(gvcp, gvsp, dest_ip, packet_size=None):
    """packet_size None: the largest that arrives here."""
    gvcp.write_reg(BS_SCPS0, packet_size or find_packet_size(gvcp, dest_ip))
    gvcp.write_reg(BS_SCDA0, struct.unpack(">I", socket.inet_aton(dest_ip))[0])
    gvcp.write_reg(BS_SCP0, gvsp.port)
    open_firewall(gvcp, gvsp)
    gvcp.write_reg(REG["ACQ_START"], 1)


def stop_stream(gvcp):
    gvcp.write_reg(REG["ACQ_STOP"], 1)
    gvcp.write_reg(BS_SCP0, 0)


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", help="camera address (discover: omit to search every interface)")
    p.add_argument("--port", type=int, default=GVCP_PORT)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("discover")
    sub.add_parser("xml")
    g = sub.add_parser("grab")
    g.add_argument("--frames", type=int, default=1)
    g.add_argument("--packet-size", type=int,
                   help="GVSP packet size (default: the largest that arrives here)")
    g.add_argument("--save", help="write the last frame as a PGM file")
    g = sub.add_parser("get", help="read settings, e.g. get ExposureTime Gain")
    g.add_argument("feature", nargs="*", metavar="FEATURE", help="default: all")
    g = sub.add_parser("set", help="change settings, e.g. set ExposureAuto=0 ExposureTime=20000")
    g.add_argument("setting", nargs="+", metavar="FEATURE=VALUE")
    g = sub.add_parser("registers", help="show the registers of the FPGA cores")
    g.add_argument("core", nargs="*", metavar="CORE", help="default: all")
    args = p.parse_args()

    settings = [s.partition("=")[::2] for s in getattr(args, "setting", [])]
    for name in [n for n, _ in settings] + getattr(args, "feature", []):
        if name not in FEATURES:
            p.error(f"no setting {name}. There are: {', '.join(FEATURES)}")
    for name, value in settings:
        try:
            FEATURES[name][1](value)
        except ValueError:
            p.error(f"{name}={value}: not a number")

    if not args.host:
        if args.cmd != "discover":
            p.error("--host is required")
        cams = discover_all(args.port)
        for cam in cams:
            print(f"{cam['addr']:15} {cam['manufacturer']} {cam['model']} "
                  f"serial {cam['serial']} (via {cam['local_ip'] or 'default route'})")
        if not cams:
            print(f"no camera answered; searched from {', '.join(local_ips()) or 'no interface'}",
                  file=sys.stderr)
        return

    gvcp = Gvcp(args.host, args.port)
    if args.cmd == "discover":
        for k, v in gvcp.discover().items():
            print(f"{k:15} {v}")
    elif args.cmd == "xml":
        _, data = gvcp.xml()
        sys.stdout.write(data.decode())
    elif args.cmd == "get":
        for name in args.feature or FEATURES:
            try:
                gvcp.get(name)
            except GevError as e:              # an older camd does not have all of them
                if args.feature or e.status != INVALID_ADDRESS:
                    raise
                continue
            print(f"{name:22} {gvcp.get(name):g} {FEATURES[name][2]}".rstrip()
                  if FEATURES[name][1] is float else f"{name:22} {gvcp.get(name)}")
    elif args.cmd == "registers":
        import genicam
        cores = gvcp.fpga_cores()
        if not cores:
            sys.exit("This camera shows no FPGA registers: it is simulated, or runs an older camd.")
        names = [c["name"] for c in cores]
        for name in args.core:
            if name not in names:
                sys.exit(f"no core {name}. There are: {', '.join(names)}")
        for core in genicam.with_values(gvcp, [c for c in cores if c["name"] in (args.core or names)]):
            print(core["name"])
            for r in core["registers"]:
                fields = "  ".join(f"{f['name']}={f['value']}" for f in r["fields"])
                print(f"  0x{r['address']:05X}  {r['name']:16} 0x{r['value']:08X}  {fields}")
    elif args.cmd == "set":
        try:
            gvcp.take_control()
        except GevError as e:
            if e.status != ACCESS_DENIED:
                raise
            sys.exit("Another program controls the camera. Stop it first, for example the viewer.")
        try:
            for name, value in settings:
                try:
                    gvcp.set(name, value)
                except GevError as e:
                    sys.exit(f"{name}={value}: " + {
                        INVALID_PARAMETER: "the camera rejects this value",
                        WRITE_PROTECT: "the automatic sets it; switch that off first",
                    }.get(e.status, str(e)))
        finally:
            gvcp.release()
    elif args.cmd == "grab":
        gvsp = Gvsp()
        local_ip = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        local_ip.connect((args.host, args.port))
        gvcp.take_control()
        try:
            start_stream(gvcp, gvsp, local_ip.getsockname()[0], args.packet_size)
            frames = gvsp.frames(args.frames)
        finally:
            stop_stream(gvcp)
            gvcp.release()
        for f in frames:
            print(f"block {f['block_id']:5} {f['width']}x{f['height']} "
                  f"fmt 0x{f['pixel_format']:08x} ts {f['timestamp']} "
                  f"{'complete' if f['complete'] else 'INCOMPLETE'} {len(f['data'])} B")
        if args.save:
            f = frames[-1]
            with open(args.save, "wb") as out:
                out.write(b"P5\n%d %d\n255\n" % (f["width"], f["height"]) + f["data"])


if __name__ == "__main__":
    main()
