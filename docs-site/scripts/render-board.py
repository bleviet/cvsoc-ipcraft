#!/usr/bin/env python3
"""Pictures of the 3D board (src/board/) for docs/images, for readers on GitHub.

  pip install playwright && playwright install chromium
  python3 scripts/render-board.py <address of the page "The board">

Run it again when the model changes. Any server for the built site works, for
example `npm run preview`.
"""

import sys
from pathlib import Path

from playwright.sync_api import sync_playwright

IMAGES = Path(__file__).resolve().parents[2] / "docs/images"
# file: parts in the picture and their labels (ids in src/board/model.ts), lower side, cables, direction
PICTURES = {
    "the_board_top": (["power", "usb", "leds", "keys", "msel", "uart", "ethernet", "hdmi", "soc", "gpio0"], False, [], 0),
    "the_board_bottom": (["card"], True, ["card"], 0),
    "the_board_msel": (["msel"], False, [], 0),
    "the_camera": (["camera", "lens"], False, ["camera", "ethernet", "hdmi"], 160),
}

with sync_playwright() as p:
    browser = p.chromium.launch(args=["--use-angle=swiftshader", "--enable-unsafe-swiftshader"])
    page = browser.new_page(viewport={"width": 1400, "height": 1000}, reduced_motion="reduce")
    page.goto(sys.argv[1])
    page.locator(".bd-here").scroll_into_view_if_needed()
    page.wait_for_function("window.board?.viewer", timeout=60000)
    for name, (look, below, cables, turn) in PICTURES.items():
        page.evaluate("""([look, below, cables, turn]) => {
            board.scene = { ...board.scene, look, below, turn, cables: [...cables, "power"] };
            board.refresh(true);
        }""", [look, below, cables, turn])
        page.wait_for_timeout(1500)
        page.locator(".bd-stage").screenshot(path=IMAGES / f"{name}.png")
        print(IMAGES / f"{name}.png")
    browser.close()
