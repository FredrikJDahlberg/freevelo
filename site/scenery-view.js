// Draws what stands along the road with Three.js, which is passed in. The shapes are in scenery.js.

import {
  KINDS, FIELDS, FLOOR, beside, buildingShape, coveredStretches, drawn, frame, groupByCell, kilometreSigns,
  isCovered, portal, roomySide, sweep, tunnelProfiles,
} from './scenery.js';

/** A canvas texture that repeats, painted by `paint(context, size, random)`. */
export function paintedTexture(THREE, size, paint) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = size;
  let seed = 7;
  const random = () => {
    seed = (seed * 16807) % 2147483647;
    return seed / 2147483647;
  };
  paint(canvas.getContext('2d'), size, random);
  const texture = new THREE.CanvasTexture(canvas);
  texture.wrapS = texture.wrapT = THREE.RepeatWrapping;
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.anisotropy = 8;
  return texture;
}

/** Courses of rough stone with dark joints; the texture covers `4 m × 4 m`. */
export function stoneTexture(THREE) {
  return paintedTexture(THREE, 256, (ctx, size, random) => {
    ctx.fillStyle = '#4f4a42';
    ctx.fillRect(0, 0, size, size);
    const courses = 10;
    const high = size / courses;
    for (let row = 0; row < courses; row++) {
      for (let x = -random() * 30; x < size; ) {
        const wide = 22 + random() * 40;
        const shade = 105 + random() * 65;
        ctx.fillStyle = `rgb(${shade + 8}, ${shade + 2}, ${shade - 12})`;
        // Drawn again a tile to the left, so that the texture joins up with itself.
        for (const at of [x, x - size, x + size]) {
          ctx.beginPath();
          ctx.roundRect(at + 1.5, row * high + 1.5 + random() * 2, wide - 3, high - 4, 5);
          ctx.fill();
        }
        x += wide;
      }
    }
  });
}

/** Bare broken rock; the texture covers `8 m × 8 m`. */
function rockTexture(THREE) {
  return paintedTexture(THREE, 256, (ctx, size, random) => {
    ctx.fillStyle = '#827b6e';
    ctx.fillRect(0, 0, size, size);
    for (let i = 0; i < 1100; i++) {
      const [x, y, r] = [random() * size, random() * size, 2 + random() ** 3 * 28];
      const shade = 75 + random() * 100;
      ctx.fillStyle = `rgba(${shade + 6}, ${shade}, ${shade - 10}, 0.55)`;
      // Drawn again a tile away each way, so that the texture joins up with itself.
      for (const dx of [-size, 0, size]) {
        for (const dy of [-size, 0, size]) {
          ctx.beginPath();
          for (let k = 0; k < 6; k++) {
            const a = (k / 6) * Math.PI * 2;
            const reach = r * (0.6 + ((i * (k + 3)) % 7) / 10);
            ctx.lineTo(x + dx + Math.cos(a) * reach, y + dy + Math.sin(a) * reach * 0.7);
          }
          ctx.fill();
        }
      }
    }
  });
}

function geometry(THREE, { positions, uvs, indices }) {
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
  if (uvs) geo.setAttribute('uv', new THREE.Float32BufferAttribute(uvs, 2));
  if (indices) geo.setIndex(indices);
  geo.computeVertexNormals();
  return geo;
}

/** Texture coordinates from metres, for a texture that covers `metres` each way. */
const scaled = (shape, metres) => ({ ...shape, uvs: shape.uvs.map((v) => v / metres) });

// ---- Barriers, tunnels and signs: these need the route, and the scenery only for where

function addBarriers(THREE, scene, route, barriers, stone) {
  const parapetMat = new THREE.MeshStandardMaterial({ map: stone, roughness: 1, side: THREE.DoubleSide });
  const railMat = new THREE.MeshStandardMaterial({ color: 0xaeb6bd, metalness: 0.5, roughness: 0.45, side: THREE.DoubleSide });
  const postGeo = new THREE.BoxGeometry(0.08, 0.8, 0.1);
  const dummy = new THREE.Object3D();
  for (const { side, kind, from, to } of barriers) {
    // In pieces, so that only those in view are drawn.
    for (let start = from; start < to; start += 200) {
      const end = Math.min(to, start + 200);
      if (kind === 'parapet') {
        const profile = [[side * 3.15, -0.3], [side * 3.15, 0.7], [side * 3.55, 0.7], [side * 3.55, -0.3]];
        const mesh = new THREE.Mesh(geometry(THREE, scaled(sweep(route, start, end, profile), 2)), parapetMat);
        mesh.castShadow = mesh.receiveShadow = true;
        scene.add(mesh);
      } else {
        const profile = [[side * 3.4, 0.45], [side * 3.34, 0.6], [side * 3.4, 0.75]];
        const band = new THREE.Mesh(geometry(THREE, sweep(route, start, end, profile)), railMat);
        band.castShadow = true;
        const count = Math.floor((end - start) / 2) + 1;
        const posts = new THREE.InstancedMesh(postGeo, railMat, count);
        for (let k = 0; k < count; k++) {
          const f = frame(route, start + k * 2);
          dummy.position.set(...beside(f, side * 3.46, 0.35));
          dummy.rotation.set(0, Math.atan2(f.fx, f.fz), 0);
          dummy.updateMatrix();
          posts.setMatrixAt(k, dummy.matrix);
        }
        posts.castShadow = true;
        scene.add(band, posts);
      }
    }
  }
}

