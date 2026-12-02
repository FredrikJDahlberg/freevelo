import { describe, expect, test } from 'bun:test';
import { TrainerController, TrainerLink, RELEASE_PAUSE, simulationCommand, parseIndoorBikeData, parseCyclingPower } from '../../site/trainer.js';

const view = (...bytes) => new DataView(new Uint8Array(bytes).buffer);
const ok = (opcode) => [0x80, opcode, 0x01];
const bytes = (command) => command && Array.from(command);
const flat = (grade) => Array.from(simulationCommand(grade));

describe('packets', () => {
  test('reads fields after skipped ones', () => {
    // Speed, average speed, cadence, distance and power.
    const data = parseIndoorBikeData(view(0x56, 0x00, 1, 0, 2, 0, 180, 0, 9, 9, 9, 250, 0));
    expect(data).toEqual({ cadence: 90, power: 250 });
  });

  test('handles missing speed, negative power and short packets', () => {
    expect(parseIndoorBikeData(view(0x41, 0x00, 0xff, 0xff))).toEqual({ power: 0 });
    expect(parseIndoorBikeData(view(0x44, 0x00, 0, 0, 100))).toEqual({});
    expect(parseIndoorBikeData(view(1))).toEqual({});
    expect(parseCyclingPower(view(0, 0, 200, 0))).toBe(200);
    expect(parseCyclingPower(view(0, 0))).toBeNull();
  });

  test('encodes the grade and clamps it', () => {
    expect(flat(-40)).toEqual([0x11, 0, 0, 0x18, 0xfc, 40, 51]);
    expect(flat(20)).toEqual([0x11, 0, 0, 0xdc, 0x05, 40, 51]);
    expect(flat(7.25)).toEqual([0x11, 0, 0, 0xd5, 0x02, 40, 51]);
  });
});

