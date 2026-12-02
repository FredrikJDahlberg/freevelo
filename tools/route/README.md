# Route, landscape and scenery builders

Three scripts make the data the 3D ride uses. All need only Python 3 and its standard library.

| Script | Makes | In the repository |
|---|---|---|
| `build_route.py` | The track of the climb, `site/routes/bormio-stelvio.json` and `.gpx` | Yes |
| `build_terrain.py` | The landscape round it, `site/terrain/` (about 14 MB) | No: build it once |
| `build_scenery.py` | Trees, rocks, buildings, barriers and hairpin numbers, `site/scenery/` (about 1 MB) | Yes; it needs the landscape to build |

Do not edit their output by hand.

## Input data

Download into a folder outside the repository, called `data` here:

```sh
mkdir -p data
curl -f --retry 5 -o data/roads.json \
  --data-urlencode "data@tools/route/roads.overpassql" \
  https://overpass-api.de/api/interpreter
for tile in w51560 w51060 w51555 w51055; do
  curl -f -o "data/$tile.zip" "https://tinitaly.pi.ingv.it/data_1.1/${tile}_s10/${tile}_s10.zip"
  unzip -j -d data "data/$tile.zip" "${tile}_s10/${tile}_s10.tif"
done
n=Copernicus_DSM_COG_10_N46_00_E010_00_DEM
curl -f -o "data/$n.tif" "https://copernicus-dem-30m.s3.amazonaws.com/$n/$n.tif"
```

The data comes to about 450 MB unpacked. The route needs only `roads.json` and the tiles
`w51560` and `w51060`.

For the scenery, the same with `tools/route/scenery.overpassql`, into `data/scenery.json`:

```sh
curl -f --retry 5 -o data/scenery.json \
  --data-urlencode "data@tools/route/scenery.overpassql" \
  https://overpass-api.de/api/interpreter
```

The public Overpass server is often full and answers 502 or 504; try again later, or try
another server such as `https://overpass.kumi.systems/api/interpreter`.

## Build the route

From the project root:

```sh
python3 tools/route/build_route.py --osm data/roads.json \
  --dem data/w51560_s10.tif data/w51060_s10.tif --out site/routes/bormio-stelvio
```

It prints the length, climb, grades, tunnels and a table by kilometre.

## Build the landscape

```sh
python3 tools/route/build_terrain.py --route site/routes/bormio-stelvio.json \
  --dem data/w515{55,60}_s10.tif data/w510{55,60}_s10.tif \
  --abroad data/Copernicus_DSM_COG_10_N46_00_E010_00_DEM.tif --out site/terrain
```

It takes about two minutes, and fetches 64 images from EOX. Images already in the folder are
kept, so delete `site/terrain/img` after changing the image source.

- A square of 32 km, in 64 root tiles of 4 km. Near the road a tile is divided into quarters,
  down to 125 m with a height every 2 m; far from it the heights are 62 m apart.
- Each root tile has one image of 512 pixels, shared by the tiles inside it.
- Heights come from TINITALY, and from Copernicus GLO-30 where that has none: outside Italy.
  The two differ by a median of 0.35 m where both exist, but by up to 17 m at one place in ten,
  as Copernicus includes trees and buildings and is coarser.
- The ground is bent to meet the road: cut and banked at 45° beside it, and kept under every
  stretch of it in every tile. Under bridges it is not filled in. At tunnels it is cut open.

## Build the scenery

After the route and the landscape:

```sh
python3 tools/route/build_scenery.py --osm data/scenery.json \
  --route site/routes/bormio-stelvio.json --terrain site/terrain --out site/scenery
```

It takes under a minute and prints what it placed, among it the 38 numbered hairpins. It
puts heights on things from the landscape's own tiles, so build the scenery again after the
landscape.

| What | Where it comes from |
|---|---|
| Trees and bushes | OpenStreetMap's forests, woods and scrub: one to every 7 m round the road, 12 m farther out, none beyond 500 m |
| Rocks | Its scree and bare rock within 90 m of the road |
| Buildings | Its 1,500 buildings within 700 m, except any within 4.5 m of the road. Heights from the map, or guessed from the footprint; the roofs are all hipped |
| Hairpin numbers | Its nodes "Tornante 1" to "Tornante 38" |
| Barriers | Not mapped: put where the ground beside the road falls away (2 m or more), as a steel rail, or as a stone wall if it falls 6 m or more |
| Tunnels, galleries, bridges, kilometre signs | Made by the page from the route |

