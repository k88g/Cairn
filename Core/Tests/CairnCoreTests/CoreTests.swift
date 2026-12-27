import XCTest
@testable import CairnCore

/// Real app data, shared by every test. Tests run against what ships, not stand-ins.
enum Shipped {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("MapData")
    static func url(_ n: String) -> URL { dir.appendingPathComponent(n) }
    static let terrain = TerrainModel([try! TerrainGrid(url: url("ni50.nit")), try! TerrainGrid(url: url("mourne10.nit"))])
    static let map = try! VectorMap(url: url("map12.niv"))
    static let atlas = try! Atlas(atlas: Data(contentsOf: url("atlas.json")), routes: Data(contentsOf: url("routes.json")), areas: Data(contentsOf: url("areas.json")))
    static func peak(_ n: String) -> Peak { atlas.peaks.first { $0.name == n && $0.kind == .hill }! }
}

final class GeodesyTests: XCTestCase {
    func testVincentyAgainstPublishedLine() {
        // Flinders Peak to Buninyong, Geoscience Australia's worked example (GRS80): 54 972.271 m.
        let a = Coordinate(-(37 + 57 / 60 + 3.72030 / 3600), 144 + 25 / 60 + 29.52440 / 3600)
        let b = Coordinate(-(37 + 39 / 60 + 10.15610 / 3600), 143 + 55 / 60 + 35.38390 / 3600)
        XCTAssertEqual(Geo.distance(a, b), 54_972.271, accuracy: 0.01)
        XCTAssertEqual(Geo.bearing(a, b), 306.868, accuracy: 0.2)
    }

    func testBearings() {
        let o = Coordinate(54.18, -5.92)
        XCTAssertEqual(Geo.bearing(o, Coordinate(54.28, -5.92)), 0, accuracy: 1e-6)
        XCTAssertEqual(Geo.bearing(o, Coordinate(54.08, -5.92)), 180, accuracy: 1e-6)
        XCTAssertEqual(Geo.bearing(o, Coordinate(54.18, -5.82)), 90, accuracy: 0.1)
        XCTAssertEqual(Geo.distance(o, o), 0)
    }

    func testTurnGoesTheShortWay() {
        XCTAssertEqual(Angle360.turn(from: 350, to: 10), 20)
        XCTAssertEqual(Angle360.turn(from: 10, to: 350), -20)
        XCTAssertEqual(abs(Angle360.turn(from: 0, to: 180)), 180)
        XCTAssertEqual(Angle360.wrap(-90), 270)
        XCTAssertEqual(Angle360.compassPoint(359), "N")
        XCTAssertEqual(Angle360.compassPoint(225), "SW")
    }

    /// Every hill's grid reference came from the hills database, not from this code.
    func testIrishGridMatchesEveryHill() {
        var worst = 0.0
        for p in Shipped.atlas.peaks where p.kind == .hill {
            let mine = IrishGrid(p.coordinate), theirs = IrishGrid(reference: p.gridRef)!
            worst = max(worst, hypot(mine.easting - theirs.easting, mine.northing - theirs.northing))
        }
        XCTAssertLessThan(worst, 2.5)
    }

    func testGridRoundTripAndText() {
        let donard = Shipped.peak("Slieve Donard").coordinate
        let g = IrishGrid(donard)
        XCTAssertEqual(g.reference(), "J 357 276")
        XCTAssertLessThan(Geo.distance(g.coordinate, donard), 0.01)
        XCTAssertEqual(IrishGrid(reference: "j358277")?.easting, 335_850)
        XCTAssertNil(IrishGrid(reference: "J358"))
        XCTAssertNil(IrishGrid(reference: "hello"))
        XCTAssertNil(IrishGrid(reference: ""))
        XCTAssertNil(IrishGrid(Coordinate(40, -74)).reference())
    }
}

final class TerrainTests: XCTestCase {
    func testKnownHeights() {
        XCTAssertEqual(Shipped.terrain.height(Shipped.peak("Slieve Donard").coordinate)!, 848, accuracy: 4)
        XCTAssertEqual(Shipped.terrain.height(Shipped.peak("Sawel").coordinate)!, 677, accuracy: 4)
        XCTAssertEqual(Shipped.terrain.resolution(Shipped.peak("Slieve Donard").coordinate), 10)
        XCTAssertEqual(Shipped.terrain.resolution(Shipped.peak("Sawel").coordinate), 50)
        XCTAssertNil(Shipped.terrain.height(Coordinate(53.3, -6.2)), "Dublin is outside the data")
    }

