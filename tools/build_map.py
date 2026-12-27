"""OpenStreetMap extracts (data/raw/osm/*.json) -> compact offline vector maps.

map12.niv  detail, zoom-12 cells, 2 m simplification, junctions kept so routes can be planned
map8.niv   overview, zoom-8 cells, 40 m simplification

Format (little endian): "NIV1", zoom, cellCount, stringsOffset (int32), then cellCount x (x, y, offset, length),
then features: kind, nameIndex, partCount, then per part: pointCount, zigzag varint deltas from the cell corner.
Coordinates are Web Mercator scaled to 2^29 (about 4 cm in Northern Ireland).
"""
import collections
import json
import math
import struct
import sys
from shapely.geometry import LineString, MultiPolygon, Polygon, box
from shapely.ops import polygonize, unary_union
from shapely.validation import make_valid
from shapely import set_precision

OUT, BITS = "MapData", 29
W = 1 << BITS
METRE = W / 40075016.686 / math.cos(math.radians(54.6))
BBOX = (-8.28, 53.92, -5.32, 55.48)  # inside the coastline query, so the coast always crosses the frame
K = dict(land=1, wood=2, water=3, river=4, stream=5, roadMajor=6, roadMinor=7, track=8, path=9, pathFaint=10,
         mourneWall=11, wall=12, cliff=13, street=14, roadMain=15, placeLabel=20, cityLabel=28, waterLabel=21, parking=22, guidepost=23, shelter=24,
         waterfall=25, cave=26, border=27)


def load(k):
    return json.load(open(f"data/raw/osm/{k}.json", encoding="utf8"))["elements"]


