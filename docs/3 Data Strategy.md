# Data strategy

## Sources

| Data | Source | Licence |
| --- | --- | --- |
| Hill names, positions, heights, prominence | [Database of British and Irish Hills](https://www.hill-bagging.co.uk/dobih) v18.6 | CC BY 4.0 |
| Paths, routes, parking, water, Irish names | [OpenStreetMap](https://www.openstreetmap.org/copyright) | ODbL |
| Terrain, 10 m and 50 m | [OSNI Open Data](https://www.opendatani.gov.uk) | Open Government Licence v3 |
| Forecasts | [Open-Meteo](https://open-meteo.com) | CC BY 4.0, non-commercial use free |
| Warnings | [Met Office](https://www.metoffice.gov.uk) | Crown copyright |
| Photos | [Wikimedia Commons](https://commons.wikimedia.org) | Per photo, shown under each one |

## What is in the app

199 hills, 222 further named tops, 141 Irish names, 1,698 car parks, 749 landmarks and 301 routes, 208 of them unbroken enough to follow.

## How a hill is checked

1. The hill database gives the name, position and height.
2. OpenStreetMap is matched by name and distance.
3. The terrain is measured at the summit.
4. Differences are kept, not hidden. The hill page lists every source's height.

Each hill then gets a confidence:

- **High** (87): measured on site, and terrain agrees.
- **Medium** (107): terrain agrees, no on-site measurement on record.
- **Low** (5, plus all 222 extra tops): one source, or sources clash.

25 hills have height disagreements on record. Example: Slieve Binnian North Tor is 682 m in the hill database and 670 m in OpenStreetMap.

## How a route is checked

OpenStreetMap routes are joined up and searched for gaps. One with gaps can be viewed but not followed. Length and climb are measured from the line and terrain, never copied. **None has been walked to check it**, and the app says so.

## Photos

A photo is used only when it carries an open licence, its title names the hill, its location fits, and it has been looked at. Otherwise the app draws a map of the summit and says there is no photo. No AI images.

Six hills have a photo in the app: Donard, Commedagh, Binnian, Bearnagh, Lamagan and Meelbeg. From 509 candidates, 112 were approved by eye and listed in `tools/photos.json`. The download was stopped after six. `tools/build_photos.py` fetches the rest and keeps what is already there.

## What is missing

| Gap | Effect | How to fill it |
| --- | --- | --- |
| 10 m terrain outside the Mournes and Slieve Gullion | Heights 50 m apart in the Sperrins, Antrim and Belfast Hills. Small crags vanish | Download those OSNI sheets, 90 to 190 MB each, and run `tools/build_terrain.py` |
| Terrain south of the border | No contours or climb there | Needs an open Irish height source with a suitable licence |
| Private land and access | The app cannot say where you may walk | No open source found. Ask Mourne Heritage Trust, councils and landowners |
| Danger spots | Only steepness and mapped cliffs are known | Local knowledge, mountain rescue advice |
| 222 single-source tops | Name or position may be wrong | Check each against OSNI paper maps |
| Hills without an Irish name | Shown without one | [Logainm](https://www.logainm.ie) and PlaceNames NI, once reuse terms are checked |
| Photos for 193 hills and all 222 extra tops | A summit map is shown | Run `tools/build_photos.py` for 106 already approved. For the other 87, take your own, or search Geograph by hand and add the file to `tools/photos.json` |
| Routes with gaps | 93 cannot be followed | Fix them in OpenStreetMap, or record them on foot |

## Updating

Run `tools/fetch_osm.py`, `build_atlas.py`, then `build_map.py`. Ids stay the same, so saved items keep working. Run the core tests afterwards: they check known hills and heights.

## Range areas

The highlighted area of each range is drawn by `tools/build_areas.py` around the mountains listed in it, trimmed to the coast and border. These ranges have no official outline, and the app says so. A test checks that all 421 mountains stand in their own area and no other.