function addTunnels(THREE, scene, route, sections, openSides) {
  const concrete = paintedTexture(THREE, 128, (ctx, size, random) => {
    ctx.fillStyle = '#77726a';
    ctx.fillRect(0, 0, size, size);
    for (let i = 0; i < 900; i++) {
      const shade = 80 + random() * 80;
      ctx.fillStyle = `rgba(${shade}, ${shade - 4}, ${shade - 10}, 0.5)`;
      ctx.fillRect(random() * size, random() * size, 1 + random() * 5, 1 + random() * 3);
    }
  });
  // Unlit and dim, so that it is darker inside than out.
  const liningMat = new THREE.MeshBasicMaterial({ map: concrete, color: 0x8a8480, side: THREE.DoubleSide });
  const rockMat = new THREE.MeshStandardMaterial({ map: rockTexture(THREE), roughness: 1, side: THREE.DoubleSide, flatShading: true });
  const concreteMat = new THREE.MeshStandardMaterial({ map: concrete, color: 0xe0dcd4, roughness: 1, side: THREE.DoubleSide });
  // Unlit like the lining: lit, it is black in the tunnel's own shadow.
  const floorMat = new THREE.MeshBasicMaterial({ map: concrete, color: 0x6a665f, side: THREE.DoubleSide });
  const pillarGeo = new THREE.BoxGeometry(0.6, 3.5, 0.9);
  const lampGeo = new THREE.BoxGeometry(0.15, 0.05, 1.2);
  const lampMat = new THREE.MeshBasicMaterial({ color: 0xffd9a0, fog: false });
  const dummy = new THREE.Object3D();
  const place = (mesh, k, f, across, up) => {
    dummy.position.set(...beside(f, across, up));
    dummy.rotation.set(0, Math.atan2(f.fx, f.fz), 0);
    dummy.updateMatrix();
    mesh.setMatrixAt(k, dummy.matrix);
  };
  for (const stretch of coveredStretches(sections)) {
    for (const { kind, start, end } of stretch.parts) {
      const side = openSides.find((s) => Math.abs(s.start - start) < 1)?.side ?? -1;
      const { lining, cover } = tunnelProfiles(kind, side);
      for (const [profile, material, metres] of [[lining, liningMat, 4], [cover, rockMat, 8], [FLOOR, floorMat, 4]]) {
        const mesh = new THREE.Mesh(geometry(THREE, scaled(sweep(route, start, end, profile), metres)), material);
        // The lining shades the road inside.
        mesh.castShadow = profile !== FLOOR;
        scene.add(mesh);
      }
      const every = kind === 'gallery' ? 5 : 12;
      const count = Math.max(1, Math.floor((end - start) / every));
      const things = new THREE.InstancedMesh(kind === 'gallery' ? pillarGeo : lampGeo, kind === 'gallery' ? concreteMat : lampMat, count);
      for (let k = 0; k < count; k++) {
        const f = frame(route, start + (k + 0.5) * ((end - start) / count));
        if (kind === 'gallery') place(things, k, f, side * 4.4, 1.55);
        else place(things, k, f, 0, 5.28);
      }
      things.castShadow = kind === 'gallery';
      scene.add(things);
    }
    for (const mouth of [stretch.start, stretch.end]) {
      const { rim, face } = portal(route, mouth);
      scene.add(new THREE.Mesh(geometry(THREE, scaled(rim, 4)), concreteMat),
        new THREE.Mesh(geometry(THREE, scaled(face, 8)), rockMat));
    }
  }
}

