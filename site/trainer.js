// FTMS trainer control over Web Bluetooth. The behaviour follows the workout app's
// TrainerController (app/Sources/VeloCore/FTMS.swift) and TrainerConnection.

export const FTMS_SERVICE = 0x1826;
export const CYCLING_POWER_SERVICE = 0x1818;
const INDOOR_BIKE_DATA = 0x2ad2;
const CONTROL_POINT = 0x2ad9;
const MACHINE_STATUS = 0x2ada;
const CYCLING_POWER_MEASUREMENT = 0x2a63;

/** Power and cadence from Indoor Bike Data. A field the packet does not carry is left out. */
export function parseIndoorBikeData(view) {
  const result = {};
  if (view.byteLength < 2) return result;
  const flags = view.getUint16(0, true);
  let offset = 2;
  // Fields follow in the order of their flag bits. Bit 0 is inverted: clear means speed is there.
  const field = (present, size) => {
    if (!present || offset + size > view.byteLength) return null;
    offset += size;
    return offset - size;
  };
  field((flags & 0x0001) === 0, 2); // speed
  field(flags & 0x0002, 2); // average speed
  const cadence = field(flags & 0x0004, 2);
  if (cadence !== null) result.cadence = Math.round(view.getUint16(cadence, true) * 0.5);
  field(flags & 0x0008, 2); // average cadence
  field(flags & 0x0010, 3); // total distance
  field(flags & 0x0020, 2); // resistance level
  const power = field(flags & 0x0040, 2);
  if (power !== null) result.power = Math.max(0, view.getInt16(power, true));
  return result;
}

export function parseCyclingPower(view) {
  return view.byteLength < 4 ? null : Math.max(0, view.getInt16(2, true));
}

/** Road simulation at a grade in percent: wind 0, the grade, Crr 0.004, Cw 0.51 kg/m. */
export function simulationCommand(gradePercent) {
  const command = new Uint8Array([0x11, 0, 0, 0, 0, 40, 51]);
  const hundredths = Math.round(Math.max(-10, Math.min(15, gradePercent)) * 100);
  new DataView(command.buffer).setInt16(3, hundredths, true);
  return command;
}

const MINIMUM_INTERVAL = 0.5;
export const RESPONSE_TIMEOUT = 3;
const CONTROL_RETRY_INTERVAL = 5;
/** Smaller changes of grade are not worth a command, except to reach a flat road. */
const GRADE_STEP = 0.2;

const REFUSED = 'The trainer refused control. Close other apps that use it, and stop a bike computer from controlling it over ANT+.';
const WITHDREW = 'The trainer withdrew control. Close other apps that use it, and stop a bike computer from controlling it over ANT+.';
const FAILED_REQUEST = 'The trainer would not give control. Unplug its power for 10 s and plug it in again.';

/**
 * Decides what to write to the FTMS Control Point: requests control, starts, then keeps the
 * trainer at the wanted grade with one command in flight at a time. Times are in seconds.
 */
export class TrainerController {
  constructor() {
    this.grade = 0;
    this.reset();
  }

  /** Call on every new connection. */
  reset() {
    this.applied = null;
    this.problem = null;
    this.hasControl = false;
    this.isStarted = false;
    this.pending = null;
    this.rejected = null;
    this.lastSentAt = -Infinity;
    this.controlRetryAt = -Infinity;
    // The operation of a command given up on for want of a reply, which may still come.
    this.unanswered = null;
  }

  isAwaitingReply(now) {
    return this.pending !== null && now - this.pending.sentAt < RESPONSE_TIMEOUT;
  }

  /** The command to write now, or null. */
  nextCommand(now) {
    if (this.pending) {
      if (now - this.pending.sentAt < RESPONSE_TIMEOUT) return null;
      this.giveUpWaiting();
    }
    if (now - this.lastSentAt < MINIMUM_INTERVAL) return null;

    let command;
    let grade = null;
    if (!this.hasControl) {
      if (now < this.controlRetryAt) return null;
      command = new Uint8Array([0x00]);
    } else if (!this.isStarted) {
      command = new Uint8Array([0x07]);
    } else if (this.isWorthSending(this.grade)) {
      grade = this.grade;
      command = simulationCommand(grade);
    } else {
      return null;
    }
    this.pending = { opcode: command[0], grade, sentAt: now };
    this.lastSentAt = now;
    return command;
  }

  isWorthSending(grade) {
    if (grade === this.rejected) return false;
    if (this.applied === null) return true;
    if (grade === 0) return this.applied !== 0;
    return Math.abs(grade - this.applied) >= GRADE_STEP;
  }

