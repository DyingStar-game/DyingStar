#!/usr/bin/env python3
"""ChArUco sheets to print on A4, and the board description the calibration reads back.

A ChArUco sheet is a chessboard whose white squares hold ArUco markers: the markers say which corner is which,
so a sheet seen partly, tilted or blurred still gives its corners by name, with sub-pixel precision. Two
targets come out of this script:
  - the NEAR board, one sheet on its own rigid board, held 1-2 m from each camera to measure its lens
    (intrinsics) and to give the metre;
  - the LARGE board, several sheets glued side by side on one board (2 x 2 by default, about 60 x 42 cm), big
    enough for two cameras to see it at once from across the room (extrinsics). Every sheet carries its own
    marker ids, so it is found on its own: the sheets do not need to be lined up, the calibration measures
    where each one sits on the board.

usage: charuco_board.py --out ~/Videos/Cam4k/mocap/board [--large 4] [--squares 6x4] [--square-mm 45]
           [--marker-mm 34]

Writes sheet_<k>.svg (A4 landscape, exact millimetres: print at 100 % / "actual size", never "fit to page"),
sheet_<k>.pdf when Inkscape is installed (PDF keeps the size more surely than a browser printing an SVG), and
board.json. After printing, measure a square with a ruler and give that size to calibrate_charuco.py
(--square-mm): a printer that scales by 1 % puts 1 % on every distance.
Run with the mocap venv (see README.md).
"""
import argparse
import json
import os
import shutil
import subprocess

import cv2
import numpy as np

DICTIONARY = "DICT_4X4_100"  # big cells (seen from far) and 100 ids: 8 sheets of 12 markers
PAGE_MM = (297.0, 210.0)  # A4 landscape