    func testBadFilesAreRefused() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID()).nit")
        defer { try? FileManager.default.removeItem(at: f) }
        try Data("not a terrain file at all, sorry".utf8).write(to: f)
        XCTAssertThrowsError(try TerrainGrid(url: f))
        try Data(contentsOf: Shipped.url("ni50.nit")).prefix(5000).write(to: f)
        XCTAssertThrowsError(try TerrainGrid(url: f)) { XCTAssertEqual($0 as? TerrainGrid.LoadError, .truncated) }
    }

    func testContoursOfACone() {
        // A cone 100 high: the 50 contour is a circle half-way out.
        let n = 41
        let h = (0..<n * n).map { 100 - hypot(Double($0 % n) - 20, Double($0 / n) - 20) * 5 }
        let l = Contours.lines(h, side: n, interval: 50).filter { $0.height == 50 }
        XCTAssertEqual(l.count, 1)
        XCTAssertTrue(l[0].closed)
        for p in l[0].points { XCTAssertEqual(hypot(p.x - 20, p.y - 20), 10, accuracy: 0.15) }
    }

    func testContoursLeaveGapsWhereDataIsMissing() {
        var h = (0..<100).map { Double($0 % 10) * 10 }
        h[55] = .nan
        XCTAssertFalse(Contours.lines(h, side: 10, interval: 20).isEmpty)
        XCTAssertTrue(Contours.lines([Double](repeating: .nan, count: 100), side: 10, interval: 20).isEmpty)
        XCTAssertTrue(Contours.lines([Double](repeating: 50, count: 100), side: 10, interval: 20).isEmpty)
    }
}

final class AtlasTests: XCTestCase {
    let atlas = Shipped.atlas

    func testEveryPeakIsComplete() {
        XCTAssertEqual(Set(atlas.peaks.map(\.id)).count, atlas.peaks.count, "identifiers must be unique")
        let ranges = Set(atlas.ranges.map(\.id)), sources = Set(atlas.sources.map(\.id))
        for p in atlas.peaks {
            XCTAssertTrue(ranges.contains(p.range), p.name)
            XCTAssertTrue(p.coordinate.lat > 54 && p.coordinate.lat < 55.4 && p.lon > -8.2 && p.lon < -5.4, p.name)
            XCTAssertTrue(p.height >= 100 && p.height <= 850, p.name)
            XCTAssertFalse(p.heights.isEmpty, p.name)
            XCTAssertTrue(p.heights.allSatisfy { sources.contains($0.source) }, p.name)
        }
        for r in atlas.ranges { XCTAssertFalse(atlas.peaks(in: r.id).isEmpty, r.name) }
    }

    func testRequestedMournePeaksArePresent() {
        for n in ["Slieve Donard", "Slieve Commedagh", "Slieve Binnian", "Slieve Bearnagh", "Slieve Meelmore", "Slieve Meelbeg", "Slievelamagan",
                  "Slieve Muck", "Doan", "Eagle Mountain", "Slieve Loughshannagh"] {
            XCTAssertEqual(Shipped.peak(n).range, "mournes", n)
        }
        XCTAssertEqual(atlas.peaks(in: "mournes").first?.name, "Slieve Donard")
        XCTAssertEqual(atlas.peaks(in: "sperrins").first?.name, "Sawel")
        XCTAssertEqual(atlas.peaks(in: "antrim").first?.name, "Trostan")
        XCTAssertEqual(atlas.peaks(in: "gullion").first?.name, "Slieve Gullion")
    }

    func testSearch() {
        XCTAssertEqual(atlas.search("donard").first?.name, "Slieve Donard")
        XCTAssertEqual(atlas.search("SLIEVE  binnian").first?.name, "Slieve Binnian")
        XCTAssertTrue(atlas.search("").isEmpty)
        XCTAssertTrue(atlas.search("zzzz").isEmpty)
        let irish = atlas.peaks.first { $0.irishName?.contains("á") == true || $0.irishName?.contains("é") == true }!
        XCTAssertTrue(atlas.search(irish.irishName!.folding(options: .diacriticInsensitive, locale: nil)).contains(irish))
    }

    func testNearby() {
        let d = Shipped.peak("Slieve Donard")
        let n = atlas.nearestPeaks(to: d.coordinate, count: 3, excluding: d.id)
        XCTAssertEqual(n.first?.peak.name, "Slieve Commedagh")
        XCTAssertEqual(n.first!.distance, 1540, accuracy: 100)
        XCTAssertEqual(atlas.nearestParking(to: d.coordinate, count: 5).count, 5)
    }

