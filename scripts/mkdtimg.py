#!/usr/bin/env python3
"""Write an Android DT table image (nx-plat.dtimg) from device tree blobs.

The Switchroot boot script (boot.scr) picks the device tree of the console it
boots on from this image by board id and revision. The layout is the one of
AOSP's mkdtboimg.py "create" (version 0, no compression): a 32-byte header,
one 32-byte entry per blob, then the blobs, every field a big-endian u32.

Usage:
    mkdtimg.py OUTPUT [--page-size N] DTB:ID[:REV] [DTB:ID[:REV] ...]

ID and REV take any integer literal Python reads (0x4F44494E, 0xb01).
"""

import argparse
import struct
import sys
from pathlib import Path

MAGIC = 0xD7B7AB1E
HEADER_SIZE = 32
ENTRY_SIZE = 32
FDT_MAGIC = b"\xd0\x0d\xfe\xed"
VERSION = 0


class DtImageError(Exception):
    """A blob or an argument that cannot go into the image."""


def parse_entry(spec):
    """Split DTB:ID[:REV] into (path, id, rev)."""
    parts = spec.rsplit(":", 2)
    if len(parts) == 2:
        path, board_id = parts
        rev = "0"
    elif len(parts) == 3:
        path, board_id, rev = parts
    else:
        raise DtImageError(f"not DTB:ID[:REV]: {spec}")
    try:
        return Path(path), int(board_id, 0), int(rev, 0)
    except ValueError as error:
        raise DtImageError(f"bad id or revision in {spec}: {error}") from error


def build_image(entries, page_size):
    """Return the bytes of the image for [(blob, id, rev), ...]."""
    if not entries:
        raise DtImageError("no device trees given")
    offset = HEADER_SIZE + ENTRY_SIZE * len(entries)
    table = b""
    blobs = b""
    for blob, board_id, rev in entries:
        if not blob.startswith(FDT_MAGIC):
            raise DtImageError("not a flattened device tree blob")
        table += struct.pack(">8I", len(blob), offset, board_id, rev, 0, 0, 0, 0)
        blobs += blob
        offset += len(blob)
    header = struct.pack(
        ">8I",
        MAGIC,
        offset,
        HEADER_SIZE,
        ENTRY_SIZE,
        len(entries),
        HEADER_SIZE,
        page_size,
        VERSION,
    )
    return header + table + blobs


def read_image(data):
    """Parse an image back into [(blob, id, rev), ...] (for the tests)."""
    fields = struct.unpack_from(">8I", data, 0)
    magic, total, header_size, entry_size, count, entries_offset = fields[:6]
    if magic != MAGIC or total != len(data) or header_size != HEADER_SIZE:
        raise DtImageError("not a DT table image")
    result = []
    for index in range(count):
        size, offset, board_id, rev = struct.unpack_from(
            ">4I", data, entries_offset + entry_size * index
        )
        result.append((data[offset : offset + size], board_id, rev))
    return result


def main(argv=None):
    """Command line entry point."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("output", type=Path)
    parser.add_argument("entries", nargs="+", metavar="DTB:ID[:REV]")
    parser.add_argument("--page-size", type=int, default=1000)
    args = parser.parse_args(argv)
    try:
        entries = []
        for spec in args.entries:
            path, board_id, rev = parse_entry(spec)
            entries.append((path.read_bytes(), board_id, rev))
        args.output.write_bytes(build_image(entries, args.page_size))
    except (DtImageError, OSError) as error:
        print(f"mkdtimg: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
