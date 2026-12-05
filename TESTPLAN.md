# Test plan: is the trainer's resistance too high?

The resistance of the Tacx Flux 2 has felt too high in the past. This test compares the trainer
with power meter pedals to find out why. The Edge 1030 Plus records the pedals, while
FreeVelo controls and records the trainer.

It takes about 45 minutes of riding, and about 10 more for the comparison with the Tacx app.
The ride in FreeVelo was run on 2026-11-29; the results are under [Analyse](#analyse). Part B
and the comparison with the Tacx app remain.

The cause may also be software: the Tacx app's virtual gears could make the trainer feel
heavier than it does otherwise. FreeVelo sends the trainer no gear, so comparing the two apps
on the same trainer and pedals separates the software from the trainer.

## Questions to answer

1. Does the trainer report the same power as the pedals?
2. Does it hold the target power in ERG mode?
3. Does the answer depend on the target, the gear or the cadence?
4. In resistance mode, does the trainer behave as if the rider were heavier than they are?
5. Are the workout targets simply too high for the rider's current FTP?
6. Is it the Tacx app, for example its virtual gears, rather than the trainer?

## Prepare

### Pedals

- [ ] Check the crank length setting.
- [ ] Do a zero offset with your feet off, once the pedals have reached room temperature.
- [ ] Note the model. A single-sided Assioma Uno doubles one leg's power, so an imbalance
      between your legs skews the comparison.

### Edge

- [ ] Pair the pedals as the power meter.
- [ ] Make sure the trainer is **not** connected to the Edge, so that it neither controls the
      trainer nor records the trainer's power.

### FreeVelo

- [ ] Quit FreeVelo if it is running, and start the current build:
      `cd app && ./build-app.sh && open build/FreeVelo.app`
- [ ] Turn **Demo** off. Close other apps that use the trainer.
- [ ] Note your FTP and weight from Settings.
- [ ] If **Power Check** and **Trainer Check** are not under **My Workouts**, import them from
      `app/Samples`. Select **Power Check**.

### Power Check workout

The ride screen shows each step's gear and cadence.

| Step | Name | Length | Target |
|---|---|---|---|
| 1 | Warm up | 10:00 | 120 W |
| 2 | A 100 | 3:00 | 100 W |
| 3 | A 150 | 3:00 | 150 W |
| 4 | A 200 | 3:00 | 200 W |
| 5 | A 230 | 3:00 | 230 W |
| 6 | Easy | 2:00 | 100 W |
| 7 | B slow flywheel | 3:00 | 120 W |
| 8 | B fast flywheel | 3:00 | 120 W |
| 9 | C 70 rpm | 2:00 | 200 W |
| 10 | C 90 rpm | 2:00 | 200 W |
| 11 | C 100 rpm | 2:00 | 200 W |
| 12 | D 0 % | 3:00 | No target |
| 13 | D 2 % | 3:00 | No target |
| 14 | D 5 % | 3:00 | No target |

## Quick check before the ride

Stop and look at the log if any of these fail.

- [ ] The trainer connects from the toolbar.
- [ ] Power appears when you pedal. Note whether cadence does.
- [ ] Starting **Trainer Check** in ERG mode changes the resistance. End it and discard the ride.

## Ride

Set **ERG** and **Intensity 100 %**. Start recording on the Edge, then start **Power Check** in
FreeVelo. "Middle gear" means the small chainring and a middle sprocket.

| Part | Steps | Gear | Cadence | Mode |
|---|---|---|---|---|
| Warm up | 1 | Middle | Comfortable | ERG |
| A: accuracy | 2–5 | Middle | 90 rpm | ERG |
| Easy | 6 | Middle | Comfortable | ERG |
| B: gear | 7 | Small chainring, large sprocket | 90 rpm | ERG |
| B: gear | 8 | Large chainring, small sprocket | 90 rpm | ERG |
| C: cadence | 9–11 | Middle | 70, 90, 100 rpm | ERG |
| D: road simulation | 12–14 | Middle, unchanged | 90 rpm | **Resistance** |

For part D, switch to **Resistance** when step 12 starts. Set the resistance with ↑ and ↓ to
0 %, 2 % and 5 % as steps 12, 13 and 14 start.

**Stop** if the resistance becomes unmanageable. Pause, note the step, gear and cadence, and
either press **Next** or end the ride. That is a result too.

Afterwards, save the ride in FreeVelo and on the Edge.

## Compare with the Tacx app

Quit FreeVelo, and unplug the trainer's power and plug it in again so that nothing carries over. Open the Tacx
app, keep recording the pedals on the Edge, and use the same middle gear and 90 rpm
throughout. Which of these the app offers has not been checked; note what you find.

- [ ] Write down its settings for virtual gears or shifting, rider and bike weight, and any
      setting that scales the resistance or slope.
- [ ] Warm up for 5 minutes.
- [ ] With a power target, ride 150 W and then 200 W for 3 minutes each.
- [ ] On a 2 % slope, ride 3 minutes with virtual gears **off**, or in their middle setting
      if they cannot be turned off.
- [ ] If there are virtual gears, repeat the slope with them **on**, in the gear you would
      normally use. Note the gear.

Close the Tacx app before using FreeVelo again, so that both do not try to control the
trainer.

## Collect

| Data | Where |
|---|---|
| Pedal power and cadence | The Edge, in `Garmin/Activities` (connect it by USB) |
| Trainer power as recorded | `~/Library/Application Support/FreeVelo/Rides` |
| Commands, replies and raw trainer data | `~/Library/Logs/FreeVelo/trainer.log` |

## Analyse

Line the two recordings up by their timestamps. For each step, average the last 2 minutes
(the last minute in part C), which leaves time for the trainer to settle.

| Step | Target (W) | Trainer (W) | Pedals (W) | Pedals vs. trainer (%) | Cadence | Notes |
|---|---|---|---|---|---|---|
| A 100 | 100 | 100 | 105 | +5.3 | 105 | |
| A 150 | 150 | 149 | 152 | +2.0 | 103 | |
| A 200 | 200 | 195 | 202 | +3.6 | 102 | |
| A 230 | 230 | 228 | 248 | +9.0 | 100 | |
| B slow flywheel | 120 | 118 | 125 | +6.4 | 80 | Speed per rpm does not match the gear; wrong gear at first |
| B fast flywheel | 120 | 119 | 126 | +5.8 | 87 | Speed per rpm does not match the gear |
| C 70 rpm | 200 | 198 | 213 | +7.7 | 75 | Connection lost earlier in the step |
| C 90 rpm | 200 | 203 | 222 | +9.1 | 90 | |
| C 100 rpm | 200 | 190 | 207 | +8.8 | 102 | |
| D 0 % | – | 96 | 99 | +2.6 | 106 | |
| D 2 % | – | 179 | 186 | +3.9 | 102 | |
| D 5 % | – | 246 | 258 | +5.0 | 84 | |
| Tacx 150 W | 150 | | | | | |
| Tacx 200 W | 200 | | | | | |
| Tacx 2 %, virtual gears off | – | | | | | |
| Tacx 2 %, virtual gears on | – | | | | | |

For the Tacx rows, the trainer power is what the Tacx app shows or records.

Pedals usually read a few percent above a trainer, because power is lost in the drivetrain
between them.

### Part D

FreeVelo sends the trainer a grade, a rolling resistance of 0.004 and a wind resistance of
0.51 kg/m, but no weight. The wind resistance is taken as air density × drag area, so the force
is half of it times speed squared. The power a ride needs at speed `v` (m/s) on a grade angle
`θ` is

```
P = v × (m × 9.81 × (0.004 × cos θ + sin θ) + 0.5 × 0.51 × v²)
```

Using the speed in the trainer's raw data and the power it reports, solve for the mass `m`.
Compare it with the rider's weight plus about 8 kg for the bike. A much larger value means the
trainer assumes a heavier rider.

On 2026-11-29 fitting the mass and the wind term to all three steps together gave 0.25 kg/m
and a mass equal to the rider's weight plus 8 kg, within 1 W at each step, so the trainer did
not assume a heavier rider. The 0 % step says little about the mass,
and the fit takes the rolling resistance to be the 0.004 sent. The Edge was connected to the
trainer and may have given it a weight.

## Conclude

| What you see | Likely cause | What to do |
|---|---|---|
| Pedals a few percent above the trainer, trainer on target | The trainer is fine | Check the FTP, for example with **Ramp Test** |
| Pedals more than about 7 % above the trainer at every target | The trainer reads low, so ERG pushes too hard | Check Tacx's own app for calibration or a firmware update. If the gap remains, consider a power correction in FreeVelo |
| Trainer and pedals both well above the target | The trainer is not holding the target | Compare the log's commands and replies with the steps |
| Too high only at 120 W with the fast flywheel | The trainer's minimum resistance at that flywheel speed | Ride ERG in an easier gear |
| Feels worse at 70 rpm, with similar power | More force on the pedals at low cadence, not a power error | Keep the cadence up; FreeVelo does not yet ease ERG at low cadence |
| Only resistance mode feels heavy | The trainer's assumed weight, or the chosen grade | Use a lower resistance; consider allowing for weight in FreeVelo |
| FreeVelo feels normal, but the Tacx app feels heavy | The Tacx app's software or settings | Compare the settings you wrote down; change one at a time |
| The same slope and cadence need much more power with virtual gears on | The virtual gear in use | Choose an easier virtual gear, or turn virtual gears off |
| The log shows targets other than those in the table | A fault in FreeVelo | Fix it, then repeat the affected steps |

More than one cause can apply.

## Record of the run

| | |
|---|---|
| Date | 2026-11-29 |
| Pedal model | Power meter pedals, power measured on both sides |
| Trainer firmware | Not confirmed; the Edge listed version 4.50 for the trainer |
| Tacx app version and settings | Not run |
| FTP and weight in FreeVelo | The rider's own |
| Result | Resistance mode matches the rider's weight. Pedals 2–9 % above the trainer, 6 % over the whole ride. Cause not settled |

Departures from the plan:

- The trainer was connected to the Edge over ANT+. The log shows no lost control and no target
  that FreeVelo did not send, and the Edge's power came with a left/right balance, as the pedals'.
- The warm-up and part A were ridden at about 100 rpm, not 90.
- Part B: the first part of step 7 was in the wrong gear, and speed per rpm changed about 70 s
  into the step. Even after that, the flywheel was faster in step 7 than in step 8, and faster
  in both than in the middle gear, so the part does not compare the gears it names.
- Parts C and D were ridden in a gear about 10 % higher than part A, judged by speed per rpm.
- Part D: Resistance was selected 22 s into step 12, outside the time averaged.
- The connection to the trainer was lost 16 s into step 9 and was back 30 s later. The ride
  paused meanwhile, and ERG was back 7 s after that.
