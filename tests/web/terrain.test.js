import { describe, expect, test } from 'bun:test';
import { existsSync, readFileSync } from 'node:fs';
import { Landscape, TileStore, selectTiles, tileShape } from '../../site/terrain.js';
import { Route } from '../../site/ride.js';

/** Two root tiles side by side; the western one divided twice towards its south-west corner. */
const small = () => new Landscape({
  version: 1,
  origin: [1000, 2000],
  root: 400,
  cells: 4,
  attribution: [],
  tiles: ['0-0-0', '0-1-0', '1-0-0', '1-1-0', '1-0-1', '1-1-1', '2-0-0', '2-1-0', '2-0-1', '2-1-1'],
  images: { '0-0': [[0, 0], [1, 0], [0, 1], [1, 1]], '1-0': [[0.1, 0], [1, 0.1], [0, 0.9], [0.9, 1]] },
});
const all = () => true;
/** The share of the two roots that a set of tiles covers, as areas. */
const area = (land, names) => names.reduce((sum, n) => sum + land.parse(n).size ** 2, 0);

describe('choosing tiles', () => {
  test('divides near the viewpoint and covers the ground once', () => {
    const land = small();
    const { draw, need } = selectTiles(land, 1010, 2010, all);
    expect(need).toEqual([]);
    expect(draw).toContain('2-0-0');
    expect(area(land, draw)).toBe(2 * 400 ** 2);
    expect(draw).not.toContain('0-0-0');
    expect(draw).not.toContain('1-0-0');
  });

  test('leaves the far landscape coarse', () => {
    expect(selectTiles(small(), 9000, 9000, all).draw).toEqual(['0-0-0', '0-1-0']);
  });

  test('draws a tile until all its quarters are loaded', () => {
    const loaded = new Set(['0-0-0', '0-1-0', '1-0-0', '1-1-0', '1-0-1']);
    const { draw, need, used } = selectTiles(small(), 1010, 2010, (n) => loaded.has(n));
    expect(draw).toEqual(['0-0-0', '0-1-0']);
    expect(need).toEqual(['1-1-1']);
    expect(used.has('1-0-0')).toBe(true);
  });

  test('asks for the coarsest and nearest first', () => {
    expect(selectTiles(small(), 1500, 2010, () => false).need).toEqual(['0-1-0', '0-0-0']);
  });
});

describe('the tile store', () => {
  const settle = () => new Promise((r) => setTimeout(r, 0));
  const fixture = (options = {}) => {
    const items = new Map();
    const released = [];
    let time = 0;
    const store = new TileStore(small(), {
      load: async (name) => {
        const item = { name, visible: true };
        items.set(name, item);
        return item;
      },
      release: (item) => released.push(item.name),
      now: () => time,
      ...options,
    });
    const run = async (east, north, times = 6) => {
      for (let i = 0; i < times; i++) {
        time += 1;
        store.update(east, north);
        await settle();
      }
    };
    const visible = () => [...items.values()].filter((i) => i.visible).map((i) => i.name).sort();
    return { store, items, released, run, visible, tick: (s) => { time += s; } };
  };

  test('loads level by level and shows only the finest chosen', async () => {
    const { run, visible } = fixture();
    await run(1010, 2010);
    expect(visible()).toEqual(['0-1-0', '1-0-1', '1-1-0', '1-1-1', '2-0-0', '2-0-1', '2-1-0', '2-1-1']);
  });

  test('lets go of the longest unused tiles beyond its limit, never one in use', async () => {
    const { run, released, visible } = fixture({ keep: 4 });
    await run(1010, 2010);
    expect(released).toEqual([]);
    await run(9000, 9000);
    expect(released.length).toBe(6);
    expect(released).not.toContain('0-0-0');
    expect(visible()).toContain('0-0-0');
  });

  test('tries a failed tile again only after a while', async () => {
    let tries = 0;
    const errors = [];
    const { store, tick } = fixture({
      load: async () => { tries += 1; throw new Error('no file'); },
      onError: (e) => errors.push(e.message),
    });
    store.update(0, 0);
    await settle();
    store.update(0, 0);
    await settle();
    expect(tries).toBe(2); // the two roots, once each
    tick(11);
    store.update(0, 0);
    await settle();
    expect(tries).toBe(4);
    expect(errors[0]).toBe('no file');
  });
});

