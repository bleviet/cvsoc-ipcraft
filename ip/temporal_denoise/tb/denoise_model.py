"""What temporal_denoise calculates, bit by bit.

The names and the numbers are those of rtl/denoise_pkg.vhd, denoise_filter.vhd and
denoise_noise.vhd; the reasons are explained there.
"""

import math

import numpy as np

BLOCK, ROWS = 5, 4
MOTION = (25, 26, 28, 29, 31, 33, 34, 36)

SPREAD = [round(math.sqrt(4096 + 4096 // max(1, n))) for n in range(32)]
UNSPREAD = [(65536 * 64 // 40 + s // 2) // s for s in SPREAD]


def share_of(frames, motion):
    f = max(1, frames)
    return (256 * (8 + (f - 1) * motion) + 4 * f) // (8 * f)


def worth_of(frames, motion):
    f = max(1, frames)
    part = 8 + (f - 1) * motion
    return (16 * f + part) // (2 * part)


class Noise:
    """denoise_noise: the change of a pixel by noise, for 16 levels of brightness."""

    def __init__(self):
        self.levels = [64] * 16
        self.typical = 0
        self.clear()

    def clear(self):
        self.space = np.zeros((16, 128), int)
        self.time = np.zeros((16, 128), int)

    @staticmethod
    def quantile(bins):
        above = np.nonzero(np.cumsum(bins) > (bins.sum() * 77 >> 8))[0]
        return int(above[0]) if len(above) else 127

    def finish(self):
        known, last, most = False, 0, 0
        for level in range(16):
            space, time = self.space[level], self.time[level]
            v = (2 * self.quantile(space) + 1) * 107 >> 6
            if time.sum() >= 32:
                v = min(v, (2 * self.quantile(time) + 1) * 71 >> 6)
            v = max(6, v)
            if space.sum() >= 32:
                self.levels[level] = last = v
                if not known:
                    self.levels[:level] = [v] * level
                known = True
                if space.sum() > most:
                    most, self.typical = space.sum(), v
            elif known:
                self.levels[level] = last
        self.clear()


class Denoiser:
    def __init__(self):
        self.average = None         # (pixels, frames per block)
        self.noise = Noise()
        self.random = 0xACE1

    def _random(self):
        r = self.random
        bit = (r >> 15 ^ r >> 13 ^ r >> 12 ^ r >> 10) & 1
        self.random = (r << 1 | bit) & 0xFFFF
        return r & 0xFF

    def frame(self, new, strength, enable=True, readable=None):
        """Filter one frame, an array of lines. `readable`: so many words of the
        average came in time (default: all)."""
        h, w = new.shape
        limit = max(1, strength)
        old = self.average if enable and self.average and self.average[0].shape == new.shape else None
        self.averaged = old is not None
        per_line = -(-w // BLOCK)
        out = np.empty_like(new)
        frames = np.ones((-(-h // ROWS), per_line), int)
        self.motion = 0
        shares = np.empty_like(frames)
        for by in range(frames.shape[0]):
            share, worth = 256, 1
            for bx in range(per_line):
                y, x = ROWS * by, BLOCK * bx
                cur = new[y:y + ROWS, x:x + BLOCK]
                rows, cols = cur.shape
                fresh = old is None or (readable is not None and
                                        (y + rows - 1) * per_line + bx >= readable)
                avg = cur if fresh else old[0][y:y + ROWS, x:x + BLOCK]
                if cols == BLOCK:
                    twice = {1: 2, 2: 1, 3: 1, 4: 0}[rows]
                    change = int(np.abs(cur - avg).sum()) << twice
                    beside = int(np.abs(cur[:, 2:] - cur[:, :-2]).sum()) << twice
                    level = min(15, (int(avg.sum()) << twice) * 51 >> 18)
                    n = 1 if fresh else min(int(old[1][by, bx]), limit)
                    index = 2 * limit - 1 if n >= limit else n
                    if rows == ROWS:
                        self.noise.space[level, min(127, beside * 1931 >> 16)] += 1
                        if not fresh:
                            self.noise.time[level, min(127, change * UNSPREAD[index] >> 16)] += 1
                    usual = 5 * self.noise.levels[level] * SPREAD[index]
                    motion = sum(change * 256 > usual * c for c in MOTION)
                    f = min(n + 1, limit)
                    share, worth = (256, 1) if fresh else (share_of(f, motion), worth_of(f, motion))
                    self.motion += motion > 0 and not fresh
                shares[by, bx], frames[by, bx] = share, worth
        for y in range(h):
            for x in range(w):
                a = int(new[y, x] if old is None or (readable is not None and
                        y * per_line + x // BLOCK >= readable) else old[0][y, x])
                d = int(new[y, x]) - a
                out[y, x] = a + (d * int(shares[y // ROWS, x // BLOCK]) + self._random() >> 8)
        self.noise.finish()
        self.average = (out.copy(), frames) if enable else None
        return out

    def words(self):
        """The average as it is in the memory."""
        pixels, frames = self.average
        h, w = pixels.shape
        padded = np.zeros((h, -(-w // BLOCK) * BLOCK), int)
        padded[:, :w] = pixels
        return [int(frames[y // ROWS, bx]) << 60 |
                sum(int(padded[y, BLOCK * bx + i]) << 12 * i for i in range(BLOCK))
                for y in range(h) for bx in range(padded.shape[1] // BLOCK)]
