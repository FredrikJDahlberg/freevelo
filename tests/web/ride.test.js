import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { Route, RideSession, stepPhysics, cleanSettings, formatTime, BIKE_MASS_KG } from '../../site/ride.js';

const data = JSON.parse(readFileSync(new URL('../../site/routes/bormio-stelvio.json', import.meta.url)));
const route = new Route(data);

/** A straight road north at a constant grade. */
function ramp(grade, length) {
  const points = [];
  for (let d = 0; d <= length; d += 5) points.push([d, 600_000, 5_100_000 + d, 1000 + (d * grade) / 100]);
  return new Route({ name: 'ramp', columns: ['distance', 'east', 'north', 'elevation'], points });
}

/** Rides in tenths of a second. */
function ride(session, watts, seconds) {
  for (let i = 0; i < seconds * 10; i++) session.advance(0.1, watts, 75);
}

describe('the Stelvio route', () => {
  test('has the length and climb of the track', () => {
    expect(route.length).toBeCloseTo(21149.9, 0);
    expect(route.at(route.length).y - route.at(0).y).toBeCloseTo(1555, 0);
  });

  test('is laid out in metres that agree with its distances', () => {
    let along = 0;
    for (let i = 1; i < route.xs.length; i++) along += Math.hypot(route.xs[i] - route.xs[i - 1], route.zs[i] - route.zs[i - 1]);
    expect(Math.abs(along / route.length - 1)).toBeLessThan(0.005);
    // The pass is north and east of Bormio, and north is -z.
    expect(route.at(route.length).x).toBeGreaterThan(5000);
    expect(route.at(route.length).z).toBeLessThan(-6000);
    expect(route.origin.east).toBeCloseTo(605_321, -1);
  });

  test('has no grade the trainer cannot simulate', () => {
    for (let d = 0; d <= route.length; d += 5) {
      expect(route.gradeAt(d)).toBeGreaterThan(-1);
      expect(route.gradeAt(d)).toBeLessThan(15);
    }
  });

  test('holds places to its ends', () => {
    expect(route.at(-50)).toEqual(route.at(0));
    expect(route.at(route.length + 50)).toEqual(route.at(route.length));
    expect(Number.isFinite(route.gradeAt(route.length))).toBe(true);
  });

  test('interpolates between points', () => {
    const middle = ramp(10, 100).at(52.5);
    expect(middle.y).toBeCloseTo(1005.25, 6);
    expect(middle.z).toBeCloseTo(-52.5, 0);
  });
});

describe('physics', () => {
  const settle = (watts, grade) => {
    let speed = 0;
    for (let i = 0; i < 1200; i++) speed = stepPhysics(speed, watts, grade, 83, 0.1).speed;
    return speed;
  };

  test('reaches the speed at which the power meets the resistance', () => {
    for (const [watts, grade] of [[200, 7], [100, 13.5], [250, 0]]) {
      const v = settle(watts, grade);
      const slope = Math.atan(grade / 100);
      const force = 83 * 9.81 * (Math.sin(slope) + 0.004 * Math.cos(slope)) + 0.5 * 1.225 * 0.32 * v * v;
      expect(force * v).toBeCloseTo(watts * 0.97, 1);
    }
  });

  test('lets a modest power climb the steepest part', () => {
    expect(settle(100, 13.5)).toBeGreaterThan(0.8);
  });

  test('stands still on a climb without power', () => {
    expect(stepPhysics(0, 0, 8, 83, 2)).toEqual({ speed: 0, covered: 0 });
    expect(stepPhysics(3, 0, 8, 83, 10).speed).toBe(0);
  });

  test('covers the same ground in one long step as in many short ones', () => {
    let speed = 0;
    let covered = 0;
    for (let i = 0; i < 20; i++) {
      const step = stepPhysics(speed, 200, 5, 83, 0.1);
      speed = step.speed;
      covered += step.covered;
    }
    expect(stepPhysics(0, 200, 5, 83, 2).covered).toBeCloseTo(covered, 1);
  });
});

