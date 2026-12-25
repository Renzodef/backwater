#!/usr/bin/env python3
"""Writes the silence before and after a song into an M4A file, the way iTunes does.

Usage: tag-like-itunes.py <file> <delay> <padding> <samples>
The file must have its index at the end, as ffmpeg writes it, because nothing before the index may move.
"""
import struct
import sys

path, (delay, padding, samples) = sys.argv[1], map(int, sys.argv[2:5])


def box(kind: bytes, body: bytes) -> bytes:
    return struct.pack(">I", len(body) + 8) + kind + body


def boxes(data: bytes):
    place = 0
    while place < len(data):
        size, kind = struct.unpack(">I4s", data[place:place + 8])
        yield kind, data[place:place + size]
        place += size


text = f" 00000000 {delay:08X} {padding:08X} {samples:016X}" + " 00000000" * 8
entry = box(b"----", box(b"mean", b"\0" * 4 + b"com.apple.iTunes") + box(b"name", b"\0" * 4 + b"iTunSMPB") + box(b"data", struct.pack(">II", 1, 0) + text.encode()))
handler = box(b"hdlr", b"\0" * 8 + b"mdirappl" + b"\0" * 9)
tags = box(b"udta", box(b"meta", b"\0" * 4 + handler + box(b"ilst", entry)))

with open(path, "rb") as file:
    parts = list(boxes(file.read()))
if parts[-1][0] != b"moov":
    sys.exit("The index is not at the end")
index = b"".join(part for kind, part in boxes(parts[-1][1][8:]) if kind not in (b"udta", b"meta"))
with open(path, "wb") as file:
    file.write(b"".join(part for _, part in parts[:-1]) + box(b"moov", index + tags))
