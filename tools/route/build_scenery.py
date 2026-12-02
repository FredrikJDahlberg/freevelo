#!/usr/bin/env python3
"""Places trees, rocks, buildings and road furniture along the climb, in site/scenery.

Needs only the Python standard library, the track from build_route.py, the landscape from
build_terrain.py and an Overpass reply to scenery.overpassql.
"""

import argparse
import json
import math
import random
import re
import sys
from array import array
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_route import utm32  # noqa: E402

# All distances are in metres.
ROAD_HALF_WIDTH = 3.0
# How near the middle of any stretch of road things may stand.
TREE_CLEARANCE = 7.5
ROCK_CLEARANCE = 6.0
BUILDING_CLEARANCE = 4.5
TUNNEL_CLEARANCE = 11.5  # clear of the cover built over a tunnel
# Out to what distance from the road each thing is placed, and how far apart.
FOREST = ((150, 7.0), (500, 12.0))
SCRUB = ((150, 8.0),)
ROCKS = ((90, 6.0),)
BUILDINGS = 700
# A barrier stands where the ground off an edge is this far below the road,
BARRIER_DROP = 2.0
# measured this far from the middle: beyond the strip that the landscape levels for the road.
BARRIER_OFFSET = 14.0
PARAPET_DROP = 6.0  # A deeper drop gets a stone wall rather than a steel rail.
SHORTEST_BARRIER = 15


