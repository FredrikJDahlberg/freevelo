#!/usr/bin/env python3
"""Builds the Bormio to Passo dello Stelvio track from OpenStreetMap and TINITALY.

Needs only the Python standard library. See README.md in this folder for the input data.
"""

import argparse
import heapq
import json
import math
import struct
import sys
from pathlib import Path

NAME = "Bormio – Passo dello Stelvio"
ROAD_REF = "SS38"
START_NODE = 266603808  # Bormio, where Via Milano meets Via Stelvio
END_NODE = 80033715  # the pass
ATTRIBUTION = (
    "Road © OpenStreetMap contributors, ODbL 1.0 (https://www.openstreetmap.org/copyright). "
    "Elevation: Tarquini S. et al. (2023), TINITALY/1.1, INGV, CC BY 4.0 "
    "(https://doi.org/10.13127/tinitaly/1.1), resampled and smoothed."
)

STEP = 5.0  # metres between points
# Wavelength in metres at which the smoother halves a wave in the terrain. Where hairpins are
# stacked, the terrain is up to 20 m off the road; shorter lengths leave dips and ramps there.
SMOOTHING = 500.0
OUTLIER = 2.0  # metres; terrain further than this from the fitted road counts for less
BRIDGE_MARGIN = 20.0  # metres of terrain ignored beyond each end of a tunnel or bridge


def utm32(lat, lon):
    """WGS 84 to UTM zone 32N (Krüger series), the projection of the TINITALY tiles."""
    a, f, k0 = 6378137.0, 1 / 298.257223563, 0.9996
    n = f / (2 - f)
    radius = a / (1 + n) * (1 + n**2 / 4 + n**4 / 64)
    alpha = [n / 2 - 2 * n**2 / 3 + 5 * n**3 / 16, 13 * n**2 / 48 - 3 * n**3 / 5, 61 * n**3 / 240]
    phi, lam = math.radians(lat), math.radians(lon - 9)
    e = 2 * math.sqrt(n) / (1 + n)
    t = math.sinh(math.atanh(math.sin(phi)) - e * math.atanh(e * math.sin(phi)))
    xi = math.atan2(t, math.cos(lam))
    eta = math.atanh(math.sin(lam) / math.sqrt(1 + t * t))
    east = 500000 + k0 * radius * (
        eta + sum(c * math.cos(2 * j * xi) * math.sinh(2 * j * eta) for j, c in enumerate(alpha, 1)))
    north = k0 * radius * (
        xi + sum(c * math.sin(2 * j * xi) * math.cosh(2 * j * eta) for j, c in enumerate(alpha, 1)))
    return east, north


class Tile:
    """An uncompressed 32-bit float GeoTIFF in strips, as TINITALY ships them."""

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
        # Compression, bits per sample, sample format.
        if (tags[259], tags[258], tags[339]) != ((1,), (32,), (3,)):
            raise ValueError(f"{path}: expected uncompressed 32-bit floats")
        self.width, self.height = tags[256][0], tags[257][0]
        self.rows_per_strip = tags[278][0]
        self.offsets = tags[273]
        self.pixel = tags[33550][0]
        self.left, self.top = tags[33922][3], tags[33922][4]  # outer corner of the first pixel

    def at(self, east, north):
        """The value of the pixel containing a point, or None outside the tile or without data."""
        column = math.floor((east - self.left) / self.pixel)
        row = math.floor((self.top - north) / self.pixel)
        if not (0 <= column < self.width and 0 <= row < self.height):
            return None
        strip, line = divmod(row, self.rows_per_strip)
        self.file.seek(self.offsets[strip] + 4 * (line * self.width + column))
        value = struct.unpack("<f", self.file.read(4))[0]
        return None if value <= -9998 else value


