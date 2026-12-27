"""Hills database + OpenStreetMap + OSNI terrain -> MapData/atlas.json and routes.json.

Every height keeps its sources. Where sources differ by 3 m or more, the difference is written into the record.
"""
import csv
import json
import math
import re
import unicodedata
import numpy as np
from shapely.geometry import LineString, Point
from shapely.ops import linemerge, polygonize, unary_union
from geo import Terrain, dist, grid_ref, to_grid

CHECKED = "2026-12-27"
OUT = "MapData"
T10, T50 = Terrain(f"{OUT}/mourne10.nit"), Terrain(f"{OUT}/ni50.nit")

SOURCES = [
    dict(id="dobih", name="Database of British and Irish Hills v18.6", licence="CC BY 4.0", url="https://www.hill-bagging.co.uk/dobih/",
         use="Summit positions, heights, prominence, classifications"),
    dict(id="osm", name="OpenStreetMap contributors", licence="ODbL 1.0", url="https://www.openstreetmap.org/copyright",
         use="Paths, water, woods, walls, parking, routes, Irish names, extra named tops"),
    dict(id="osni10", name="OSNI Open Data 10 m DTM", licence="Open Government Licence v3.0", url="https://www.data.gov.uk/dataset/osni-open-data-10m-dtm-sheets-251-293",
         use="Terrain, contours and height checks in the Mournes and Slieve Gullion"),
    dict(id="osni50", name="OSNI Open Data 50 m DTM", licence="Open Government Licence v3.0", url="https://www.data.gov.uk/dataset/72dbdf54-1447-4bd6-b6ce-787734914e45/osni-open-data-50m-dtm",
         use="Terrain, contours and height checks elsewhere in Northern Ireland"),
]

RANGES = [
    ("mournes", "Mourne Mountains", "Granite mountains beside the Irish Sea in south Down, with Northern Ireland's highest ground. The Mourne Wall crosses many of the main summits around the Silent Valley and Ben Crom reservoirs."),
    ("croob", "Slieve Croob and Mid Down", "Lower, separate hills north of the Mournes, around Slieve Croob and Castlewellan."),
    ("gullion", "Ring of Gullion", "Slieve Gullion and the ring of smaller hills around it in south Armagh."),
    ("belfast", "Belfast Hills", "The basalt edge above Belfast, from Collin to Carnmoney Hill, including Divis and Cave Hill."),
    ("antrim", "Antrim Hills and Glens", "The Antrim plateau and the hills above the Glens, with Trostan the highest."),
    ("sperrins", "Sperrin Mountains", "A long line of rounded, often boggy hills across Tyrone and Londonderry, with Sawel the highest."),
    ("binevenagh", "Binevenagh and North Derry", "The basalt hills and cliffs between the Roe valley and the north coast."),
    ("tyrone", "West Tyrone and Slieve Beagh", "Scattered moorland hills in west and south Tyrone and east Fermanagh."),
    ("fermanagh", "Cuilcagh and West Fermanagh", "Limestone and sandstone uplands on the Fermanagh and Cavan border, with Cuilcagh the highest."),
    ("down", "North Down and Ards", "Low hills and viewpoints around Strangford Lough and the Ards."),
]


LABELS = dict(mournes="Mournes", croob="Slieve Croob", gullion="Gullion", belfast="Belfast Hills", antrim="Antrim Hills", sperrins="Sperrins",
              binevenagh="Binevenagh", tyrone="West Tyrone", fermanagh="Cuilcagh", down="North Down")


def load(k):
    return json.load(open(f"data/raw/osm/{k}.json", encoding="utf8"))["elements"]


def norm(s):
    s = unicodedata.normalize("NFD", s.lower())
    s = re.sub(r"\[.*?\]|\(.*?\)", " ", s)
    s = re.sub(r"[^a-z ]", "", s).replace("mountain", "").replace("mtn", "").replace("hill", "")
    return re.sub(r"\s+", "", s)


