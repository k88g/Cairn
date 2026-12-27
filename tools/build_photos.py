"""Downloads the photos accepted in tools/photos.json and writes MapData/photos.json with their credits.

tools/photos.json maps a peak id to the Commons file titles that were looked at and accepted, best first.
"""
import io
import json
import os
import re
import sys
from PIL import Image, ImageOps
from find_photos import FREE, clean, get, info

OUT = "MapData"


def main():
    want = json.load(open("tools/photos.json", encoding="utf8"))
    titles = sorted({t for ts in want.values() for t in ts})
    meta = {}
    for i in range(0, len(titles), 40):
        for g in info(dict(titles="|".join(titles[i:i + 40]), iiurlwidth=1280)):
            meta[g["title"]] = g
    os.makedirs("data/raw/photos/full", exist_ok=True)
    out, bad = {}, []
    for pid, ts in want.items():
        for t in ts:
            g = meta.get(t, {})
            i = (g.get("imageinfo") or [None])[0]
            m = (i or {}).get("extmetadata", {})
            val = lambda k: clean(m.get(k, {}).get("value"))
            if not i or not FREE.match(val("LicenseShortName")) or not val("Artist"):
                bad.append(t)
                continue
            raw = f"data/raw/photos/full/{g['pageid']}.jpg"
            if not os.path.exists(raw):
                b = get(i["thumburl"], pause=4)
                open(raw, "wb").write(b)
            name = f"photo-{g['pageid']}.jpg"
            im = ImageOps.exif_transpose(Image.open(raw)).convert("RGB")
            im.thumbnail((1200, 1200), Image.LANCZOS)
            im.save(f"{OUT}/{name}", quality=78, optimize=True, progressive=True)
            title = re.sub(r"\s*-\s*geograph\.org\.uk.*$", "", re.sub(r"^File:|\.\w+$", "", t))
            out.setdefault(pid, []).append(dict(file=name, title=title, author=val("Artist"), licence=val("LicenseShortName"),
                                                licenceUrl=val("LicenseUrl") or None, page=i["descriptionurl"]))
    json.dump(out, open(f"{OUT}/photos.json", "w", encoding="utf8"), ensure_ascii=False, indent=0)
    keep = {p["file"] for ps in out.values() for p in ps}
    for f in os.listdir(OUT):
        if f.startswith("photo-") and f not in keep:
            os.remove(f"{OUT}/{f}")
    size = sum(os.path.getsize(f"{OUT}/{f}") for f in keep)
    print(f"{len(out)} hills, {len(keep)} photos, {size / 1e6:.1f} MB. Refused: {bad}")


if __name__ == "__main__":
    sys.exit(main())