class Terrain:
    def __init__(self, paths):
        self.tiles = [Tile(path) for path in paths]
        self.pixel = self.tiles[0].pixel

    def pixel_at(self, east, north):
        for tile in self.tiles:
            value = tile.at(east, north)
            if value is not None:
                return value
        sys.exit(f"No elevation at {east:.0f} E, {north:.0f} N: add the tile that covers it.")

    def elevation(self, east, north):
        """Bilinear interpolation between pixel centres, across tile borders."""
        left, top = self.tiles[0].left, self.tiles[0].top
        x = (east - left) / self.pixel - 0.5
        y = (top - north) / self.pixel - 0.5
        column, row = math.floor(x), math.floor(y)
        u, v = x - column, y - row

        def value(c, r):
            return self.pixel_at(left + (c + 0.5) * self.pixel, top - (r + 0.5) * self.pixel)

        upper = value(column, row) * (1 - u) + value(column + 1, row) * u
        lower = value(column, row + 1) * (1 - u) + value(column + 1, row + 1) * u
        return upper * (1 - v) + lower * v


def road_path(osm):
    """The shortest way along the road from start to end, as (node, node, way tags)."""
    nodes = {e["id"]: e for e in osm["elements"] if e["type"] == "node"}
    graph = {}
    for way in osm["elements"]:
        if way["type"] != "way" or way.get("tags", {}).get("ref") != ROAD_REF:
            continue
        for a, b in zip(way["nodes"], way["nodes"][1:]):
            length = math.dist(utm32(nodes[a]["lat"], nodes[a]["lon"]),
                               utm32(nodes[b]["lat"], nodes[b]["lon"]))
            graph.setdefault(a, []).append((b, length, way["tags"]))
            graph.setdefault(b, []).append((a, length, way["tags"]))
    best, came_from, queue = {START_NODE: 0.0}, {}, [(0.0, START_NODE)]
    while queue:
        cost, a = heapq.heappop(queue)
        if cost > best[a]:
            continue
        for b, length, tags in graph.get(a, []):
            if cost + length < best.get(b, math.inf):
                best[b] = cost + length
                came_from[b] = (a, tags)
                heapq.heappush(queue, (cost + length, b))
    if END_NODE not in came_from:
        sys.exit(f"No way along {ROAD_REF} from node {START_NODE} to node {END_NODE}.")
    path, node = [], END_NODE
    while node != START_NODE:
        previous, tags = came_from[node]
        path.append((nodes[previous], nodes[node], tags))
        node = previous
    return path[::-1]


def structure(tags):
    if tags.get("tunnel") == "avalanche_protector":
        return "gallery"
    if tags.get("tunnel", "no") != "no":
        return "tunnel"
    if tags.get("bridge", "no") != "no":
        return "bridge"
    return None


