#!/usr/bin/env python3
"""Writes the .DS_Store that tells Finder where the icons of the disk image go.

Finder can only write this file itself with a window open, so it is made by hand: one page of records in the
"Bud1" block format. Usage: dmg-layout.py <file>
"""
import json
import struct
import subprocess
import sys

WINDOW = "{{240, 160}, {600, 440}}"
ICONS = {"Lantern.app": (160, 140), "Applications": (440, 140), "Read me first.txt": (300, 310)}


def record(name, code, kind, data):
    if kind == b"blob":
        data = struct.pack(">I", len(data)) + data
    return struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + kind + data


def binary(value):
    # plutil and not plistlib, which needs a system library that Homebrew's Python doesn't always load.
    return subprocess.run(["/usr/bin/plutil", "-convert", "binary1", "-o", "-", "--", "-"],
                          input=json.dumps(value).encode(), stdout=subprocess.PIPE, check=True).stdout


def layout():
    window = {"ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False, "ShowSidebar": False,
              "ShowPathbar": False, "ContainerShowSidebar": False, "WindowBounds": WINDOW}
    icons = {"viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 112.0, "textSize": 13.0, "labelOnBottom": True,
             "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "showIconPreview": False,
             "showItemInfo": False, "backgroundType": 0,
             "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0}
    records = [(".", b"bwsp", b"blob", binary(window)), (".", b"icvp", b"blob", binary(icons)),
               (".", b"vSrn", b"long", struct.pack(">I", 1))]
    records += [(name, b"Iloc", b"blob", struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000)) for name, (x, y) in ICONS.items()]
    return sorted(records, key=lambda r: (r[0].lower(), r[1]))


def store(records):
    # Three blocks, each at a multiple of its own size: the tree's header, the list of blocks, the one page of records.
    header, blocks, page = (32, 5), (2048, 11), (4096, 12)
    body = struct.pack(">II", 0, len(records)) + b"".join(record(*r) for r in records)
    assert len(body) <= 4096, "the records need more than one page"
    tree = struct.pack(">IIIII", 2, 0, len(records), 1, 4096)
    addresses = [offset | power for offset, power in (blocks, header, page)]
    table = struct.pack(">II", len(addresses), 0) + struct.pack(">256I", *addresses, *[0] * (256 - len(addresses)))
    table += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
    for power in range(32):   # every other stretch of the file is free
        free = [1 << power] if 6 <= power <= 10 or 13 <= power <= 30 else []
        table += struct.pack(f">I{len(free)}I", len(free), *free)
    data = bytearray(8192)
    data[0:20] = b"Bud1" + struct.pack(">III", blocks[0], 2048, blocks[0]) + struct.pack(">I", 0x100C)
    for (offset, _), content in ((header, tree), (blocks, table), (page, body)):
        data[offset:offset + len(content)] = content
    return struct.pack(">I", 1) + bytes(data)


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as file:
        file.write(store(layout()))