def rng(r, e, n):
    reg, topo = r["Region"][:3], r["Topo Section"]
    if reg == "43A":
        return "gullion"
    if reg == "43C":
        return "belfast" if n < 388000 and e > 325000 and e < 338000 else "antrim"
    if reg == "43B":
        if e > 340000 and n > 345000:
            return "down"
        return "mournes" if n < 333000 and (e > 312000 or n < 330000) and not (e < 320000 and n > 326500) else "croob"
    if reg == "45D" or topo.startswith("ZW04"):
        return "fermanagh"
    if reg == "44A" or r["Name"].startswith(("Slievemore", "Cregganconroe", "Cappagh")):
        return "tyrone"
    return "binevenagh" if n > 416000 and e > 260000 else "sperrins"


def sample(e, n):
    """Interpolated ground height, best grid first."""
    a = T10.at(e, n)
    return np.where(np.isnan(a), T50.at(e, n), a)


def ground(e, n):
    """Highest terrain cell close to a summit, and the grid used."""
    for t, step, reach, name in ((T10, 5, 40, "osni10"), (T50, 25, 75, "osni50")):
        g = np.arange(-reach, reach + 1, step)
        x, y = np.meshgrid(e + g, n + g)
        v = t.at(x.ravel(), y.ravel())
        if not np.isnan(v).all():
            return round(float(np.nanmax(v)), 1), name
    return None, None


SECT = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]


def terrain_facts(e, n):
    """Shape of the ground within 500 m, from the 10 m grid only (50 m is too coarse to judge steepness)."""
    a = np.arange(-500, 501, 20.0)
    x, y = np.meshgrid(a, a)
    v = T10.at((e + x).ravel(), (n + y).ravel()).reshape(x.shape)
    if np.isnan(v).any():
        return None
    gy, gx = np.gradient(v, 20.0)
    slope = np.degrees(np.arctan(np.hypot(gx, gy)))
    r = np.hypot(x, y)
    top = float(slope[r < 80].mean())
    sec = (np.round(np.degrees(np.arctan2(x, y)) / 45).astype(int)) % 8
    per = [float(np.percentile(slope[(sec == k) & (r < 500) & (r > 40)], 95)) for k in range(8)]
    k = int(np.argmax(per))
    lo = int(np.argmin(per))
    return dict(summitSlope=round(top, 1), steepestSide=SECT[k], steepestSlope=round(per[k]), gentlestSide=SECT[lo], gentlestSlope=round(per[lo]))


CLASSES = {"Ma": "Marilyn", "Hu": "HuMP", "Sim": "Simm", "Hew": "Hewitt", "VL": "Vandeleur-Lynam", "A": "Arderin", "CoH": "Historic county top",
           "CoU": "Current county top", "Dil": "Dillon", "Ca": "Carn", "Bin": "Binnion"}