class Sheet:
    """One printed sheet: its OpenCV board, ids, and its geometry in millimetres."""

    def __init__(self, index, first_id, squares, square_mm, marker_mm, group):
        self.index = index
        self.first_id = first_id
        self.squares = tuple(squares)
        self.square_mm = square_mm
        self.marker_mm = marker_mm
        self.group = group
        self.dictionary = cv2.aruco.getPredefinedDictionary(getattr(cv2.aruco, DICTIONARY))
        count = self.squares[0] * self.squares[1] // 2
        self.ids = np.arange(first_id, first_id + count, dtype=np.int32)
        self.board = cv2.aruco.CharucoBoard(self.squares, square_mm / 1000.0, marker_mm / 1000.0, self.dictionary,
                                            self.ids)

    @property
    def size_mm(self):
        return self.squares[0] * self.square_mm, self.squares[1] * self.square_mm

    def corners_m(self):
        """Inner chessboard corners (N, 3), metres, in the sheet's frame (x right, y down, z into the sheet)."""
        return np.asarray(self.board.getChessboardCorners(), np.float64).reshape(-1, 3)

    def rects_mm(self):
        """Black rectangles (x, y, w, h) in mm from the chessboard's top-left corner."""
        rects = []
        marker_squares = set()
        for corners in self.board.getObjPoints():
            top_left = np.asarray(corners).reshape(-1, 3)[0] * 1000.0
            marker_squares.add((int(top_left[0] // self.square_mm), int(top_left[1] // self.square_mm)))
        for row in range(self.squares[1]):
            for col in range(self.squares[0]):
                if (col, row) not in marker_squares:
                    rects.append((col * self.square_mm, row * self.square_mm, self.square_mm, self.square_mm))
        cell = self.marker_mm / 6.0  # 4 x 4 bits + a 1-bit black border
        for marker_id, corners in zip(self.ids, self.board.getObjPoints()):
            x0, y0 = np.asarray(corners).reshape(-1, 3)[0, :2] * 1000.0
            bits = self.dictionary.generateImageMarker(int(marker_id), 6)
            for row in range(6):
                col = 0
                while col < 6:  # one rectangle per run of black cells
                    if bits[row, col] == 0:
                        start = col
                        while col < 6 and bits[row, col] == 0:
                            col += 1
                        rects.append((x0 + start * cell, y0 + row * cell, (col - start) * cell, cell))
                    else:
                        col += 1
        return rects

    def offset_mm(self):
        """Where the chessboard's top-left corner sits on the page."""
        w, h = self.size_mm
        return (PAGE_MM[0] - w) / 2.0, (PAGE_MM[1] - h) / 2.0

    def label(self, total, group_sheets):
        last = self.ids[-1]
        role = ("NEAR board: on its own rigid board" if self.group == "near"
                else f"LARGE board, sheet {group_sheets.index(self.index) + 1} of {len(group_sheets)}: "
                     "all on one rigid board")
        return (f"DyingStar mocap - sheet {self.index} ({role}) - ChArUco {self.squares[0]}x{self.squares[1]}, "
                f"square {self.square_mm:g} mm, marker {self.marker_mm:g} mm, {DICTIONARY}, ids {self.first_id}-{last}"
                f" - print at 100 % (actual size), then measure a square")

    def svg(self, total, group_sheets):
        ox, oy = self.offset_mm()
        parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{PAGE_MM[0]}mm" height="{PAGE_MM[1]}mm" '
                 f'viewBox="0 0 {PAGE_MM[0]} {PAGE_MM[1]}">',
                 f'<rect x="0" y="0" width="{PAGE_MM[0]}" height="{PAGE_MM[1]}" fill="white"/>',
                 f'<g fill="black" transform="translate({ox:.4f} {oy:.4f})">']
        for x, y, w, h in self.rects_mm():
            parts.append(f'<rect x="{x:.4f}" y="{y:.4f}" width="{w:.4f}" height="{h:.4f}"/>')
        parts.append("</g>")
        # A 100 mm bar in the top margin, to check the print scale at a glance.
        bar_y = oy / 2.0
        parts.append(f'<g stroke="black" stroke-width="0.3"><line x1="{ox}" y1="{bar_y}" x2="{ox + 100}" '
                     f'y2="{bar_y}"/><line x1="{ox}" y1="{bar_y - 2}" x2="{ox}" y2="{bar_y + 2}"/>'
                     f'<line x1="{ox + 100}" y1="{bar_y - 2}" x2="{ox + 100}" y2="{bar_y + 2}"/></g>')
        parts.append(f'<text x="{ox + 103}" y="{bar_y + 1.2}" font-family="sans-serif" font-size="3.5">100 mm</text>')
        label = self.label(total, group_sheets).replace("&", "&amp;").replace("<", "&lt;")
        parts.append(f'<text x="{ox}" y="{PAGE_MM[1] - oy / 2.0 + 1.0}" font-family="sans-serif" '
                     f'font-size="2.6">{label}</text>')
        parts.append("</svg>")
        return "\n".join(parts) + "\n"

    def render(self, px_per_mm, with_page=True):
        """Grey image of the sheet (white page, black squares), same rectangles as the SVG: for tests."""
        if with_page:
            ox, oy = self.offset_mm()
            w, h = PAGE_MM
        else:
            ox, oy = 0.0, 0.0
            w, h = self.size_mm
        image = np.full((int(round(h * px_per_mm)), int(round(w * px_per_mm))), 255, np.uint8)
        for x, y, rw, rh in self.rects_mm():
            x0, y0 = int(round((ox + x) * px_per_mm)), int(round((oy + y) * px_per_mm))
            x1, y1 = int(round((ox + x + rw) * px_per_mm)), int(round((oy + y + rh) * px_per_mm))
            image[y0:y1, x0:x1] = 0
        return image, (ox * px_per_mm, oy * px_per_mm)


def make_sheets(large, squares, square_mm, marker_mm):
    per_sheet = squares[0] * squares[1] // 2
    sheets = [Sheet(0, 0, squares, square_mm, marker_mm, "near")]
    for k in range(large):
        sheets.append(Sheet(k + 1, (k + 1) * per_sheet, squares, square_mm, marker_mm, "large"))
    return sheets


def load_board(path, square_mm=None):
    """Sheets of board.json; square_mm (measured on the print) rescales the squares and markers together."""
    with open(os.path.expanduser(path)) as f:
        data = json.load(f)
    scale = 1.0 if square_mm is None else square_mm / data["square_mm"]
    return [Sheet(s["index"], s["first_id"], data["squares"], data["square_mm"] * scale,
                  data["marker_mm"] * scale, s["group"]) for s in data["sheets"]]


def groups_of(sheets):
    """{group name: [sheet indices]}, in sheet order (the first one is the group's reference)."""
    groups = {}
    for sheet in sheets:
        groups.setdefault(sheet.group, []).append(sheet.index)
    return groups


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", required=True, help="folder for sheet_<k>.svg and board.json")
    parser.add_argument("--large", type=int, default=4, help="sheets of the large board (0 = near board only)")
    parser.add_argument("--squares", default="6x4", help="chessboard squares across x down")
    parser.add_argument("--square-mm", type=float, default=45.0)
    parser.add_argument("--marker-mm", type=float, default=34.0)
    args = parser.parse_args()
    squares = tuple(int(v) for v in args.squares.lower().split("x"))
    sheets = make_sheets(args.large, squares, args.square_mm, args.marker_mm)
    width, height = sheets[0].size_mm
    if width > PAGE_MM[0] - 10 or height > PAGE_MM[1] - 10:
        raise SystemExit(f"a {width:g} x {height:g} mm board does not fit on A4 with printer margins")
    if sheets[-1].ids[-1] >= 100:
        raise SystemExit(f"{len(sheets)} sheets need ids up to {sheets[-1].ids[-1]}: {DICTIONARY} has 100")
    out = os.path.expanduser(args.out)
    os.makedirs(out, exist_ok=True)
    groups = groups_of(sheets)
    for sheet in sheets:
        path = os.path.join(out, f"sheet_{sheet.index}.svg")
        with open(path, "w") as f:
            f.write(sheet.svg(len(sheets), groups[sheet.group]))
        print(f"wrote {path} ({sheet.group}, ids {sheet.ids[0]}-{sheet.ids[-1]})")
        if shutil.which("inkscape"):
            pdf = path[:-4] + ".pdf"
            subprocess.run(["inkscape", path, "--export-type=pdf", f"--export-filename={pdf}"], check=True,
                           capture_output=True)
            print(f"wrote {pdf}")
    board = {"dictionary": DICTIONARY, "squares": list(squares), "square_mm": args.square_mm,
             "marker_mm": args.marker_mm, "page_mm": list(PAGE_MM),
             "sheets": [{"index": s.index, "first_id": int(s.first_id), "group": s.group} for s in sheets]}
    with open(os.path.join(out, "board.json"), "w") as f:
        json.dump(board, f, indent=1)
    print(f"wrote {os.path.join(out, 'board.json')}: board {width:g} x {height:g} mm per sheet")


if __name__ == "__main__":
    main()