describe('a ride', () => {
  test('moves only once started', () => {
    const session = new RideSession(route);
    ride(session, 200, 5);
    expect(session.status).toBe('ready');
    expect(session.distance).toBe(0);
    session.start();
    ride(session, 200, 5);
    expect(session.distance).toBeGreaterThan(5);
    expect(session.time).toBeCloseTo(5, 5);
  });

  test('counts no time before the first pedal stroke', () => {
    const session = new RideSession(route);
    session.start();
    ride(session, 0, 5);
    expect(session.time).toBe(0);
  });

  test('stays put while paused, even with pedaling', () => {
    const session = new RideSession(route);
    session.start();
    ride(session, 200, 10);
    session.pause();
    const { distance, time } = session;
    ride(session, 200, 10);
    expect(session).toMatchObject({ distance, time, speed: 0, status: 'paused' });
  });

  test('resumes its own pause when the rider pedals, but not the rider\'s', () => {
    const session = new RideSession(route);
    session.start();
    ride(session, 200, 10);
    session.autoPause();
    ride(session, 0, 5);
    expect(session.status).toBe('paused');
    ride(session, 150, 1);
    expect(session.status).toBe('riding');
    session.pause();
    ride(session, 150, 1);
    expect(session.status).toBe('paused');
  });

  test('can have its own pause made lasting', () => {
    const session = new RideSession(route);
    session.start();
    session.autoPause();
    session.pause();
    ride(session, 150, 1);
    expect(session.status).toBe('paused');
  });

  test('sends the trainer the grade, scaled, only while riding', () => {
    const session = new RideSession(ramp(8, 1000));
    expect(session.trainerGrade(1)).toBe(0);
    session.start();
    expect(session.trainerGrade(1)).toBeCloseTo(8, 6);
    expect(session.trainerGrade(0.5)).toBeCloseTo(4, 6);
    session.pause();
    expect(session.trainerGrade(1)).toBe(0);
  });

  test('keeps the real grade for speed whatever the trainer gets', () => {
    const session = new RideSession(ramp(8, 1000));
    session.start();
    ride(session, 200, 60);
    expect(session.speed).toBeCloseTo(2.9, 0);
  });

  test('finishes at the end and starts over from there', () => {
    const session = new RideSession(ramp(5, 100));
    session.start();
    ride(session, 250, 60);
    expect(session).toMatchObject({ status: 'finished', distance: 100, speed: 0 });
    const { time } = session;
    ride(session, 250, 5);
    expect(session.time).toBe(time);
    session.start();
    expect(session).toMatchObject({ status: 'riding', distance: 0, time: 0 });
  });

  test('climbs the whole route in about two hours at 200 W', () => {
    const session = new RideSession(route);
    session.start();
    while (session.status === 'riding' && session.time < 20000) session.advance(1, 200, 83 - BIKE_MASS_KG);
    expect(session.status).toBe('finished');
    expect(session.time / 60).toBeGreaterThan(105);
    expect(session.time / 60).toBeLessThan(130);
  });
});

describe('saved progress', () => {
  test('comes back paused where it was', () => {
    const session = new RideSession(route);
    session.start();
    ride(session, 200, 30);
    const saved = JSON.parse(JSON.stringify(session.snapshot()));
    const later = new RideSession(route);
    expect(later.restore(saved)).toBe(true);
    expect(later).toMatchObject({ status: 'paused', distance: session.distance, time: session.time });
    ride(later, 200, 5);
    expect(later.distance).toBe(session.distance);
  });

  test('remembers a finish', () => {
    const session = new RideSession(route);
    expect(session.restore({ version: 1, distance: 1e9, time: 7000, finished: true })).toBe(true);
    expect(session).toMatchObject({ status: 'finished', distance: route.length });
  });

  test('of an unstarted ride is ready to start', () => {
    const session = new RideSession(route);
    session.restore(new RideSession(route).snapshot());
    expect(session.status).toBe('ready');
  });

  test('that is unusable is ignored', () => {
    const session = new RideSession(route);
    for (const bad of [null, 'x', {}, { version: 2, distance: 5, time: 1 }, { version: 1, distance: -1, time: 1 }, { version: 1, distance: 5, time: null }]) {
      expect(session.restore(bad)).toBe(false);
    }
    expect(session).toMatchObject({ status: 'ready', distance: 0 });
  });
});

test('settings are held to sensible values', () => {
  expect(cleanSettings(null)).toEqual({ riderKg: 75, difficulty: 1 });
  expect(cleanSettings({ riderKg: 5, difficulty: 3 })).toEqual({ riderKg: 30, difficulty: 1 });
  expect(cleanSettings({ riderKg: 68.5, difficulty: 0.4 })).toEqual({ riderKg: 68.5, difficulty: 0.4 });
  expect(cleanSettings({ riderKg: NaN, difficulty: 'x' })).toEqual({ riderKg: 75, difficulty: 1 });
});

test('times read as hours, minutes and seconds', () => {
  expect(formatTime(0)).toBe('0:00:00');
  expect(formatTime(7023.9)).toBe('1:57:03');
});
