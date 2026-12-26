#!/usr/bin/env python3
"""Make a small comic archive with plain coloured pages, for the walkthrough in KotatsuUITests.

Usage: python3 ios/scripts/make_sample_comic.py "Sample Story.cbz"
"""
import struct
import sys
import zipfile
import zlib


def png(width: int, height: int, top: tuple, bottom: tuple) -> bytes:
    """A gradient, with a dark bar near the top so it's clear where a page starts."""
    rows = bytearray()
    for y in range(height):
        color = (30, 30, 40) if 40 < y < 90 else tuple(a + (b - a) * y // height for a, b in zip(top, bottom))
        rows += b"\0" + bytes(color) * width
    return encode(width, height, rows)


def encode(width: int, height: int, rows: bytes) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b"")


def panels(width: int, height: int) -> bytes:
    """Two panels on top and two below on white, to read panel by panel."""
    rows = bytearray()
    for y in range(height):
        row = b""
        for side in range(2):
            inside = 40 < y % (height // 2) < height // 2 - 40
            color = bytes(COLORS[side + 2 * (y >= height // 2)]) if inside else b"\xff\xff\xff"
            row += b"\xff\xff\xff" * 40 + color * (width // 2 - 80) + b"\xff\xff\xff" * 40
        rows += b"\0" + row
    return encode(width, height, rows)


COLORS = [(240, 120, 100), (90, 160, 230), (120, 200, 120), (230, 190, 80), (170, 120, 220)]

with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as archive:
    archive.writestr("Chapter 4/01.png", panels(800, 1200))
    archive.writestr("Chapter 4/02.png", png(800, 1200, COLORS[0], COLORS[1]))
    for chapter in range(1, 4):
        for page in range(1, 6):
            color = COLORS[(chapter + page) % len(COLORS)]
            archive.writestr(f"Chapter {chapter}/{page:02d}.png", png(800, 1200, color, tuple(c // 2 for c in color)))
