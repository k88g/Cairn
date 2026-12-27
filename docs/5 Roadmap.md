# Roadmap

Built means the code exists and was type-checked. The first version runs in the iPhone simulator. It also opens on a real iPhone, but no phase is finished until its phone checks pass.

| Phase | Contains | State |
| --- | --- | --- |
| 1 Foundation | Project, data, offline map, tabs | Built |
| 2 Hills | Ranges, profiles, search, photos | Built, photos for 6 of 199 hills |
| 3 Map and measuring | Layers, contours, distance, grid references | Built |
| 4 GPS and compass | Position, bearings, sensor warnings | Built, needs a phone |
| 5 Routes | Follow, plan, import, export, compare, off-route | Built, needs a phone |
| 6 Recording and safety | Tracking, history, battery, weather, emergency | Built, needs a phone |
| 7 Polish | Lock Screen card, field testing, tuning | Card built, needs a phone |

## First run on the Mac

1. Open `Cairn.xcodeproj` and fix any build errors.
2. Run on a simulator: every tab opens, the map draws, search finds Donard.
3. Run on an iPhone.

## Checks at home

- [ ] Grid reference matches a paper map at a known spot
- [ ] Compass agrees with a hand compass within 5 degrees, away from metal
- [ ] A magnet near the phone brings up the warning
- [ ] Download everything finishes, and the map opens at once afterwards
- [ ] Airplane mode: map, routes, hills and saved forecast all work
- [ ] GPX exported from Cairn opens in another app, and the other way round

## Checks on a short, safe walk

- [ ] The Lock Screen card keeps updating, and its arrow turns with the phone while locked
- [ ] Recording carries on with the screen locked
- [ ] Distance is within 3% of another tracker
- [ ] Climb is close to a known figure
- [ ] Leaving the route on purpose gives a warning, and returning clears it
- [ ] Force-quit mid-walk, reopen, and the track is still there
- [ ] Battery used in two hours

Do these on ground you already know. Do not rely on Cairn on a mountain until they pass.

## After that

1. 10 m terrain for the Sperrins, Antrim and Belfast Hills
2. Photos for the hills that still lack one
3. A Home Screen widget with the last hike
4. Check the 222 extra tops
5. Access and local hazard notes, if a trustworthy source agrees to share
6. Apple Watch
