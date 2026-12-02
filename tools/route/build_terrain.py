#!/usr/bin/env python3
"""Builds the landscape round the climb: height tiles in site/terrain, draped with satellite images.

Needs only the Python standard library. See README.md in this folder for the input data.
The images are fetched from the network; the elevation models are read from files.
"""

import argparse
import json
import math
import struct
import sys
import time
import urllib.request
import zlib
from array import array
from itertools import accumulate
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_route import Tile, utm32  # noqa: E402

# The landscape is a square of root tiles, each divided into quarters, again and again, near the road.
ORIGIN = (592_000, 5_135_000)  # UTM 32N, the south-west corner
ROOT = 4_000  # metres along a side of a root tile
ROOTS = 8  # root tiles along a side of the square
CELLS = 64  # height steps along a side of any tile
# A tile of level 0, 1, … is divided if the road comes within this many metres of it.
SPLIT = (3_000, 1_500, 700, 300, 60)

# The ground is bent to meet the road. Distances are in metres.
ROAD_HALF_WIDTH = 3.0
BELOW = 0.3  # how far the ground near the road stays under it, at least
FILL = 0.8  # how far under the road an embankment starts
BANK = 1.0  # rise per metre of the banks of cuttings and embankments
TUNNEL_BANK = 3.0  # steeper, so that the open cutting standing in for a tunnel stays narrow
REACH = 60.0  # how far beyond the flat strip the road shapes the ground
RUN_OFF = 20.0  # level road assumed beyond the finish

# EOX Sentinel-2 cloudless, 10 m per pixel, CC BY-NC-SA 4.0: for personal, non-commercial use.
IMAGE_SERVER = "https://tiles.maps.eox.at/wms"
IMAGE_LAYER = "s2cloudless-2024_3857"
IMAGE_SIZE = 512  # pixels along a side of a root tile's image
ATTRIBUTION = [
    "Imagery: EOxCloudless https://cloudless.eox.at by EOX IT Services GmbH (Contains modified "
    "Copernicus Sentinel data 2024), CC BY-NC-SA 4.0",
    "Terrain: TINITALY/1.1, INGV, CC BY 4.0; outside Italy produced using Copernicus WorldDEM-30 "
    "© DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH 2014-2018 provided under COPERNICUS "
    "by the European Union and ESA; all rights reserved",
]


def utm32_inverse(east, north):
    """UTM zone 32N to WGS 84 latitude and longitude in degrees (Krüger series)."""
    a, f, k0 = 6378137.0, 1 / 298.257223563, 0.9996
    n = f / (2 - f)
    radius = a / (1 + n) * (1 + n**2 / 4 + n**4 / 64)
    beta = [n / 2 - 2 * n**2 / 3 + 37 * n**3 / 96, n**2 / 48 + n**3 / 15, 17 * n**3 / 480]
    delta = [2 * n - 2 * n**2 / 3 - 2 * n**3, 7 * n**2 / 3 - 8 * n**3 / 5, 56 * n**3 / 15]
    xi = north / (k0 * radius)
    eta = (east - 500000) / (k0 * radius)
    xi1 = xi - sum(b * math.sin(2 * j * xi) * math.cosh(2 * j * eta) for j, b in enumerate(beta, 1))
    eta1 = eta - sum(b * math.cos(2 * j * xi) * math.sinh(2 * j * eta) for j, b in enumerate(beta, 1))
    chi = math.asin(math.sin(xi1) / math.cosh(eta1))
    lat = chi + sum(d * math.sin(2 * j * chi) for j, d in enumerate(delta, 1))
    lon = math.atan2(math.sinh(eta1), math.cos(xi1))
    return math.degrees(lat), 9 + math.degrees(lon)


def mercator(lat, lon):
    """WGS 84 to Web Mercator (EPSG:3857), the projection the images come in."""
    radius = 6378137.0
    return (radius * math.radians(lon),
            radius * math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)))


