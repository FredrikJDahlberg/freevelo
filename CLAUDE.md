# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

FreeVelo has two independent programs for a smart trainer (Tacx Flux 2), and a tool to examine one:

- `site/`: a browser prototype of a 3D virtual ride up the Stelvio from Bormio over Web Bluetooth. Plain HTML, CSS and JavaScript with no package manager, build step or linter; `tests/web/` tests its logic with Bun.
- `app/`: a Swift Mac app for structured workouts (see [Workout app](#workout-app)), and the separate [Trainer Diagnostics](#trainer-diagnostics).

## Commits

Do not add Claude co-author lines (`Co-Authored-By: Claude …`) to commit messages or pull requests in this repository.

Do not force-push in this repository, including with `--force-with-lease`.

## Workout app

```sh
cd app
swift test                    # tests for VeloCore
swift test --filter FITWorkoutDecoderTests   # one suite
./build-app.sh && open build/FreeVelo.app    # run the app
```

- Run the bundle, not `swift run`: macOS needs the Bluetooth usage description in `Support/Info.plist`.
- `Sources/VeloCore` is platform-independent and tested: workout model, built-in workouts and `RampTestResult`, `WorkoutEngine` (fed time and distance, no clock of its own), the FIT workout decoder, FTMS parsing and `TrainerController`, and ride physics.
- `Sources/FreeVeloUI` is SwiftUI plus CoreBluetooth, a library shared by the Mac app and, later, an iPad app; `FreeVeloMacApp` (`MacApp.swift`, macOS only) holds the Mac scenes. `Sources/FreeVeloApp` is only the executable that starts it, so the Mac app's files are in `FreeVeloUI`. `AppModel.tick` runs four times a second: read the trainer or demo rider, advance the ride and engine, then send the trainer mode. `engine` changes with every tick, even with no ride, so a view that need not follow the ride reads `selectedWorkout` and `isRiding` instead: the sidebar redrawn with every tick cancelled drags in its list.
- `TrainerMode.select` picks what the trainer does. With ERG selected it holds a target only while the ride is running: the step's power target, or on the built-in Free Ride the power the rider chose (`AppModel.freeRidePower`). Otherwise, including on other steps without a target, it simulates a flat road. `ErgEntry` sits between the step and `TrainerMode.select`: below 40 rpm it asks for only max(40 W, 2 W per rpm), then raises the target over 5 s from 100 W, and starts over after 3 s without pedaling (cadence and power both low; the trainer reads 0 rpm for moments at low cadence, so one reading is not enough), because a trainer in ERG holds full power even from a standstill. A flat road there felt like no resistance. With Resistance selected it always simulates the chosen base grade (0–10 %); virtual speed is still computed for a flat road. `TrainerController` allows one Control Point command in flight and waits for the indication.
- The trainer and the heart rate strap (`HeartRateConnection`, standard service `0x180D`) are separate connections behind the `DeviceConnection` protocol. The strap's reading wins over one relayed by the trainer, and works in demo mode. The last device of each kind that connected is stored in `UserDefaults` and connected at launch until the rider chooses Forget. While Bluetooth is off, a connection keeps the device it was using or wanted in `awaited` and connects it afterwards. A device drops before Bluetooth is reported off, so a failed attempt on a remembered device is retried, not given up; so is a failed setup step of a remembered trainer, up to five times in a row. A remembered device that Bluetooth no longer knows is searched for (`sought`). Disconnecting is not done until the device's disconnection is reported (`releases`), and connecting one meanwhile waits for that. `TrainerConnection` first waits for any reply still due, then sets a flat road, waits for that reply too and stays connected for another 3 s (`releasePause`; a Flux 2 disconnected without the pause has gone on to refuse control until its power was cut; see `ISSUES.md` for what is not yet tested), keeping the delegate until the release is done; quitting waits for it with `finishReleasing`.
- `TrainerConnection` writes what passes between the app and the trainer to `~/Library/Logs/FreeVelo/trainer.log` through `TrainerLog` (in `VeloCore`, with `FTMSText` for the wording). Read it when a ride on a trainer misbehaves. All of the trainer's services are discovered and their characteristics listed, and the device information service (`180A`) is read, for this log only. A Flux 2 takes 0.3 to 1.7 s per request, one at a time, so only what control needs (the fitness machine service, bike data, status, Control Point) is requested at once; everything else is a step of `later` (`DeferredWork` in `VeloCore`), done singly once the first mode is accepted and never while a command waits for its reply. Put new reads there too. While connected, the signal strength is read every 2 s (`readSignal`), also only for the log. The feature and power range characteristics are read only for this log too; the status characteristic also goes to `TrainerController.handleStatus`.
- Auto-pause is part of `WorkoutEngine` (`updateAutoPause`, on by default). It resumes only pauses it made itself; `pause()` makes a pause last until `start()`. Losing the power source (trainer gone, demo off) pauses with `pauseAutomatically()`, so pedaling resumes the ride even with auto-pause off.
- `StepCueTracker` (in `VeloCore`) turns the engine's progress into a 5-second countdown and a step change cue; `CuePlayer` beeps them, and `RideView` highlights the step and shows the next step's note while `WorkoutEngine.countdown` is set.
- A question about the ride (End, quit) wraps itself in `AppModel.holdRide` and `releaseRide`, so the ride stands still while it is open and then goes on as before.
- `AppCommands` is the menu bar. What is open over the main window lives in `Screen`, shared with the views; commands are off while something is open or another window is in use. Give a new command a menu item, and use title-style capitals for buttons, menu items and section headings.
- The ride's keys are shortcuts on both the `RideView` buttons and the menu items.
- Test key handling with events made from `CGEvent`. Ones made with `NSEvent.keyEvent` behave differently in menus. `AppDelegate`'s menu update before key presses, the conditional arrow shortcuts and the missing Export shortcut answered problems seen only with such events.
- Anything that turns a relative target into watts takes a `PowerProfile` (FTP plus `PowerZones`). Zones are eight limits in % of FTP (seven zone starts and zone 7's end), edited on the Settings page and stored in `UserDefaults`.
- The FIT decoders and encoders are written here so the app does not depend on Garmin's SDK and its license. They handle workout files and the app's own activity files; of other activity files `GarminActivity` reads only sessions and power.
- The editor's undo history is `DraftHistory` (in `VeloCore`), reached through `DraftEditor`. Make every change through `WorkoutEditor`'s `draft`, or it cannot be undone. The Edit menu's Undo and Redo act on it while the editor is open.
- Give new views VoiceOver descriptions: drawings need a label and value, and `Spoken` puts times and units into words.
- `Workout.blocks` keeps repeat blocks; `Workout.steps` is their expansion, which the ride uses.
- The editor (`WorkoutEditor`) edits a `WorkoutDraft` (in `VeloCore`) and saves FIT files. A file with `hasUnsupportedFeatures` is only ever edited as a copy; extend that flag whenever the decoder ignores something.
- The rider's workouts, imported or made in the editor, are FIT files in `~/Library/Application Support/FreeVelo/Workouts`.
- `GarminDrives` finds mounted Garmin devices through `GarminDevice` (in `VeloCore`), which reads `Garmin/GarminDevice.xml` and copies workouts into the folder it names, removing the `._` file macOS adds. Try changes on a FAT32 disk image; write to a real device only when asked.
- The FTP estimate is `PowerEstimate` (critical power, fitted to `RideEfforts` of the last 90 days). FreeVelo rides are read from their files each time; rides on a Garmin device are read once by `PowerHistory`, through `GarminActivity`, and their efforts kept in `Imported/garmin.json` in the rides folder. `PowerCorrections` scales each ride's efforts by its `PowerMeter` when the estimate is made; the stored efforts stay as measured. On import, `PowerComparison` matches device rides with FreeVelo's own of the same time, to measure each meter against the trainer. The estimate is a floor: `PowerEstimateGroup` offers to raise FTP, never to lower it.
- FTP, targets, zones and the power shown are in the reference meter's watts. FTP is stored as entered (`EnteredFTP`, with its meter) and `AppModel.profile` converts it. `PowerCorrections.conversion` (`nil` if nothing relates the reference to the trainer) gives the `PowerConversion`; it and FTP are fixed at the start of a ride. `AppModel` converts the trainer's reading on the way in and the ERG target on the way out; the recorder, FIT files, ride summaries, virtual speed, `PowerEstimate` and `PowerComparison` use the trainer's watts, so nothing is corrected twice. Saved rides are converted to the present reference only for showing.
- `AppModel.record` feeds a `RideRecorder` (in `VeloCore`, one sample a second, a lap per step) after every tick and action. `RideStore` writes a FIT activity file and a JSON summary to `~/Library/Application Support/FreeVelo/Rides`, every 30 s of riding, on pause and at the end. Demo rides are saved too, marked `(demo)`.
- A ride selected in the sidebar (`Screen.viewedRide`) shows in `RideDetailView` in place of the workout screen, never during a ride, and the commands on the workout are off meanwhile. It is read back from its FIT file by `FITActivityDecoder`, which handles only files from `FITActivityEncoder`; totals per lap, time in zones and training load are in `RideAnalysis.swift`.
- `AppDelegate` asks about a ride in progress on quitting, offers to retry a ride that cannot be saved, and releases the trainer; the window's close button is disabled during a ride and while a ride is unsaved.
- Device warnings come from `DeviceConnection.message`. `TrainerController.problem` holds command failures until the trainer next accepts a command. The controller also follows the trainer's status: after a reset, lost control or a stop it requests control, starts and sends the mode again. Control lost to another app (status `0xFF`) and a refused or failed request are asked for again after 5 s, so as not to fight the other app (a Flux 2 has failed it with ATT error `0x80` for minutes on end after a **Disconnect**); and a reply that may answer a command given up on after 3 s is not trusted: that command is sent again.
- Tests and scratch harnesses that create an `AppModel` must pass temporary `WorkoutLibrary` and `RideStore` folders and a temporary `TrainerLog`.

## Trainer Diagnostics

A second Mac app in the same package, for finding out what a trainer does. Build it with `app/build-diagnostics.sh`, which makes `build/Trainer Diagnostics.app`; open it with `--args --simulated` to start on the simulated trainer.

- `Sources/DiagnosticsCore` is platform-independent and tested (`Tests/DiagnosticsCoreTests`). `DiagnosticSession` holds the connection and the traffic, `CheckRunner` runs the checks, `DiagnosticReport` writes the report. `Sources/TrainerDiagnostics` is the SwiftUI app and the CoreBluetooth link (`BluetoothCenter`, `BluetoothTrainer`).
- It does not use `TrainerController` or `TrainerConnection`: they retry, take control back and reconnect, which would hide the trainer's behavior. Do not add recovery to `DiagnosticSession` or a transport. `FTMSText`, `TrainerMode.command` and `TrainerLog` from `VeloCore` are shared.
- One command is in flight at a time, and `send` waits for its reply even if its task is cancelled. `CheckRunner` sets a flat road after every check that may have left a load (`mayHoldLoad`), however it ended. `disconnect` releases as FreeVelo does (flat road, 3 s), unless nothing was sent; quitting waits for it.
- `SimulatedTrainer` is a `TrainerTransport` like `BluetoothTrainer`. With its `virtual` clock, time passes only in `sleep`, so tests of minutes-long checks take no time; `Faults` makes it misbehave. Give a new check a test against a fault it should find.
- A maker's own services are listed but never read or written.

## FreeVelo for iPad

`app/iOS/FreeVeloPad.xcodeproj` is the iPad app: only `Main.swift`, which starts `FreeVeloPadApp` (`PadApp.swift` in `FreeVeloUI`, iOS only). Everything else is `FreeVeloUI`, shared with the Mac app; code that differs is behind `#if os(macOS)`.

- Build for the simulator: `xcodebuild -project app/iOS/FreeVeloPad.xcodeproj -scheme FreeVeloPad -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`. `xcodebuild -scheme FreeVeloUI -destination 'generic/platform=iOS Simulator' build` in `app/` builds only the library. Running on an iPad needs a signing team and a bundle identifier of your own (it is `com.example.FreeVeloPad`); the app icon is still empty.
- Mac only: `AppDelegate`, `AppCommands`, `CloseButtonState`, and on `GarminDrives` everything but its types (on the iPad there are no drives, so nothing is offered). Export and the Recorder import are `fileExporter` and `fileImporter` in `ContentView`, asked for through `AppModel.exportOffer` and `choosingRecorderRides`, where the Mac has save and open panels in `FileActions`. Settings is a sheet (`Screen.showingSettings`).
- Files are in the app's Documents folder, which the Files app shows (`UIFileSharingEnabled`): `Workouts/`, `Rides/` (with `Imported/`) and `Logs/trainer.log`, where the Mac has `~/Library/Application Support/FreeVelo/…` and `~/Library/Logs/FreeVelo/`. The library is read at launch and whenever the app returns to the foreground, so a workout copied in with the Files app shows then.
- Leaving and returning: `FreeVeloPadApp` follows `scenePhase`. `AppModel.enteredBackground` saves the ride, and while it is in the background each trainer reading (`TrainerConnection.onReading`) advances the ride by the time since the last tick (`catchUp`), because the 4 Hz loop is not run there (the `bluetooth-central` mode keeps readings coming while the trainer is connected; in demo mode the ride stands still in the background). `returnedToForeground` rereads the workouts and rides and retries unsaved rides, which replaces the Mac's quit questions; a failed save shows as the file operation alert. `prepareToTerminate` (on `willTerminateNotification`, which iPadOS does not always send) saves and starts disconnecting the trainer but cannot wait for the 3 s release as the Mac does. `CuePlayer` uses a `.playback` audio session mixed with other audio.
- Not done yet: Bluetooth state restoration, a warning when a ride is in the background without a trainer, layout and touch checks, the menu bar's shortcuts on the iPad, and testing on an iPad with a Flux 2: the simulator has no Bluetooth.

## Power Recorder (iPhone)

`app/iOS/PowerRecorder.xcodeproj` is a small iPhone app that records a Bluetooth power meter (Favero Assioma and the like, standard Cycling Power service `0x1818`) into a FIT activity file. It uses `VeloCore`'s `RideRecorder` and `FITActivityEncoder`, and `CyclingPowerMeasurement` and `CadenceCalculator` (cadence from crank revolutions) for the readings.

- Build for the simulator: `xcodebuild -project app/iOS/PowerRecorder.xcodeproj -scheme PowerRecorder -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`. Running on a phone needs a signing team and a bundle identifier of your own (it is `com.example.PowerRecorder`).
- Readings drive the recording as well as a timer, because the app records in the background (`bluetooth-central`) where timers are suspended. Rides are FIT files in the app's Documents folder, which the Files app shows, saved every 30 s.
- The recording has no speed or distance, so it is an indoor cycling activity of power and cadence only.

## Running the web prototype

```sh
python3 -m http.server 8000 --directory site   # from the project root
bun test tests/web                             # tests for ride.js, trainer.js, terrain.js and scenery.js
```

- The page is at `http://localhost:8000/`.
- Use HTTP, not `file://`: neither the scripts, the route, the landscape nor the textures load from `file://`.
- The landscape in `site/terrain/` is not in the repository; `tools/route/README.md` says how to build it. Its terrain test is skipped without it.
- Connecting a trainer needs Web Bluetooth (Chrome, on localhost or another secure context).
- Without hardware, turn on **Desk Sim** and use ↑/↓ to change wattage (20 W steps, 0–800).
- Three.js 0.170.0 is imported by full jsDelivr URL, so the 3D scene needs network access; the ride and the trainer work without it. There is no import map, so addons that import the bare specifier `three` will not resolve without adding one.

## Architecture

- `site/ride.js`: `Route` (the track in local metres, grade), the physics, `RideSession` (ready, riding, paused, finished; saved progress) and settings. No DOM, Bluetooth or clock of its own.
- `site/trainer.js`: FTMS packets, `TrainerController` (a port of the app's, simulation mode only) and `TrainerLink` (Web Bluetooth: connect, reconnect, release). No DOM; the clock can be replaced.
- `site/terrain.js`: `Landscape` (the tile quadtree), tile selection, `TileStore` (loading and letting go) and tile shapes. Nothing in it draws or fetches.
- `site/scenery.js` and `site/scenery-view.js`: the shapes of what stands along the road (pure, tested), and the Three.js drawing of them. `site/scenery/` is made by `tools/route/build_scenery.py`.
- `site/index.html` holds two module scripts. The first wires the buttons, HUD, profile, storage and Desk Sim to those two files and sets `window.freeVelo` (`ready`, `report` for the status bar, `credit` for the attribution). The second builds the Three.js scene, waits for that promise and draws the ride.

`tick()` (first script) is called every 100 ms, on every trainer reading and on every frame. It advances the ride by the real time passed (at most 2 s), then gives the trainer the grade. Calling it from readings keeps the ride moving in a hidden tab.

### Ride

- Speed always comes from the page's physics on the true grade; trainer difficulty scales only what the trainer is sent. The trainer's reported speed is skipped.
- The grade is flat unless the ride is `riding`.
- Losing the power source pauses with `autoPause()`, which pedaling resumes.
- Progress and settings are in `localStorage`. Desk Sim is a sandbox: nothing is saved while it is on, and turning it off restores the ride.

### Bluetooth

- Telemetry comes from FTMS Indoor Bike Data (`0x2AD2`), plus Cycling Power (`0x2A63`) if the trainer exposes it.
- Keep `TrainerController` in step with `app/Sources/VeloCore/FTMS.swift`: one Control Point command in flight, wait for the indication, ask again for lost control. Changes of grade under 0.2 % are not sent, except to reach flat. Crr (40 = 0.004) and Cw (51 = 0.51 kg/m) are hard-coded bytes, matching `CRR` and `CDA` in `ride.js` only by hand.
- `TrainerLink.disconnect` releases like the app: wait for the reply due, set a flat road, wait, stay connected 3 s. Closing the tab skips this.
- `parseIndoorBikeData` walks the optional fields in flag-bit order (bit 0 is inverted), so each present field must advance the offset.

### Scene

- Units are metres: +x east, -z north, y the altitude. East and north are UTM zone 32N from the route's start (`Route.origin`), the grid the landscape is built on.
- Road, walls and arches come from the `Route`; the ground comes from the built tiles. `bend_to_road` in `build_terrain.py` keeps the ground under the road at every level of detail: its flat strip widens with the tile's grid spacing. `tests/web/terrain.test.js` checks this on the built tiles.
- Road walls hang `WALL_DEPTH` down and rely on the ground being banked up to the road; on bridges they are `DECK_DEPTH`.
- Tunnels and galleries are built by the page from `route.sections`: a lining, a rock cover over the open cutting that the landscape has there, a floor, portals and lamps. The cover must reach out to the cutting's banks (`TUNNEL_BANK` in `build_terrain.py`) and no other road may come within `TUNNEL_CLEARANCE` of it. A gallery is open on the side `openSides` gives, the valley side.
- Barriers, hairpin signs, buildings, trees, bushes and rocks come from `site/scenery/`; kilometre signs from the route. Signs are skipped inside covered stretches. Vegetation is built per 200 m square when the rider is near and let go when far; buildings are merged per 400 m square. The scenery's heights are from the landscape's tiles, so the two are built in that order.
- The scenery is in scene coordinates (east of the start, altitude, south of the start), like the route.
- The ground is unlit (`MeshBasicMaterial`), as the images have their own light; so it takes no shadows. `onBeforeCompile` lifts the images' shadows and adds grain from the grass photo near the camera, because an image pixel is wider than the road.
- Sky and sun are in a separate `backdrop` scene, drawn first with a camera that only turns, so they stay put.
- The rider is a `Group` aimed with `lookAt`: local +z is forward, +x is the rider's left, and the origin is on the road. The camera is a child of it, turned by π.
- The sun light (with its small shadow box) follows the rider. It stands in the south-east, to match the images.
- The bike and arms (`cockpit` group) are built and then switched to a shadow-only material, so changing their materials or looks has no visible effect; only the shadow's shape changes.
- The module-level `v(x, y, z)` vector helper is for the cockpit; some blocks have a local `v` of their own.

## Assets

`site/routes/` holds the Bormio–Stelvio track, made by `tools/route/build_route.py` from OpenStreetMap and TINITALY data (see `tools/route/README.md`). Do not edit it by hand, and keep its attribution, which the page also shows.

The logos are `assets/logo.png` (readme), `site/logo.png` (the web page's brand and favicon) and `app/Support/AppIcon.icns`, which `build-app.sh` copies into the bundle. They are AI-generated and not covered by the Apache license (see `NOTICE`). Their original is not in the repository.

The landscape's images are CC BY-NC-SA 4.0 and must stay out of the repository; keep the credits that the manifest carries to the page.

Textures in `site/textures/` are CC0: asphalt from Poly Haven ("Asphalt 02" by Rob Tuytel), grass from ambientCG ("Grass 004"). Keep the source comments next to the loading code.