    /// Tapping any mountain must light up the area it stands in, and only that one.
    func testEveryMountainStandsInItsOwnRangeArea() {
        XCTAssertEqual(atlas.areas.map(\.id), atlas.ranges.map(\.id))
        for p in atlas.peaks { XCTAssertEqual(atlas.areas.filter { $0.contains(p.coordinate) }.map(\.id), [p.range], p.name) }
        XCTAssertNil(atlas.range(at: Coordinate(54.6, -6.4)), "Lough Neagh is not in a range")
        XCTAssertNil(atlas.range(at: Coordinate(54.15, -5.7)), "nor is the sea")
        for a in atlas.areas {
            let c = atlas.peaks(in: a.id).map(\.coordinate)
            XCTAssertTrue(a.centre.lat > c.map(\.lat).min()! - 0.05 && a.centre.lat < c.map(\.lat).max()! + 0.05, a.id)
            XCTAssertTrue(a.centre.lon > c.map(\.lon).min()! - 0.05 && a.centre.lon < c.map(\.lon).max()! + 0.05, a.id)
        }
        XCTAssertEqual(atlas.peaks.first { $0.name == "Fathom Hill" }?.range, "gullion")
    }

    func testOfflineTilesCoverEveryMountain() {
        let t = TilePlan.tiles(for: atlas.areas), all = Set(t)
        XCTAssertEqual(all.count, t.count, "nothing should be drawn twice")
        for p in atlas.peaks { for z in 6...14 { XCTAssertTrue(all.contains(TilePlan.key(z, p.coordinate)), "\(p.name) at \(z)") } }
        print("offline tiles:", t.count)
        XCTAssertLessThan(t.count, 6000)
    }

    /// The Python tool and this code work out length and climb separately. They must agree.
    func testRouteFiguresMatchTheDataTool() {
        var checked = 0
        for r in atlas.routes where r.continuous && r.ascent != nil {
            let line = RouteLine(r.lines[0])
            XCTAssertEqual(line.length, r.distance, accuracy: max(20, r.distance * 0.005), r.name)
            let p = ElevationProfile(line, terrain: Shipped.terrain)!
            XCTAssertEqual(p.ascent, r.ascent!, accuracy: max(15, r.ascent! * 0.06), r.name)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 150)
    }

    func testBrokenRoutesNeverClaimToBeFollowable() {
        for r in atlas.routes where !r.continuous { XCTAssertNil(r.ascent); XCTAssertFalse(r.notes.isEmpty, r.name) }
        for r in atlas.routes where r.continuous {
            XCTAssertEqual(r.parts.count, 1)
            let l = r.lines[0]
            for (a, b) in zip(l, l.dropFirst()) { XCTAssertLessThan(Geo.distance(a, b), 2500, r.name) }
        }
    }
}

final class RouteTests: XCTestCase {
    /// 1 km due north then 1 km back the same way.
    let outAndBack: RouteLine = {
        let a = Coordinate(54.17, -5.95), k = Geo.scale(at: 54.17).lat
        let up = (0...10).map { Coordinate(54.17 + Double($0) * 100 / k, -5.95) }
        return RouteLine(up + up.dropLast().reversed() + [a])
    }()

    func at(_ line: RouteLine, _ d: Double, off: Double = 0, accuracy: Double = 6, t: Double = 0) -> Fix {
        var c = line.coordinate(at: d)!
        c.lon += off / Geo.scale(at: c.lat).lon
        return Fix(c, time: Date(timeIntervalSince1970: 1_000_000 + t), accuracy: accuracy)
    }

    func testLengthAndPosition() {
        XCTAssertEqual(outAndBack.length, 2000, accuracy: 0.5)
        XCTAssertEqual(outAndBack.locate(outAndBack.coordinate(at: 300)!, near: 280)!.along, 300, accuracy: 1)
        XCTAssertEqual(outAndBack.locate(outAndBack.coordinate(at: 300)!, near: 1690)!.along, 1700, accuracy: 1)
        XCTAssertNil(RouteLine([]).locate(Coordinate(54, -6)))
        XCTAssertNil(RouteLine([Coordinate(54, -6)]).locate(Coordinate(54, -6)))
    }

