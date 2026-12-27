"""Looks for openly licensed photos that name each peak, on Wikimedia Commons (which also holds Geograph photos).

Writes data/raw/photos/candidates.json, thumbnails, and contact sheets. A person or Claude must look at the sheets
and list accepted files in tools/photos.json. Nothing reaches the app without that check.
"""
import html
import json
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from PIL import Image, ImageDraw, ImageFont
from build_atlas import norm
from geo import dist

DIR = "data/raw/photos"
UA = {"User-Agent": "ni-hill-data/0.1 (non-commercial atlas)"}
API = "https://commons.wikimedia.org/w/api.php?"
FREE = re.compile(r"^(cc0|cc by(-sa)? [\d.]+.*|public domain|pd.*|geograph)", re.I)


LAST = [0.0]


def get(url, tries=6, pause=1.1):
    """One request at a time, spaced out, and as long a wait as the server asks for."""
    for i in range(tries):
        time.sleep(max(0, LAST[0] + pause - time.time()))
        LAST[0] = time.time()
        try:
            return urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30).read()
        except urllib.error.HTTPError as e:
            if i == tries - 1 or e.code not in (429, 503):
                raise
            wait = int(e.headers.get("Retry-After") or 20 * (i + 1))
            print("asked to wait", wait, flush=True)
            time.sleep(wait + 2)


def info(params):
    q = dict(action="query", format="json", prop="imageinfo|coordinates", iiprop="url|extmetadata|size|mime", colimit="max", **{"iiurlwidth": 480, **params})
    r = json.loads(get(API + urllib.parse.urlencode(q)))
    return list(r.get("query", {}).get("pages", {}).values())


def clean(s):
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", s or ""))).strip()


def look(p):
    key = norm(p["name"])
    pages = {}
    base = re.sub(r"\b(North|South|East|West|NE) (Top|Tor)$|\(.*\)", "", p["name"]).strip()
    for k, q in enumerate((dict(generator="geosearch", ggscoord=f"{p['lat']}|{p['lon']}", ggsradius=1500, ggslimit=60, ggsnamespace=6),
              dict(generator="search", gsrsearch=f'intitle:"{base}"', gsrnamespace=6, gsrlimit=40))):
        # The name search is only needed where searching around the summit found too little.
        if k and sum(key in norm(t) for t in pages) >= 3:
            break
        try:
            for g in info(q):
                pages[g["title"]] = g
        except Exception as e:
            print(p["name"], e)
    out = []
    for t, g in pages.items():
        i = (g.get("imageinfo") or [{}])[0]
        m = i.get("extmetadata", {})
        val = lambda k: clean(m.get(k, {}).get("value"))
        lic = val("LicenseShortName")
        title = re.sub(r"^File:|\.\w+$", "", t)
        text = norm(title)
        if key not in text or not FREE.match(lic) or i.get("mime") != "image/jpeg" or min(i.get("width", 0), i.get("height", 0)) < 420:
            continue
        c = (g.get("coordinates") or [None])[0]
        d = float(dist(p["lat"], p["lon"], c["lat"], c["lon"])) if c else None
        if d is None and p["range"] not in ("mournes", "gullion", "belfast") or d and d > 15000:
            continue
        # A view OF the hill beats a view FROM it. "from <this hill>" shows something else.
        frm = re.search(r"\b(from|below|off|near)\b.*" + re.escape(base.split()[-1]), title, re.I)
        score = (i["width"] >= i["height"]) * 2 + (text.startswith(key)) * 3 - (3 if frm else 0) + (i["width"] >= 1000) - (d or 4000) / 6000
        out.append(dict(title=t, page=i["descriptionurl"], thumb=i["thumburl"], width=i["width"], height=i["height"], licence=lic,
                        licenceUrl=val("LicenseUrl"), author=val("Artist")[:120], distance=d and round(d), desc=val("ImageDescription")[:200], score=round(score, 2)))
    return p, sorted(out, key=lambda x: -x["score"])[:4]


def main():
    os.makedirs(DIR + "/thumb", exist_ok=True)
    pk = [p for p in json.load(open("MapData/atlas.json", encoding="utf8"))["peaks"] if p["kind"] == "hill"]
    found = []
    for p in pk:
        found.append(look(p))
        print(p["name"], len(found[-1][1]), flush=True)
    found = [f for f in found if f[1]]
    n, jobs, res = 0, [], []
    for p, cs in found:
        for c in cs:
            n += 1
            c.update(n=n, peak=p["id"], name=p["name"])
            jobs.append(c)
            res.append(c)

    def fetch(c):
        f = f"{DIR}/thumb/{c['n']}.jpg"
        try:
            open(f, "wb").write(get(c["thumb"], pause=0.4))
        except Exception as e:
            print("thumb", c["n"], e)

    for c in jobs:
        fetch(c)
    json.dump(res, open(f"{DIR}/candidates.json", "w", encoding="utf8"), ensure_ascii=False, indent=1)
    font = ImageFont.truetype("arial.ttf", 13)
    per = 30
    for s in range(0, len(res), per):
        im = Image.new("RGB", (1500, 1240), "white")
        d = ImageDraw.Draw(im)
        for k, c in enumerate(res[s:s + per]):
            x, y = k % 6 * 250, k // 6 * 248
            try:
                t = Image.open(f"{DIR}/thumb/{c['n']}.jpg")
                t.thumbnail((244, 196))
                im.paste(t, (x + 3, y + 3))
            except Exception:
                pass
            title = c["title"][5:-4]
            d.text((x + 4, y + 200), f"{c['n']} [{c['name']}]"[:36], "red", font)
            d.text((x + 4, y + 214), title[:38], "black", font)
            d.text((x + 4, y + 228), title[38:76] + f" {c['distance']}m", "black", font)
        im.save(f"{DIR}/sheet{s // per + 1}.jpg", quality=80)
    print("peaks with candidates", len(found), "of", len(pk), "photos", len(res))


if __name__ == "__main__":
    main()