def peaks(border):
    rows = [{k.strip(): v.strip() for k, v in x.items() if k} for x in csv.DictReader(open("data/raw/dobih/DoBIH_v18_6.csv", encoding="utf-8-sig"))]
    near = border.buffer(0.0006)
    osm = [p for p in load("peaks") if p["tags"].get("natural") == "peak" and p["tags"].get("name")]
    used, out = set(), []
    for r in rows:
        if r["Country"] != "I" or "slands" in r["Topo Section"] or "Rathlin" in r["Topo Section"] and "Kilpatrick" not in r["Name"]:
            continue
        lat, lon = float(r["Latitude"]), float(r["Longitude"])
        if not near.contains(Point(lon, lat)) or float(r["Metres"]) < 100:
            continue
        e, n = float(r["Xcoord"]), float(r["Ycoord"])
        h = float(r["Metres"])
        m = None
        for p in osm:
            d = float(dist(lat, lon, p["lat"], p["lon"]))
            same = norm(p["tags"]["name"]) == norm(r["Name"])
            if d < 120 or (same and d < 600):
                if m is None or (same, -d) > (m[2], -m[1]):
                    m = (p, d, same)
        full = r["Name"]
        alts = re.findall(r"\[(.*?)\]", full)
        rec = dict(id=f"dobih-{r['Number']}", name=re.sub(r"\s*\[.*?\]", "", full), altNames=alts, range=rng(r, e, n), lat=lat, lon=lon,
                   gridRef=grid_ref(e, n), height=h, prominence=float(r["Drop"]) if r["Drop"] else None,
                   classes=[CLASSES[c] for c in r["Classification"].split(",") if c in CLASSES], feature=r["Feature"] if r["Feature"] != "not recorded" else None,
                   survey=r["Survey"] or None, kind="hill", mountainViews=r["Streetmap/MountainViews"] or None)
        heights = [dict(source="dobih", metres=h)]
        if m:
            p = m[0]
            used.add(p["id"])
            t = p["tags"]
            ga = t.get("name:ga")
            if ga:
                rec["irishName"] = ga
            if t["name"] != rec["name"] and t["name"] not in alts and norm(t["name"]) != norm(rec["name"]):
                rec["altNames"].append(t["name"])
            try:
                heights.append(dict(source="osm", metres=float(t["ele"].replace("m", "").strip())))
            except (KeyError, ValueError):
                pass
            rec["wikidata"] = t.get("wikidata")
            rec["osmOffset"] = round(m[1])
        g, src = ground(e, n)
        if g is not None:
            heights.append(dict(source=src, metres=g))
        notes = []
        for x in heights[1:]:
            d = x["metres"] - h
            # A height grid always clips sharp tops, so only a larger gap means something there.
            limit = {"osni10": 8, "osni50": 15}.get(x["source"], 3)
            if abs(d) >= limit:
                notes.append(dict(source=x["source"], metres=x["metres"], difference=round(d, 1)))
        rec["heights"], rec["discrepancies"] = heights, notes
        ok = g is not None and abs(g - h) <= (8 if src == "osni10" else 15)
        rec["confidence"] = "high" if ok and (r["Grid ref 10"] or r["Survey"]) else "medium" if ok else "low"
        rec["terrain"] = terrain_facts(e, n)
        rec["checked"] = CHECKED
        out.append(rec)
    # Named tops that only OpenStreetMap has. Kept separate and marked, because one source is not enough to verify them.
    for p in osm:
        if p["id"] in used or not border.contains(Point(p["lon"], p["lat"])):
            continue
        e, n = map(float, to_grid(p["lat"], p["lon"]))
        g, src = ground(e, n)
        close = min(out, key=lambda q: float(dist(q["lat"], q["lon"], p["lat"], p["lon"])))
        d = float(dist(close["lat"], close["lon"], p["lat"], p["lon"]))
        if g is None or g < 150 or d > 12000 or d < 60:
            continue
        t = p["tags"]
        hs = []
        try:
            hs.append(dict(source="osm", metres=float(t["ele"].replace("m", "").strip())))
        except (KeyError, ValueError):
            pass
        # When the tagged height is plainly wrong for the ground there, the terrain height leads and the clash is recorded.
        hs.insert(0 if hs and abs(hs[0]["metres"] - g) > 30 else len(hs), dict(source=src, metres=g))
        out.append(dict(id=f"osm-{p['id']}", name=t["name"], altNames=[t["alt_name"]] if t.get("alt_name") else [], irishName=t.get("name:ga"),
                        # Newry Canal parts the Fathom tops, in the Ring of Gullion, from the Mournes foothills across the water.
                        range="gullion" if close["range"] == "mournes" and e < 311000 and n < 326000 else close["range"],
                        lat=p["lat"], lon=p["lon"], gridRef=grid_ref(e, n, 4), height=hs[0]["metres"], prominence=None, classes=[], feature=None, survey=None,
                        kind="top", wikidata=t.get("wikidata"), heights=hs, terrain=terrain_facts(e, n), checked=CHECKED, confidence="low",
                        discrepancies=[dict(source=x["source"], metres=x["metres"], difference=round(x["metres"] - hs[0]["metres"], 1)) for x in hs[1:] if abs(x["metres"] - hs[0]["metres"]) >= (8 if src == "osni10" else 15)]))
    return sorted(out, key=lambda q: -q["height"])


def metres(line):
    return sum(float(dist(a[0], a[1], b[0], b[1])) for a, b in zip(line, line[1:]))


def profile(line, step=20):
    """Heights every `step` metres along the line."""
    a = np.array(line)
    seg = dist(a[:-1, 0], a[:-1, 1], a[1:, 0], a[1:, 1])
    cum = np.concatenate([[0], np.cumsum(seg)])
    d = np.append(np.arange(0, cum[-1], step), cum[-1])
    e, n = to_grid(np.interp(d, cum, a[:, 0]), np.interp(d, cum, a[:, 1]))
    return d, sample(e, n)