    func testFollowingAnOutAndBack() {
        var f = RouteFollower(line: outAndBack, profile: nil)
        f.update(at(outAndBack, 0))
        XCTAssertEqual(f.state.status, .onRoute, "starting at the finish must not count as finished")
        for d in stride(from: 50.0, through: 2000, by: 50) {
            f.update(at(outAndBack, d, off: 5))
            XCTAssertEqual(f.state.along, d, accuracy: 12)
        }
        XCTAssertEqual(f.state.status, .finished)
    }

    func testLeavingTheRouteWarnsAndReturningClears() {
        var f = RouteFollower(line: outAndBack, profile: nil)
        f.update(at(outAndBack, 100, off: 900))
        guard case .approaching = f.state.status else { return XCTFail("not joined yet, so not off route") }
        f.update(at(outAndBack, 300))
        f.update(at(outAndBack, 350, off: 70))
        guard case .checking = f.state.status else { return XCTFail("one stray fix is not enough") }
        f.update(at(outAndBack, 360, off: 72))
        f.update(at(outAndBack, 370, off: 75))
        guard case let .offRoute(m) = f.state.status else { return XCTFail("three in a row is") }
        XCTAssertEqual(m, 75, accuracy: 2)
        XCTAssertEqual(f.state.along, 300, accuracy: 2, "progress is not claimed while off route")
        XCTAssertLessThan(Geo.distance(f.state.nearest!, outAndBack.coordinate(at: 370)!), 3)
        f.update(at(outAndBack, 400))
        XCTAssertEqual(f.state.status, .onRoute)
    }

    func testPoorGPSNeverClaimsAnything() {
        var f = RouteFollower(line: outAndBack, profile: nil)
        f.update(at(outAndBack, 300))
        f.update(at(outAndBack, 300, off: 500, accuracy: 120))
        XCTAssertEqual(f.state.status, .uncertain(accuracy: 120))
        f.update(at(outAndBack, 300, off: 60, accuracy: 30))
        XCTAssertEqual(f.state.status, .onRoute, "60 m off with 30 m error is within reason")
        f.update(at(outAndBack, 300, off: 500, accuracy: -1))
        XCTAssertEqual(f.state.status, .onRoute, "an invalid fix changes nothing")
    }

    func testWaypointsAhead() {
        let w = [Waypoint(name: "Half", coordinate: outAndBack.coordinate(at: 500)!), Waypoint(name: "Top", coordinate: outAndBack.coordinate(at: 1000)!)]
        var f = RouteFollower(line: outAndBack, profile: nil, waypoints: w)
        f.update(at(outAndBack, 100))
        XCTAssertEqual(f.state.next?.waypoint.name, "Half")
        XCTAssertEqual(f.state.next!.distance, 400, accuracy: 2)
        for d in stride(from: 150.0, through: 600, by: 50) { f.update(at(outAndBack, d)) }
        XCTAssertEqual(f.state.next?.waypoint.name, "Top")
    }

    /// Walks a real mapped route with realistic GPS error, and checks it never raises a false alarm.
    func testRealRouteWithNoisyGPS() throws {
        let r = try XCTUnwrap(Shipped.atlas.routes.first { $0.name.hasPrefix("Slieve Donard Trail") })
        let line = RouteLine(r.lines[0])
        var f = RouteFollower(line: line, profile: ElevationProfile(line, terrain: Shipped.terrain)), seed: UInt64 = 7, finished = false
        func noise() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(1 << 31) * 2 - 1
        }
        for d in stride(from: 0, through: line.length, by: 8) {
            var c = line.coordinate(at: d)!
            let k = Geo.scale(at: c.lat)
            c.lat += noise() * 12 / k.lat
            c.lon += noise() * 12 / k.lon
            f.update(Fix(c, time: Date(), accuracy: 12))
            if case .offRoute = f.state.status { XCTFail("false alarm at \(d)") }
            XCTAssertEqual(f.state.along, d, accuracy: 60)
            finished = f.state.status == .finished
        }
        XCTAssertTrue(finished)
        XCTAssertLessThan(f.state.ascentRemaining ?? 99, 10)
    }

    func testClimbIgnoresWiggles() {
        var c = ClimbCounter(gate: 3)
        for i in 0..<200 { c.add(100 + (i % 2 == 0 ? 1 : -1)) }
        XCTAssertEqual(c.up, 0)
        [100, 150, 120, 200].forEach { c.add($0) }
        XCTAssertEqual(c.up, 130, accuracy: 2)
        XCTAssertEqual(c.down, 30, accuracy: 1)
    }

    func testWalkingTimeAndEffort() {
        XCTAssertEqual(WalkingTime.seconds(distance: 10_000, ascent: 600), 3 * 3600, accuracy: 1)
        XCTAssertEqual(Effort(distance: 2000, ascent: 50, steepest: 0.1), .easy)
        XCTAssertEqual(Effort(distance: 32_000, ascent: 2700, steepest: 0.5), .severe)
    }
}