Trees stand only where the map has a wood, which on this side of the pass is patchy. The
page's trees are placed by the script, not by chance, so they are the same every time.

## Method of the route

1. The shortest way along OpenStreetMap's SS38 from a junction in Bormio to the pass.
2. A point every 5 m, with its height read from the 10 m terrain model.
3. Tunnels, galleries and bridges, and 20 m beyond each end, ignore the terrain, which there
   shows the mountain above or the ravine below.
4. A smoother fits a road profile to the other heights. It penalises changes of grade and
   gives less weight to heights far from the fit.

## Checked on 2026-12-01

| | This track | Published |
|---|---|---|
| Length | 21.15 km; 20.80 km from where it reaches 1225 m | 20.8–22 km |
| Start | 1210 m | 1225–1234 m |
| Summit | 2765 m | 2758 m |
| Climb | 1555 m | 1483–1554 m |
| Average grade | 7.35 % | 7.0–7.3 % |
| Steepest | 13.5 % over 10 m, 10.6 % over 1 km | 9.3–14.7 %, distance not given |

The published figures are from [cols-cyclisme](https://www.cols-cyclisme.com/massif-de-l-ortles/italie/passo-dello-stelvio-depuis-bormio-c361.htm),
[MyCols](https://mycols.app/it/salita/passo-dello-stelvio-bormio),
[Bormio tourism](https://www.bormio.eu/en/itinerari/bici-da-corsa/stelvio-epic-rides-passo-dello-stelvio)
and [Rouvy](https://rouvy.com/en/all-rouvy-routes/94271). None gives a table by kilometre, so
the profile along the way has not been compared.

## Limits

- Grades over short distances come mostly from the smoother, not from a survey. Changing its
  length from 500 m to 300 m moves the average grade of a kilometre by at most 0.35 points,
  but the extremes over 10 m to -5 % and 17 %.
- Hairpins are rounded off in height: each is as steep as the road around it.
- TINITALY covers Italy only. The road stays inside it; the landscape beyond uses Copernicus.

## Licenses

The track is derived from OpenStreetMap and TINITALY, and the files carry their attribution:

- Road: © OpenStreetMap contributors,
  [ODbL 1.0](https://www.openstreetmap.org/copyright). A published database derived from it
  must be shared under the same licence.
- Elevation: Tarquini S., Isola I., Favalli M., Battistini A., Dotta G. (2023), TINITALY, a
  digital elevation model of Italy with a 10 meters cell size (Version 1.1), INGV,
  [doi:10.13127/tinitaly/1.1](https://doi.org/10.13127/tinitaly/1.1),
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The landscape also uses the following. The page shows all the credits.

- Images: [EOxCloudless](https://cloudless.eox.at) 2024 by EOX IT Services GmbH (contains
  modified Copernicus Sentinel data 2024),
  [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). Free for personal,
  non-commercial use; EOX [restricts passing the images on](https://cloudless.eox.at/documentation/license),
  which is why `site/terrain/` is not in the repository. 10 m per pixel.
- Terrain outside Italy: produced using Copernicus WorldDEM-30 © DLR e.V. 2010-2014 and
  © Airbus Defence and Space GmbH 2014-2018 provided under COPERNICUS by the European Union and
  ESA; all rights reserved ([Copernicus DEM](https://registry.opendata.aws/copernicus-dem/)).

### Sharper images

Looked into on 2026-12-01, and not used:

| Source | Resolution | Why not |
|---|---|---|
| [AGEA national orthophotos](https://www.rivistageomedia.it/geodata/geoportale-agea-ora-le-ortofoto-sono-davvero-open-il-prossimo-passo-e-renderle-interoperabili) | 20 cm | Reported CC BY 4.0, from a magazine; the official terms were not read. Download is by hand, with a captcha and a link by email. |
| Lombardy's 2021 orthophoto service | Not stated | Its metadata says "copyright" and names no open license. |
| swisstopo | 5 m on the Italian side | Old satellite images there. |
| South Tyrol | — | No coverage of the climb was seen. |