def merc(lat, lon):
    s = math.sin(math.radians(lat))
    return round((lon + 180) / 360 * W), round((0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * W)


def pts(geom):
    out = []
    for p in geom or []:
        if p:
            q = merc(p["lat"], p["lon"])
            if not out or out[-1] != q:
                out.append(q)
    return out


def dp(p, tol):
    """Douglas-Peucker, endpoints kept."""
    if len(p) < 3:
        return p
    keep, stack = {0, len(p) - 1}, [(0, len(p) - 1)]
    while stack:
        a, b = stack.pop()
        ax, ay = p[a]
        dx, dy = p[b][0] - ax, p[b][1] - ay
        ll = dx * dx + dy * dy
        best, at = tol * tol, -1
        for i in range(a + 1, b):
            ex, ey = p[i][0] - ax, p[i][1] - ay
            if ll:
                t = max(0, min(1, (ex * dx + ey * dy) / ll))
                ex, ey = ex - t * dx, ey - t * dy
            d = ex * ex + ey * ey
            if d > best:
                best, at = d, i
        if at > 0:
            keep.add(at)
            stack += [(a, at), (at, b)]
    return [p[i] for i in sorted(keep)]


def simplify(p, tol, fixed=()):
    out, start = [], 0
    for i in range(1, len(p)):
        if i == len(p) - 1 or p[i] in fixed:
            out += dp(p[start:i + 1], tol)[(1 if out else 0):]
            start = i
    return out or p


def rings(e):
    """Polygon from a closed way or a multipolygon relation."""
    if e["type"] == "way":
        p = pts(e.get("geometry"))
        return make_valid(Polygon(p)) if len(p) > 3 and p[0] == p[-1] else None
    outer, inner = [], []
    for m in e.get("members", []):
        p = pts(m.get("geometry"))
        if len(p) > 1:
            (inner if m.get("role") == "inner" else outer).append(LineString(p))
    if not outer:
        return None
    a = unary_union(list(polygonize(unary_union(outer))))
    if inner:
        a = a.difference(unary_union(list(polygonize(unary_union(inner)))))
    return a


def polys(g):
    if g is None or g.is_empty:
        return []
    if g.geom_type == "Polygon":
        return [g]
    return [q for q in getattr(g, "geoms", []) for q in polys(q)] if g.geom_type in ("MultiPolygon", "GeometryCollection") else []


class Pack:
    def __init__(self, zoom, tol):
        self.shift, self.zoom, self.tol = BITS - zoom, zoom, tol * METRE
        self.cells, self.names = collections.defaultdict(list), {"": 0}

    def name(self, n):
        return self.names.setdefault(n or "", len(self.names))

    def add(self, cell, kind, name, parts):
        self.cells[cell].append((K[kind], self.name(name), parts))

    def line(self, kind, name, p, fixed=()):
        p = simplify(p, self.tol, fixed)
        if len(p) < 2:
            return
        size, m = 1 << self.shift, (1 << self.shift) // 50
        cells = set()
        for a, b in zip(p, p[1:]):
            n = max(1, int(max(abs(b[0] - a[0]), abs(b[1] - a[1])) / (size / 8)))
            for i in range(n + 1):
                x, y = a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n
                for sx in (-m, m):
                    for sy in (-m, m):
                        cells.add((int(x + sx) >> self.shift, int(y + sy) >> self.shift))
        for c in cells:
            self.add(c, kind, name, [p])

    def area(self, kind, name, g, min_m2=0):
        for q in polys(g):
            if q.area < min_m2 * METRE * METRE:
                continue
            q = make_valid(q.simplify(self.tol))
            x0, y0, x1, y1 = (int(v) >> self.shift for v in q.bounds)
            for x in range(x0, x1 + 1):
                for y in range(y0, y1 + 1):
                    s = 1 << self.shift
                    m = s // 40
                    c = q if (x0, y0) == (x1, y1) else q.intersection(box(x * s - m, y * s - m, (x + 1) * s + m, (y + 1) * s + m))
                    for r in polys(c):
                        parts = [[(round(a), round(b)) for a, b in ring.coords[:-1]] for ring in (r.exterior, *r.interiors)]
                        self.add((x, y), kind, name, [z for z in parts if len(z) > 2])

    def point(self, kind, name, lat, lon):
        q = merc(lat, lon)
        self.add((q[0] >> self.shift, q[1] >> self.shift), kind, name, [[q]])

    def write(self, path):
        def vi(v, b):
            while v > 127:
                b.append(v & 127 | 128)
                v >>= 7
            b.append(v)
        keys, body, index = sorted(self.cells), bytearray(), []
        head = 16 + 16 * len(keys)
        for c in keys:
            b = bytearray()
            vi(len(self.cells[c]), b)
            for kind, name, parts in sorted(self.cells[c], key=lambda f: f[0]):
                vi(kind, b); vi(name, b); vi(len(parts), b)
                for p in parts:
                    vi(len(p), b)
                    lx, ly = c[0] << self.shift, c[1] << self.shift
                    for x, y in p:
                        for d in (x - lx, y - ly):
                            vi(d * 2 if d >= 0 else -d * 2 - 1, b)
                        lx, ly = x, y
            index.append((c[0], c[1], head + len(body), len(b)))
            body += b
        strings = bytearray(struct.pack("<i", len(self.names)))
        for n in self.names:
            e = n.encode()
            vi(len(e), strings)
            strings += e
        with open(path, "wb") as f:
            f.write(struct.pack("<4s3i", b"NIV1", self.zoom, len(keys), head + len(body)))
            for i in index:
                f.write(struct.pack("<4i", *i))
            f.write(body + strings)
        print(path, "cells", len(keys), "features", sum(map(len, self.cells.values())), "bytes", head + len(body) + len(strings))


def land():
    lo, hi = merc(BBOX[1], BBOX[0]), merc(BBOX[3], BBOX[2])
    frame = box(lo[0], hi[1], hi[0], lo[1])
    coast = [LineString(p) for p in (pts(e["geometry"]) for e in load("coast")) if len(p) > 1]
    cells = list(polygonize(unary_union(coast + [frame.exterior])))
    # OSM coastlines keep land on the left. In y-down Mercator, left of (dx, dy) is (dy, -dx).
    from shapely import STRtree, Point
    tree, vote = STRtree(cells), collections.Counter()
    for c in coast:
        xy = list(c.coords)
        for i in range(0, len(xy) - 1, max(1, len(xy) // 8)):
            (ax, ay), (bx, by) = xy[i], xy[i + 1]
            d = math.hypot(bx - ax, by - ay) or 1
            for s in (1, -1):
                q = Point((ax + bx) / 2 + s * (by - ay) / d * 30, (ay + by) / 2 - s * (bx - ax) / d * 30)
                for k in tree.query(q, "within"):
                    vote[int(k)] += s
    return [c for i, c in enumerate(cells) if vote[i] > 0 and frame.contains(c.representative_point())]


def near_hills(ways, reach=4000):
    """Streets matter only where a walk may start, so keep those close to a real hill."""
    hills = [merc(p["lat"], p["lon"]) for p in json.load(open(f"{OUT}/atlas.json", encoding="utf8"))["peaks"] if p["kind"] == "hill" and p["height"] >= 200]
    size, near = round(reach * METRE), set()
    for x, y in hills:
        near |= {(x // size + i, y // size + j) for i in (-1, 0, 1) for j in (-1, 0, 1)}
    out = []
    for e in ways:
        p = pts(e["geometry"])
        if p and (p[0][0] // size, p[0][1] // size) in near:
            out.append((e, p))
    return out


def main():
    hi, lo = Pack(12, 2), Pack(8, 40)
    for g in land():
        hi.area("land", "", g)
        lo.area("land", "", g, 2e5)
    for e in load("woods"):
        g = rings(e)
        hi.area("wood", "", g, 1500)
        lo.area("wood", "", g, 4e5)
    for e in load("water"):
        g, n = rings(e), e.get("tags", {}).get("name")
        if g is None or g.is_empty:
            continue
        hi.area("water", n, g, 150)
        lo.area("water", n, g, 1.5e5)
        if n and e["tags"].get("water") not in ("river", "canal", "stream"):
            c = g.representative_point()
            lon = c.x / W * 360 - 180
            lat = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * c.y / W))))
            hi.point("waterLabel", n, lat, lon)
            if g.area > 3e6 * METRE * METRE:
                lo.point("waterLabel", n, lat, lon)
    ways = [(e, pts(e["geometry"])) for k in ("paths", "roads") for e in load(k)] + near_hills(load("streets"))
    use = collections.Counter(q for _, p in ways for q in set(p))
    fixed = {q for q, c in use.items() if c > 1}
    for e, p in ways:
        t = e["tags"]
        h, n = t["highway"], t.get("name") or t.get("ref")
        if t.get("access") in ("private", "no") and t.get("foot") not in ("yes", "designated", "permissive"):
            if h in ("path", "footway", "steps", "cycleway", "bridleway"):
                continue
        if h in ("motorway", "trunk", "primary", "secondary"):
            hi.line("roadMajor" if h in ("motorway", "trunk") else "roadMain", n, p, fixed)
            if h != "secondary":
                lo.line("roadMajor", n, p)
        elif h in ("residential", "living_street", "pedestrian", "service"):
            hi.line("street", n, p, fixed)
        elif h in ("tertiary", "unclassified"):
            hi.line("roadMinor", n, p, fixed)
        elif h == "track":
            hi.line("track", n, p, fixed)
        else:
            faint = t.get("trail_visibility") in ("bad", "horrible", "no") or t.get("informal") == "yes"
            hi.line("pathFaint" if faint else "path", n, p, fixed)
    for e in load("streams"):
        river = e["tags"]["waterway"] == "river"
        if e["tags"].get("tunnel") in ("culvert", "yes"):
            continue
        p, n = pts(e["geometry"]), e["tags"].get("name")
        hi.line("river" if river else "stream", n, p)
        if river:
            lo.line("river", n, p)
    for e in load("walls"):
        t, p = e["tags"], pts(e["geometry"])
        if t.get("natural") == "cliff":
            hi.line("cliff", t.get("name"), p)
        else:
            m = t.get("name") == "Mourne Wall"
            hi.line("mourneWall" if m else "wall", t.get("name"), p)
    for m in load("border")[0]["members"]:
        if m["type"] == "way":
            hi.line("border", "", pts(m["geometry"]))
            lo.line("border", "", pts(m["geometry"]))
    for e in load("poi"):
        t = e["tags"]
        c = e.get("center", e)
        at = (c["lat"], c["lon"])
        if t.get("place"):
            kind = "cityLabel" if t["place"] == "city" else "placeLabel"
            hi.point(kind, t.get("name"), *at)
            if t["place"] in ("city", "town"):
                lo.point(kind, t.get("name"), *at)
        elif t.get("amenity") == "parking":
            if t.get("access") not in ("private", "no", "customers", "permit"):
                hi.point("parking", t.get("name"), *at)
        elif t.get("amenity") == "shelter" and t.get("shelter_type") not in ("public_transport", "picnic_shelter", "gazebo", "field_shelter"):
            hi.point("shelter", t.get("name"), *at)
        elif t.get("natural") == "waterfall" or t.get("waterway") == "waterfall":
            hi.point("waterfall", t.get("name"), *at)
        elif t.get("natural") == "cave_entrance":
            hi.point("cave", t.get("name"), *at)
    for e in load("peaks"):
        if e["tags"].get("information") == "guidepost":
            hi.point("guidepost", e["tags"].get("name"), e["lat"], e["lon"])
    hi.write(f"{OUT}/map12.niv")
    lo.write(f"{OUT}/map8.niv")
    print("junctions", len(fixed), collections.Counter(k for c in hi.cells.values() for k, _, _ in c))


if __name__ == "__main__":
    main()