final class PlannerTests: XCTestCase {
    let planner = PathPlanner(map: Shipped.map)

    func testDonardFromNewcastleFollowsPaths() {
        let start = Coordinate(54.2064, -5.8951), top = Shipped.peak("Slieve Donard").coordinate
        let leg = planner.leg(from: start, to: top)
        XCTAssertTrue(leg.followsPaths)
        // The usual Glen River way up is about 4.6 to 5.5 km each way.
        XCTAssertEqual(leg.length, 5000, accuracy: 900)
        XCTAssertLessThan(leg.offPath, 200)
        XCTAssertLessThan(Geo.distance(leg.points.first!, start), 0.1)
        XCTAssertLessThan(Geo.distance(leg.points.last!, top), 0.1)
        let p = ElevationProfile(RouteLine(leg.points), terrain: Shipped.terrain)!
        XCTAssertEqual(p.highest, 848, accuracy: 5)
        XCTAssertGreaterThan(p.ascent, 750)
        XCTAssertEqual(p.coverage, 1)
    }

    func testCircularRouteComesBackAnotherWay() {
        let start = Coordinate(54.2064, -5.8951), top = Shipped.peak("Slieve Donard").coordinate
        let up = planner.leg(from: start, to: top), down = planner.leg(from: top, to: start, avoiding: up.points)
        XCTAssertTrue(down.followsPaths)
        let shared = Set(up.points).intersection(down.points).count
        XCTAssertLessThan(Double(shared), Double(up.points.count) * 0.6)
    }

    func testNoPathMeansAStraightLineThatSaysSo() {
        // Out in the Irish Sea.
        let leg = planner.leg(from: Coordinate(54.15, -5.60), to: Coordinate(54.16, -5.55))
        XCTAssertFalse(leg.followsPaths)
        XCTAssertEqual(leg.points.count, 2)
    }

    func testVectorMapRoundTrip() {
        let c = Coordinate(54.18, -5.92)
        XCTAssertLessThan(Geo.distance(VectorMap.Point(c).coordinate, c), 0.05)
    }
}

final class RecorderTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_790_000_000), base = Coordinate(54.18, -5.92)

    func fix(_ north: Double, _ s: Double, accuracy: Double = 5, alt: Double? = nil) -> Fix {
        Fix(Coordinate(base.lat + north / Geo.scale(at: base.lat).lat, base.lon), time: t0.addingTimeInterval(s), accuracy: accuracy,
            altitude: alt, altitudeAccuracy: alt == nil ? nil : 5, speed: 1.2)
    }

    func testWalkPauseResumeFinish() {
        var r = HikeRecorder()
        r.add(fix(0, 0), height: 100)
        XCTAssertTrue(r.points.isEmpty, "nothing is recorded before starting")
        r.start(at: t0)
        for i in 0...10 { r.add(fix(Double(i) * 10, Double(i) * 8), height: 100 + Double(i) * 2) }
        XCTAssertEqual(r.distance, 100, accuracy: 0.5)
        r.pause(at: t0.addingTimeInterval(100))
        r.add(fix(500, 200), height: 300)
        XCTAssertEqual(r.distance, 100, accuracy: 0.5, "movement while paused is not counted")
        r.resume(at: t0.addingTimeInterval(1000))
        r.add(fix(600, 1001), height: 400)
        r.add(fix(620, 1015), height: 400)
        XCTAssertEqual(r.distance, 120, accuracy: 0.5, "nor is the jump across a pause")
        XCTAssertEqual(r.climb.up, 20, accuracy: 5)
        XCTAssertEqual(r.elapsed(at: t0.addingTimeInterval(1100)), 200, accuracy: 0.1)
        r.finish(at: t0.addingTimeInterval(1100))
        XCTAssertEqual(r.phase, .finished)
        XCTAssertEqual(r.elapsed(at: t0.addingTimeInterval(9999)), 200, accuracy: 0.1)
        XCTAssertEqual(r.segments.count, 2)
    }

    func testStandingStillAddsNothing() {
        var r = HikeRecorder()
        r.start(at: t0)
        for i in 0..<300 { r.add(fix(i % 2 == 0 ? 3 : -3, Double(i), accuracy: 10), height: 100) }
        XCTAssertEqual(r.distance, 0, accuracy: 10)
    }

    func testBadFixesAreRejectedAndCounted() {
        var r = HikeRecorder()
        r.start(at: t0)
        r.add(fix(0, 0), height: 100)
        r.add(fix(20, 10, accuracy: 80), height: 100)
        r.add(fix(5000, 12), height: 100)
        r.add(fix(10, 14, accuracy: -1), height: 100)
        XCTAssertEqual(r.rejected, 3)
        XCTAssertEqual(r.distance, 0)
        r.add(fix(20, 5), height: nil)
        r.add(fix(20, 5), height: nil)
        XCTAssertEqual(r.points.count, 2, "a repeated fix is ignored")
    }

    func testSurvivesSavingHalfWay() throws {
        var r = HikeRecorder()
        r.start(at: t0)
        for i in 0...5 { r.add(fix(Double(i) * 20, Double(i) * 15), height: 100) }
        var back = try JSONDecoder().decode(HikeRecorder.self, from: JSONEncoder().encode(r))
        back.add(fix(120, 90), height: 110)
        XCTAssertEqual(back.distance, 120, accuracy: 0.5)
        XCTAssertEqual(back.phase, .recording)
    }
}