describe('controller', () => {
  /** A controller that has control and has been started. */
  const ready = () => {
    const c = new TrainerController();
    c.nextCommand(0); c.handleResponse(ok(0x00));
    c.nextCommand(1); c.handleResponse(ok(0x07));
    return c;
  };
  /** A started controller that the trainer has at `grade`. */
  const at = (grade) => {
    const c = ready();
    c.grade = grade;
    c.nextCommand(2); c.handleResponse(ok(0x11));
    return c;
  };

  test('requests control, starts, then sends the grade, one command at a time', () => {
    const c = new TrainerController();
    c.grade = 3;
    expect(bytes(c.nextCommand(0))).toEqual([0x00]);
    expect(c.nextCommand(1)).toBeNull();
    c.handleResponse(ok(0x00));
    expect(bytes(c.nextCommand(1))).toEqual([0x07]);
    c.handleResponse(ok(0x07));
    expect(c.nextCommand(1.2)).toBeNull();
    expect(bytes(c.nextCommand(2))).toEqual(flat(3));
    c.handleResponse(ok(0x11));
    expect(c.applied).toBe(3);
    expect(c.nextCommand(3)).toBeNull();
  });

  test('sends only changes worth sending, and always the return to flat', () => {
    const c = at(5);
    c.grade = 5.1;
    expect(c.nextCommand(3)).toBeNull();
    c.grade = 5.3;
    expect(bytes(c.nextCommand(3))).toEqual(flat(5.3));
    c.handleResponse(ok(0x11));
    c.grade = 0.1;
    c.nextCommand(4); c.handleResponse(ok(0x11));
    c.grade = 0;
    expect(bytes(c.nextCommand(5))).toEqual(flat(0));
  });

  test('retries after a timeout and a write failure', () => {
    const c = ready();
    c.grade = 4;
    c.nextCommand(2);
    expect(c.nextCommand(4)).toBeNull();
    expect(bytes(c.nextCommand(5.1))).toEqual(flat(4));
    c.writeFailed('busy');
    expect(c.problem).toBe('Command failed: busy');
    expect(bytes(c.nextCommand(6))).toEqual(flat(4));
  });

  test('does not repeat a rejected grade', () => {
    const c = ready();
    c.grade = 4;
    c.nextCommand(2); c.handleResponse([0x80, 0x11, 0x03]);
    expect(c.problem).toContain('rejected');
    expect(c.nextCommand(3)).toBeNull();
    c.grade = 6;
    expect(c.nextCommand(4)).not.toBeNull();
  });

  test('asks again at once for control that is withdrawn', () => {
    const c = at(2);
    c.grade = 3;
    c.nextCommand(3); c.handleResponse([0x80, 0x11, 0x05]);
    expect(c.problem).toContain('withdrew');
    expect(bytes(c.nextCommand(4))).toEqual([0x00]);
  });

  test('follows a reset at once and sends the grade again', () => {
    const c = at(2);
    c.handleStatus([0x01], 3);
    expect(bytes(c.nextCommand(4))).toEqual([0x00]);
    c.handleResponse(ok(0x00));
    c.nextCommand(5); c.handleResponse(ok(0x07));
    expect(bytes(c.nextCommand(6))).toEqual(flat(2));
  });

  test('waits before taking back control that another app has taken', () => {
    const c = at(2);
    c.handleStatus([0xff], 3);
    expect(c.nextCommand(7.9)).toBeNull();
    expect(bytes(c.nextCommand(8))).toEqual([0x00]);
  });

  test('starts again after a stop, not trusting a reply due then', () => {
    const c = ready();
    c.grade = 4;
    c.nextCommand(2);
    c.handleStatus([0x02, 0x01], 2.1);
    c.handleResponse(ok(0x11));
    expect(c.applied).toBeNull();
    expect(bytes(c.nextCommand(3))).toEqual([0x07]);
    c.handleResponse(ok(0x07));
    expect(bytes(c.nextCommand(4))).toEqual(flat(4));
  });

  test('asks again for refused or failed control only every 5 s', () => {
    const c = new TrainerController();
    c.nextCommand(0); c.handleResponse([0x80, 0x00, 0x05]);
    expect(c.problem).toContain('refused');
    expect(c.nextCommand(4.9)).toBeNull();
    expect(bytes(c.nextCommand(5))).toEqual([0x00]);
    c.writeFailed('Unknown ATT error.');
    expect(c.problem).toContain('Unplug');
    expect(c.nextCommand(9.9)).toBeNull();
    expect(bytes(c.nextCommand(10))).toEqual([0x00]);
    c.handleResponse(ok(0x00));
    expect(c.problem).toBeNull();
  });

  test('sends again a command whose reply may answer one given up on', () => {
    const c = ready();
    c.grade = 4;
    c.nextCommand(2);
    c.nextCommand(5);
    c.handleResponse([0x80, 0x11, 0x02]);
    expect(c.applied).toBeNull();
    expect(c.problem).toBeNull();
    expect(bytes(c.nextCommand(5.5))).toEqual(flat(4));
    c.handleResponse(ok(0x11));
    expect(c.applied).toBe(4);
  });
});

