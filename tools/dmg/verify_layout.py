#!/usr/bin/env python3
"""Read back a mounted DMG independently of the Swift writer (standard library only)."""
import os
import plistlib
import struct
import sys
from pathlib import Path


def verify(volume):
    data = (volume / ".DS_Store").read_bytes()
    u32 = lambda offset: struct.unpack_from(">I", data, offset)[0]
    assert u32(0) == 1 and data[4:8] == b"Bud1", "DS_Store header"
    root, size, duplicate = struct.unpack_from(">III", data, 8)
    assert root == duplicate and size == 2048
    pos = root + 4
    count = u32(pos)
    assert count == 3
    addresses = [u32(pos + 8 + i * 4) for i in range(256)]
    assert all(address == 0 for address in addresses[count:])
    blocks = [(address & ~31, 1 << (address & 31)) for address in addresses[:count]]
    assert blocks[0] == (root, size)
    pos += 8 + 256 * 4
    assert u32(pos) == 1 and data[pos + 4:pos + 9] == b"\x04DSDB"
    assert u32(pos + 9) == 1
    pos += 13
    ranges = [(0, 64)] + [(start, start + length) for start, length in blocks]
    for power in range(32):
        entries = u32(pos)
        pos += 4
        for _ in range(entries):
            start = u32(pos)
            pos += 4
            assert start % (1 << power) == 0, "Buddy alignment"
            ranges.append((start, start + (1 << power)))
    ranges.sort()
    assert ranges[0][0] == 0 and ranges[-1][1] == 1 << 31
    assert all(a[1] == b[0] for a, b in zip(ranges, ranges[1:])), "Buddy overlap or gap"

    master = blocks[1][0] + 4
    node, levels, records_count, nodes, page_size = struct.unpack_from(">IIIII", data, master)
    assert (node, levels, records_count, nodes, page_size) == (2, 0, 6, 1, 4096)
    pos = blocks[node][0] + 4
    assert (u32(pos), u32(pos + 4)) == (0, records_count)
    pos += 8
    records = {}
    keys = []
    for _ in range(records_count):
        length = u32(pos)
        pos += 4
        name = data[pos:pos + length * 2].decode("utf-16be")
        pos += length * 2
        code, kind = data[pos:pos + 4].decode(), data[pos + 4:pos + 8].decode()
        pos += 8
        length = u32(pos) if kind == "blob" else 4
        if kind == "blob":
            pos += 4
        value = data[pos:pos + length]
        pos += length
        records[name, code] = value
        keys.append((name.lower(), code))
    assert keys == sorted(keys) and len(set(keys)) == 6, "Record order"
    window = plistlib.loads(records[".", "bwsp"])
    assert window["WindowBounds"] == "{{120, 120}, {640, 452}}"
    for key in ["ShowStatusBar", "ShowTabView", "ShowToolbar", "ShowPathbar", "ShowSidebar"]:
        assert window[key] is False, key
    view = plistlib.loads(records[".", "icvp"])
    assert view["iconSize"] == 96 and view["textSize"] == 12
    assert view["arrangeBy"] == "none" and view["backgroundType"] == 2
    alias = view["backgroundImageAlias"]
    assert len(alias) > 150 and struct.unpack_from(">H", alias, 6)[0] in (2, 3), "AliasRecord"
    assert b"background.tiff" in alias, "Background target"
    for name, point in [("AppPlanter.app", (184, 204)), ("Applications", (456, 204))]:
        assert struct.unpack(">IIII", records[name, "Iloc"]) == (*point, 0xFFFFFFFF, 0xFFFF0000)
        assert (volume / name).exists()
    assert os.readlink(volume / "Applications") == "/Applications"
    assert {p.name for p in volume.iterdir() if not p.name.startswith(".")} == {"AppPlanter.app", "Applications"}

    # TIFF の全 IFD を読む。画素数と DPI の両方で 640 × 420 pt を維持する。
    image = (volume / ".background/background.tiff").read_bytes()
    endian = "<" if image[:2] == b"II" else ">"
    word = lambda offset: struct.unpack_from(endian + "H", image, offset)[0]
    long = lambda offset: struct.unpack_from(endian + "I", image, offset)[0]
    assert word(2) == 42, "TIFF format"
    pos, sizes = long(4), []
    while pos:
        tags = {}
        count = word(pos)
        for i in range(count):
            entry = pos + 2 + i * 12
            tag, kind, length = struct.unpack_from(endian + "HHI", image, entry)
            if kind == 3 and length == 1:
                tags[tag] = word(entry + 8)
            elif kind == 4 and length == 1:
                tags[tag] = long(entry + 8)
            elif kind == 5 and length == 1:
                offset = long(entry + 8)
                tags[tag] = long(offset) / long(offset + 4)
        sizes.append((tags[256], tags[257], tags[282], tags[283]))
        pos = long(pos + 2 + count * 12)
    assert sizes == [(640, 420, 72, 72), (1280, 840, 144, 144)], sizes
    print("PASS: Finder records, allocator integrity, icon positions, Applications link, 1x/2x TIFF")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python3 tools/dmg/verify_layout.py MOUNT_POINT")
    verify(Path(sys.argv[1]))
