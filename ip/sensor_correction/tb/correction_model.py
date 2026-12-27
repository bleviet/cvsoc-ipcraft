"""Bit-exact model of sensor_correction in NumPy integers. Images are arrays [y, x] with the
Bayer pattern G R / B G, values without the black level, 0 to 4095."""

import numpy as np

CELLS_X, CELLS_Y = 16, 12
RED, GREEN, BLUE = 0, 1, 2


def grid_steps(width, lines):
    return CELLS_X * 65536 // width, CELLS_Y * 65536 // lines


def positions(size, step):
    """Cell and 1/256 of a cell of every column (or row)."""
    p = (step >> 1) + step * np.arange(size, dtype=np.int64)
    return p >> 16, (p >> 8) & 0xFF


def mesh_gain(nodes, width, lines, steps=None):
    """Factors in 1/8192 for an image. nodes[y][x] in 1/512, 13 x 17."""
    nodes = np.asarray(nodes, dtype=np.int64)
    step_x, step_y = steps or grid_steps(width, lines)
    (cx, fx), (cy, fy) = positions(width, step_x), positions(lines, step_y)
    cy, fy = cy[:, None], fy[:, None]
    left = (nodes[cy, cx] * (256 - fy) + nodes[cy + 1, cx] * fy) >> 2
    right = (nodes[cy, cx + 1] * (256 - fy) + nodes[cy + 1, cx + 1] * fy) >> 2
    return (left * (256 - fx) + right * fx + 512) >> 10


def planes(shape):
    """The color of every pixel."""
    out = np.full(shape, GREEN)
    out[0::2, 1::2] = RED
    out[1::2, 0::2] = BLUE
    return out


def defects(image, offset, factor, keep_detail=False):
    """(corrected image, mask of the defects)"""
    image = np.asarray(image, dtype=np.int64)
    h, w = image.shape
    pad = np.pad(image, 2, mode="reflect")

    def at(dy, dx):
        return pad[2 + dy:2 + dy + h, 2 + dx:2 + dx + w]

    pairs = [(at(0, -2), at(0, 2)), (at(-2, 0), at(2, 0)),
             (at(-2, -2), at(2, 2)), (at(-2, 2), at(2, -2))]
    ranked = np.sort(np.array([v for pair in pairs for v in pair]), axis=0)
    low, high = ranked[1], ranked[-2]
    diffs = np.array([np.abs(a - b) for a, b in pairs])
    means = np.array([(a + b) >> 1 for a, b in pairs])
    # The first pair of the smallest difference
    mean = np.take_along_axis(means, np.argmin(diffs, axis=0)[None], axis=0)[0]
    bright = image > high + offset + (high * factor >> 4)
    dark = image < low - offset - (low * factor >> 4)
    if keep_detail:
        # 8 times how far the direct neighbors are above their own surroundings
        inner = at(0, -1) + at(0, 1) + at(-1, 0) + at(1, 0)
        outer = sum(at(a * dy, b * dx) for a in (-1, 1) for b in (-1, 1) for dy, dx in ((2, 1), (1, 2)))
        rise = 2 * inner - outer
        excess = np.where(planes(image.shape) == GREEN, 1, 2) * (image - mean)
        bright &= rise <= excess
        dark &= rise >= excess
    mask = bright | dark
    return np.where(mask, mean, image), mask


def vignetting(image, nodes):
    """nodes[color][y][x] in 1/512"""
    h, w = image.shape
    gains = np.array([mesh_gain(n, w, h) for n in nodes])
    gain = np.take_along_axis(gains, planes(image.shape)[None], axis=0)[0]
    return np.minimum((image * gain + 4096) >> 13, 4095)


def zones(image, sat, level, red, blue):
    """[zone row][zone column] -> (sum of red, of green, of blue, cells, saturated cells).
    red, blue = (min, max) in 1/256 of green."""
    h, w = image.shape
    step_x, step_y = grid_steps(w, h)
    g = (image[0::2, 0::2] + image[1::2, 1::2]) >> 1
    r, b = image[0::2, 1::2], image[1::2, 0::2]
    bad = sat[0::2, 0::2] | sat[0::2, 1::2] | sat[1::2, 0::2] | sat[1::2, 1::2]
    good = ~bad & (g >= level) & (r * 256 >= g * red[0]) & (r * 256 <= g * red[1]) & \
        (b * 256 >= g * blue[0]) & (b * 256 <= g * blue[1])
    zx = positions(w, step_x)[0][1::2] >> 1               # that of the lower right pixel
    zy = positions(h, step_y)[0][1::2] >> 1
    out = []
    for j in range(CELLS_Y // 2):
        row = []
        for i in range(CELLS_X // 2):
            part = np.ix_(zy == j, zx == i)
            ok = good[part]
            row.append((int(r[part][ok].sum()), int(g[part][ok].sum()), int(b[part][ok].sum()),
                        int(ok.sum()), int(bad[part].sum())))
        out.append(row)
    return out
