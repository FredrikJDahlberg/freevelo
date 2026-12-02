// The landscape built by tools/route/build_terrain.py: which tiles to draw, and their shapes.
// Nothing here draws or fetches, so it can be tested.

/** A tile is divided when the camera is closer to it than its side times this. */
const SPLIT_FACTOR = 1.25;
const MAXIMUM_LOADS = 6;
/** How many tiles are kept before those out of use are let go. */
const KEPT_TILES = 450;
/** Seconds before a tile that failed to load is asked for again. */
const RETRY_AFTER = 10;

/**
 * A square of root tiles, each divided into quarters where the landscape has finer ones. A tile
 * is named `level-column-row`, counted from the south-west corner, in UTM zone 32N.
 */
export class Landscape {
  constructor(manifest) {
    if (manifest.version !== 1) throw new Error(`unknown landscape version ${manifest.version}`);
    [this.east, this.north] = manifest.origin;
    this.rootSize = manifest.root;
    this.cells = manifest.cells;
    this.images = manifest.images;
    this.attribution = manifest.attribution;
    this.tiles = new Set(manifest.tiles);
    this.roots = manifest.tiles.filter((name) => name.startsWith('0-'));
  }

  parse(name) {
    const [level, i, j] = name.split('-').map(Number);
    return { level, i, j, size: this.rootSize / 2 ** level };
  }

  /** The four quarters of a tile, or null if it is not divided. */
  children(name) {
    const { level, i, j } = this.parse(name);
    const quarters = [[0, 0], [1, 0], [0, 1], [1, 1]].map(([a, b]) => `${level + 1}-${2 * i + a}-${2 * j + b}`);
    return this.tiles.has(quarters[0]) ? quarters : null;
  }

  /** The south-west corner of a tile. */
  corner(name) {
    const { i, j, size } = this.parse(name);
    return { east: this.east + i * size, north: this.north + j * size };
  }

  /** How far a place is from a tile, seen from above. */
  distance(name, east, north) {
    const { size } = this.parse(name);
    const at = this.corner(name);
    return Math.hypot(
      Math.max(at.east - east, 0, east - at.east - size),
      Math.max(at.north - north, 0, north - at.north - size)
    );
  }

  /** The root tile, whose image a tile uses, as `column-row`. */
  imageOf(name) {
    const { level, i, j } = this.parse(name);
    return `${i >> level}-${j >> level}`;
  }

  /** Where a place in a tile (0 to 1 from the west and the south) falls in that image. */
  imagePoint(name, x, y) {
    const { level, i, j } = this.parse(name);
    const fx = ((i % 2 ** level) + x) / 2 ** level;
    const fy = ((j % 2 ** level) + y) / 2 ** level;
    const [sw, se, nw, ne] = this.images[this.imageOf(name)];
    return [0, 1].map((k) =>
      (sw[k] * (1 - fx) + se[k] * fx) * (1 - fy) + (nw[k] * (1 - fx) + ne[k] * fx) * fy);
  }
}

/**
 * The tiles to draw from a viewpoint, given those loaded: `draw` covers the landscape without
 * overlap, `need` lists what to load, most urgent first, and `used` is every tile in play.
 * A tile is replaced by its quarters only once all four are loaded.
 */
export function selectTiles(land, east, north, isReady) {
  const draw = [];
  const need = [];
  const used = new Set();
  const visit = (name) => {
    used.add(name);
    const quarters = land.children(name);
    if (quarters && land.distance(name, east, north) < SPLIT_FACTOR * land.parse(name).size) {
      const missing = quarters.filter((q) => !isReady(q));
      if (missing.length === 0) {
        quarters.forEach(visit);
        return;
      }
      need.push(...missing);
      quarters.forEach((q) => used.add(q));
    }
    draw.push(name);
  };
  for (const root of land.roots) {
    if (isReady(root)) visit(root);
    else need.push(root);
  }
  const urgency = new Map(need.map((n) => [n, [land.parse(n).level, land.distance(n, east, north)]]));
  need.sort((a, b) => urgency.get(a)[0] - urgency.get(b)[0] || urgency.get(a)[1] - urgency.get(b)[1]);
  return { draw, need, used };
}