  /** Handles a Control Point indication. */
  handleResponse(bytes) {
    if (bytes.length < 3 || bytes[0] !== 0x80) return;
    const [, opcode, result] = bytes;
    if (opcode === this.unanswered) {
      this.unanswered = null;
      // The reply may be to the command given up on rather than to the one waiting, so that
      // one is sent again. Losing control is believed whichever it answers.
      if (result !== 0x05) {
        if (this.pending?.opcode === opcode) this.pending = null;
        return;
      }
    }
    const sent = this.pending;
    if (!sent || opcode !== sent.opcode) return;
    this.pending = null;
    const succeeded = result === 0x01;

    if (result === 0x05) { // control not permitted
      this.loseControl();
      if (sent.opcode === 0x00) this.refuseControl(sent.sentAt);
      else this.problem = WITHDREW;
    } else if (sent.opcode === 0x00) {
      this.hasControl = succeeded;
      if (succeeded) this.problem = null;
      else this.refuseControl(sent.sentAt);
    } else if (sent.opcode === 0x07) {
      // A trainer that is already started may report failure, which is harmless.
      this.isStarted = true;
      if (succeeded) this.problem = null;
    } else if (succeeded) {
      this.applied = sent.grade;
      this.rejected = null;
      this.problem = null;
    } else {
      this.rejected = sent.grade;
      this.problem = `The trainer rejected the road simulation (result ${result}).`;
    }
  }

  /** Handles a Fitness Machine Status notification: the trainer may have dropped what it was asked. */
  handleStatus(bytes, now) {
    switch (bytes[0]) {
      case 0x01: // reset, which ends control
        this.loseControl();
        break;
      case 0xff: // control permission lost
        this.loseControl();
        this.problem = WITHDREW;
        // Taking control straight back would fight the app that took it.
        this.controlRetryAt = now + CONTROL_RETRY_INTERVAL;
        break;
      case 0x02: // stopped or paused by the user
      case 0x03: // stopped by the safety key
        if (this.pending) this.giveUpWaiting();
        this.isStarted = false;
        this.applied = null;
        break;
    }
  }

  writeFailed(reason) {
    const sent = this.pending;
    this.pending = null;
    // A Flux 2 has failed the request for minutes on end; asking again at once only repeats that.
    if (sent?.opcode === 0x00) this.refuseControl(sent.sentAt, FAILED_REQUEST);
    else this.problem = `Command failed: ${reason}`;
  }

  giveUpWaiting() {
    this.unanswered = this.pending?.opcode ?? null;
    this.pending = null;
  }

  loseControl() {
    if (this.pending) this.giveUpWaiting();
    this.hasControl = false;
    this.isStarted = false;
    this.applied = null;
    this.rejected = null;
  }

  refuseControl(sentAt, warning = REFUSED) {
    this.problem = warning;
    this.controlRetryAt = sentAt + CONTROL_RETRY_INTERVAL;
  }
}

/** How long a trainer being released is given to answer a command. */
const RELEASE_REPLY_TIMEOUT = 1;
/**
 * How long a released trainer stays connected after its reply. A Flux 2 disconnected without
 * a pause has gone on to refuse control until its power was cut.
 */
export const RELEASE_PAUSE = 3;
const RECONNECT_PAUSE = 2;
/** Readings older than this count as zero. */
const STALE_AFTER = 3;

const systemClock = {
  now: () => performance.now() / 1000,
  sleep: (seconds) => new Promise((resolve) => setTimeout(resolve, seconds * 1000)),
};

/**
 * The connection to one trainer: `idle`, `connecting`, `connected` or `releasing`. A trainer
 * that drops is connected again until `disconnect` is called. Call `pump` several times a second.
 */
export class TrainerLink {
  constructor({ onChange = () => {}, onData = () => {}, log = () => {}, clock = systemClock } = {}) {
    this.onChange = onChange;
    this.onData = onData;
    this.log = log;
    this.clock = clock;
    this.controller = new TrainerController();
    this.state = 'idle';
    this.name = null;
    this.message = null;
    this.device = null;
    // Counts connections and releases, so that work left over from an earlier one stops.
    this.generation = 0;
    // Counts the links to the device, so that a write left over from one is ignored.
    this.linkNumber = 0;
    this.clearConnection();

    this.handleDisconnected = () => this.disconnected();
    this.handleBikeData = (event) => this.takeReadings(parseIndoorBikeData(event.target.value));
    this.handleCyclingPower = (event) => {
      const power = parseCyclingPower(event.target.value);
      if (power !== null) this.takeReadings({ power });
    };
    this.handleReply = (event) => this.reply(bytesOf(event.target.value));
    this.handleStatus = (event) => {
      const bytes = bytesOf(event.target.value);
      this.log(`Trainer status ${hex(bytes)}`);
      this.controller.handleStatus(bytes, this.clock.now());
      this.report();
    };
  }

  clearConnection() {
    this.linkNumber += 1;
    this.control = null;
    this.writing = false;
    this.owesFlatRoad = false;
    this.power = null;
    this.cadence = null;
    this.controller.reset();
  }

  readings() {
    const now = this.clock.now();
    const fresh = (r) => (r && now - r.at < STALE_AFTER ? r.value : 0);
    return { watts: fresh(this.power), cadence: fresh(this.cadence) };
  }

  takeReadings({ power, cadence }) {
    const at = this.clock.now();
    if (power !== undefined) this.power = { value: power, at };
    if (cadence !== undefined) this.cadence = { value: cadence, at };
    this.onData();
  }

  setState(state, message = null) {
    this.state = state;
    this.message = message;
    this.onChange();
  }