def resample(path):
    """Points every STEP metres along the path, and the tunnels, galleries and bridges."""
    segments, sections, distance = [], [], 0.0
    for a, b, tags in path:
        p, q = utm32(a["lat"], a["lon"]), utm32(b["lat"], b["lon"])
        length = math.dist(p, q)
        kind = structure(tags)
        if kind:
            name = tags.get("name") if kind != "bridge" else None
            last = sections[-1] if sections else None
            if last and (last["kind"], last["name"]) == (kind, name) and distance - last["end"] < 0.01:
                last["end"] = distance + length
            else:
                sections.append({"kind": kind, "name": name, "start": distance, "end": distance + length})
        segments.append((distance, length, a, b, p, q))
        distance += length
    stations = [i * STEP for i in range(int(distance // STEP) + 1)]
    if distance - stations[-1] > 0.01:
        stations.append(distance)
    points, index = [], 0
    for station in stations:
        while index < len(segments) - 1 and segments[index][0] + segments[index][1] < station:
            index += 1
        start, length, a, b, p, q = segments[index]
        u = min(max((station - start) / length, 0), 1) if length else 0
        points.append({
            "distance": station,
            "lat": a["lat"] + u * (b["lat"] - a["lat"]),
            "lon": a["lon"] + u * (b["lon"] - a["lon"]),
            "east": p[0] + u * (q[0] - p[0]),
            "north": p[1] + u * (q[1] - p[1]),
        })
    return points, sections


def solve_banded(diagonals, right):
    """Solves a symmetric positive definite system with two bands each side (Cholesky).

    diagonals[k][i] is the matrix element (i, i + k).
    """
    n = len(right)
    d0, d1, d2 = [0.0] * n, [0.0] * n, [0.0] * n  # d1[i] is L(i, i-1), d2[i] is L(i, i-2)
    for i in range(n):
        if i >= 2:
            d2[i] = diagonals[2][i - 2] / d0[i - 2]
        if i >= 1:
            d1[i] = (diagonals[1][i - 1] - d2[i] * d1[i - 1]) / d0[i - 1]
        d0[i] = math.sqrt(diagonals[0][i] - d1[i] ** 2 - d2[i] ** 2)
    y = [0.0] * n
    for i in range(n):
        y[i] = (right[i] - (d1[i] * y[i - 1] if i >= 1 else 0)
                - (d2[i] * y[i - 2] if i >= 2 else 0)) / d0[i]
    x = [0.0] * n
    for i in reversed(range(n)):
        x[i] = (y[i] - (d1[i + 1] * x[i + 1] if i + 1 < n else 0)
                - (d2[i + 2] * x[i + 2] if i + 2 < n else 0)) / d0[i]
    return x


def smooth(heights, weights, wavelength):
    """Fits a road profile to terrain heights, penalising changes of grade.

    A weighted Whittaker smoother, reweighted so that single wild readings (the hillside
    above or below a hairpin) pull less than the rest. Points with weight 0 are filled in.
    """
    n = len(heights)
    penalty = (wavelength / (2 * math.pi * STEP)) ** 4
    robust = [1.0] * n
    for _ in range(8):
        total = [w * r for w, r in zip(weights, robust)]
        d0, d1, d2 = total[:], [0.0] * n, [0.0] * n
        for i in range(n - 2):
            row = (1, -2, 1)
            for j in range(3):
                d0[i + j] += penalty * row[j] ** 2
            d1[i] += penalty * row[0] * row[1]
            d1[i + 1] += penalty * row[1] * row[2]
            d2[i] += penalty * row[0] * row[2]
        fitted = solve_banded((d0, d1, d2), [t * h for t, h in zip(total, heights)])
        robust = [min(1.0, OUTLIER / max(abs(h - z), 1e-9)) for h, z in zip(heights, fitted)]
    return fitted


def build(osm, terrain, wavelength=SMOOTHING):
    points, sections = resample(road_path(osm))
    for point in points:
        point["terrain"] = terrain.elevation(point["east"], point["north"])
    # The terrain model gives the mountain over a tunnel and the ravine under a bridge.
    weights = [
        0.0 if any(s["start"] - BRIDGE_MARGIN <= p["distance"] <= s["end"] + BRIDGE_MARGIN
                   for s in sections) else 1.0
        for p in points
    ]
    heights = smooth([p["terrain"] for p in points], weights, wavelength)
    for point, height, weight in zip(points, heights, weights):
        point["elevation"] = height
        point["trusted"] = weight > 0
    return points, sections


def grades(points, window):
    """Grade in percent over each stretch of `window` metres."""
    k = round(window / STEP)
    return [
        (points[i + k]["elevation"] - points[i]["elevation"])
        / (points[i + k]["distance"] - points[i]["distance"]) * 100
        for i in range(len(points) - k)
    ]


def hairpins(points, turn=135.0, window=80.0):
    """Distances at which the road turns more than `turn` degrees within `window` metres."""
    headings = []
    for a, b in zip(points, points[1:]):
        heading = math.atan2(b["north"] - a["north"], b["east"] - a["east"])
        if headings:
            heading += 2 * math.pi * round((headings[-1] - heading) / (2 * math.pi))
        headings.append(heading)
    k = round(window / STEP)
    found, inside = [], []
    for i in range(len(headings) - k):
        if abs(math.degrees(headings[i + k] - headings[i])) >= turn:
            inside.append(i)
        elif inside:
            found.append(points[(inside[0] + inside[-1] + k) // 2]["distance"])
            inside = []
    return found


def report(points, sections):
    elevations = [p["elevation"] for p in points]
    length = points[-1]["distance"]
    net = elevations[-1] - elevations[0]
    ascent = sum(max(0.0, b - a) for a, b in zip(elevations, elevations[1:]))
    raw = sum(max(0.0, b["terrain"] - a["terrain"]) for a, b in zip(points, points[1:]))
    misfit = sorted(abs(p["elevation"] - p["terrain"]) for p in points if p["trusted"])
    lines = [
        f"Length            {length / 1000:.2f} km",
        f"Start and end     {elevations[0]:.0f} m and {elevations[-1]:.0f} m",
        f"Ascent            {ascent:.0f} m ({net:.0f} m net; unsmoothed terrain {raw:.0f} m)",
        f"Average grade     {net / length * 100:.2f} %",
    ]
    for window in (10, 50, 100, 500):
        values = grades(points, window)
        lines.append(f"Grade over {window:>3} m  {min(values):5.1f} % to {max(values):4.1f} %")
    lines += [
        f"Off the terrain   median {misfit[len(misfit) // 2]:.1f} m, "
        f"95 % within {misfit[len(misfit) * 95 // 100]:.1f} m, worst {misfit[-1]:.1f} m",
        f"Hairpins          {len(hairpins(points))} turns of 135° or more",
        "Tunnels, galleries and bridges:",
    ]
    for s in sections:
        lines.append(f"  {s['start'] / 1000:6.2f} km  {s['end'] - s['start']:4.0f} m  "
                     f"{s['kind']:<7}  {s['name'] or ''}".rstrip())
    lines.append("Per kilometre:")
    per_km = round(1000 / STEP)
    for i in range(0, len(points) - 1, per_km):
        a, b = points[i], points[min(i + per_km, len(points) - 1)]
        grade = (b["elevation"] - a["elevation"]) / (b["distance"] - a["distance"]) * 100
        lines.append(f"  {a['distance'] / 1000:4.0f} km  {a['elevation']:5.0f} m  {grade:5.1f} %")
    return "\n".join(lines)


def write_json(path, points, sections):
    track = {
        "name": NAME,
        "attribution": ATTRIBUTION,
        "length": round(points[-1]["distance"], 1),
        # East and north are UTM zone 32N, the grid of the landscape.
        "columns": ["distance", "lat", "lon", "elevation", "east", "north"],
        "points": [[round(p["distance"], 1), round(p["lat"], 7), round(p["lon"], 7),
                    round(p["elevation"], 2), round(p["east"], 2), round(p["north"], 2)]
                   for p in points],
        "sections": [{**s, "start": round(s["start"], 1), "end": round(s["end"], 1)}
                     for s in sections],
    }
    path.write_text(json.dumps(track, ensure_ascii=False, separators=(",", ":")) + "\n", "utf-8")


def write_gpx(path, points):
    rows = "\n".join(
        f'      <trkpt lat="{p["lat"]:.7f}" lon="{p["lon"]:.7f}"><ele>{p["elevation"]:.2f}</ele></trkpt>'
        for p in points)
    path.write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<gpx version="1.1" creator="FreeVelo" xmlns="http://www.topografix.com/GPX/1/1">\n'
        f"  <metadata><name>{NAME}</name><desc>{ATTRIBUTION}</desc></metadata>\n"
        f"  <trk>\n    <name>{NAME}</name>\n    <trkseg>\n{rows}\n    </trkseg>\n  </trk>\n</gpx>\n",
        "utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--osm", required=True, type=Path, help="Overpass reply with the roads")
    parser.add_argument("--dem", required=True, type=Path, nargs="+", help="TINITALY .tif tiles")
    parser.add_argument("--out", required=True, type=Path,
                        help="output path without extension; .json and .gpx are added")
    args = parser.parse_args()
    points, sections = build(json.loads(args.osm.read_text("utf-8")), Terrain(args.dem))
    args.out.parent.mkdir(parents=True, exist_ok=True)
    write_json(args.out.with_name(args.out.name + ".json"), points, sections)
    write_gpx(args.out.with_name(args.out.name + ".gpx"), points)
    print(report(points, sections))


if __name__ == "__main__":
    main()