function addSign(THREE, scene, route, distance, lines, { background, ink }) {
  const canvas = document.createElement('canvas');
  canvas.width = 384;
  canvas.height = 256;
  const ctx = canvas.getContext('2d');
  ctx.fillStyle = background;
  ctx.fillRect(0, 0, 384, 256);
  ctx.strokeStyle = ink;
  ctx.lineWidth = 8;
  ctx.strokeRect(10, 10, 364, 236);
  ctx.fillStyle = ink;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  const rows = lines.length === 3 ? [[72, 88], [150, 44], [206, 44]] : [[96, 60], [178, 60]];
  lines.forEach((text, i) => {
    ctx.font = `bold ${rows[i][1]}px -apple-system, sans-serif`;
    ctx.fillText(text, 192, rows[i][0], 340);
  });
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  const f = frame(route, distance);
  const side = roomySide(route, distance);
  const sign = new THREE.Group();
  sign.position.set(...beside(f, side * 4.2, 0));
  // Facing back down the road, at the rider.
  sign.rotation.y = Math.atan2(-f.fx, -f.fz);
  const board = new THREE.Mesh(new THREE.PlaneGeometry(1.5, 1), new THREE.MeshBasicMaterial({ map: texture }));
  board.position.set(0, 1.5, 0.05);
  const post = new THREE.Mesh(new THREE.CylinderGeometry(0.04, 0.04, 2.2, 6),
    new THREE.MeshStandardMaterial({ color: 0x6b7280, metalness: 0.6, roughness: 0.4 }));
  post.position.y = 0.8;
  post.castShadow = board.castShadow = true;
  sign.add(board, post);
  scene.add(sign);
}

// ---- Buildings

function addBuildings(THREE, scene, houses) {
  // One window to each 3 m square of wall.
  const windows = paintedTexture(THREE, 64, (ctx) => {
    ctx.fillStyle = '#ffffff';
    ctx.fillRect(0, 0, 64, 64);
    ctx.fillStyle = '#8c7f70';
    ctx.fillRect(21, 17, 22, 31);
    ctx.fillStyle = '#34404d';
    ctx.fillRect(24, 20, 16, 25);
    ctx.fillStyle = '#d8d4cc';
    ctx.fillRect(31, 20, 2, 25);
  });
  const wallMat = new THREE.MeshLambertMaterial({ map: windows, vertexColors: true, side: THREE.DoubleSide });
  const roofMat = new THREE.MeshLambertMaterial({ vertexColors: true, side: THREE.DoubleSide, flatShading: true });
  // Merged by squares of 400 m, so that only those in view are drawn.
  const squares = new Map();
  const colour = new THREE.Color();
  for (const house of houses) {
    const { walls, roof, centre } = buildingShape(house);
    const key = `${Math.floor(centre[0] / 400)},${Math.floor(centre[1] / 400)}`;
    if (!squares.has(key)) {
      squares.set(key, { walls: { positions: [], uvs: [], colours: [] }, roof: { positions: [], colours: [] } });
    }
    const square = squares.get(key);
    for (const [part, into] of [[walls, square.walls], [roof, square.roof]]) {
      colour.set(part.colour);
      for (let i = 0; i < part.positions.length; i += 3) into.colours.push(colour.r, colour.g, colour.b);
      for (const v of part.positions) into.positions.push(v);
      for (const v of part.uvs ?? []) into.uvs.push(v);
    }
  }
  for (const square of squares.values()) {
    for (const [part, material] of [[square.walls, wallMat], [square.roof, roofMat]]) {
      const geo = geometry(THREE, part);
      geo.setAttribute('color', new THREE.Float32BufferAttribute(part.colours, 3));
      scene.add(new THREE.Mesh(geo, material));
    }
  }
}

// ---- Trees, bushes and rocks: drawn near the rider only

/** Several shapes, each in one colour, as one geometry. */
function merged(THREE, parts) {
  const positions = [];
  const colours = [];
  const colour = new THREE.Color();
  for (const [shape, hex] of parts) {
    const flat = shape.index ? shape.toNonIndexed() : shape;
    colour.set(hex);
    for (const v of flat.attributes.position.array) positions.push(v);
    for (let i = 0; i < flat.attributes.position.count; i++) colours.push(colour.r, colour.g, colour.b);
  }
  const geo = geometry(THREE, { positions });
  geo.setAttribute('color', new THREE.Float32BufferAttribute(colours, 3));
  return geo;
}

