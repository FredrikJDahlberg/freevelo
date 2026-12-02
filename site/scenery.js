// The shapes of what stands along the road. Nothing here draws or fetches, so it can be tested.

export const KINDS = ['tree', 'bush', 'rock'];
/** Numbers to each thing in placed.bin: x, y, z, size (0–1) and turn (0–1). */
export const FIELDS = 5;
export const CELL = 200;

/** The things of each kind from placed.bin, which holds them one kind after another. */
export function parsePlaced(buffer, counts) {
  const values = new Float32Array(buffer);
  const total = KINDS.reduce((sum, kind) => sum + counts[kind], 0);
  if (values.length !== total * FIELDS) throw new Error(`expected ${total} things, found ${values.length / FIELDS}`);
  let at = 0;
  return Object.fromEntries(KINDS.map((kind) => {
    const part = values.subarray(at, at + counts[kind] * FIELDS);
    at += part.length;
    return [kind, part];
  }));
}

/**
 * Things grouped by squares of CELL metres: each with its centre and the indices of its things,
 * in an order that has no pattern on the ground, so that the first few are spread all over.
 */
export function groupByCell(values) {
  const cells = new Map();
  for (let i = 0; i < values.length / FIELDS; i++) {
    const a = Math.floor(values[i * FIELDS] / CELL);
    const b = Math.floor(values[i * FIELDS + 2] / CELL);
    const key = `${a},${b}`;
    if (!cells.has(key)) cells.set(key, { x: (a + 0.5) * CELL, z: (b + 0.5) * CELL, items: [] });
    cells.get(key).items.push(i);
  }
  for (const cell of cells.values()) cell.items.sort((i, j) => values[i * FIELDS + 4] - values[j * FIELDS + 4]);
  return [...cells.values()];
}

/**
 * How many of a cell's things to draw from a distance: all within `full` metres, a third out to
 * `thin`, none beyond.
 */
export function drawn(count, distance, { full, thin }) {
  if (distance < full) return count;
  return distance < thin ? Math.ceil(count / 3) : 0;
}

/** A place on the route with the directions ahead and to the rider's right, level. */
export function frame(route, distance) {
  const at = route.at(distance);
  const a = route.at(distance - 2);
  const b = route.at(distance + 2);
  const length = Math.hypot(b.x - a.x, b.z - a.z);
  const fx = (b.x - a.x) / length;
  const fz = (b.z - a.z) / length;
  return { ...at, fx, fz, rx: -fz, rz: fx };
}

/** The place `across` metres to the right of the road and `up` above it. */
export function beside(f, across, up) {
  return [f.x + f.rx * across, f.y + up, f.z + f.rz * across];
}

/**
 * A cross-section, as [across, up] points, carried along the route: a surface with a row of
 * points at every station. Texture coordinates are in metres along and around.
 */
export function sweep(route, from, to, profile, step = 2.5) {
  const stations = Math.max(1, Math.ceil((to - from) / step));
  const around = profile.reduce((lengths, [x, y], i) => {
    lengths.push(i === 0 ? 0 : lengths[i - 1] + Math.hypot(x - profile[i - 1][0], y - profile[i - 1][1]));
    return lengths;
  }, []);
  const positions = [];
  const uvs = [];
  const indices = [];
  for (let s = 0; s <= stations; s++) {
    const d = from + ((to - from) * s) / stations;
    const f = frame(route, d);
    profile.forEach(([across, up], i) => {
      positions.push(...beside(f, across, up));
      uvs.push(d, around[i]);
      if (s < stations && i < profile.length - 1) {
        const a = s * profile.length + i;
        const b = a + profile.length;
        indices.push(a, b, a + 1, b, b + 1, a + 1);
      }
    });
  }
  return { positions, uvs, indices };
}

// ---- Tunnels and galleries

const LINING = [[-4.2, -0.3], [-4.2, 3], [-3.3, 4.4], [-1.7, 5.15], [0, 5.35], [1.7, 5.15], [3.3, 4.4], [4.2, 3], [4.2, -0.3]];
// Wide and high enough to fill the open cutting that the landscape has at a tunnel.
const COVER = [[-10.8, -1.5], [-10, 4.2], [-6.5, 6.8], [0, 7.6], [6.5, 6.8], [10, 4.2], [10.8, -1.5]];

