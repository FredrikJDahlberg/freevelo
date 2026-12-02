import { describe, expect, test } from 'bun:test';
import { existsSync, readFileSync } from 'node:fs';
import {
  CELL, FIELDS, buildingShape, coveredStretches, drawn, frame, groupByCell, isCovered, kilometreSigns,
  parsePlaced, portal, roomySide, sweep, tunnelProfiles,
} from '../../site/scenery.js';
import { Route } from '../../site/ride.js';

const track = JSON.parse(readFileSync(new URL('../../site/routes/bormio-stelvio.json', import.meta.url)));
const route = new Route(track);

/** A level road due east. */
const eastward = new Route({
  name: 'east',
  columns: ['distance', 'east', 'north', 'elevation'],
  points: Array.from({ length: 21 }, (_, i) => [i * 5, 600_000 + i * 5, 5_100_000, 100]),
});

describe('placed things', () => {
  const counts = { tree: 2, bush: 0, rock: 1 };

  test('are read kind by kind', () => {
    const values = Float32Array.from({ length: 3 * FIELDS }, (_, i) => i);
    const placed = parsePlaced(values.buffer, counts);
    expect(placed.tree.length).toBe(2 * FIELDS);
    expect(placed.bush.length).toBe(0);
    expect(Array.from(placed.rock)).toEqual([10, 11, 12, 13, 14]);
    expect(() => parsePlaced(new Float32Array(4).buffer, counts)).toThrow('expected 3');
  });

  test('are grouped by square, shuffled by their turn', () => {
    const at = (x, z, turn) => [x, 0, z, 0.5, turn];
    const cells = groupByCell(Float32Array.from([...at(10, 10, 0.9), ...at(CELL + 10, 10, 0.5), ...at(20, 20, 0.1)]));
    expect(cells).toEqual([
      { x: CELL / 2, z: CELL / 2, items: [2, 0] },
      { x: CELL * 1.5, z: CELL / 2, items: [1] },
    ]);
  });

  test('thin out with distance', () => {
    const reach = { full: 100, thin: 200 };
    expect([50, 150, 250].map((d) => drawn(10, d, reach))).toEqual([10, 4, 0]);
  });
});

describe('along the road', () => {
  test('right of a rider heading east is south', () => {
    const f = frame(eastward, 50);
    expect([f.fx, f.fz, f.rx, f.rz].map(Math.round)).toEqual([1, 0, -0, 1].map(Math.round));
  });

  test('carries a cross-section from one end to the other', () => {
    const { positions, uvs, indices } = sweep(eastward, 10, 20, [[-3, 0], [3, 2]], 5);
    expect(positions.length).toBe(3 * 2 * 3);
    expect(indices.length).toBe(2 * 6);
    const first = positions.slice(0, 6).map((v) => Math.round(v * 100) / 100);
    expect(first).toEqual([10, 100, -3, 10, 102, 3]);
    expect(uvs[3]).toBeCloseTo(Math.hypot(6, 2), 6);
  });
});

describe('tunnels', () => {
  test('join where they touch', () => {
    const stretches = coveredStretches(route.sections);
    expect(stretches.length).toBe(7);
    const joined = stretches.find((s) => s.parts.length === 2);
    expect(joined.parts.map((p) => p.kind)).toEqual(['gallery', 'tunnel']);
  });

  test('leave a gallery open on one side below the roof', () => {
    for (const side of [-1, 1]) {
      const { lining, cover } = tunnelProfiles('gallery', side);
      expect(lining.every(([x, y]) => x * side <= 0 || y >= 3)).toBe(true);
      expect(cover.every(([x, y]) => x * side <= 0 || y >= 3)).toBe(true);
      // From left to right.
      expect(cover[0][0]).toBeLessThan(cover.at(-1)[0]);
    }
    expect(tunnelProfiles('tunnel', 1).lining.length).toBe(9);
  });

  test('are wide enough for the rider, who keeps right', () => {
    const { lining } = tunnelProfiles('tunnel', 1);
    expect(Math.max(...lining.map((p) => p[0]))).toBeGreaterThan(3);
  });

  test('have a rim and a face at each mouth', () => {
    const { rim, face } = portal(eastward, 50);
    expect(rim.positions.length).toBe(25 * 2 * 3);
    expect(face.positions.length).toBe(25 * 2 * 3);
  });
});