describe('link', () => {
  /** Time that passes only when someone sleeps. */
  const fakeClock = () => {
    const clock = {
      time: 0,
      now: () => clock.time,
      sleep: (s) => { clock.time += s; return new Promise((r) => setTimeout(r, 0)); },
    };
    return clock;
  };

  class Characteristic extends EventTarget {
    async startNotifications() {}
    notify(...data) {
      this.value = view(...data);
      this.dispatchEvent(new Event('characteristicvaluechanged'));
    }
  }

  /** A trainer that records what happens to it and, unless told not to, accepts every command. */
  function fakeTrainer(clock) {
    const events = [];
    const characteristics = new Map();
    const device = new EventTarget();
    const trainer = { device, events, characteristics, answers: true, failures: 0 };
    const characteristic = (id) => {
      if (!characteristics.has(id)) characteristics.set(id, new Characteristic());
      return characteristics.get(id);
    };
    const control = characteristic(0x2ad9);
    control.writeValueWithResponse = async (command) => {
      events.push({ write: Array.from(command), at: clock.time });
      if (trainer.answers) queueMicrotask(() => control.notify(0x80, command[0], 0x01));
    };
    const service = { getCharacteristic: async (id) => characteristic(id) };
    device.name = 'Flux 2';
    device.gatt = {
      connected: false,
      async connect() {
        if (trainer.failures > 0) { trainer.failures -= 1; throw new Error('out of range'); }
        this.connected = true;
        events.push({ connect: true, at: clock.time });
        return { getPrimaryService: async () => service };
      },
      disconnect() {
        this.connected = false;
        events.push({ disconnect: true, at: clock.time });
      },
    };
    trainer.drop = () => {
      device.gatt.connected = false;
      device.dispatchEvent(new Event('gattserverdisconnected'));
    };
    return trainer;
  }

  const settle = () => new Promise((r) => setTimeout(r, 5));
  /** Pumps for `seconds`, letting replies arrive. */
  async function run(link, clock, seconds) {
    for (let t = 0; t < seconds; t += 0.6) {
      link.pump();
      await settle();
      clock.time += 0.6;
    }
  }
  const writes = (trainer) => trainer.events.filter((e) => e.write).map((e) => e.write);

  async function connected() {
    const clock = fakeClock();
    const trainer = fakeTrainer(clock);
    const link = new TrainerLink({ clock });
    await link.connect(trainer.device);
    return { clock, trainer, link };
  }

  test('connects, takes control and sends the grade', async () => {
    const { clock, trainer, link } = await connected();
    expect(link.state).toBe('connected');
    link.setGrade(6);
    await run(link, clock, 3);
    expect(writes(trainer)).toEqual([[0x00], [0x07], flat(6)]);
  });

  test('forgets readings that are old', async () => {
    const { clock, trainer, link } = await connected();
    trainer.characteristics.get(0x2ad2).notify(0x44, 0x00, 0, 0, 180, 0, 200, 0);
    expect(link.readings()).toEqual({ watts: 200, cadence: 90 });
    clock.time += 3.1;
    expect(link.readings()).toEqual({ watts: 0, cadence: 0 });
  });

  test('releases to a flat road and pauses before disconnecting', async () => {
    const { clock, trainer, link } = await connected();
    link.setGrade(6);
    await run(link, clock, 3);
    await link.disconnect();
    const [last, end] = trainer.events.slice(-2);
    expect(last.write).toEqual(flat(0));
    expect(end.disconnect).toBe(true);
    expect(end.at - last.at).toBeGreaterThanOrEqual(RELEASE_PAUSE);
    expect(link.state).toBe('idle');
  });

  test('waits for the reply due before sending the release', async () => {
    const { clock, trainer, link } = await connected();
    link.setGrade(6);
    await run(link, clock, 1.2);
    trainer.answers = false;
    link.pump(); // the grade, left unanswered
    await settle();
    const sentAt = clock.time;
    const release = link.disconnect();
    await release;
    const flatRoad = trainer.events.filter((e) => e.write).at(-1);
    expect(flatRoad.write).toEqual(flat(0));
    expect(flatRoad.at - sentAt).toBeGreaterThanOrEqual(1);
  });

  test('sends nothing but the release once releasing', async () => {
    const { clock, trainer, link } = await connected();
    await run(link, clock, 3);
    const before = writes(trainer).length;
    const release = link.disconnect();
    link.setGrade(9);
    link.pump();
    await release;
    link.pump();
    expect(writes(trainer).slice(before)).toEqual([flat(0)]);
  });

  test('connects a trainer that drops again, and takes control anew', async () => {
    const { clock, trainer, link } = await connected();
    link.setGrade(6);
    await run(link, clock, 3);
    trainer.failures = 3;
    trainer.drop();
    expect(link.state).toBe('connecting');
    expect(link.message).toContain('Reconnecting');
    for (let i = 0; i < 20 && link.state !== 'connected'; i++) await settle();
    expect(link.state).toBe('connected');
    expect(link.message).toBeNull();
    const before = writes(trainer).length;
    await run(link, clock, 3);
    expect(writes(trainer).slice(before)).toEqual([[0x00], [0x07], flat(6)]);
  });

  test('stops reconnecting when told to', async () => {
    const { trainer, link } = await connected();
    trainer.failures = 1000;
    trainer.drop();
    await settle();
    await link.disconnect();
    const left = trainer.failures;
    await settle();
    await settle();
    expect(link.state).toBe('idle');
    expect(trainer.failures).toBe(left);
  });

  test('gives up a first connection that fails', async () => {
    const clock = fakeClock();
    const trainer = fakeTrainer(clock);
    trainer.failures = 1;
    const link = new TrainerLink({ clock });
    await link.connect(trainer.device);
    expect(link.state).toBe('idle');
    expect(link.message).toContain('out of range');
  });
});