function vegetationShapes(THREE) {
  const cone = (radius, height, y) => new THREE.ConeGeometry(radius, height, 7, 1, true).translate(0, y, 0);
  // A slender mountain spruce, about 10 m high.
  const tree = merged(THREE, [
    [new THREE.CylinderGeometry(0.14, 0.24, 2.4, 5, 1, true).translate(0, 1.2, 0), 0x4a3524],
    [cone(2.2, 4.2, 3.4), 0x223d1f],
    [cone(1.7, 3.8, 5.6), 0x2a4a24],
    [cone(1.2, 3.4, 7.8), 0x35572b],
  ]);
  // Dwarf mountain pine: a few low clumps.
  const clump = (r, x, y, z) => new THREE.IcosahedronGeometry(r, 0).scale(1, 0.65, 1).translate(x, y, z);
  const bush = merged(THREE, [
    [clump(1.1, 0, 0.55, 0), 0x2f4a24],
    [clump(0.75, 0.9, 0.4, 0.3), 0x3a5529],
    [clump(0.65, -0.7, 0.35, -0.5), 0x28401f],
  ]);
  // A lumpy boulder: a solid of twelve faces with its corners pushed in and out.
  const stone = new THREE.DodecahedronGeometry(1, 0);
  const corners = stone.attributes.position;
  for (let i = 0; i < corners.count; i++) {
    const [x, y, z] = [corners.getX(i), corners.getY(i), corners.getZ(i)];
    // By place, so that faces sharing a corner still meet.
    const k = 1 + 0.35 * Math.sin(x * 5.1 + y * 3.7 + z * 7.3);
    corners.setXYZ(i, x * k, y * k * 0.7, z * k);
  }
  const rock = merged(THREE, [[stone, 0x8d877d]]);
  return { tree, bush, rock };
}

const LOOKS = {
  // Out to what distance all are drawn, and a third; the least and greatest scale; how deep set.
  tree: { full: 450, thin: 900, scale: [0.55, 1.35], sunk: 0.4 },
  bush: { full: 250, thin: 500, scale: [0.4, 1.3], sunk: 0.15 },
  rock: { full: 200, thin: 350, scale: [0.2, 1.5], sunk: 0.15 },
};
const SHADOW_REACH = 180;

function vegetation(THREE, scene, placed) {
  const shapes = vegetationShapes(THREE);
  const material = new THREE.MeshLambertMaterial({ vertexColors: true, flatShading: true, side: THREE.DoubleSide });
  const cells = KINDS.flatMap((kind) => groupByCell(placed[kind]).map((cell) => ({ ...cell, kind, mesh: null })));
  const dummy = new THREE.Object3D();
  const colour = new THREE.Color();
  function build(cell) {
    const values = placed[cell.kind];
    const { scale: [least, most], sunk } = LOOKS[cell.kind];
    const mesh = new THREE.InstancedMesh(shapes[cell.kind], material, cell.items.length);
    cell.items.forEach((item, k) => {
      const [x, y, z, size, turn] = values.subarray(item * FIELDS, (item + 1) * FIELDS);
      // Most rocks are small.
      const s = least + (most - least) * (cell.kind === 'rock' ? size ** 3 : size);
      dummy.position.set(x, y - sunk * s, z);
      dummy.rotation.set(0, turn * Math.PI * 2, 0);
      dummy.scale.set(s, s * (0.85 + 0.3 * ((size * 7) % 1)), s);
      dummy.updateMatrix();
      mesh.setMatrixAt(k, dummy.matrix);
      mesh.setColorAt(k, colour.setScalar(0.8 + 0.4 * ((turn * 13) % 1)));
    });
    mesh.computeBoundingSphere();
    scene.add(mesh);
    return mesh;
  }
  return (x, z) => {
    // One new cell of each look at a time is enough while riding, and many at the start.
    let built = 0;
    for (const cell of cells) {
      const distance = Math.hypot(cell.x - x, cell.z - z);
      const count = drawn(cell.items.length, distance, LOOKS[cell.kind]);
      if (count === 0) {
        if (cell.mesh && distance > LOOKS[cell.kind].thin * 1.3) {
          scene.remove(cell.mesh);
          cell.mesh.dispose();
          cell.mesh = null;
        } else if (cell.mesh) {
          cell.mesh.visible = false;
        }
        continue;
      }
      if (!cell.mesh) {
        if (built >= 12) continue;
        built += 1;
        cell.mesh = build(cell);
      }
      cell.mesh.visible = true;
      cell.mesh.count = count;
      cell.mesh.castShadow = distance < SHADOW_REACH;
    }
  };
}

/** The signs and tunnels, which need only the route. */
export function addRoadside({ THREE, scene, route, openSides = [] }) {
  addTunnels(THREE, scene, route, route.sections, openSides);
  for (const { distance, lines } of kilometreSigns(route)) {
    addSign(THREE, scene, route, distance, lines, { background: '#f8fafc', ink: '#111827' });
  }
}

/** Everything placed by tools/route/build_scenery.py. Returns `update(x, z)` for the rider's place. */
export function addScenery({ THREE, scene, route, stone, scenery, placed }) {
  addBarriers(THREE, scene, route, scenery.barriers, stone);
  for (const { number, distance } of scenery.hairpins) {
    if (isCovered(route.sections, distance)) continue;
    addSign(THREE, scene, route, distance, [`Tornante ${number}`, `${Math.round(route.at(distance).y)} m`],
      { background: '#6b3f1d', ink: '#ffffff' });
  }
  addBuildings(THREE, scene, scenery.buildings);
  return vegetation(THREE, scene, placed);
}
