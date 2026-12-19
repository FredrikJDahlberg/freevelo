# FreeVelo

<img src="assets/logo.png" alt="FreeVelo logo" width="400">

Software for riding a smart trainer, written for and tested with the Tacx Flux 2 (firmware 3.3.45). Other trainers
that support the standard Bluetooth Fitness Machine service may work, but have not been tried. It consists of two
independent programs, and a tool to examine a trainer:

| Program | What it is | Folder |
|---|---|---|
| Workout app | A Mac app for structured workouts | `app/` |
| 3D ride | A browser prototype of a virtual ride up the Stelvio | `site/` |
| [Trainer Diagnostics](#trainer-diagnostics) | A Mac app that checks what a trainer offers and how it behaves | `app/` |

The workout app has been ridden on a Flux 2 in ERG and resistance modes. The Stelvio ride has connected to it and sent
road simulation; a full ride has not been checked. [ISSUES.md](ISSUES.md) lists what is unverified, known defects,
limitations and missing features.

## Workout app

<img src="assets/ramp-test.png" alt="The workout app during a ramp test in demo mode, showing power, the time left in the step, the workout graph and the list of steps" width="800">

- Four built-in workouts and a free ride, import of FIT workout files, and a workout editor with undo. Both lists of workouts can be dragged into the rider's own order.
- A ramp test that estimates your FTP.
- A workout graph that, during a ride with many short steps, widens them and scrolls along.
- A power check for comparing the trainer with a power meter, following
  [the test plan](TESTPLAN.md).
- Send a workout to a Garmin Edge connected by USB.
- An FTP estimate from your recent rides, including those on a Garmin Edge.
- VoiceOver descriptions of the ride, the workout graph and the editor.
- ERG mode, where the trainer holds the target power, or resistance mode, where you reach it
  with your gears.
  In ERG mode a step starts light and rises to its target over 5 s once you pedal at 40 rpm.
- FTP and seven power zones.
- A countdown before each step, with beeps that can be turned off.
- Auto-pause when you stop pedaling.
- Heart rate from a Bluetooth strap.
- Rides saved as FIT activity files, ready to export. Select one in the sidebar for its totals and laps.

### Build and run

Needs macOS 14 or later and a Swift 6 toolchain.

```sh
cd app
./build-app.sh && open build/FreeVelo.app
```

Run the app bundle rather than `swift run`, because macOS grants Bluetooth access only to an
app that describes why it needs it.

### Ride

1. Connect your trainer from the toolbar, and a heart rate strap if you have one. The app
   reconnects to them at the next launch. To try the app without a trainer, turn on **Demo**.
2. Choose a workout in the sidebar. To check a trainer, import the test workouts in
   `app/Samples` and start with **Trainer Check**. **Connection Check** goes through
   reconnecting, auto-pause and the other connection checks, with a note on each step saying
   what to do.
3. Press **Start**.

To ride without a workout, choose **Free Ride**. It lasts until you press **End**. In ERG mode,
set the power the trainer holds in steps of 10 W; in resistance mode, set the resistance.

To find your FTP, ride **Ramp Test**: the target rises by 20 W every minute. When you can no
longer hold it, stop pedaling, and the test ends after 5 s. In the warm up, the first minute of the
ramp and the cool down, stopping only pauses it. The app shows 75 % of your best minute as the
estimate, which you can enter in Settings.

Under **FTP Estimate from Your Rides**, Settings also estimates FTP from the best efforts of
the last 90 days, by fitting a critical power curve. To include rides from a Garmin Edge,
connect it with a USB cable and press **Import Rides from …**; nothing on the device is
changed. Cycling rides on it under 10 km are left out, as are demo rides and FreeVelo rides
under 20 minutes. Unless your efforts were all-out, the estimate is too low, so it is only a
floor: the app offers to raise your FTP to it, never to lower it, and warns when your long
rides point higher.

**Power Meter Comparison**, which unfolds below the reference power meter in Settings, shows
how much each meter has read above or below the trainer, from rides recorded both in FreeVelo
and on the Edge. There each meter can be given a correction in percent that brings its
readings to those of the reference meter, which you choose above it and which is the trainer
to begin with. A measured meter gets the matching correction until you enter another.

FTP, targets, zones and the power on screen are in the reference meter's watts. FreeVelo
remembers which meter you entered FTP for, and only shows it differently when you change the
reference: with pedals that read 5.5 % above the trainer, an FTP of 215 W entered for them is
204 W with the trainer as reference. This needs the two to have been measured against each
other, or related by a correction you entered; otherwise the number is used unchanged. Ride
files keep the trainer's readings, and saved rides are shown in the present reference's watts.

A trainer measures after the drivetrain, so it reads systematically lower than pedal or crank
power meters. With the trainer as the reference, an FTP taken from them may be a little high
for ERG.

Measured on one Tacx Flux 2, with power meter pedals recording the same rides
([details](ISSUES.md)):

| Ride | Pedals above trainer |
|---|---|
| Trainer Check, four ERG steps | 3.5 % |
| Power Check, whole ride | 6 % (2–9 % by step) |
| Ramp Test, 100–280 W, first day | 3.0 % |
| Ramp Test, 100–280 W, second day | 3.2 % |

Single ramp steps differed by up to 11 %. Other trainers, meters and drivetrains will differ.

To put a workout on a Garmin Edge, connect it with a USB cable, select the workout and choose
**File → Send to …** with the device's name, or right-click the workout. Eject the device
before unplugging it.

Every command is also in the menu bar.

| Key | Action |
|---|---|
| Space | Start, pause or resume |
| ← → | Previous or next step |
| ↑ ↓ | Intensity; in resistance mode the resistance; on a free ride in ERG the power; in a demo, also the power on a step without a target |
| ⌘N | New workout |
| ⇧⌘I | Import FIT files |
| ⌘E | Edit the selected workout |
| ⌘D | Duplicate and edit it |
| ⌘Z and ⇧⌘Z | Undo and redo |
| Return or ⌘S | Save in the workout editor |

Settings (⌘,) holds your FTP, power zones, weight, auto-pause and countdown sounds.

Your workouts and rides are stored in `~/Library/Application Support/FreeVelo`. What passes
between the app and the trainer is logged in `~/Library/Logs/FreeVelo/trainer.log`.

### Test

```sh
cd app
swift test
```

The tests cover the platform-independent logic in `Sources/VeloCore` and `Sources/DiagnosticsCore`.

## Trainer Diagnostics

A separate Mac app that examines an FTMS trainer. It shows what the trainer offers, its live
readings and every message that passes, and sends single commands by hand. Unlike FreeVelo it never
retries or takes control by itself, so you see what the trainer does.

```sh
cd app
./build-diagnostics.sh && open "build/Trainer Diagnostics.app"
```

Quit FreeVelo and other apps that use the trainer first. **Use Simulated Trainer** tries the app
without one.

| Check | What it finds out | Pedal? |
|---|---|---|
| Services | Whether the trainer offers what the Bluetooth fitness machine standard asks for | No |
| Control | Whether it gives control and accepts each kind of command, and how fast it replies | No |
| Connection | Gaps in the data, weak signal and lost connections, over 1 to 60 min | Either |
| ERG Response | How fast and how closely it follows three power targets, by its own readings | Yes |
| Reconnection | Whether it still gives control after disconnecting and connecting again | No |

All but **ERG Response** have been run on a Flux 2. Needs macOS 14 or later and a Swift 6 toolchain,
like the workout app.

A check that sets a load takes it off at the end, when stopped, and if you stop pedaling. In
**Reconnection**, staying connected for less than 3 s after the release can leave a Flux 2 refusing
control until its power is unplugged.

**Save Report…** writes the findings as Markdown. The log, with every data packet, is
`~/Library/Logs/FreeVelo Diagnostics/diagnostics.log`.

## 3D ride

A single web page for riding the climb from Bormio to Passo dello Stelvio, 21 km and 1555 m
up, with the road's gradient simulated on the trainer. The road and the mountains are the real
ones, with satellite images 10 m to the pixel: good for the distance, blurred close by. Along
the road stand its 38 numbered hairpins, kilometre signs, tunnels and galleries, guardrails and
stone walls, and the buildings, woods and rocks that the map records. It needs network access
to load Three.js, and Web Bluetooth (Chrome) to connect a trainer.

### Running it

The page has no build step or package manager. You need Python 3 to serve it, and Chrome to
connect a trainer.

1. Build the landscape once. It is not in the repository, because its satellite images
   ([EOxCloudless](https://cloudless.eox.at), CC BY-NC-SA 4.0) may not be passed on; without it the
   road hangs in an empty sky. The route and the scenery are already in the repository. The
   scripts need only Python 3 and its standard library, and the build downloads about 450 MB
   and takes a few minutes. From the project root, with the data in a folder outside the
   repository (called `data` here):

   ```sh
   mkdir -p data
   for tile in w51560 w51060 w51555 w51055; do
     curl -f -o "data/$tile.zip" "https://tinitaly.pi.ingv.it/data_1.1/${tile}_s10/${tile}_s10.zip"
     unzip -j -d data "data/$tile.zip" "${tile}_s10/${tile}_s10.tif"
   done
   n=Copernicus_DSM_COG_10_N46_00_E010_00_DEM
   curl -f -o "data/$n.tif" "https://copernicus-dem-30m.s3.amazonaws.com/$n/$n.tif"

   python3 tools/route/build_terrain.py --route site/routes/bormio-stelvio.json \
     --dem data/w515{55,60}_s10.tif data/w510{55,60}_s10.tif \
     --abroad "data/$n.tif" --out site/terrain
   ```

   The last command fetches 64 images from EOX. [tools/route](tools/route/README.md) describes
   the data, the other scripts and the licences.
2. From the project root, serve the `site` folder over HTTP. Opening `index.html` from disk
   does not work, because the scripts, route, landscape and textures do not load from `file://`.

   ```sh
   python3 -m http.server 8000 --directory site
   ```

3. Open <http://localhost:8000/> in Chrome and set your weight.
4. Click **Connect Tacx Flux 2** and press **Start**. Without a trainer, turn on **Desk Sim** and
   set the power with ↑ and ↓ (20 W steps, 0–800 W).

| Control | What it does |
|---|---|
| Space | Start, pause or resume |
| Trainer Difficulty | How much of the grade the trainer reproduces. Lower it if you run out of gears; speed still follows the real grade. |
| Start Over | Back to Bormio |
| Disconnect | Releases the trainer to a flat road, which takes a few seconds. Use it before closing the page. |

Your place on the climb is saved in the browser, so you can close the page and go on later.
Desk Sim saves nothing. The page does not record rides; record on a bike computer if you want
a file.

The satellite images are for personal, non-commercial use.

The page's logic is tested with [Bun](https://bun.sh): `bun test tests/web`.

## Textures

The textures in `site/textures/` are CC0: asphalt from Poly Haven ("Asphalt 02" by Rob
Tuytel) and grass from ambientCG ("Grass 004").

## License

Copyright 2026 Fredrik Dahlberg

Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with
the License. You may obtain a copy of the License at

https://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on
an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the
specific language governing permissions and limitations under the License.

[NOTICE](NOTICE) records the copyright and the third-party material, and §4(d) of the License obliges anyone
redistributing FreeVelo to carry it forward. The License does not cover:

- The route and scenery data in `site/routes/` and `site/scenery/`: © OpenStreetMap contributors,
  [ODbL 1.0](https://www.openstreetmap.org/copyright), with elevation from TINITALY
  ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). See `tools/route/README.md`.
- The textures in `site/textures/` (CC0, above).
- The logos in `assets/` and `site/`, and the app icon, which are AI-generated.

FreeVelo is not affiliated with Tacx, Garmin or Favero, whose names are used only to say which devices it works
with.
