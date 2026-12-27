# UI and UX plan

## Direction

A field instrument, not a travel brochure. The map gets the space, the number you need is the biggest thing on the panel, and everything reads in sunlight with cold hands.

## From the design notes

| Note | How it is used |
| --- | --- |
| Forest preset | All colours, light and dark. The notes recommend it for outdoor apps |
| Fewer alignment lines | Lists use a left text line and a right value line |
| No cards inside cards | Detail pages are split by space and headings |
| One main action per screen | One filled button. Everything else is quiet |
| Spacing steps | 4, 8, 12, 16, 24, 32 only |
| Motion | Opens in 200 ms, closes in 120 ms |
| Solid controls | See-through glass is hard to read over a map |
| Colour never alone | Every status has words and a symbol |

One colour is added: orange, only for the line you are following and the way to your destination. The notes have nothing on hiking or iOS, so the type is Apple's own San Francisco, which scales with the user's text size.

To try another preset, change the colours at the top of `App/Theme.swift`.

## Five tabs

1. **Explore**: warnings, ranges, routes, search in English or Irish.
2. **Map**: everything live.
3. **Routes**: yours first, then mapped ones. Filter, import, plan, compare.
4. **Activities**: start, pause, finish, look back.
5. **Saved**: hills, routes, offline maps, settings.

## Map screen

- Top left: grid reference and height of the middle of the map.
- Top right: layers, my position, measure.
- Bottom: one panel at a time, most urgent first: measuring, planning, a tapped summit, navigation, then a chosen route.
- Tap a summit for its card. Hold anywhere to start a plan there.
- The position button cycles: follow north-up, then turn with me.

## Navigation panel

Closed, it shows status, a small compass and four numbers. Open, it shows the full compass, a turn instruction, all figures and sensor health. Emergency is always one tap away.

| Status | Words |
| --- | --- |
| Good | On route |
| Unsure | Checking, 40 m from the route |
| Wrong | Off route by 120 m |
| Not a route | Straight line, not a route |

## Hill page

Photo, names, main action, height and position, weather, ground, routes, parking, nearby hills, and where the height came from.

## Words

Plain and short. The app says what it does not know: "Charge not known", "No checked photo yet", "They have not been walked to check them".

## Accessibility

Text scales with the system. Map buttons are 48 pt and main buttons 52 pt. Compass, chart and markers are described for VoiceOver.

## To review on a real phone

Sunlight reading, one-handed reach, gloves, largest text sizes, and whether five map controls feel like too many.

## Changed after the first try

- Explore opens on a map. Tapping a mountain, a range name or the ground lights up the whole range. The list is still there, behind a button.
- Dark is the default look. Light and Automatic are in Settings.
- Zoomed right out, only range names, cities and the highest summits show.
