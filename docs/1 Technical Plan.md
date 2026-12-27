# Technical plan

## What is being built

A native iPhone app, working name **Cairn**, for walking in Northern Ireland's mountains. It holds a checked database of the hills, draws its own offline map, and guides you with live GPS and compass.

## The choice that shapes everything

Public map tile servers forbid bulk or offline use, and Apple's maps do not work offline inside other apps. So Cairn carries its own map: OpenStreetMap paths and official OSNI heights, packed into 60 MB of files, drawn on the phone as you pan. Each drawn square is saved, so it is only drawn once. "Download everything" draws them all ahead of time.

What that gives you:

- The whole of Northern Ireland works with no signal and no download step.
- Contours, shading and measurements all come from the same height data, so they agree.
- No map fees, accounts or keys.

What it costs: the app is about 60 MB before photos, and map updates need a new build.

## Technology

| Job | Used | Why |
| --- | --- | --- |
| Screens | SwiftUI, iOS 18 or later | Native controls and accessibility |
| Map gestures and blue dot | MapKit, with our own tile overlay | Smooth and familiar, satellite included |
| Position and compass | Core Location | True and magnetic heading, background recording |
| Phone tilt | Core Motion | Warns when the compass cannot be trusted |
| Saved things | SwiftData | On the phone only |
| Charts | Swift Charts | Height profiles |
| Drawing tiles | Core Graphics | Text, dashes and shading |
| All calculations | CairnCore, plain Swift | Testable without a phone or a Mac |

No third-party libraries.

## Accuracy

| Measurement | Method | Checked against |
| --- | --- | --- |
| Distance, bearing | Vincenty on the WGS84 ellipsoid | Published test values |
| Grid reference | Transverse Mercator with a Helmert shift | 1,664 Irish hills: average 0.36 m, worst 1.31 m |
| Ground height | OSNI terrain, 10 m or 50 m apart | Donard 848.2 m against 850 m |
| Total climb | Ground height along the line, ignoring wobbles under 3 m | Synthetic climbs |
| Walking time | Naismith's rule | Worked example |

GPS height is shown but labelled less reliable. Ground height is used for climb.

## Testing

1. **Core tests** run on any computer: `swift test --package-path Core`.
2. **Map preview** draws real tiles to a web page, so the map can be looked at without a phone.
3. **Type check**: the app code was checked on Windows against stand-in Apple modules. This finds mistakes in our code. It does not prove Apple's own calls are right, so the first Xcode build may still show errors.
4. **On the phone**: compass, GPS, battery and background recording can only be tested outdoors on a real iPhone. The list is in [[5 Roadmap]].

## Main risks

| Risk | What is done about it |
| --- | --- |
| A wrong route leads someone into danger | Straight lines are dashed and named as such. Every route shows its source and that it has not been walked |
| Compass disturbed by metal or magnets | Accuracy is watched and a warning shown |
| Weak or old GPS | Position is marked unusable, and off-route warnings hold back |
| App closes mid-hike | Track saved every 20 seconds and offered again on opening |
| Flat battery | Warning at 20%, sensors rest when not needed |
| Path data out of date | Date checked is shown. The tools rebuild the data |