class Ground:
    """Heights of the built landscape, from the finest tile at each place."""

    def __init__(self, folder):
        self.folder = folder
        manifest = json.loads((folder / "manifest.json").read_text("utf-8"))
        self.east, self.north = manifest["origin"]
        self.root, self.cells = manifest["root"], manifest["cells"]
        self.tiles = set(manifest["tiles"])
        self.loaded = {}

    def height(self, east, north):
        found = None
        level = 0
        while True:
            size = self.root / 2**level
            i, j = int((east - self.east) // size), int((north - self.north) // size)
            name = f"{level}-{i}-{j}"
            if name not in self.tiles:
                break
            found = (name, self.east + i * size, self.north + j * size, size / self.cells)
            level += 1
        if found is None:
            return None
        name, west, south, step = found
        heights = self.loaded.get(name)
        if heights is None:
            heights = array("H", (self.folder / "h" / f"{name}.bin").read_bytes())
            if sys.byteorder == "big":
                heights.byteswap()
            self.loaded[name] = heights
        x, y = (east - west) / step, (north - south) / step
        c, r = min(int(x), self.cells - 1), min(int(y), self.cells - 1)
        u, v = x - c, y - r
        side = self.cells + 1
        a, b = heights[r * side + c], heights[r * side + c + 1]
        d, e = heights[(r + 1) * side + c], heights[(r + 1) * side + c + 1]
        # The same two triangles to a square as the page draws.
        if u + v <= 1:
            value = a * (1 - u - v) + b * u + d * v
        else:
            value = e * (u + v - 1) + d * (1 - u) + b * (1 - v)
        return value / 10


class Road:
    def __init__(self, track):
        column = {name: i for i, name in enumerate(track["columns"])}
        self.distance = [p[column["distance"]] for p in track["points"]]
        self.east = [p[column["east"]] for p in track["points"]]
        self.north = [p[column["north"]] for p in track["points"]]
        self.height = [p[column["elevation"]] for p in track["points"]]
        self.sections = track["sections"]
        self.covered = [any(s["kind"] != "bridge" and s["start"] <= d <= s["end"] for s in self.sections)
                        for d in self.distance]
        self.squares = {}
        for i, (e, n) in enumerate(zip(self.east, self.north)):
            self.squares.setdefault((int(e // 25), int(n // 25)), []).append(i)

    def near(self, east, north, reach):
        """The points of the road within `reach` (at most 25 m) of a place, as (index, distance)."""
        a, b = int(east // 25), int(north // 25)
        for da in (-1, 0, 1):
            for db in (-1, 0, 1):
                for i in self.squares.get((a + da, b + db), ()):
                    away = math.hypot(self.east[i] - east, self.north[i] - north)
                    if away < reach:
                        yield i, away

    def clear(self, east, north, clearance):
        """Whether a place is far enough from every stretch of road, and from tunnel covers."""
        return not any(away < (TUNNEL_CLEARANCE if self.covered[i] else clearance)
                       for i, away in self.near(east, north, max(clearance, TUNNEL_CLEARANCE)))

    def beside(self, i, offset):
        """The place `offset` metres to the right of a point (to the left if negative)."""
        a, b = max(i - 1, 0), min(i + 1, len(self.east) - 1)
        de, dn = self.east[b] - self.east[a], self.north[b] - self.north[a]
        length = math.hypot(de, dn)
        return self.east[i] + dn / length * offset, self.north[i] - de / length * offset


class Reach:
    """Roughly how far places are from the road, on a grid, out to a limit."""

    CELL = 20.0

    def __init__(self, road, limit):
        self.cells = {}
        span = int(limit // self.CELL) + 1
        for east, north in zip(road.east[::4], road.north[::4]):
            a, b = int(east // self.CELL), int(north // self.CELL)
            for da in range(-span, span + 1):
                for db in range(-span, span + 1):
                    away = math.hypot((a + da + 0.5) * self.CELL - east, (b + db + 0.5) * self.CELL - north)
                    if away <= limit and away < self.cells.get((a + da, b + db), math.inf):
                        self.cells[a + da, b + db] = away

    def distance(self, east, north):
        return self.cells.get((int(east // self.CELL), int(north // self.CELL)), math.inf)


def segments(element):
    """The outline of a way or multipolygon as straight pieces in UTM; holes included."""
    lines = ([element.get("geometry", [])] if element["type"] == "way"
             else [m.get("geometry", []) for m in element.get("members", [])
                   if m.get("role") in ("outer", "inner")])
    for line in lines:
        points = [utm32(p["lat"], p["lon"]) for p in line]
        yield from zip(points, points[1:])


def inside(outline, spacing):
    """The points of a square grid inside an outline (even-odd rule), as (column, row)."""
    if not outline:
        return
    low = min(min(a[1], b[1]) for a, b in outline)
    high = max(max(a[1], b[1]) for a, b in outline)
    crossings = {}
    for (x0, y0), (x1, y1) in outline:
        if y0 == y1:
            continue
        for row in range(math.ceil(min(y0, y1) / spacing), math.ceil(max(y0, y1) / spacing)):
            crossings.setdefault(row, []).append(x0 + (row * spacing - y0) / (y1 - y0) * (x1 - x0))
    for row in range(math.ceil(low / spacing), int(high // spacing) + 1):
        xs = sorted(crossings.get(row, ()))
        for left, right in zip(xs[::2], xs[1::2]):
            for column in range(math.ceil(left / spacing), int(right // spacing) + 1):
                yield column, row


def scatter(elements, rings, clearance, road, reach, ground, seed):
    """Places spread over areas: (east, north, height, size, turn), thinning away from the road."""
    outlines = [list(segments(e)) for e in elements]
    placed = []
    inner = 0
    for limit, spacing in rings:
        taken = set()
        for outline in outlines:
            for column, row in inside(outline, spacing):
                if (column, row) in taken:
                    continue
                taken.add((column, row))
                # The same place gets the same tree, whatever else changes.
                chance = random.Random(f"{seed}:{spacing}:{column}:{row}")
                east = (column + chance.uniform(-0.4, 0.4)) * spacing
                north = (row + chance.uniform(-0.4, 0.4)) * spacing
                away = reach.distance(east, north)
                if not inner <= away < limit or not road.clear(east, north, clearance):
                    continue
                height = ground.height(east, north)
                if height is not None:
                    placed.append((east, north, height, chance.uniform(0.0, 1.0), chance.uniform(0.0, 1.0)))
        inner = limit
    return placed


def buildings(elements, road, reach, ground):
    found = []
    for element in elements:
        if element["type"] == "way":
            lines = [element.get("geometry", [])]
        else:
            lines = [m.get("geometry", []) for m in element.get("members", []) if m.get("role") == "outer"]
        for line in lines:
            if len(line) < 4 or line[0] != line[-1]:
                continue
            ring = [utm32(p["lat"], p["lon"]) for p in line[:-1]]
            if min(reach.distance(*p) for p in ring) > BUILDINGS:
                continue
            # Walls are tested along their length, not only at the corners.
            walls = [(a[0] + (b[0] - a[0]) * k / 8, a[1] + (b[1] - a[1]) * k / 8)
                     for a, b in zip(ring, ring[1:] + ring[:1]) for k in range(8)]
            if not all(road.clear(e, n, BUILDING_CLEARANCE) for e, n in walls):
                continue
            heights = [ground.height(*p) for p in ring]
            if None in heights:
                continue
            area = abs(sum(a[0] * b[1] - b[0] * a[1] for a, b in
                           zip([(e - ring[0][0], n - ring[0][1]) for e, n in ring],
                               [(e - ring[0][0], n - ring[0][1]) for e, n in ring[1:] + ring[:1]]))) / 2
            found.append({"ring": ring, "ground": sum(heights) / len(heights), "low": min(heights),
                          "height": wall_height(element.get("tags", {}), area)})
    return found


def wall_height(tags, area):
    """The height of the walls: as mapped, or guessed from the size of the footprint."""
    for key, scale in (("height", 1.0), ("building:levels", 3.0)):
        match = re.match(r"\s*(\d+(\.\d+)?)", tags.get(key, ""))
        if match:
            return min(max(float(match[1]) * scale, 2.5), 30.0)
    return 3.0 if area < 40 else 5.0 if area < 120 else 7.0


def runs(flags):
    """The (first, last) index of each run of true flags."""
    start = None
    for i, flag in enumerate(flags + [False]):
        if flag and start is None:
            start = i
        elif not flag and start is not None:
            yield start, i - 1
            start = None


def barriers(road, ground):
    """Where rails and parapets stand: {"side": ±1 (right or left), "kind", "from", "to"}."""
    found = []
    bridge = [any(s["kind"] == "bridge" and s["start"] <= d <= s["end"] for s in road.sections)
              for d in road.distance]
    for side in (-1, 1):
        drops = []
        for i in range(len(road.distance)):
            height = ground.height(*road.beside(i, side * BARRIER_OFFSET))
            drop = 0.0 if height is None else road.height[i] - height
            if bridge[i]:
                drop = max(drop, PARAPET_DROP + 1)
            # No barrier across another stretch of road, as on the inside of a hairpin, nor in a tunnel.
            edge = road.beside(i, side * (ROAD_HALF_WIDTH + 0.4))
            crosses = any(abs(j - i) > 3 and away < ROAD_HALF_WIDTH + 0.3 and abs(road.height[j] - road.height[i]) < 3
                          for j, away in road.near(*edge, ROAD_HALF_WIDTH + 0.3))
            drops.append(0.0 if crosses or road.covered[i] else drop)
        wanted = [d > BARRIER_DROP for d in drops]
        # Short gaps are closed, then short pieces dropped.
        for a, b in list(runs([not w for w in wanted])):
            if a > 0 and b < len(wanted) - 1 and road.distance[b] - road.distance[a] <= 10 \
                    and not any(road.covered[a : b + 1]):
                wanted[a : b + 1] = [True] * (b - a + 1)
        for a, b in runs(wanted):
            if road.distance[b] - road.distance[a] < SHORTEST_BARRIER:
                continue
            deep = [d > PARAPET_DROP for d in drops[a : b + 1]]
            # One kind to a piece: whichever suits most of it.
            kind = "parapet" if sum(deep) * 2 > len(deep) else "rail"
            found.append({"side": side, "kind": kind, "from": road.distance[a], "to": road.distance[b]})
    return found


def hairpins(elements, road):
    found = {}
    for element in elements:
        match = re.fullmatch(r"Tornante (\d+)", element.get("tags", {}).get("name", ""))
        if element["type"] != "node" or not match:
            continue
        east, north = utm32(element["lat"], element["lon"])
        near = list(road.near(east, north, 25))
        if near:
            i, away = min(near, key=lambda item: item[1])
            number = int(match[1])
            if number not in found or away < found[number][1]:
                found[number] = (road.distance[i], away)
    return [{"number": number, "distance": d} for number, (d, _) in sorted(found.items())]


def open_sides(road, ground):
    """For each gallery, the side (±1) that looks over the valley: where the ground is lower."""
    found = []
    for section in road.sections:
        if section["kind"] != "gallery":
            continue
        points = [i for i, d in enumerate(road.distance) if section["start"] <= d <= section["end"]]
        mean = {side: sum(ground.height(*road.beside(i, side * 25)) for i in points) / len(points)
                for side in (-1, 1)}
        found.append({"start": section["start"], "side": min(mean, key=mean.get)})
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--osm", required=True, type=Path, help="Overpass reply to scenery.overpassql")
    parser.add_argument("--route", required=True, type=Path, help="the track from build_route.py")
    parser.add_argument("--terrain", required=True, type=Path, help="the folder from build_terrain.py")
    parser.add_argument("--out", required=True, type=Path, help="folder for the scenery")
    args = parser.parse_args()

    elements = json.loads(args.osm.read_text("utf-8"))["elements"]
    road = Road(json.loads(args.route.read_text("utf-8")))
    ground = Ground(args.terrain)
    reach = Reach(road, BUILDINGS)

    def tagged(**wanted):
        return [e for e in elements
                if any(e.get("tags", {}).get(key) in values for key, values in wanted.items())]

    kinds = {
        "tree": scatter(tagged(natural={"wood"}, landuse={"forest"}), FOREST, TREE_CLEARANCE,
                        road, reach, ground, "tree"),
        "bush": scatter(tagged(natural={"scrub"}), SCRUB, TREE_CLEARANCE, road, reach, ground, "bush"),
        "rock": scatter(tagged(natural={"scree", "bare_rock"}), ROCKS, ROCK_CLEARANCE,
                        road, reach, ground, "rock"),
    }
    # Scene coordinates, as the page's: metres east of the start, the altitude, metres south of it.
    origin_east, origin_north = road.east[0], road.north[0]
    values = array("f")
    for placed in kinds.values():
        for east, north, height, size, turn in placed:
            values.extend((east - origin_east, height, origin_north - north, size, turn))
    if sys.byteorder == "big":
        values.byteswap()

    houses = [
        {"ring": [[round(e - origin_east, 1), round(origin_north - n, 1)] for e, n in b["ring"]],
         "base": round(b["low"] - 0.5, 1), "eaves": round(b["ground"] + b["height"], 1)}
        for b in buildings([e for e in elements if "building" in e.get("tags", {})], road, reach, ground)
    ]
    scenery = {
        "version": 1,
        "attribution": "Scenery © OpenStreetMap contributors, ODbL 1.0",
        "placed": {kind: len(placed) for kind, placed in kinds.items()},
        "buildings": houses,
        "barriers": barriers(road, ground),
        "hairpins": hairpins(elements, road),
        "openSides": open_sides(road, ground),
    }
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "placed.bin").write_bytes(values.tobytes())
    (args.out / "scenery.json").write_text(
        json.dumps(scenery, ensure_ascii=False, separators=(",", ":")) + "\n", "utf-8")

    for kind, placed in kinds.items():
        print(f"{len(placed):6} {kind}s")
    print(f"{len(houses):6} buildings")
    for kind in ("rail", "parapet"):
        pieces = [b for b in scenery["barriers"] if b["kind"] == kind]
        print(f"{sum(b['to'] - b['from'] for b in pieces) / 1000:6.1f} km of {kind} in {len(pieces)} pieces")
    numbers = [h["number"] for h in scenery["hairpins"]]
    missing = sorted(set(range(1, max(numbers, default=0) + 1)) - set(numbers))
    print(f"{len(numbers):6} numbered hairpins, missing {missing or 'none'}")
    for h in scenery["hairpins"]:
        print(f"         {h['number']:2} at {h['distance'] / 1000:5.2f} km")
    print("Galleries open to the", ", ".join(
        "right" if s["side"] > 0 else "left" for s in scenery["openSides"]) or "—")


if __name__ == "__main__":
    main()
