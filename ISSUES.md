# Remaining issues

State of the workout app (`app/`) on 2026-12-05. Remove entries as they are resolved.

## Not yet verified

These may work, but nothing has confirmed it. Check them before adding features.

### With the Tacx Flux 2

On 2026-11-29 the app connected to the trainer, rode **Trainer Check** twice in ERG and then the **Connection Check**; the checks that settled are gone from the table. An earlier version of the web prototype in `site/` also worked with it, using road simulation only.

The **Connection Check** workout in `app/Samples` walks through most of the checks below; each step's note says what to do and what should happen.

After a session, `~/Library/Logs/FreeVelo/trainer.log` shows what the trainer reported, the commands sent and its replies, including the reply to the command that releases the trainer on disconnecting. The log has been seen with the trainer, including the trainer accepting the release on **Disconnect**.

Resistance has felt too high in the past. [TESTPLAN.md](TESTPLAN.md) sets out a comparison with power meter pedals to find the cause. Its **Power Check** ride showed:

- In ERG the trainer's own reading averaged within 5 W of the target in most steps and within 10 W in all.
- The pedals read 2–9 % more than the trainer, 6 % over the whole ride. The gap was over 7 % in some steps at 200 and 230 W, but only 3.6 % in another at 200 W. Why it varies is not known.
- In resistance mode the trainer behaved as for the rider's weight plus the bike's. The Edge was connected to the trainer over ANT+ and may have given it that weight.
- The connection to the trainer was lost once, in an ERG step. It was back 30 s later and the ride went on.
- Still to do: part B, in the gears it names, and the comparison with the Tacx app.

What the Ramp Test showed, with the Edge 1030 Plus recording the pedals:

- Averaged over the last 30 s of each step, the trainer's own reading was within 10 W of each target from 120 to 260 W. At 280 W it read 269 W, with cadence down from about 100 to 59 rpm. The rider pressed **End** 2 s into the next step.
- The pedals' best minute was 1.5 % above the trainer's recording. The FTP estimate on screen was not noted.
- The pedals read 0–5 % more than the trainer up to 180 W, 9–11 % more from 200 to 240 W, and 5 % and 1 % more at 260 and 280 W. Why the gap varies is not known.
- The connection to the trainer timed out once, before the start, and was back within 6 s.

What a second Ramp Test showed on 2026-11-30, compared with the one above, again with the Edge recording the pedals:

- The rider ended it 7 s into the next step, in a gear about 10 % higher than the first time and at a higher cadence late in the ramp.
- The trainer's best minute was 0.7 % above that of the first ride, and the pedals' 7.7 % above.
- Against the target, averaged over the last 30 s of each step from 100 to 280 W, the pedals read 3.0 % more on the first day and 3.2 % more on the second. Single steps differed by up to 9.5 points between the days: at 200 W, 11.5 % more and then 2.0 % more. The large gap at 200–240 W did not repeat in full. Lining up the two recordings differently moves single steps by a few points.
- Compare a ride in another app by this average over the ramp, not by single steps. Two rides say little about how much the average itself varies.
- Up to the 260 W step, the trainer's power fell more than 18 % below the target seven times, against once the first day, each time for a few seconds at most. One was at a step change and some followed changes in cadence. The pedals fell by about 10–25 % at the four times checked. Neither recording showed zero, which samples about a second apart could miss. The app sent no command at the other six times. The cause is not known. The rider felt the resistance drop to nothing briefly.
- The rider thought the cadence shown was too high. The ride file's average cadence was within 5 % of the pedals', and the trainer's cadence agreed with its crank revolution count. What the screen showed from moment to moment was not recorded.
- FreeVelo logged no disconnection during the ride, and the trainer's data had no gap over 2.4 s. The connection had timed out once, at 20:13:59, before the ride.

The Edge was connected to the trainer over ANT+, as fitness equipment, in both Ramp Test rides and in the other rides it recorded on 2026-11-30 from 20:18, during the Tacx app attempts. Whether this affected ERG or the connection is not known; both Ramp Tests held ERG apart from the drops above.

The comparison with the Tacx app (4.88.2, on the same MacBook Pro, an M1 Pro) was tried on 2026-11-30 and gave no data to compare. The rider reported:

- The trainer connected but the app would not calibrate it, and the workout view showed zero power and asked the rider to start pedaling.
- ERG worked in a check, then stopped as the workout started. The rider suspected that the workout was of a kind that does not turn ERG on. The Edge showed power in zone 1 only.
- In a manual power workout the trainer disconnected repeatedly, with no power, and later no cadence.

macOS's Bluetooth log for those attempts shows:

| Time | Trainer link |
|---|---|
| 19:56:10, 20:34:58 | A connection attempt failed, and the next one went through |
| 20:03:01, 20:40:30 | Timed out |
| 20:06:46, 20:13:20, 20:41:00 | Closed as a run of the Tacx app ended |
| 20:34:27 | Closed while the app was running, by the rider or the app |
| 20:16:00–20:34:27 | Unbroken, although the rider saw a disconnection with no power in this time. The log does not show whether data was still arriving |

Until 20:06:46 the log also listed FreeVelo on the trainer's link, although FreeVelo's Bluetooth session had closed at 19:43. Why is not known. FreeVelo's log has a connection request at 19:09:26 and nothing more until its next start at 20:13:34. [Apple says](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/cancelperipheralconnection(_:)) a link may stay up after one app cancels its connection, because other apps may still be connected. The Tacx app's messages in the system log showed nothing about the faults.

The Tacx app's own files, in `~/Library/Containers/com.tacx.tacxtraining/Data/Library`, were read later. `Caches/Logs` has a log for each run, with connections and screens. `Caches/com.crashlytics.data` has non-fatal errors for the last run (from 20:15) and a detailed log that reached back only to 20:35:25. They show:

- At 20:03:01 the trainer dropped while no workout was open. It was connected again at 20:03:31 and ready at 20:03:44.
- No drop in 20:16:00–20:34:27. A workout was open from 20:17:33 to 20:29:14. Nothing there says whether data was arriving.
- At 20:34:27 the trainer was deselected in the app, which closed the link. At 19:56:10 and 20:34:58 the app logged one attempt each; the failed attempt in macOS's log does not appear.
- A workout started at 20:35:54 and was completed at 20:39:17 with no drop logged.
- The next started at 20:39:42. At 20:40:30 the app reported "Unexpected disconnect during training" and "time without activity 47956.0 ms", which is the time since that start. What it counts as activity is not known. The trainer was connected again within a second and ready 14 s after the drop. Every connection that evening took 12–13 s from connected to ready.
- The workouts of 20:35 and 20:39 are logged as Garmin structured workouts of type `MY_WORKOUT`. Whether that kind turns ERG on is not known; the earlier workouts are not logged in this detail.
- Subscribing to the characteristic `669aab02` (service `669aa605`) failed at each of the three connections in the last run. The trainer became ready each time; whether the failure matters is not known.
- The app fetched firmware files for the Flux 2 (3.3.40) when the trainer first became ready, and wrote two of them again at 20:40:44. Its log has `firmwareState=NONE` throughout. The trainer reported 3.3.45 on 2026-12-02.
- Nothing found about calibration, ERG, target power or the power received, and no trainer in the logs of the four earlier runs kept (2026-11-23 to 11-29).

After the attempts, 2.4 GHz Wi-Fi was turned off on the two nearby routers: one router's Wi-Fi by its button, and the other's 2.4 GHz band in its app. The Mac stayed on 5 GHz. In scans from the Mac, those two had been the strongest 2.4 GHz signals by a wide margin. With them off, the strongest seen was -51 dBm, from other networks. macOS hid the network names from these scans, so signals were matched by channel and strength. Whether Wi-Fi had any part in the faults is not known.

The radios were looked at on 2026-11-30, after that change:

- The Mac's Wi-Fi and Bluetooth are both BCM4387. Wi-Fi was on 5 GHz, channel 40. A Bluetooth keyboard was connected. No USB or Thunderbolt device was attached; what was attached during the rides is not known.
- The strongest 2.4 GHz networks seen were -51 to -57 dBm, on several channels.
- The rider reports that the Mac was 50 cm from the trainer.
- `trainer.log` had nine signal readings of the trainer, from searches on 2026-11-29, of -51 to -62 dBm. Where the Mac was then is not recorded. What the strength was during a ride is not known.
- By calculation, the two routers' Wi-Fi channels, at the top of the band, covered about 2447–2472 MHz. That overlaps 13 of Bluetooth LE's 37 data channels and none of its three advertising channels.