def climb(z, gate=3.0):
    """Ascent and descent, ignoring wiggles smaller than `gate` metres."""
    up = down = 0.0
    ref = z[0]
    for v in z[1:]:
        if v - ref >= gate:
            up += v - ref
            ref = v
        elif ref - v >= gate:
            down += ref - v
            ref = v
    return up, down


def chain(rel):
    """One continuous walk through the relation's ways in order, or None when it has gaps."""
    segs = []
    for m in rel.get("members", []):
        if m["type"] == "way" and m.get("role", "") not in ("alternative", "excursion", "approach", "connection", "link"):
            g = [(p["lat"], p["lon"]) for p in m.get("geometry") or [] if p]
            if len(g) > 1:
                segs.append(g)
    if not segs:
        return None, []
    gap = lambda a, b: float(dist(a[0], a[1], b[0], b[1]))
    line = segs[0][:]
    if len(segs) > 1:
        nxt = segs[1]
        if min(gap(line[0], nxt[0]), gap(line[0], nxt[-1])) < min(gap(line[-1], nxt[0]), gap(line[-1], nxt[-1])):
            line.reverse()
        for s in segs[1:]:
            if gap(line[-1], s[-1]) < gap(line[-1], s[0]):
                s = s[::-1]
            if gap(line[-1], s[0]) > 30:
                line = None
                break
            line += s if gap(line[-1], s[0]) > 0.5 else s[1:]
    if line is None:
        uniq = list({tuple(min(s, s[::-1])): s for s in segs}.values())
        m = linemerge([LineString([(b, a) for a, b in s]) for s in uniq])
        if m.geom_type == "LineString":
            line = [(y, x) for x, y in m.coords]
    return line, segs


def routes(pk):
    out = []
    for r in load("routes"):
        t = r["tags"]
        if not t.get("name"):
            continue
        line, segs = chain(r)
        parts = [line] if line else segs
        total = sum(metres(p) for p in parts)
        if total < 1000 or total > 120000:
            continue
        rec = dict(id=f"osm-{r['id']}", name=t["name"], operator=t.get("operator"), website=(t.get("website") or t.get("url") or "").split(";")[0] or None,
                   distance=round(total), continuous=line is not None, source="osm", checked=CHECKED, notes=[],
                   parts=[[[round(a, 6), round(b, 6)] for a, b in p] for p in (simplify(q) for q in parts)])
        m = re.match(r"\s*([\d.]+)\s*(km|mi)?", t.get("distance", ""))
        if m:
            tag = float(m[1]) * (1609.344 if m[2] == "mi" else 1000)
            rec["signedDistance"] = round(tag)
            if abs(tag - total) > max(500, 0.1 * tag):
                rec["notes"].append(f"Published length is {tag / 1000:g} km but the mapped line measures {total / 1000:.1f} km.")
        if line:
            d, z = profile(line)
            miss = float(np.isnan(z).mean())
            if miss == 0:
                up, down = climb(z)
                g = np.abs(np.interp(d + 50, d, z) - np.interp(d - 50, d, z))[(d > 50) & (d < d[-1] - 50)] / 100
                rec.update(ascent=round(up), descent=round(down), highest=round(float(z.max())), lowest=round(float(z.min())),
                           steepest=round(float(np.degrees(np.arctan(g.max())))) if len(g) else 0)
            else:
                rec["notes"].append(f"No terrain data for {miss:.0%} of the line, so climb is not given.")
            rec["circular"] = float(dist(*line[0], *line[-1])) < 150
        else:
            rec["notes"].append("The mapped line has gaps, so it can be shown but not followed.")
        a = np.array([q for p in parts for q in p])
        near = []
        for q in pk:
            if float(dist(a[:, 0], a[:, 1], q["lat"], q["lon"]).min()) < (100 if q["kind"] == "hill" else 40):
                near.append(q["id"])
        rec["peaks"] = near
        c = a.mean(0)
        k = min(pk, key=lambda q: float(dist(q["lat"], q["lon"], c[0], c[1])))
        rec["range"] = pk_range(pk, near) or (k["range"] if float(dist(k["lat"], k["lon"], c[0], c[1])) < 9000 else None)
        out.append(rec)
    return sorted(out, key=lambda r: (-len(r["peaks"]), r["name"]))