/** Loads tiles as the viewpoint moves, shows the right ones and lets go of those long unused. */
export class TileStore {
  /**
   * `load(name)` promises an object with a `visible` property; `release(object)` frees one.
   */
  constructor(land, { load, release, onError = () => {}, now = () => performance.now() / 1000, keep = KEPT_TILES }) {
    Object.assign(this, { land, load, release, onError, now, keep });
    this.ready = new Map();
    this.loading = new Set();
    this.failed = new Map();
  }

  update(east, north) {
    const time = this.now();
    const { draw, need, used } = selectTiles(this.land, east, north, (name) => this.ready.has(name));
    const shown = new Set(draw);
    for (const [name, entry] of this.ready) {
      entry.item.visible = shown.has(name);
      if (used.has(name)) entry.usedAt = time;
    }
    for (const name of need) {
      if (this.loading.size >= MAXIMUM_LOADS) break;
      if (this.loading.has(name) || time - (this.failed.get(name) ?? -Infinity) < RETRY_AFTER) continue;
      this.fetch(name);
    }
    if (this.ready.size > this.keep) {
      const spare = [...this.ready].filter(([name]) => !used.has(name)).sort((a, b) => a[1].usedAt - b[1].usedAt);
      for (const [name, entry] of spare.slice(0, this.ready.size - this.keep)) {
        this.release(entry.item);
        this.ready.delete(name);
      }
    }
  }

  fetch(name) {
    this.loading.add(name);
    this.load(name).then(
      (item) => {
        this.loading.delete(name);
        this.failed.delete(name);
        item.visible = false; // until the next update chooses it
        this.ready.set(name, { item, usedAt: this.now() });
      },
      (error) => {
        this.loading.delete(name);
        this.failed.set(name, this.now());
        this.onError(error);
      });
  }
}

/**
 * The shape of a tile from its heights (decimetres, rows from south to north): +x east, -z
 * north, from its south-west corner. A skirt hangs from the edges to hide the cracks between
 * tiles of different fineness.
 */
export function tileShape(land, name, heights) {
  const side = land.cells + 1;
  if (heights.length !== side * side) throw new Error(`tile ${name} has ${heights.length} heights`);
  const spacing = land.parse(name).size / land.cells;
  const skirtDepth = 3 * spacing + 20;
  const count = side * side + 4 * side;
  const positions = new Float32Array(count * 3);
  const uvs = new Float32Array(count * 2);
  const indices = [];
  const place = (index, c, r, drop) => {
    positions.set([c * spacing, heights[r * side + c] / 10 - drop, -r * spacing], index * 3);
    uvs.set(land.imagePoint(name, c / land.cells, r / land.cells), index * 2);
  };
  for (let r = 0; r < side; r++) for (let c = 0; c < side; c++) place(r * side + c, c, r, 0);
  for (let r = 0; r < land.cells; r++) {
    for (let c = 0; c < land.cells; c++) {
      const a = r * side + c;
      indices.push(a, a + 1, a + side, a + 1, a + side + 1, a + side);
    }
  }
  const edges = [
    (k) => [k, 0], (k) => [k, land.cells], (k) => [0, k], (k) => [land.cells, k],
  ];
  edges.forEach((edge, e) => {
    for (let k = 0; k < side; k++) {
      const [c, r] = edge(k);
      const low = side * side + e * side + k;
      place(low, c, r, skirtDepth);
      if (k === land.cells) continue;
      const [nextC, nextR] = edge(k + 1);
      const top = r * side + c;
      const nextTop = nextR * side + nextC;
      indices.push(top, low, nextTop, nextTop, low, low + 1);
    }
  });
  return { positions, uvs, indices: new Uint32Array(indices) };
}