class Tinitaly:
    """The Italian terrain model: 10 m pixels in UTM zone 32N, with gaps outside Italy."""

    def __init__(self, paths):
        self.tiles = [Tile(path) for path in paths]
        self.rows = {}

    def pixel(self, east, north):
        for index, tile in enumerate(self.tiles):
            column = int((east - tile.left) // tile.pixel)
            row = int((tile.top - north) // tile.pixel)
            if 0 <= column < tile.width and 0 <= row < tile.height:
                values = self.rows.get((index, row))
                if values is None:
                    # Strips of one row each, read as they are first needed.
                    tile.file.seek(tile.offsets[row])
                    values = self.rows[index, row] = array("f", tile.file.read(4 * tile.width))
                if values[column] > -9998:
                    return values[column]
        return None

    def elevation(self, east, north):
        """Bilinear between pixel centres, or None where any of the four is missing."""
        x = (east - 599_955) / 10  # pixel centres are at 5 m past each 10 m
        y = (north - 5_100_005) / 10
        c, r = math.floor(x), math.floor(y)
        u, v = x - c, y - r
        total = 0.0
        for dc, dr, weight in ((0, 0, (1 - u) * (1 - v)), (1, 0, u * (1 - v)),
                               (0, 1, (1 - u) * v), (1, 1, u * v)):
            value = self.pixel(599_955 + (c + dc) * 10, 5_100_005 + (r + dr) * 10)
            if value is None:
                return None
            total += weight * value
        return total


class Copernicus:
    """A Copernicus GLO-30 tile: a tiled, deflated GeoTIFF of floats in latitude and longitude."""

    def __init__(self, path):
        self.file = open(path, "rb")
        head = self.file.read(8)
        if head[:4] != b"II*\0":
            raise ValueError(f"{path}: not a little-endian TIFF")
        self.file.seek(struct.unpack("<I", head[4:])[0])
        count = struct.unpack("<H", self.file.read(2))[0]
        entries = [self.file.read(12) for _ in range(count)]
        tags = {}
        formats = {3: "H", 4: "I", 12: "d"}
        for entry in entries:
            tag, kind, length = struct.unpack("<HHI", entry[:8])
            if kind not in formats:
                continue
            size = struct.calcsize(formats[kind]) * length
            if size > 4:
                self.file.seek(struct.unpack("<I", entry[8:])[0])
                raw = self.file.read(size)
            else:
                raw = entry[8 : 8 + size]
            tags[tag] = struct.unpack(f"<{length}{formats[kind]}", raw)
        # Deflate, 32-bit floats, floating-point predictor.
        if (tags[259], tags[258], tags[339], tags[317]) != ((8,), (32,), (3,), (3,)):
            raise ValueError(f"{path}: expected deflated 32-bit floats with predictor 3")
        self.width, self.height = tags[256][0], tags[257][0]
        self.block_width, self.block_height = tags[322][0], tags[323][0]
        self.offsets, self.sizes = tags[324], tags[325]
        self.step_x, self.step_y = tags[33550][0], tags[33550][1]
        self.left, self.top = tags[33922][3], tags[33922][4]
        keys = dict(zip(tags[34735][4::4], tags[34735][7::4]))
        # Where the tie point is a pixel's centre rather than its corner.
        self.offset = 0.0 if keys.get(1025) == 2 else 0.5
        self.blocks = {}

    def block(self, index):
        if index not in self.blocks:
            self.file.seek(self.offsets[index])
            data = zlib.decompress(self.file.read(self.sizes[index]))
            w = self.block_width
            rows = []
            for r in range(self.block_height):
                # Each row is stored as differences between bytes, with the four bytes of the
                # floats gathered into four runs, most significant first.
                raw = bytes(accumulate(data[r * w * 4 : (r + 1) * w * 4], lambda a, b: (a + b) & 255))
                ordered = bytearray(w * 4)
                for k in range(4):
                    ordered[k::4] = raw[k * w : (k + 1) * w]
                rows.append(struct.unpack(f">{w}f", ordered))
            self.blocks[index] = rows
        return self.blocks[index]

    def pixel(self, column, row):
        column = min(max(column, 0), self.width - 1)
        row = min(max(row, 0), self.height - 1)
        across = (self.width + self.block_width - 1) // self.block_width
        index = row // self.block_height * across + column // self.block_width
        return self.block(index)[row % self.block_height][column % self.block_width]

    def elevation(self, east, north):
        lat, lon = utm32_inverse(east, north)
        x = (lon - self.left) / self.step_x - self.offset
        y = (self.top - lat) / self.step_y - self.offset
        c, r = math.floor(x), math.floor(y)
        u, v = x - c, y - r
        return ((self.pixel(c, r) * (1 - u) + self.pixel(c + 1, r) * u) * (1 - v)
                + (self.pixel(c, r + 1) * (1 - u) + self.pixel(c + 1, r + 1) * u) * v)


def road_points(track):
    """(east, north, elevation, structure) along the road, carried on a little past the finish."""
    column = {name: i for i, name in enumerate(track["columns"])}
    points = []
    for row in track["points"]:
        distance = row[column["distance"]]
        kind = next((s["kind"] for s in track["sections"] if s["start"] <= distance <= s["end"]), None)
        points.append((row[column["east"]], row[column["north"]], row[column["elevation"]], kind))
    (e0, n0, *_), (e1, n1, y, _) = points[-3], points[-1]
    length = math.hypot(e1 - e0, n1 - n0)
    for k in range(1, int(RUN_OFF // 5) + 1):
        points.append((e1 + (e1 - e0) / length * 5 * k, n1 + (n1 - n0) / length * 5 * k, y, None))
    return points


def tile_size(level):
    return ROOT / 2**level


def tile_corner(level, i, j):
    size = tile_size(level)
    return ORIGIN[0] + i * size, ORIGIN[1] + j * size


def choose_tiles(road):
    """The (level, column, row) of every tile: all roots, and quarters wherever the road is near."""
    tiles = []

    def visit(level, i, j, nearby):
        tiles.append((level, i, j))
        if level >= len(SPLIT):
            return
        west, south = tile_corner(level, i, j)
        size, reach = tile_size(level), SPLIT[level]
        near = [
            (e, n) for e, n in nearby
            if math.hypot(max(west - e, 0, e - west - size), max(south - n, 0, n - south - size)) <= reach
        ]
        if near:
            # What is out of reach of this tile is out of reach of its quarters too.
            for dj in (0, 1):
                for di in (0, 1):
                    visit(level + 1, 2 * i + di, 2 * j + dj, near)

    nearby = [(p[0], p[1]) for p in road[::4]]
    for j in range(ROOTS):
        for i in range(ROOTS):
            visit(0, i, j, nearby)
    return tiles


def bend_to_road(tiles, road):
    """For each tile near the road, the lowest and highest the ground may be at each vertex."""
    wanted = set(tiles)
    limits = {}
    side = CELLS + 1
    for level in sorted({t[0] for t in tiles}):
        size = tile_size(level)
        step = size / CELLS
        # Wide enough that no triangle covering the road has a corner outside it.
        flat = ROAD_HALF_WIDTH + step * math.sqrt(2) + 2.5
        reach = flat + REACH
        for east, north, y, kind in road:
            low_i = int((east - reach - ORIGIN[0]) // size)
            high_i = int((east + reach - ORIGIN[0]) // size)
            low_j = int((north - reach - ORIGIN[1]) // size)
            high_j = int((north + reach - ORIGIN[1]) // size)
            bank = TUNNEL_BANK if kind == "tunnel" else BANK
            # The terrain stays as it is under a bridge and over a tunnel.
            fills = kind not in ("tunnel", "bridge")
            for j in range(low_j, high_j + 1):
                for i in range(low_i, high_i + 1):
                    if (level, i, j) not in wanted:
                        continue
                    if (level, i, j) not in limits:
                        limits[level, i, j] = ([-math.inf] * side**2, [math.inf] * side**2)
                    floors, ceilings = limits[level, i, j]
                    west, south = tile_corner(level, i, j)
                    rows = range(max(0, math.ceil((north - reach - south) / step)),
                                 min(CELLS, math.floor((north + reach - south) / step)) + 1)
                    for r in rows:
                        dn = south + r * step - north
                        half = math.sqrt(max(0.0, reach * reach - dn * dn))
                        first = max(0, math.ceil((east - half - west) / step))
                        last = min(CELLS, math.floor((east + half - west) / step))
                        for c in range(first, last + 1):
                            away = math.hypot(west + c * step - east, dn) - flat
                            if away < 0:
                                away = 0.0
                            index = r * side + c
                            ceiling = y - BELOW + away * bank
                            if ceiling < ceilings[index]:
                                ceilings[index] = ceiling
                            if fills:
                                floor = y - FILL - away * BANK
                                if floor > floors[index]:
                                    floors[index] = floor
    return limits


def tile_heights(tile, terrain, limits):
    """Rows of heights from south to north, each from west to east."""
    level, i, j = tile
    west, south = tile_corner(level, i, j)
    step = tile_size(level) / CELLS
    heights = [terrain(west + c * step, south + r * step)
               for r in range(CELLS + 1) for c in range(CELLS + 1)]
    if tile in limits:
        floors, ceilings = limits[tile]
        # The ceiling comes last: no stretch of road is ever covered.
        heights = [min(max(h, f), c) for h, f, c in zip(heights, floors, ceilings)]
    return heights


def image_frame(i, j):
    """The Mercator box to ask for, and where the root tile's corners fall in it (0 to 1)."""
    west, south = tile_corner(0, i, j)
    corners = [mercator(*utm32_inverse(west + dx * ROOT, south + dy * ROOT))
               for dy in (0, 1) for dx in (0, 1)]  # SW, SE, NW, NE
    xs, ys = [c[0] for c in corners], [c[1] for c in corners]
    box = (min(xs), min(ys), max(xs), max(ys))
    inside = [[round((x - box[0]) / (box[2] - box[0]), 6), round((y - box[1]) / (box[3] - box[1]), 6)]
              for x, y in corners]
    return box, inside


def fetch_image(box, path):
    if path.exists():
        return False
    query = (f"?service=WMS&version=1.1.1&request=GetMap&layers={IMAGE_LAYER}&styles="
             f"&srs=EPSG:3857&bbox={','.join(f'{v:.2f}' for v in box)}"
             f"&width={IMAGE_SIZE}&height={IMAGE_SIZE}&format=image/jpeg")
    request = urllib.request.Request(IMAGE_SERVER + query, headers={"User-Agent": "terrain-builder/0.1"})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(request, timeout=60) as reply:
                data = reply.read()
            if data[:2] != b"\xff\xd8":
                raise OSError(f"not a JPEG: {data[:200]!r}")
            break
        except OSError as error:
            if attempt == 3:
                sys.exit(f"Could not fetch an image: {error}")
            time.sleep(2 ** (attempt + 1))
    path.write_bytes(data)
    time.sleep(0.5)  # no faster than a person panning a map
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--route", required=True, type=Path, help="the track from build_route.py")
    parser.add_argument("--dem", required=True, type=Path, nargs="+", help="TINITALY .tif tiles")
    parser.add_argument("--abroad", required=True, type=Path,
                        help="Copernicus GLO-30 .tif for the land outside Italy")
    parser.add_argument("--out", required=True, type=Path, help="folder for the landscape")
    args = parser.parse_args()

    road = road_points(json.loads(args.route.read_text("utf-8")))
    italy, abroad = Tinitaly(args.dem), Copernicus(args.abroad)
    outside = 0

    def terrain(east, north):
        nonlocal outside
        value = italy.elevation(east, north)
        if value is None:
            outside += 1
            value = abroad.elevation(east, north)
        return value

    tiles = choose_tiles(road)
    print(f"{len(tiles)} tiles: " + ", ".join(
        f"{sum(t[0] == level for t in tiles)} of {tile_size(level):.0f} m" for level in range(len(SPLIT) + 1)))
    print("Bending the ground to the road…")
    limits = bend_to_road(tiles, road)
    (args.out / "h").mkdir(parents=True, exist_ok=True)
    (args.out / "img").mkdir(exist_ok=True)
    print("Writing heights…")
    for number, tile in enumerate(tiles, 1):
        heights = tile_heights(tile, terrain, limits)
        # Decimetres above sea level.
        packed = array("H", (min(max(round(h * 10), 0), 65535) for h in heights))
        if sys.byteorder == "big":
            packed.byteswap()
        (args.out / "h" / "{}-{}-{}.bin".format(*tile)).write_bytes(packed.tobytes())
        if number % 250 == 0:
            print(f"  {number} of {len(tiles)}")
    print(f"{outside} heights from outside Italy")

    print("Fetching images…")
    images, fetched = {}, 0
    for j in range(ROOTS):
        for i in range(ROOTS):
            box, images[f"{i}-{j}"] = image_frame(i, j)
            fetched += fetch_image(box, args.out / "img" / f"{i}-{j}.jpg")
    print(f"{fetched} images fetched, {len(images) - fetched} already there")

    manifest = {
        "version": 1,
        "origin": list(ORIGIN),
        "root": ROOT,
        "cells": CELLS,
        "tiles": ["{}-{}-{}".format(*t) for t in tiles],
        "images": images,
        "attribution": ATTRIBUTION,
    }
    (args.out / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, separators=(",", ":")) + "\n", "utf-8")
    size = sum(p.stat().st_size for p in args.out.rglob("*") if p.is_file())
    print(f"Done: {size / 1e6:.0f} MB in {args.out}")


if __name__ == "__main__":
    main()