final class CompassTests: XCTestCase {
    func testTrueAndMagneticStaySeparate() {
        let c = CompassReading(magneticHeading: 92, trueHeading: 89, accuracy: 5)
        XCTAssertEqual(c.declination!, -3, accuracy: 1e-9)
        let d = DirectBearing(from: Coordinate(54.18, -5.92), to: Coordinate(54.28, -5.92), heading: c)
        XCTAssertEqual(d.trueBearing, 0, accuracy: 1e-6)
        XCTAssertEqual(d.magneticBearing!, 3, accuracy: 1e-6)
        XCTAssertEqual(d.turn!, -89, accuracy: 1e-6)
        XCTAssertNil(DirectBearing(from: Coordinate(54, -6), to: Coordinate(55, -6), heading: nil).turn)
        XCTAssertFalse(DirectBearing(from: Coordinate(54.18, -5.92), to: Coordinate(54.18005, -5.92), heading: c).isMeaningful(accuracy: 10))
        XCTAssertEqual(CompassReading(magneticHeading: 0, trueHeading: nil, accuracy: -1).quality, .unreliable)
    }

    func testFilterCrossesNorthAndSettles() {
        var f = HeadingFilter()
        f.add(358)
        for _ in 0..<60 { f.add(4) }
        XCTAssertEqual(f.value!, 4, accuracy: 0.5)
    }

    func testFixQuality() {
        let now = Date()
        XCTAssertEqual(FixQuality(nil, now: now), .none)
        XCTAssertEqual(FixQuality(Fix(Coordinate(54, -6), time: now, accuracy: 6), now: now), .good)
        XCTAssertEqual(FixQuality(Fix(Coordinate(54, -6), time: now.addingTimeInterval(-60), accuracy: 6), now: now), .stale)
        XCTAssertFalse(FixQuality(Fix(Coordinate(54, -6), time: now, accuracy: 90), now: now).isUsable)
    }
}

final class FileTests: XCTestCase {
    func testGPXRoundTrip() throws {
        let t = GPXTrack(name: "Donard & \"Back\" <1>", segments: [[.init(Coordinate(54.1, -5.9), height: 10.5, time: Date(timeIntervalSince1970: 1_790_000_000)), .init(Coordinate(54.2, -5.8))],
                                                                [.init(Coordinate(54.3, -5.7)), .init(Coordinate(54.4, -5.6))]],
                         waypoints: [Waypoint(name: "Gate", coordinate: Coordinate(54.15, -5.85))])
        let back = try GPX.read(Data(GPX.write(t).utf8))
        XCTAssertEqual(back.name, t.name)
        XCTAssertEqual(back.segments, t.segments)
        XCTAssertEqual(back.waypoints.map(\.name), ["Gate"])
    }