/** The inside and outside of a tunnel, or of a gallery open to the `side` (±1) given. */
export function tunnelProfiles(kind, side) {
  if (kind !== 'gallery') return { lining: LINING, cover: COVER };
  const lining = LINING.filter(([x, y]) => !(x * side > 0 && y < 3));
  const mountain = COVER.filter(([x]) => x * side <= 0);
  const edge = [[side * 4.8, 5], [side * 4.7, 3]];
  // Both run from left to right.
  return { lining, cover: side > 0 ? [...mountain, ...edge] : [...edge.reverse(), ...mountain] };
}

/** Points spread evenly along a line of points. */
function spread(profile, count) {
  const lengths = [0];
  for (let i = 1; i < profile.length; i++) {
    lengths.push(lengths[i - 1] + Math.hypot(profile[i][0] - profile[i - 1][0], profile[i][1] - profile[i - 1][1]));
  }
  return Array.from({ length: count }, (_, k) => {
    const at = (lengths.at(-1) * k) / (count - 1);
    let i = 1;
    while (i < profile.length - 1 && lengths[i] < at) i++;
    const u = (at - lengths[i - 1]) / (lengths[i] - lengths[i - 1]);
    return [0, 1].map((c) => profile[i - 1][c] + u * (profile[i][c] - profile[i - 1][c]));
  });
}

/** The concrete rim round a tunnel's mouth. */
const RIM = LINING.map(([x, y]) => [x * 1.17, y < 0 ? y : y * 1.12]);
/** What lies beside the road inside a tunnel, just under its surface. */
export const FLOOR = [[-4.2, 0.02], [4.2, 0.02]];

/**
 * The face of a tunnel's mouth: the concrete `rim` round the opening, and the `face` of rock from
 * there out to the cover.
 */
export function portal(route, distance) {
  return { rim: band(route, distance, LINING, RIM), face: band(route, distance, RIM, COVER) };
}

/** The flat surface between two cross-sections at one place. */
function band(route, distance, from, to) {
  const f = frame(route, distance);
  const count = 25;
  const inner = spread(from, count);
  const outer = spread(to, count);
  const positions = [];
  const uvs = [];
  const indices = [];
  for (let i = 0; i < count; i++) {
    for (const [across, up] of [inner[i], outer[i]]) {
      positions.push(...beside(f, across, up));
      uvs.push(across, up);
    }
    if (i < count - 1) {
      const a = i * 2;
      indices.push(a, a + 1, a + 2, a + 1, a + 3, a + 2);
    }
  }
  return { positions, uvs, indices };
}

/** Tunnels and galleries that touch, as one covered stretch each. */
export function coveredStretches(sections) {
  const stretches = [];
  for (const section of sections.filter((s) => s.kind !== 'bridge')) {
    const last = stretches.at(-1);
    if (last && section.start - last.end < 1) {
      last.end = section.end;
      last.parts.push(section);
    } else {
      stretches.push({ start: section.start, end: section.end, parts: [section] });
    }
  }
  return stretches;
}

// ---- Signs

/** Whether a place on the route is in a tunnel or gallery, or within `margin` metres of one. */
export function isCovered(sections, distance, margin = 5) {
  return sections.some((s) => s.kind !== 'bridge' && distance > s.start - margin && distance < s.end + margin);
}

/** A board at every kilometre: how far, how much is left and how steep the next one is. */
export function kilometreSigns(route) {
  const signs = [];
  for (let d = 1000; d < route.length - 50; d += 1000) {
    // No room for a board in a tunnel.
    if (isCovered(route.sections, d)) continue;
    const ahead = Math.min(1000, route.length - d);
    const grade = ((route.at(d + ahead).y - route.at(d).y) / ahead) * 100;
    signs.push({
      distance: d,
      lines: [
        `km ${d / 1000}`,
        `${((route.length - d) / 1000).toFixed(1)} km to go`,
        `${ahead < 999 ? `Next ${Math.round(ahead)} m` : 'Next km'} ${grade.toFixed(1)} %`,
      ],
    });
  }
  return signs;
}