describe('shapes and images', () => {
  test('places heights east and north of the corner, with a skirt below the edges', () => {
    const heights = Uint16Array.from({ length: 25 }, (_, i) => 1000 + i * 10);
    const { positions, uvs, indices } = tileShape(small(), '0-0-0', heights);
    expect(Array.from(positions.slice(0, 3))).toEqual([0, 100, -0]);
    expect(Array.from(positions.slice(24 * 3, 25 * 3))).toEqual([400, 124, -400]);
    expect(positions.length / 3).toBe(25 + 4 * 5);
    expect(uvs.length / 2).toBe(45);
    expect(indices.length).toBe(16 * 6 + 4 * 4 * 6);
    expect(Math.max(...indices)).toBe(44);
    expect(positions[25 * 3 + 1]).toBeCloseTo(100 - 320, 4);
  });

  test('faces the ground upwards', () => {
    const { positions: p, indices } = tileShape(small(), '0-0-0', new Uint16Array(25));
    for (let t = 0; t < 16 * 6; t += 3) {
      const [a, b, c] = [0, 1, 2].map((k) => Array.from(p.slice(indices[t + k] * 3, indices[t + k] * 3 + 3)));
      const up = (b[2] - a[2]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[2] - a[2]);
      expect(up).toBeGreaterThan(0);
    }
  });

  test('refuses heights of the wrong number', () => {
    expect(() => tileShape(small(), '0-0-0', new Uint16Array(3))).toThrow('3 heights');
  });

  test('takes each tile its part of the root image', () => {
    const land = small();
    expect(land.imageOf('2-1-1')).toBe('0-0');
    expect(land.imagePoint('2-1-1', 0, 0)).toEqual([0.25, 0.25]);
    expect(land.imagePoint('2-1-1', 1, 1)).toEqual([0.5, 0.5]);
    expect(land.imagePoint('0-1-0', 0, 0)).toEqual([0.1, 0]);
    expect(land.imagePoint('0-1-0', 1, 1)).toEqual([0.9, 1]);
  });
});

// The built landscape is not in the repository, so this runs only where it has been built.
const folder = new URL('../../site/terrain/', import.meta.url);
describe.skipIf(!existsSync(new URL('manifest.json', folder)))('the built landscape', () => {
  test('never covers the road, whichever tiles are drawn from on it', () => {
    const land = new Landscape(JSON.parse(readFileSync(new URL('manifest.json', folder))));
    const route = new Route(JSON.parse(readFileSync(new URL('../../site/routes/bormio-stelvio.json', import.meta.url))));
    const heights = new Map();
    const height = (name, east, north) => {
      if (!heights.has(name)) {
        const file = readFileSync(new URL(`h/${name}.bin`, folder));
        heights.set(name, new Uint16Array(file.buffer, file.byteOffset, file.length / 2));
      }
      const h = heights.get(name);
      const at = land.corner(name);
      const spacing = land.parse(name).size / land.cells;
      const x = (east - at.east) / spacing;
      const y = (north - at.north) / spacing;
      const c = Math.min(Math.floor(x), land.cells - 1);
      const r = Math.min(Math.floor(y), land.cells - 1);
      const [u, v] = [x - c, y - r];
      const get = (a, b) => h[b * (land.cells + 1) + a] / 10;
      return u + v <= 1
        ? get(c, r) * (1 - u - v) + get(c + 1, r) * u + get(c, r + 1) * v
        : get(c + 1, r + 1) * (u + v - 1) + get(c, r + 1) * (1 - u) + get(c + 1, r) * (1 - v);
    };
    let covered = 0;
    let worst = -Infinity;
    // From viewpoints along the road, every stretch of road in every tile drawn.
    for (let from = 0; from <= route.length; from += 500) {
      const viewer = route.at(from);
      const { draw } = selectTiles(land, route.origin.east + viewer.x, route.origin.north - viewer.z, () => true);
      for (let d = 0; d <= route.length; d += 7) {
        const p = route.at(d);
        const a = route.at(d - 3);
        const b = route.at(d + 3);
        const length = Math.hypot(b.x - a.x, b.z - a.z);
        for (const side of [-3, 0, 3]) {
          const east = route.origin.east + p.x - ((b.z - a.z) / length) * side;
          const north = route.origin.north - p.z - ((b.x - a.x) / length) * side;
          const name = draw.find((n) => land.distance(n, east, north) === 0);
          const over = height(name, east, north) - (p.y + 0.05);
          worst = Math.max(worst, over);
          if (over > 0) covered += 1;
        }
      }
    }
    expect({ covered, worst: worst > 0 ? worst : 'below' }).toEqual({ covered: 0, worst: 'below' });
  }, 60_000);
});