    func testGPXFromOtherApps() throws {
        let s = "<?xml version='1.0'?><gpx:gpx xmlns:gpx='http://www.topografix.com/GPX/1/1'><gpx:rte><gpx:name>R</gpx:name><gpx:rtept lat='54.1' lon='-6'><gpx:name>Start</gpx:name></gpx:rtept><gpx:rtept lat='54.2' lon='-6'/><gpx:rtept lat='999' lon='-6'/></gpx:rte></gpx:gpx>"
        let t = try GPX.read(Data(s.utf8))
        XCTAssertEqual(t.name, "R")
        XCTAssertEqual(t.coordinates.count, 2)
        XCTAssertEqual(t.waypoints.first?.name, "Start")
        XCTAssertThrowsError(try GPX.read(Data("<gpx></gpx>".utf8))) { XCTAssertEqual($0 as? GPX.Problem, .empty) }
        XCTAssertThrowsError(try GPX.read(Data("hello".utf8))) { XCTAssertEqual($0 as? GPX.Problem, .unreadable) }
        XCTAssertThrowsError(try GPX.read(Data()))
    }

    func testForecast() throws {
        let j = #"{"elevation":850.0,"hourly":{"time":[1790000000,1790003600],"temperature_2m":[-2.0,null],"apparent_temperature":[-9.4,-9],"wind_speed_10m":[14,15],"wind_gusts_10m":[24,25],"wind_direction_10m":[270,280],"precipitation":[0,0],"precipitation_probability":[5,5],"visibility":[400,9000],"cloud_cover":[100,100],"cloud_cover_low":[100,90],"freezing_level_height":[600,700]}}"#
        let t = Date(timeIntervalSince1970: 1_790_000_100), f = try MountainForecast(json: Data(j.utf8), fetched: t)
        XCTAssertEqual(f.hours.count, 2)
        XCTAssertNil(f.hours[1].temperature)
        XCTAssertEqual(MountainForecast.concerns(f.hours[0], height: 850).count, 4)
        XCTAssertFalse(f.isStale(at: t))
        XCTAssertTrue(f.isStale(at: t.addingTimeInterval(4 * 3600)))
        XCTAssertNil(f.hour(at: t.addingTimeInterval(86_400)), "yesterday's forecast has nothing to say about today")
        XCTAssertThrowsError(try MountainForecast(json: Data("{}".utf8), fetched: t))
    }