/** The side (±1) of the road with most room for a sign `across` metres out: clear of other bends. */
export function roomySide(route, distance, across = 4.2) {
  const room = (side) => {
    const [x, , z] = beside(frame(route, distance), side * across, 0);
    let least = Infinity;
    for (let i = 0; i < route.xs.length; i++) {
      if (Math.abs(route.distances[i] - distance) < 20) continue;
      least = Math.min(least, Math.hypot(route.xs[i] - x, route.zs[i] - z));
    }
    return least;
  };
  // The right, where signs belong, unless it is crowded.
  return room(1) > 4 ? 1 : room(-1) > room(1) ? -1 : 1;
}

// ---- Buildings

const WALL_COLOURS = [0xe8e0d0, 0xd9c9a8, 0xcdb89a, 0xefe9de, 0xc9c4bb, 0xd8b690];
const ROOF_COLOURS = [0x6e4b3e, 0x54565a, 0x7d5542, 0x45474c];

/**
 * Walls on the footprint and a hipped roof, whose ridge runs the long way. Returns two lists of
 * triangles with the colour for each.
 */
export function buildingShape({ ring, base, eaves }) {
  const count = ring.length;
  const mean = [0, 1].map((k) => ring.reduce((sum, p) => sum + p[k], 0) / count);
  // The direction in which the footprint is longest.
  let xx = 0;
  let zz = 0;
  let xz = 0;
  for (const [x, z] of ring) {
    xx += (x - mean[0]) ** 2;
    zz += (z - mean[1]) ** 2;
    xz += (x - mean[0]) * (z - mean[1]);
  }
  const angle = 0.5 * Math.atan2(2 * xz, xx - zz);
  const axis = [Math.cos(angle), Math.sin(angle)];
  const extent = (direction) => {
    const along = ring.map(([x, z]) => (x - mean[0]) * direction[0] + (z - mean[1]) * direction[1]);
    return [Math.min(...along), Math.max(...along)];
  };
  const [back, front] = extent(axis);
  const [left, right] = extent([-axis[1], axis[0]]);
  const width = right - left;
  const middle = (back + front) / 2;
  const half = Math.max(0, (front - back - width) / 2);
  const rise = Math.min(3.2, 0.6 + width * 0.22);
  const ridge = ([x, z]) => {
    const along = (x - mean[0]) * axis[0] + (z - mean[1]) * axis[1];
    const kept = Math.max(middle - half, Math.min(middle + half, along));
    return [mean[0] + axis[0] * kept, eaves + rise, mean[1] + axis[1] * kept];
  };
  const walls = { positions: [], uvs: [] };
  const roof = { positions: [] };
  let run = 0;
  for (let i = 0; i < count; i++) {
    const a = ring[i];
    const b = ring[(i + 1) % count];
    const next = run + Math.hypot(b[0] - a[0], b[1] - a[1]);
    // Windows stand a whole storey of 3 m below the eaves, whatever the ground does.
    const corners = [[a, base, run], [b, base, next], [b, eaves, next], [a, eaves, run]];
    for (const k of [0, 1, 2, 0, 2, 3]) {
      const [[x, z], y, u] = corners[k];
      walls.positions.push(x, y, z);
      walls.uvs.push(u / 3, (y - eaves) / 3);
    }
    const slope = [[a[0], eaves, a[1]], [b[0], eaves, b[1]], ridge(b), ridge(a)];
    for (const k of [0, 1, 2, 0, 2, 3]) roof.positions.push(...slope[k]);
    run = next;
  }
  const chance = Math.abs(Math.round(ring[0][0] * 7 + ring[0][1] * 13));
  walls.colour = WALL_COLOURS[chance % WALL_COLOURS.length];
  roof.colour = ROOF_COLOURS[(chance >> 3) % ROOF_COLOURS.length];
  return { walls, roof, centre: mean };
}