describe('signs', () => {
  test('stand at the kilometres that are in the open', () => {
    const signs = kilometreSigns(route);
    expect(signs.map((s) => s.distance)).not.toContain(7000); // in Galleria Piattamartina
    expect(signs.length).toBeGreaterThan(17);
    expect(signs.every((s) => !isCovered(route.sections, s.distance))).toBe(true);
    expect(signs[0].lines[0]).toBe('km 1');
    expect(signs.at(-1).lines).toEqual(['km 21', '0.1 km to go', expect.stringContaining('Next 150 m')]);
  });

  test('stand to the right unless another bend is in the way', () => {
    expect(roomySide(eastward, 50)).toBe(1);
  });
});

describe('buildings', () => {
  const house = { ring: [[0, 0], [12, 0], [12, 6], [0, 6]], base: 10, eaves: 16 };

  test('have a wall to each side and a ridge the long way', () => {
    const { walls, roof } = buildingShape(house);
    expect(walls.positions.length).toBe(4 * 6 * 3);
    expect(roof.positions.length).toBe(4 * 6 * 3);
    const ridge = [];
    for (let i = 0; i < roof.positions.length; i += 3) {
      if (roof.positions[i + 1] > 16.1) ridge.push([roof.positions[i], roof.positions[i + 2]]);
    }
    expect(Math.min(...ridge.map((p) => p[0]))).toBeCloseTo(3, 5);
    expect(Math.max(...ridge.map((p) => p[0]))).toBeCloseTo(9, 5);
    expect(ridge.every((p) => Math.abs(p[1] - 3) < 1e-6)).toBe(true);
  });

  test('look the same every time', () => {
    expect(buildingShape(house)).toEqual(buildingShape(house));
  });
});

// The built scenery goes with the built landscape.
const folder = new URL('../../site/scenery/', import.meta.url);
describe.skipIf(!existsSync(new URL('scenery.json', folder)))('the built scenery', () => {
  const read = () => {
    const scenery = JSON.parse(readFileSync(new URL('scenery.json', folder)));
    const file = readFileSync(new URL('placed.bin', folder));
    return { scenery, placed: parsePlaced(file.buffer.slice(file.byteOffset, file.byteOffset + file.length), scenery.placed) };
  };
  /** How far a place is from the road, between its points too. */
  const fromRoad = (x, z) => {
    let least = Infinity;
    for (let i = 1; i < route.xs.length; i++) {
      const [ax, az] = [route.xs[i - 1], route.zs[i - 1]];
      const [dx, dz] = [route.xs[i] - ax, route.zs[i] - az];
      if (Math.abs(ax - x) > 30 || Math.abs(az - z) > 30) continue;
      const u = Math.max(0, Math.min(1, ((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz)));
      least = Math.min(least, Math.hypot(ax + u * dx - x, az + u * dz - z));
    }
    return least;
  };

  test('puts nothing on the road', () => {
    const { scenery, placed } = read();
    for (const [kind, clearance] of [['tree', 6.5], ['bush', 6.5], ['rock', 5]]) {
      let least = Infinity;
      for (let i = 0; i < placed[kind].length; i += FIELDS) least = Math.min(least, fromRoad(placed[kind][i], placed[kind][i + 2]));
      expect(least).toBeGreaterThan(clearance);
    }
    for (const { ring } of scenery.buildings) {
      for (const [x, z] of ring) expect(fromRoad(x, z)).toBeGreaterThan(3.8);
    }
  }, 60_000);

  test('numbers the hairpins down from the top', () => {
    const { hairpins } = read().scenery;
    expect(hairpins.map((h) => h.number)).toEqual(Array.from({ length: 38 }, (_, i) => i + 1));
    for (let i = 1; i < hairpins.length; i++) expect(hairpins[i].distance).toBeLessThan(hairpins[i - 1].distance);
  });

  test('keeps barriers on the route and out of tunnels', () => {
    for (const { from, to, side } of read().scenery.barriers) {
      expect(to).toBeGreaterThan(from);
      expect(to).toBeLessThanOrEqual(route.length);
      expect(Math.abs(side)).toBe(1);
      expect(isCovered(route.sections, (from + to) / 2, 0)).toBe(false);
    }
  });
});