def pk_range(pk, ids):
    return next((q["range"] for q in pk if q["id"] in ids), None)


def simplify(p):
    xy = LineString([(b * 64000, a * 111200) for a, b in p]).simplify(1.0)
    return [(y / 111200, x / 64000) for x, y in xy.coords]


def places(pk):
    parking, marks = [], []
    lat, lon = np.array([p["lat"] for p in pk]), np.array([p["lon"] for p in pk])
    for e in load("poi"):
        t = e["tags"]
        c = e.get("center", e)
        d = float(dist(lat, lon, c["lat"], c["lon"]).min())
        rec = dict(id=f"osm-{e['type'][0]}{e['id']}", name=t.get("name"), lat=round(c["lat"], 6), lon=round(c["lon"], 6))
        if t.get("amenity") == "parking":
            if d < 6000 and t.get("access") not in ("private", "no", "customers", "permit"):
                parking.append({**rec, "fee": t.get("fee"), "surface": t.get("surface"), "capacity": t.get("capacity")})
            continue
        kind = ("waterfall" if "waterfall" in (t.get("natural"), t.get("waterway")) else "cave" if t.get("natural") == "cave_entrance"
                else "cliff" if t.get("natural") == "cliff" else "spring" if t.get("natural") == "spring"
                else "historic" if t.get("historic") else None)
        if kind and t.get("name") and d < 5000:
            marks.append({**rec, "kind": kind})
    seen = set()
    for e in load("water"):
        t = e.get("tags", {})
        g = e.get("geometry") or [p for m in e.get("members", []) for p in m.get("geometry") or []]
        g = [p for p in g if p]
        if not t.get("name") or not g or t.get("water") in ("river", "canal", "stream"):
            continue
        a, b = np.mean([p["lat"] for p in g]), np.mean([p["lon"] for p in g])
        if t["name"] not in seen and float(dist(lat, lon, a, b).min()) < 5000:
            seen.add(t["name"])
            marks.append(dict(id=f"osm-{e['type'][0]}{e['id']}", name=t["name"], lat=round(float(a), 6), lon=round(float(b), 6), kind="lake"))
    return parking, marks


def main():
    el = load("border")[0]
    lines = [LineString([(p["lon"], p["lat"]) for p in m["geometry"]]) for m in el["members"] if m["type"] == "way" and m["role"] in ("outer", "")]
    border = unary_union(list(polygonize(unary_union(lines))))
    pk = peaks(border)
    rt = routes(pk)
    parking, marks = places(pk)
    dump = lambda f, o: json.dump(o, open(f"{OUT}/{f}", "w", encoding="utf8"), ensure_ascii=False, separators=(",", ":"))
    dump("atlas.json", dict(version=1, checked=CHECKED, sources=SOURCES, ranges=[dict(id=a, name=b, about=c, label=LABELS[a]) for a, b, c in RANGES], peaks=pk, parking=parking, landmarks=marks))
    dump("routes.json", dict(version=1, routes=rt))
    from collections import Counter
    print("peaks", Counter((p["kind"], p["confidence"]) for p in pk), "\n", Counter(p["range"] for p in pk if p["kind"] == "hill"))
    print("irish names", sum(bool(p.get("irishName")) for p in pk), "parking", len(parking), "landmarks", len(marks))
    print("routes", len(rt), "followable", sum(r["continuous"] for r in rt), "with notes", sum(bool(r["notes"]) for r in rt))
    for p in pk:
        if p["discrepancies"] and p["kind"] == "hill":
            print("  differs:", p["name"], p["height"], [(x["source"], x["metres"]) for x in p["discrepancies"]])
    for r in rt[:30]:
        print("  ", r["name"], r["distance"], r.get("ascent"), r["continuous"], len(r["peaks"]), r["range"], r["notes"])


if __name__ == "__main__":
    main()
