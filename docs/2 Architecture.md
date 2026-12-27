# Architecture

## Two parts

**CairnCore** (`Core/`) is plain Swift with no Apple screens in it. It holds every calculation that could mislead someone if wrong, and all of it can be tested on any computer.

**The app** (`App/`) is a thin layer: sensors, storage and screens.

```
sources  ->  tools/ (Python)  ->  MapData/  ->  CairnCore  ->  App
```

## CairnCore

| File | Job |
| --- | --- |
| Geo, IrishGrid | Distance, bearing, grid references |
| Terrain | Height at any point, from the finest grid that covers it |
| VectorMap | Reads the packed map |
| Contours, MapScene | Works out what to draw on each tile |
| RouteLine | Length, position along a line, climb, time, effort |
| Navigation | GPS quality, route following, off-route, bearings, compass health |
| PathPlanner | Joins places along mapped paths |
| HikeRecorder | Track, pauses, distance, climb |
| GPX | Reads and writes tracks |
| Atlas | Hills, routes, parking, landmarks |
| Weather | Forecasts and Met Office warnings |

## App

| Folder | Job |
| --- | --- |
| Services | Library (data), Locator (sensors), HikeSession (walk in progress), WeatherDesk, Prefs, Saved |
| Map | Map view, tile painter, tile store, map screen, layers, measuring |
| Explore | Range map, ranges, hills, photos, forecasts |
| Nav | Compass dial, navigation panel |
| Routes | List, detail, planner, comparison |
| Activity | Recording and past hikes |
| Saved | Favourites, offline, settings, emergency |

`Desk` is the one shared object that lets any screen send something to the map.

## Rules the code keeps

- No place, height or route is written in a screen. All of it comes from data files.
- Every hill has a fixed id, so saved favourites survive a data update.
- `Locator` only passes on what the sensors report. There is no pretend position anywhere.
- A **bearing** and a **route** are different types. A bearing can never be drawn or described as a route.
- The working hike file is deleted only after the finished hike is saved.

## File formats

**.nit** terrain: `NIT1`, then columns, rows, origin east, origin north and cell size as 32-bit integers, then 16-bit heights in decimetres, south to north. -32768 means no data.

**.niv** map: `NIV1`, zoom, cell count, start of names, then an index of cells. Points are stored as small steps from the last one. Both files are read straight from disk, so memory stays low.

## Where it can grow

- **Other regions**: the tools take a boundary. The grid reference code is Irish only, so Great Britain needs its own.
- **Widgets and Live Activity**: need a second target and an app group. HikeSession already holds everything they would show.
- **Apple Watch**: CairnCore can be reused as it is.

## Lock Screen card

While a hike is recorded, `HikeSession` sends a `HikeGlance` to the `Widget` target through a Live Activity, at most once a second. It points to the place chosen with Bearing, else the next summit on the route, else the nearest hill. The arrow needs a good position and a compass reading under 10 seconds old. Without the compass it becomes a small dial with north at the top. After 45 seconds without news the card says it is not updating.