  /** Shows the controller's latest problem, or clears it. */
  report() {
    if (this.state === 'connected' && this.message !== this.controller.problem) {
      this.message = this.controller.problem;
      this.onChange();
    }
  }

  async connect(device) {
    if (this.state !== 'idle') return;
    const generation = ++this.generation;
    this.device = device;
    this.name = device.name || 'Trainer';
    device.addEventListener('gattserverdisconnected', this.handleDisconnected);
    this.setState('connecting');
    try {
      await this.setUp(generation);
    } catch (error) {
      if (generation !== this.generation) return;
      this.drop(`Could not connect: ${error.message}`);
    }
  }

  async setUp(generation) {
    const check = () => {
      if (generation !== this.generation) throw new Error('abandoned');
    };
    const gatt = this.device.gatt;
    const server = await gatt.connect();
    check();
    const service = await server.getPrimaryService(FTMS_SERVICE);
    const listen = async (from, id, handler) => {
      const characteristic = await from.getCharacteristic(id);
      characteristic.addEventListener('characteristicvaluechanged', handler);
      await characteristic.startNotifications();
      return characteristic;
    };
    await listen(service, INDOOR_BIKE_DATA, this.handleBikeData);
    const control = await listen(service, CONTROL_POINT, this.handleReply);
    // A trainer need not have either of these.
    await listen(service, MACHINE_STATUS, this.handleStatus).catch(() => {});
    await server.getPrimaryService(CYCLING_POWER_SERVICE)
      .then((power) => listen(power, CYCLING_POWER_MEASUREMENT, this.handleCyclingPower))
      .catch(() => {});
    check();
    if (!gatt.connected) throw new Error('the trainer disconnected');
    this.clearConnection();
    this.control = control;
    this.log(`Connected to ${this.name}`);
    this.setState('connected');
  }

  disconnected() {
    this.log(`Disconnected from ${this.name}`);
    if (this.state === 'releasing') {
      this.drop();
    } else if (this.state === 'connected') {
      const generation = ++this.generation;
      this.clearConnection();
      this.setState('connecting', `${this.name} disconnected. Reconnecting…`);
      this.reconnect(generation);
    }
  }

  async reconnect(generation) {
    while (generation === this.generation) {
      await this.clock.sleep(RECONNECT_PAUSE);
      if (generation !== this.generation) return;
      try {
        await this.setUp(generation);
        return;
      } catch (error) {
        this.log(`Reconnecting failed: ${error.message}`);
      }
    }
  }

  /** Asks for a road grade in percent. */
  setGrade(grade) {
    this.controller.grade = grade;
  }

  pump() {
    if (this.state !== 'connected' || this.writing) return;
    const command = this.controller.nextCommand(this.clock.now());
    if (command) this.write(command);
    this.report();
  }

  write(command) {
    const link = this.linkNumber;
    this.writing = true;
    this.log(`Send ${hex(command)}`);
    this.control.writeValueWithResponse(command).then(
      () => { if (link === this.linkNumber) this.writing = false; },
      (error) => {
        if (link !== this.linkNumber) return;
        this.writing = false;
        this.log(`Write failed: ${error.message}`);
        if (this.state === 'releasing') this.owesFlatRoad = false;
        else this.controller.writeFailed(error.message);
        this.report();
      });
  }

  reply(bytes) {
    this.log(`Reply ${hex(bytes)}`);
    if (bytes[1] === 0x11) this.owesFlatRoad = false;
    this.controller.handleResponse(bytes);
    this.report();
  }

  /**
   * Releases the trainer to a flat road and disconnects: once any command in flight is answered,
   * sends the flat road, waits for that reply, and stays connected a little longer.
   */
  async disconnect() {
    if (this.state === 'connecting') {
      this.drop();
      return;
    }
    if (this.state !== 'connected') return;
    const generation = ++this.generation;
    this.setState('releasing', `Releasing ${this.name}…`);
    const waitWhile = async (busy) => {
      const deadline = this.clock.now() + RELEASE_REPLY_TIMEOUT;
      while (generation === this.generation && busy() && this.clock.now() < deadline) {
        await this.clock.sleep(0.02);
      }
    };
    await waitWhile(() => this.writing || this.controller.isAwaitingReply(this.clock.now()));
    if (generation !== this.generation) return;
    this.owesFlatRoad = true;
    this.write(simulationCommand(0));
    await waitWhile(() => this.owesFlatRoad || this.writing);
    if (generation !== this.generation) return;
    await this.clock.sleep(RELEASE_PAUSE);
    if (generation !== this.generation) return;
    this.drop();
  }

  /** Lets go of the device now. */
  drop(message = null) {
    this.generation += 1;
    const device = this.device;
    this.device = null;
    this.clearConnection();
    if (device) {
      device.removeEventListener('gattserverdisconnected', this.handleDisconnected);
      device.gatt.disconnect();
    }
    this.setState('idle', message);
  }
}

function bytesOf(view) {
  return new Uint8Array(view.buffer, view.byteOffset, view.byteLength);
}

function hex(bytes) {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join(' ');
}
