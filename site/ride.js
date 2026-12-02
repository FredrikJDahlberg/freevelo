// The route and the ride along it. No DOM, Bluetooth or clock of its own, so it can be tested.

const GRAVITY = 9.81;
const CRR = 0.004;
const CDA = 0.32;
const AIR_DENSITY = 1.225;
const DRIVETRAIN = 0.97;
export const BIKE_MASS_KG = 8;
// The speed below which the drive force stops growing. Pushing 150 W up 13 % takes only
// about 1.3 m/s, so a higher floor would leave the rider unable to move on the steep parts.
const MIN_DRIVE_SPEED = 0.5;
/** Half the stretch over which the grade is read, in metres. */
const GRADE_REACH = 5;

/** A track made by tools/route/build_route.py, in metres around its start. */
export class Route {
  constructor(data) {
    const column = (name) => {
      const i = data.columns.indexOf(name);
      return data.points.map((p) => p[i]);
    };
    this.name = data.name;
    this.attribution = data.attribution;
    /** Tunnels, galleries and bridges: {kind, name, start, end}. */
    this.sections = data.sections ?? [];
    this.distances = column('distance');
    this.elevations = column('elevation');
    const east = column('east');
    const north = column('north');
    /** The start in UTM zone 32N, the grid of the landscape. */
    this.origin = { east: east[0], north: north[0] };
    /** East is +x and north is -z, as a Three.js scene seen from above. */
    this.xs = east.map((e) => e - east[0]);
    this.zs = north.map((n) => north[0] - n);
    this.length = this.distances[this.distances.length - 1];
  }

  /** The place `distance` metres along the route, held to its two ends. */
  at(distance) {
    const d = Math.max(0, Math.min(distance, this.length));
    let low = 0;
    let high = this.distances.length - 1;
    while (high - low > 1) {
      const middle = (low + high) >> 1;
      if (this.distances[middle] <= d) low = middle; else high = middle;
    }
    const u = (d - this.distances[low]) / (this.distances[high] - this.distances[low]);
    const mix = (values) => values[low] + u * (values[high] - values[low]);
    return { x: mix(this.xs), y: mix(this.elevations), z: mix(this.zs) };
  }

  /** Grade in percent around a place on the route. */
  gradeAt(distance) {
    const from = Math.max(0, Math.min(distance - GRADE_REACH, this.length - 2 * GRADE_REACH));
    const to = from + 2 * GRADE_REACH;
    return ((this.at(to).y - this.at(from).y) / (to - from)) * 100;
  }
}

/** Advances a rider by `dt` seconds on a constant grade, giving the new speed and the metres covered. */
export function stepPhysics(speed, watts, gradePercent, mass, dt) {
  const slope = Math.atan(gradePercent / 100);
  let v = speed;
  let covered = 0;
  // Small steps keep the integration stable when calls are far apart.
  for (let remaining = dt; remaining > 1e-9; remaining -= 0.05) {
    const h = Math.min(remaining, 0.05);
    const resistance = mass * GRAVITY * (Math.sin(slope) + CRR * Math.cos(slope))
      + 0.5 * AIR_DENSITY * CDA * v * v;
    const drive = (watts * DRIVETRAIN) / Math.max(v, MIN_DRIVE_SPEED);
    v = Math.max(0, v + ((drive - resistance) / mass) * h);
    if (watts === 0 && gradePercent >= 0 && v < 0.2) v = 0;
    covered += v * h;
  }
  return { speed: v, covered };
}

/**
 * One ride up a route: `ready`, `riding`, `paused` or `finished`. A pause the ride made itself
 * (`autoPause`) ends when the rider pedals again; one the rider made lasts until `start`.
 */
export class RideSession {
  constructor(route) {
    this.route = route;
    this.restart();
  }

  restart() {
    this.status = 'ready';
    this.distance = 0;
    this.speed = 0;
    this.time = 0;
    this.autoPaused = false;
  }

  start() {
    if (this.status === 'finished') this.restart();
    this.status = 'riding';
    this.autoPaused = false;
  }

  pause() {
    if (this.status !== 'riding' && !this.autoPaused) return;
    this.status = 'paused';
    this.speed = 0;
    this.autoPaused = false;
  }

  autoPause() {
    if (this.status !== 'riding') return;
    this.pause();
    this.autoPaused = true;
  }

  toggle() {
    if (this.status === 'riding') this.pause(); else this.start();
  }

  get grade() {
    return this.route.gradeAt(this.distance);
  }

  /** The grade for the trainer: flat unless riding, and scaled by the difficulty (0 to 1). */
  trainerGrade(difficulty) {
    return this.status === 'riding' ? this.grade * difficulty : 0;
  }

  advance(dt, watts, riderKg) {
    if (this.autoPaused && watts > 0) this.start();
    if (this.status !== 'riding' || dt <= 0) return;
    const step = stepPhysics(this.speed, watts, this.grade, riderKg + BIKE_MASS_KG, dt);
    this.speed = step.speed;
    // Time starts with the first pedal stroke, and goes on if the rider then stands still.
    if (this.distance > 0 || watts > 0) this.time += dt;
    this.distance += step.covered;
    if (this.distance >= this.route.length) {
      this.distance = this.route.length;
      this.speed = 0;
      this.status = 'finished';
    }
  }

  /** What is needed to continue the ride later. */
  snapshot() {
    return { version: 1, distance: this.distance, time: this.time, finished: this.status === 'finished' };
  }

  /** Takes up a saved ride, paused where it was. Returns false, changing nothing, if it is unusable. */
  restore(saved) {
    const usable = saved && saved.version === 1
      && Number.isFinite(saved.distance) && saved.distance >= 0
      && Number.isFinite(saved.time) && saved.time >= 0;
    if (!usable) return false;
    this.restart();
    this.distance = Math.min(saved.distance, this.route.length);
    this.time = saved.time;
    if (saved.finished) this.status = 'finished';
    else if (this.distance > 0) this.status = 'paused';
    return true;
  }
}

export const DEFAULT_SETTINGS = { riderKg: 75, difficulty: 1 };

/** Settings read from storage or a form, with anything unusable replaced. */
export function cleanSettings(raw) {
  const within = (value, low, high, fallback) =>
    typeof value === 'number' && Number.isFinite(value) ? Math.max(low, Math.min(high, value)) : fallback;
  return {
    riderKg: within(raw?.riderKg, 30, 200, DEFAULT_SETTINGS.riderKg),
    difficulty: within(raw?.difficulty, 0, 1, DEFAULT_SETTINGS.difficulty),
  };
}

export function formatTime(seconds) {
  const s = Math.floor(seconds);
  const two = (n) => String(n).padStart(2, '0');
  return `${Math.floor(s / 3600)}:${two(Math.floor(s / 60) % 60)}:${two(s % 60)}`;
}