Published sources, searched on 2026-11-30:

- Bluetooth and 2.4 GHz Wi-Fi share a band. [Apple](https://support.apple.com/en-ie/102319) advises using 5 GHz or another channel, moving devices closer, keeping USB 3 and Thunderbolt 3 devices and hubs away, and avoiding obstructions such as metal. [Intel](https://www.intel.com/content/www/us/en/content-details/841692/usb-3-0-radio-frequency-interference-impact-on-2-4-ghz-wireless-devices-white-paper.html) also warns about USB 3 (only a summary was seen), and [TrainerRoad](https://support.trainerroad.com/hc/en-us/articles/201802644-Device-Dropouts) names 2.4 GHz routers, speakers and mice as possible causes of dropouts. Bluetooth [avoids busy channels](https://www.bluetooth.com/blog/how-bluetooth-technology-uses-adaptive-frequency-hopping-to-overcome-packet-interference/), which does not rule interference out.
- Interference could explain the timeouts, as could a fault in the trainer, the app or the Mac. Lost Bluetooth data is an unlikely explanation for the second Ramp Test's power drops: the pedals showed them where checked, the trainer's data had no long gap, and the app sent no command at six of the seven.
- Old forum reports, none confirmed, offer other leads for such drops: very short resistance drops that [stopped when Garmin devices on ANT+ were removed](https://forums.zwift.com/t/using-ble-and-ant-causing-resistance-drops/534917); an Edge 1030 Plus [varying a Flux 2's resistance](https://forums.garmin.com/sports-fitness/cycling/f/edge-1030-plus/257905/edge-1030-plus-not-interacting-well-with-tacx-flux-2) until it was connected only to the sensors; a Flux 2 [losing about 30 % for a pedal stroke](https://forums.garmin.com/sports-fitness/indoor-training/f/tacx-flux-2/267468/tacx-flux-2-erg-resistance-loss) over Bluetooth and ANT+; and, for dropouts, [a failed internal fan](https://forums.zwift.com/t/tacx-flux-2-to-zwift-disconnecting-losing-signal-mid-ride-race/324721?page=3).
- Double connections: the Edge was on ANT+ while an app used Bluetooth. Its ride files list one Tacx entry each, so they show no second connection from the Edge to the trainer. Forum users say a trainer takes one Bluetooth connection at a time; this is not confirmed for the Flux 2. The Tacx app on a phone or tablet might compete for it. Nothing found says Garmin Connect on a phone connects to the trainer or causes dropouts.
- Nothing found from Garmin or Tacx on interference, or on Bluetooth faults particular to macOS 27.2.

The rider reports on 2026-12-03 that the Wi-Fi turned off above has stayed off all December. `trainer.log` shows two timeouts on 2026-12-02 all the same:

- At 20:04:32, in an ERG step of **Surge and hold repeats** while the rider was pedaling. The trainer was connected again 32 s later.
- At 20:07:38, with a ride ready but not running and the trainer reporting no power. The trainer was connected again within a second and gave control 6 s later.

The rider reports that the trainer was not paired with the Edge that evening. So neither those two networks nor a connection to the Edge is needed for a timeout. Interference from other sources is not ruled out. The signal strength at the timeouts is not known. On the same evening the trainer reported firmware 3.3.45.

Since 2026-12-03 FreeVelo also logs the signal strength every 2 s while the trainer is connected (`Signal … dBm`). This has not yet been seen with the trainer. At the next timeout, compare the last readings with the usual ones.

The Edge was checked later on 2026-11-30:

- All seven of its ride files read, from the Power Check on 2026-11-29 to the second Ramp Test, list a Tacx device over ANT+ as fitness equipment, apart from the power meter. This shows a connection, not that the Edge sent the trainer anything.
- The sensor list has no entry for the trainer, as a trainer or as a power meter.
- The activity profiles list a trainer. What that entry holds, and whether the profile makes the Edge connect, is not known.
- **Training › Indoor Trainer** says there is no indoor trainer connection and offers **Pair ANT+ Bike Trainer**, so no trainer seems to be saved. Whether it was removed after those rides is not known. No later ride file has been checked.
- Forum posts several years old say the Edge 1030 Plus manages a smart trainer [under Training](https://forums.garmin.com/sports-fitness/cycling/f/edge-1030-plus/308267/trainer-not-found), not in the sensor list, and [one about a Tacx NEO](https://forums.garmin.com/sports-fitness/cycling/f/edge-1030-plus/290545/unable-to-avoid-connection-between-the-edge-1030-and-a-smart-trainer) removes it there under **Trainer Sensor**. Garmin's manual could not be loaded.

Before the next attempt:

1. Leave the trainer unpaired on the Edge: do not press **Pair ANT+ Bike Trainer**. Record the ride in step 3 on the Edge, with the usual indoor profile, and check that its file lists no Tacx device. If it does, record later rides with another activity profile and check again.
2. Quit FreeVelo, update the Tacx app, restart the Mac and unplug the trainer's power and plug it in again. Check that the Wi-Fi turned off above is still off. Keep the Mac 50 cm from the trainer, in the same place for each ride, with no USB 3 device attached. Close the Tacx app on any phone or tablet and turn the phone's Bluetooth off. Turn the Bluetooth keyboard off if the ride can do without it. Note the 2.4 GHz networks the Mac sees.
3. Ride a short power workout (100, 150 and 100 W, a minute each), then ride easily to 10 minutes in all with the Tacx window in front. Note the time of every fault.
4. If that holds, ride the Ramp Test's targets up to 280 W in the Tacx app. If not, try the app on another device.
5. Quit the app and copy its two `Caches` folders above before starting it again. The detailed log covered only a few minutes.
6. If there were no faults, turn the Wi-Fi back on, one router at a time, and repeat step 3 each time. Several things change before the first of these rides, so it cannot show which one helped.

What the Trainer Check rides showed:

- Every command was accepted, and the trainer confirmed each new target within 0.3 s. It reports cadence.
- In ERG the trainer's own reading averaged within 5 W of each target (120, 180, 228 and 108 W), varying by ±10–15 W from moment to moment.
- The Edge 1030 Plus recorded the second ride with power meter pedals. Over the four ERG steps the pedals read about 3.5 % more than the trainer, within normal drivetrain losses, so no sign of a wrong power reading. That was 5 minutes at four targets; the test plan covers gears and cadences. The free-riding step had no target and varied too much to judge.
- The Edge's clock ran about 5 s ahead of the Mac's; heart rate from the same strap lines the two files up.
- The trainer was also paired to the Edge over ANT+, as fitness equipment. It did not take control during these rides, but see the Connection Check below; unpair it before running the test plan.

What the Connection Check showed:

- Resistance mode: each change of the base resistance, from 2 % to 5 % and back, was confirmed within 0.3 s.
- Auto-pause paused when pedaling stopped and resumed when it started again.
- Unplugging the trainer's power: the connection timed out, FreeVelo connected again by itself 34 s later, and the ride went on.
- Bluetooth off and on during the ride: the trainer was back within 6 s, with control and the resistance restored.
- **Disconnect** released the trainer to a flat road, and the trainer accepted it.
- Connecting again after **Disconnect** failed: the trainer failed every request for control with ATT error `0x80`, for as long as 16 minutes and through restarts of the app, until its power was cut. The refusals followed a release in which FreeVelo disconnected as soon as the trainer had accepted the flat road; adding FTMS Reset (`0x01`) before disconnecting did not help. Control was granted again after a force quit, after a **Disconnect** that sent nothing, and twice after waiting 3 s between the flat road and disconnecting. macOS's Bluetooth log shows that a force quit closes the link as **Disconnect** does. FreeVelo now waits the 3 s. A third **Disconnect** with the wait, from 2 % resistance, where most refusals had started, got control again. Shorter waits were not tried, and a **Disconnect** straight from an ERG target is untested.
- Quitting during an ERG step: the quit question held the ride, which set the trainer to a flat road and lowered the resistance, and the app got control when opened again.

| Check | How |
|---|---|
| Resistance mode | Change gears, and switch from Resistance back to ERG. |
| Another power meter as reference | With pedals as **Reference Power Meter**, ride a few steady ERG steps while the Edge records the pedals. The pedals should average close to FreeVelo's targets, and the ride file should hold the trainer's lower readings. |
| Free Ride in ERG | Raise and lower the power while riding; the trainer should follow. Pause, and the resistance should drop. |
| Starting with Bluetooth off | Turn the Mac's Bluetooth off, start the app with a remembered trainer, then turn Bluetooth on. The trainer should connect by itself. |
| Disconnect and connect again | Works for the trainer from a flat road and from 2 % resistance (above). Try it while an ERG step is running, and with the heart rate strap. |
| Control taken by another app | Start the Tacx app while riding. The warning should show, and FreeVelo should take control back within 5 s of the other app letting go, without the two taking turns. An Edge controlling the trainer over ANT+ is another case. Requests should come 5 s apart in the log. |
| Remembered device Bluetooth has forgotten | Remove the trainer under System Settings › Bluetooth, if listed, and restart the app. It should find the trainer by searching. |
| Setup failure retried | Hard to cause on purpose. A trainer that drops while connecting should be connected again, up to five times in a row, not given up with "no fitness machine service". |

The heart rate strap has been tested: choosing it, reconnecting automatically, including after Bluetooth is turned off and on, and forgetting it.

### Faster setup after connecting

From the link coming up to the request for control took 10.4–13.4 s at the five connections logged on 2026-12-13 and 14, most of it spent on requests for the log. Since 2026-12-19 those wait until the trainer has accepted its first mode. Not yet tried with the trainer. In `trainer.log`, compare the times of `Connected, looking for services` and `Send request control`, and check that the services, device information, features and `Notifications from 2A63 on` still follow, with no `No reply yet to` among them.

### Trainer Diagnostics with a trainer

On 2026-12-19 the app connected to the Flux 2 and ran every check but **ERG Response**. All passed, apart from a warning about a weak signal (-79 dBm on average) in the second of two runs. Control came back at once in three rounds of **Reconnection**, released from a flat road with the 3 s wait, and **Disconnect** released the trainer.

Still to check: **ERG Response**, and that quitting during an ERG target releases the trainer. The limits (such as a 1.5 s gap in the data, -80 dBm or 10 s to settle) are judgments; the Flux 2 sends data about once a second, so one lost packet gives a warning. **Resistance Level** sends one byte, up to 25, while the trainer gives its range as up to 100.

**Reconnection** can answer two open questions above: whether a release from **ERG at 100 W** is safe, and whether less than 3 s is enough. The second may mean unplugging the trainer's power.

### With the web page and a trainer

The Stelvio ride was tried in headless Chrome with a stand-in for Web Bluetooth, not with a
trainer.

| Check | How |
|---|---|
| Connecting and the climb's grade | Connect, press **Start** and ride the first kilometres. The resistance should follow the grade shown. |
| Trainer Difficulty | Change it while riding; the resistance should follow, and the grade shown should not. |
| Pause and resume | The resistance should drop to a flat road and come back. |
| Dropped connection | Cut the trainer's power. The ride should pause, the page reconnect, and pedaling resume. |
| Disconnect and connect again | **Disconnect** on a climb, then connect. The trainer should give control. |
| Tunnels and galleries | Ride through them: nothing should show through the lining or cover, and the road inside should be visible. |
| Closing the tab while connected | Close it, then connect again. This skips the release. |
| A long ride in a hidden or covered window | The ride should go on with the readings. |
| Steep parts in a low gear | Whether the Flux 2 holds the simulated grade at low speed. |

### With Garmin devices and services

| Check | How |
|---|---|
| Upload of a ride to Garmin Connect and Strava | Export from **Rides**; check type, time, duration, laps, power, cadence and heart rate. |
| Ride files in Garmin's own decoder | Needs the FIT SDK and acceptance of its license. |
| Other kinds of workout from an Edge 1030 Plus | Its 29 workouts were read from copies, but hold only timed and lap-button steps with power zones. Try distance steps and heart rate, cadence and custom power targets. |
| Riding a workout from FreeVelo on the Edge | Check that the targets control the ride as expected. |
| Default power zones | Compare with the rider's Garmin settings. |

### In the app window

Screens were checked as rendered images, and logic with tests and scripted runs. These have not been operated by hand and confirmed:

- Workout editor: typing, drag and drop, duplicating and deleting cards.
- Built-in workouts in a dragged order: the order and the first workout chosen at the next launch.
- Dragging the rider's own workouts, and where imported, new and deleted workouts end up in a dragged order.
- Settings: editing FTP and zones. A value typed without pressing Return may be lost when the window closes.
- Confirmation dialogs, export panels and the quit question.
- Menu bar: choosing commands with the mouse, and **Devices** opening the trainer and heart rate pickers.
- VoiceOver: the descriptions were read from the app's accessibility tree, but nobody has listened to them. The same goes for what is announced during a ride.
- Scrolling workout graph: how it moves along during a real ride. It followed a scripted demo ride with `Samples/30-15-zone6.fit`.
- Ride details: selecting a saved ride, its totals and lap table, and its buttons and menu items.
- Countdown: hearing the beeps over a trainer and fan, and their timing against the timer.

## Limitations

**Riding**

- Watts in the reference power meter's scale rest on one average difference from the trainer, which has varied between steps and rides.
- Auto-pause takes 3 s. Those seconds count toward the step and are recorded with no power.
- Lap-button steps end without a countdown. A distance step's countdown is estimated from the speed.
- The next step's note, which may ask for a change of mode, shows only during the 5 s countdown, so not at all before a step that follows a lap-button step.
- ERG does not ease off when cadence drops; auto-pause helps only after the rider stops.
- Only **Free Ride** has a power setting in ERG. A step without a target in a workout, or in a copy of Free Ride, rides as a flat road.
- Speed and distance are calculated for a flat road, also in resistance mode.
- Intensity has no keyboard shortcut in resistance mode, where the arrow keys set resistance.
- The ramp test's FTP estimate is shown, but not applied or saved with the ride. An edited copy of the test gives none.
- The ramp test has fixed targets from 120 W to 500 W, whatever the rider's level.
- A target the trainer rejects is not sent again until it changes.
- Turning off Demo does not reconnect the trainer.
- During a ride the graph scrolls when a quarter of the steps or more would be under 6 points wide, stretched to six times the view at most. It moves only with the ride, not by hand, so a long step can fill the view and the rest of the workout is out of sight. Before and after the ride, in the editor and in the sidebar the graph always fits.

**Recording**

- Turning on Demo at any point marks the whole ride as a demo.
- Demo rides are listed with real ones.
- A saved ride's details have no graph, time in zones or step names and targets. Intensity, training load and W/kg use the FTP and weight in Settings now, not those at the time.
- Calories are estimated from power. The file names no Garmin device, so Garmin Connect may treat it differently from an Edge recording.
- A ride is listed only if its `.json` summary exists beside the `.fit` file.

**Workout files**

- Calorie and heart rate end conditions become lap-button steps. Speed targets are not supported.
- Workouts with repeats that end on a condition, or with overlapping repeat blocks, are rejected.
- Heart rate and cadence targets are shown but do not control the trainer.
- Zone targets use the app's zones and aim at the middle; an Edge uses its own zones.
- Names over 47 bytes and notes over 199 bytes must be shortened before saving.
- A file with features the editor cannot keep is edited only as a copy.
- Power targets averaged over 3 s, as in the Edge's workouts, are such a feature: the copy has plain power targets.
- From a file holding several versions of a workout, only the first is read, as an Edge 1030 Plus does.
- Sending does not look at the workouts the device already holds, so sending one again may add it twice.
- Only devices that mount as a drive are found. Newer Edge models reportedly do not.

**macOS**

- On macOS 27.2.1 an open dialog can stop taking clicks: pick a folder under **Recent Places** in its folder pop-up, then click an item in the file list. **Cancel**, **Open** and double-clicking then do nothing. TextEdit's dialog did the same, so FreeVelo is probably not the cause; replacing `.fileImporter` with `NSOpenPanel` did not help. **Esc** still closes the dialog. Moving between folders without that pop-up has worked. Whether the pop-up's other entries do the same is not known.

**Development**

- Tests cover `VeloCore` only. `AppModel`, the Bluetooth connections, storage and views have no tests in the repository.
- The app is signed ad hoc, so macOS may ask for Bluetooth permission again after a rebuild. There is no installer.

**3D ride**

- Satellite images are 10 m to the pixel, so the ground near the road is a blur with added
  grain, and buildings, water and roads in them are smears.
- Trees stand only where OpenStreetMap has a wood, so many slopes that are wooded in life are bare. Trees are all one spruce, bushes one pine, rocks one boulder.
- Buildings are boxes with hipped roofs and one window to every 3 m of wall; mapped heights are rare, so most are guessed. A few are placed where OpenStreetMap is wrong.
- Guardrails and stone walls are placed where the ground falls away, not where they really are. Real barriers, and the gaps between them, are not mapped.
- Tunnel interiors are plain: no ventilation, no markings. Galleries are open on the valley side as found from the terrain.
- Signs show the text the page makes up: a kilometre board at each whole kilometre, and OpenStreetMap's hairpin numbers, which stand in the right place only as far as it is right.
- Streams, water and snow are only in the satellite image.
- The road's own image can show beside the drawn road.
- Seen from far off, the ground can sit well under the road, which then stands on walls.
- The ground takes no shadows.
- The landscape ends in a square of 32 km.
- Rides are not recorded.
- There is one saved place on the climb per browser, and no list of finished rides.
- The camera looks along the road, so hairpins turn the whole view.

## Apple interface guidelines

Where the app departs from Apple's Human Interface Guidelines. Found by reading the code against them; not checked with VoiceOver.

| Priority | Gap | Details |
|---|---|---|
| Low | Display settings ignored | Increase Contrast and Differentiate Without Color change nothing, and the large numbers have fixed sizes. |
| Low | Forced dark appearance | The system's light or dark setting is ignored. |
| Low | Tall Settings window | One fixed 876-point pane may not fit smaller screens. Tabs would be usual. |
| Low | Sidebar mixes content and actions | New, Import, Settings and Show Ride Files buttons sit among the list items. |
| Low | Detached save panels | Export opens a separate dialog instead of a sheet on the window. |
| Low | English and metric only | No localization or unit preference. |
| Low | Step type names in sentence case | "Warm up" and "Cool down" are also default step names, saved in workout files. |
| Low | Close button disabled during a ride | Deliberate, to protect the ride. Closing with a question would be more usual. |

## Missing features

| Priority | Feature |
|---|---|
| Medium | 3 s power smoothing and watts above or below target |
| Medium | Gentler ERG at low cadence |
| Medium | [Ramp test that ends when pedaling stops](#ramp-test-that-ends-when-pedaling-stops) |
| Postponed | Heart rate mode |
| Low | Heart rate zones |
| Low | `.zwo` import, resistance level and virtual shifting modes |
| Low | Following start, stop and lap from an Edge (needs a Connect IQ data field) |
| Larger | [iPad version](#ipad-version), 3D ride view, Garmin Connect sync |

### Grade steps

The test workouts ask the rider to change the trainer's mode by hand: **Power Check** part D
says to switch to Resistance and set 0 %, 2 % and 5 % as each step starts. A step can hold only
a power target, and ERG or Resistance and the base grade apply to the whole app.

FIT workouts have a grade target (target type 5), which the decoder now rejects as not
supported. A step with one would make the trainer simulate that grade for as long as the step
lasts, whatever mode is selected, and leave the rider's mode as it was afterwards.

| Step | Work |
|---|---|
| 1 | A grade target in `WorkoutStep`, read and written by the FIT decoder and encoder, and editable in the step form. Check the field's units and scale against a file from Garmin's tools. |
| 2 | `TrainerMode.select` gives a step's grade priority over the selected mode. |
| 3 | The ride screen, step summaries and VoiceOver show the grade where a power target would be. |
| 4 | Power Check's steps 12–14 get grades of 0, 2 and 5 %; update their notes, its test and [TESTPLAN.md](TESTPLAN.md). |
| 5 | Send a grade step to the Edge 1030 Plus and see what it does with it, before relying on it there. |

### Ramp test that ends when pedaling stops

Now the rider has to press **End** after stopping. Auto-pause only pauses the test, so pedaling
again carries on with the ramp at its high target. Instead, stopping during the ramp should
finish the built-in **Ramp Test**, which saves the ride and leaves the FTP estimate on screen.

| Step | Work |
|---|---|
| 1 | A way for `WorkoutEngine` to finish a workout early, and a timer for the stop: no power and no cadence, by auto-pause's limits, for 10 s. A shorter delay risks ending the test on a brief stop, which cannot be undone. The timer counts on through an automatic pause and works with auto-pause off. |
| 2 | Apply it only to the built-in test, from `RampTestResult.firstTellingStep` up to the cool down. A stop in the warm up, the first ramp minute or the cool down behaves as now. |
| 3 | Never end the test for a lost trainer, a pause made with **Pause** or a question about the ride. Check what the readings show when the trainer stops sending but stays connected, so that this does not count as stopping. |
| 4 | Update the ramp steps' note and the README, which say to press **End**. See that the finished screen shows the estimate and does not mark the unridden steps as done. |
| 5 | Tests in `VeloCore` for the delay, the steps it applies to and the interruptions that must not end the test. Then ride it on the trainer. |

### Trainer settings

None of these has been confirmed on the Tacx Flux 2. Its log says it reports cadence,
resistance level and power, accepts resistance level, target power, road simulation and spin
down, and has a power range of 0 to 800 W in steps of 1 W.

| Priority | Feature | Notes |
|---|---|---|
| Medium | Calibration (spin-down) | The Tacx app asks for it often. The Flux 2 offers the standard spin-down command (FTMS), so FE-C is not needed. The screen would show the target speed, say when to stop pedaling and report the result, so the app must read the trainer's speed. Until then, calibrate in the Tacx app, which reportedly stores the result in the trainer, and quit it afterwards. |
| Low | Show firmware version and model | The test plan asks for the firmware. Now they are only in `trainer.log`. The resistance range is not read. |
| Low | Warn when the trainer lacks ERG or road simulation | Warn on connecting, not only when a command is rejected. |
| Low | Flag targets outside the trainer's power range | The range is read, but only logged. |
| Low | Rider and bike weight | The road simulation command sends none. Possible routes are FE-C (its Bluetooth service is listed above), Tacx's own service (documentation on request from Garmin) or adjusting the grade sent. Part D of [the test plan](TESTPLAN.md) found the trainer behaving as for the rider's weight plus the bike's; whether that weight is the trainer's own or came from the Edge is not known. |
| Low | Adjustable rolling and wind resistance | Sent now as fixed values, 0.004 and 0.51 kg/m. Wait for the test results. |

### iPad version

`VeloCore` already builds for the iPad simulator (checked 2026-11-29 with Xcode 27.2); the app
target stops at its first `import AppKit`. The work is a new app shell and platform changes,
not the ride logic.

| Step | Work |
|---|---|
| 1 | Move the views and `AppModel` into a shared library target, used by the Mac entry point (`Window`, `Settings`, `AppDelegate`) and a new iPad one (`WindowGroup`, Settings as a sheet). SwiftPM cannot make an iPad app, so add an Xcode project or XcodeGen spec with its own Info.plist (Bluetooth description, landscape) and an asset catalog icon. Guard or replace the AppKit code: `AppDelegate`, `CloseButtonState`, `NSApp` in `AppCommands`, and `makeFirstResponder` in `DraftEditor` and `WorkoutEditor` (use `@FocusState`). |
| 2 | A ride on the trainer, landscape only. Keep the screen awake while riding (`isIdleTimerDisabled` in place of `beginActivity`). iOS suspends the app in the background, which stops the tick loop, and never says it is quitting: on leaving the foreground, pause with `pauseAutomatically()`, save the ride and, if no ride is running, release the trainer. Offer an unsaved ride at the next launch. Set up an `AVAudioSession` (playback, mixing with others) so the beeps neither stop the rider's music nor go silent with the ring switch. |
| 3 | Files: export with `.fileExporter` or a share sheet in place of `NSSavePanel`, show the Workouts and Rides folders in the Files app in place of Show in Finder, and share the trainer log from Settings. |
| 4 | Layout for portrait, Split View and Stage Manager, all narrower than the Mac's 1000 × 640 minimum, with 44-point touch targets on the ride buttons. `.help` and `.onHover` do nothing on touch, so the ERG/Resistance and right-click hints need visible text. |
| 5 | Garmin devices: there are no mount notifications, so the rider picks the device folder in Files once and the app keeps a security-scoped bookmark; `GarminDevice` reads it as before. Devices that do not mount as a drive stay out of reach, as on the Mac. |
| 6 | Later: riding in the background, with the `bluetooth-central` background mode and ticks driven by the trainer's notifications. |

- Keyboard shortcuts and `.commands` work with an iPad keyboard and fill the iPadOS 26 menu
  bar. The `CGEvent` key tests stay Mac-only.
- Try the connections' reconnection cases on the iPad as well; Bluetooth being turned off may
  be reported in a different order there.
- A free developer account installs the app on one's own iPad for 7 days at a time;
  TestFlight and the App Store need the paid developer program.
- Add the iPad build and the lifecycle rules to CLAUDE.md with step 1.
