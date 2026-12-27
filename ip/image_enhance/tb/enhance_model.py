"""Bit-exact model of image_enhance in NumPy integers. Images are arrays [y, x, channel] with
linear values from 0 to 4095, channels R, G, B."""

import numpy as np
from correction_model import CELLS_X, CELLS_Y, grid_steps, mesh_gain, positions

NODES = 17


def luma(image):
    return (image[..., 0] + 2 * image[..., 1] + image[..., 2]) >> 2


def blur(y):
    h, w = y.shape
    pad = np.pad(y, 2, mode="reflect")
    out = np.zeros_like(y)
    weights = (1, 4, 6, 4, 1)
    for j, a in enumerate(weights):
        for i, b in enumerate(weights):
            out += a * b * pad[j:j + h, i:i + w]
    return (out + 128) >> 8


def sharpen(image, amount, limit, offset, slope):
    y = luma(image)
    soft = blur(y)
    diff = y - soft
    edge = np.maximum(np.abs(diff) - offset - (soft * slope >> 8), 0)
    add = np.minimum(edge * amount >> 4, soft * limit >> 8)
    return np.clip(image + (np.sign(diff) * add)[..., None], 0, 4095)


def tone(image, nodes):
    """nodes[y][x] in 1/512"""
    h, w, _ = image.shape
    return np.minimum((image * mesh_gain(nodes, w, h)[..., None] + 4096) >> 13, 4095)


def tiles(image):
    """[row][column] -> (sum of the brightness, pixels)"""
    h, w, _ = image.shape
    step_x, step_y = grid_steps(w, h)
    x, y = positions(w, step_x)[0], positions(h, step_y)[0]
    bright = luma(image)
    return [[(int(bright[np.ix_(y == j, x == i)].sum()), int((y == j).sum() * (x == i).sum()))
             for i in range(CELLS_X)] for j in range(CELLS_Y)]


def bins(values):
    return np.where(values < 256, values >> 2,
                    np.where(values < 1024, 32 + (values >> 3), 128 + (values >> 5)))


def histogram(values):
    return np.bincount(bins(values).ravel(), minlength=256).tolist()


def color_lut(image, shaper, nodes):
    """shaper[4096] -> 0..4095, nodes[r, g, b, channel]"""
    shaped = np.asarray(shaper)[image]
    cube, frac = shaped >> 8, shaped & 0xFF
    order = np.argsort(-frac, axis=-1, kind="stable")          # the largest fraction first
    out = np.zeros_like(image)
    for index in np.ndindex(image.shape[:2]):
        corner = cube[index].copy()
        before = nodes[tuple(corner)]
        total = before * 256 + 128
        for axis in order[index]:
            corner[axis] += 1
            after = nodes[tuple(corner)]
            total = total + (after - before) * frac[index][axis]
            before = after
        out[index] = total >> 8
    return out
