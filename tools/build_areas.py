"""Draws the area of each mountain range -> MapData/areas.json.

There is no official outline for these ranges. Each area is the ground around the mountains we list in it: every point
within a short distance of one of them, given to the range whose mountain is nearest, and trimmed to the coast and border.
"""
import json
from shapely.geometry import MultiPoint, Point, Polygon
from shapely.ops import polygonize, transform, unary_union, voronoi_diagram
from build_map import land, load

REACH, JOIN = 2300, 2600
M = 2 ** 29 / 40075016.686 / 0.5835  # map units per metre near 54.4 degrees north


def back(x, y):
    import math
    n = 2 ** 29
    return math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / n)))), x / n * 360 - 180


def main():
    from build_map import merc
    from shapely.geometry import LineString
    peaks = json.load(open("MapData/atlas.json", encoding="utf8"))["peaks"]
    at = {p["id"]: Point(*merc(p["lat"], p["lon"])) for p in peaks}
    lines = [LineString([merc(p["lat"], p["lon"]) for p in m["geometry"]]) for m in load("border")[0]["members"]
             if m["type"] == "way" and m["role"] in ("outer", "")]
    ni = unary_union(list(polygonize(unary_union(lines)))).buffer(250 * M)
    ground = unary_union([g.buffer(0) for g in land()]).intersection(ni)
    cells = voronoi_diagram(MultiPoint(list(at.values())), envelope=ground.envelope.buffer(50000 * M))
    owner = {}
    for c in cells.geoms:
        p = next(p for p in peaks if c.covers(at[p["id"]]))
        owner.setdefault(p["range"], []).append(c)
    out = {}
    for r, cs in owner.items():
        pts = [at[p["id"]] for p in peaks if p["range"] == r]
        near = unary_union([q.buffer(REACH * M) for q in pts])
        a = near.buffer(JOIN * M).buffer(-JOIN * M).intersection(unary_union(cs).buffer(0)).intersection(ground)
        # Round the corners, then keep a small gap so neighbouring areas do not touch.
        a = a.buffer(-350 * M).buffer(600 * M).buffer(-310 * M).simplify(35 * M)
        keep = unary_union([q.buffer(400 * M) for q in pts]).intersection(ground)
        a = unary_union([a, keep.intersection(unary_union(cs))]).simplify(20 * M)
        parts = sorted(a.geoms if a.geom_type == "MultiPolygon" else [a], key=lambda g: -g.area)
        parts = [g for g in parts if any(g.buffer(1).covers(q) for q in pts)]
        out[r] = [[[round(v, 5) for v in back(x, y)] for x, y in Polygon(g.exterior).exterior.coords[:-1]] for g in parts]
        lost = [p["name"] for p in peaks if p["range"] == r and not any(g.buffer(1).covers(at[p["id"]]) for g in parts)]
        print(r, len(pts), "mountains,", len(parts), "parts,", sum(map(len, out[r])), "points", "OUTSIDE: " + ", ".join(lost) if lost else "")
    json.dump(out, open("MapData/areas.json", "w"), separators=(",", ":"))


if __name__ == "__main__":
    main()