    func testForecastForManySummits() throws {
        let one = #"{"elevation":850.0,"hourly":{"time":[1790000000],"temperature_2m":[-2.0]}}"#, two = one.replacingOccurrences(of: "850.0", with: "678.0")
        XCTAssertEqual(try MountainForecast.list(json: Data("[\(one),\(two)]".utf8), fetched: .now).map(\.elevation), [850, 678])
        XCTAssertEqual(try MountainForecast.list(json: Data(one.utf8), fetched: .now).count, 1)
        XCTAssertThrowsError(try MountainForecast.list(json: Data(#"{"error":true}"#.utf8), fetched: .now))
        let u = MountainForecast.url([(Coordinate(54.18, -5.92), 850), (Coordinate(54.82, -7.04), 678)]).absoluteString
        XCTAssertTrue(u.contains("latitude=54.1800,54.8200") && u.contains("elevation=850,678"), u)
    }

    func testWarningsFeed() {
        let one = "<rss><channel><title>Met Office</title><item><title>Yellow wind</title><description>Strong winds</description><link>https://x</link></item></channel></rss>"
        XCTAssertEqual(WeatherWarning.read(Data(one.utf8))?.first?.title, "Yellow wind")
        XCTAssertEqual(WeatherWarning.read(Data("<rss><channel><title>None</title></channel></rss>".utf8))?.count, 0)
        XCTAssertNil(WeatherWarning.read(Data("<html>error</html>".utf8)), "a broken feed must not look like no warnings")
    }

    func testMeasures() {
        let m = Measure(.metric), i = Measure(.imperial)
        XCTAssertEqual(m.distance(842), "840 m")
        XCTAssertEqual(m.distance(9405), "9.4 km")
        XCTAssertEqual(i.distance(1609.344), "1.0 mi")
        XCTAssertEqual(i.height(850), "2789 ft")
        XCTAssertEqual(Measure.duration(3600 * 4 + 45 * 60), "4 h 45 min")
        XCTAssertEqual(Measure.clock(3725), "1:02:05")
        XCTAssertEqual(Measure.degrees(359.7), "0°")
    }
}

final class GlanceTests: XCTestCase {
    let t = Date(timeIntervalSince1970: 1_790_000_000)
    let donard = Shipped.peak("Slieve Donard")

    func glance(_ from: Coordinate, accuracy: Double = 6, heading: Double? = 0, error: Double = 8, age: Double = 1, pause: Bool = false, fixAge: Double = 0) -> HikeGlance {
        var r = HikeRecorder()
        r.start(at: t.addingTimeInterval(-3725))
        if pause { r.pause(at: t) }
        return HikeGlance(recorder: r, fix: Fix(from, time: t.addingTimeInterval(-fixAge), accuracy: accuracy), compass: heading.map { CompassReading(magneticHeading: $0, trueHeading: $0, accuracy: error) },
                          compassAge: age, goal: SummitGoal(name: donard.name, coordinate: donard.coordinate, reason: .chosen), height: 400, warning: nil, measure: Measure(), now: t)
    }

    /// Standing due south of the summit, so it is straight ahead when facing north.
    var south: Coordinate { Coordinate(donard.lat - 0.01, donard.lon) }

    func testArrowTurnsWithThePhone() {
        XCTAssertEqual(glance(south).summit?.turn ?? 99, 0, accuracy: 1)
        XCTAssertEqual(glance(south, heading: 90).summit?.turn ?? 0, -90, accuracy: 1)
        XCTAssertEqual(glance(south, heading: 270).summit?.turn ?? 0, 90, accuracy: 1)
        XCTAssertEqual(glance(south, heading: 90).summit?.bearing.map { Angle360.turn(from: 0, to: $0) } ?? 99, 0, accuracy: 1)
        XCTAssertEqual(glance(south).summit?.away, "1.1 km")
    }

    func testNoArrowWhenTheCompassCannotBeTrusted() {
        for g in [glance(south, age: 11), glance(south, error: -1), glance(south, error: 40), glance(south, heading: nil)] {
            XCTAssertNil(g.summit?.turn)
            XCTAssertNotNil(g.summit?.bearing, "the bearing from north is still right")
        }
    }

    func testNothingIsClaimedWithoutAGoodPosition() {
        for g in [glance(south, accuracy: 80), glance(south, fixAge: 60)] {
            XCTAssertNil(g.summit?.turn)
            XCTAssertNil(g.summit?.bearing)
            XCTAssertNil(g.summit?.away)
            XCTAssertNotNil(g.warning)
        }
    }

    func testArrivingAndPausing() {
        let top = glance(donard.coordinate)
        XCTAssertEqual(top.summit?.arrived, true)
        XCTAssertNil(top.summit?.turn)
        XCTAssertEqual(glance(south).runningSince, t.addingTimeInterval(-3725))
        let p = glance(south, pause: true)
        XCTAssertNil(p.runningSince)
        XCTAssertEqual(p.time, "1:02:05")
        XCTAssertNil(p.summit?.turn)
    }

    func testNextSummitOnARoute() {
        let a = Shipped.peak("Slieve Commedagh"), line = RouteLine([Coordinate(a.lat + 0.01, a.lon), a.coordinate, donard.coordinate, Coordinate(donard.lat - 0.02, donard.lon)])
        let list = SummitGoal.summits(on: line, from: Shipped.atlas.peaks)
        XCTAssertEqual(list.map(\.peak.name).filter { [a.name, donard.name].contains($0) }, [a.name, donard.name])
        XCTAssertEqual(SummitGoal.next(list, after: 0)?.name, list.first?.peak.name)
        XCTAssertEqual(SummitGoal.next(list, after: list.first { $0.peak.name == a.name }!.along + 100)?.name, donard.name)
        XCTAssertNil(SummitGoal.next(list, after: line.length))
    }

    func testCardIsSmallEnoughToSend() throws { XCTAssertLessThan(try JSONEncoder().encode(glance(south)).count, 4096) }
}

final class MapTests: XCTestCase {
    func testTilesDrawEverywhereWithoutFailing() throws {
        let c = MapComposer(detail: Shipped.map, overview: try VectorMap(url: Shipped.url("map8.niv")), terrain: Shipped.terrain)
        for (z, lat, lon) in [(7, 54.6, -6.6), (10, 54.18, -5.92), (12, 54.18, -5.92), (14, 54.18, -5.92), (16, 54.82, -7.04), (17, 54.2, -7.81), (14, 53.3, -6.2), (14, 0.0, 0.0)] {
            let p = VectorMap.Point(Coordinate(lat, lon)), s = VectorMap.bits - z
            for look in MapLook.allCases { _ = c.scene(z: z, x: Int(p.x) >> s, y: Int(p.y) >> s, look: look, night: z % 2 == 0) }
        }
        let p = VectorMap.Point(Shipped.peak("Slieve Donard").coordinate)
        let s = c.scene(z: 14, x: Int(p.x) >> 15, y: Int(p.y) >> 15)
        XCTAssertGreaterThan(s.ops.count, 6)
    }
}
