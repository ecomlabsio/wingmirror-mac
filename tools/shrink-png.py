#!/usr/bin/env python3
# shrink-png: writes a PNG picture again, smaller, without changing a pixel of it.
#
#   tools/shrink-png.py <picture.png>...
#
# The pictures of the panel come out of the app larger than they need be: with a fourth channel
# that says every pixel is opaque, and packed quickly, not tightly. This takes that channel off
# where it says nothing, chooses for each row whichever of three ways of writing it packs best,
# and packs at the tightest setting. What says how the colours are to be read (gAMA, cHRM, sRGB,
# iCCP) and how many pixels go to the inch (pHYs) is kept as it was; the rest of what is beside
# the pixels (when it was made, by what) is left out. A picture that would not come out smaller is left alone, so running it twice changes
# nothing. tools/make-pictures.sh runs it on every picture it draws.
#
# It reads only what those pictures are: eight bits a channel, RGB or RGBA, not interlaced.
# Anything else is left alone and said so. Python 3 and its standard library only.

import struct
import sys
import zlib

SIGNATURE = b"\x89PNG\r\n\x1a\n"
KEPT = (b"gAMA", b"cHRM", b"sRGB", b"iCCP", b"pHYs")


def chunks(data):
    at = len(SIGNATURE)
    while at < len(data):
        length, kind = struct.unpack(">I4s", data[at:at + 8])
        yield kind, data[at + 8:at + 8 + length]
        at += 12 + length


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


def rows_of(packed, width, height, step):
    """The picture's rows as they are, with the filter each was written with taken off."""
    raw = zlib.decompress(packed)
    stride = width * step
    rows, above, at = [], bytearray(stride), 0
    for _ in range(height):
        kind = raw[at]
        row = bytearray(raw[at + 1:at + 1 + stride])
        at += 1 + stride
        if kind == 1:
            for x in range(step, stride):
                row[x] = (row[x] + row[x - step]) & 255
        elif kind == 2:
            for x in range(stride):
                row[x] = (row[x] + above[x]) & 255
        elif kind == 3:
            for x in range(stride):
                row[x] = (row[x] + (((row[x - step] if x >= step else 0) + above[x]) >> 1)) & 255
        elif kind == 4:
            for x in range(stride):
                a = row[x - step] if x >= step else 0
                b = above[x]
                c = above[x - step] if x >= step else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                row[x] = (row[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        elif kind != 0:
            raise ValueError("a row written in a way that is not known")
        rows.append(row)
        above = row
    return rows


def written(rows, step):
    """The rows, each as it is, as its difference from the pixel before, or from the row above:
    whichever comes to the least."""
    out, above = bytearray(), bytes(len(rows[0]))
    for row in rows:
        row = bytes(row)
        before = bytes(step) + row[:-step]
        ways = [row,
                bytes((a - b) & 255 for a, b in zip(row, before)),
                bytes((a - b) & 255 for a, b in zip(row, above))]
        best = min(range(3), key=lambda way: sum(min(v, 256 - v) for v in ways[way]))
        out.append(best)
        out += ways[best]
        above = row
    return bytes(out)


def shrink(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != SIGNATURE:
        return "not a PNG picture"
    packed, kept, header = b"", [], None
    for kind, body in chunks(data):
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            packed += body
        elif kind in KEPT:
            kept.append(chunk(kind, body))
    width, height, depth, colour, _, _, interlaced = header
    if depth != 8 or interlaced or colour not in (2, 6):
        return "not eight bits a channel in RGB or RGBA, or interlaced"
    step = 4 if colour == 6 else 3
    rows = rows_of(packed, width, height, step)
    if step == 4 and all(row[3::4].count(255) == width for row in rows):
        for row in rows:
            del row[3::4]
        step, colour = 3, 2
    smaller = (SIGNATURE + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, colour, 0, 0, 0))
               + b"".join(kept) + chunk(b"IDAT", zlib.compress(written(rows, step), 9)) + chunk(b"IEND", b""))
    if len(smaller) >= len(data):
        return "left as it was, %d bytes" % len(data)
    with open(path, "wb") as f:
        f.write(smaller)
    return "%d bytes, from %d" % (len(smaller), len(data))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: tools/shrink-png.py <picture.png>...", file=sys.stderr)
        sys.exit(2)
    for name in sys.argv[1:]:
        print("%s: %s" % (name, shrink(name)))
