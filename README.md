# Cairn

An offline mountain atlas, map and navigator for Northern Ireland. For iPhone, iOS 18 or later.

## Run it

You need a Mac with Xcode 16 or later.

1. Clone this repository in Xcode and open `Cairn.xcodeproj`.
2. Select the **Cairn** target, then **Signing & Capabilities**. Choose your team. Do the same for the **CairnWidget** target. If you are not k88g, change both bundle identifiers, keeping `.widget` on the end of the second.
3. Choose your iPhone and press Run.

The simulator can show every screen, but it has no compass and its position is made up by Xcode.

If the app says **Map data missing**, check that `MapData` is listed under Build Phases, Copy Bundle Resources.

## Test the calculations

```
swift test --package-path Core
```

## Folders

- `App`: screens, sensors and storage
- `Widget`: the Lock Screen card shown while recording
- `Core`: calculations and their tests
- `MapData`: the map, terrain, hills, routes and photos
- `tools`: Python scripts that rebuild the data
- `docs`: the plans

## Safety

This is a personal project that has not been tested on a mountain. Carry a paper map and a compass. In an emergency call 999 or 112, ask for the Police, then Mountain Rescue.

## Credits

The Database of British and Irish Hills v18.6 (CC BY 4.0). Map data from OpenStreetMap contributors (ODbL). Contains public sector information licensed under the Open Government Licence v3.0. Weather by Open-Meteo.com. Each photo's author and licence is shown in the app.
