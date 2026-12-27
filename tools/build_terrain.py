"""OSNI Open Data height grids -> compact .nit terrain files.

  python tools/build_terrain.py 50                       all of Northern Ireland, 50 m
  python tools/build_terrain.py 10 mourne10 E0 N0 E1 N1  one area, 10 m, from data/raw/dtm10/*.zip
"""
import os
import re
import sys
import zipfile
from concurrent.futures import ProcessPoolExecutor
import numpy as np
from geo import Terrain

OUT = "MapData"


def parse(raw):
    raw = raw.replace(b"\r", b"")
    if raw[:1].isalpha() or raw[:1] == b'"':
        raw = raw[raw.index(b"\n") + 1:]
    v = np.array(re.split(rb"[,\s]+", raw.strip()), dtype="S16").astype(float)
    return v.reshape(-1, 3)


def sheet(job):
    path, name = job
    with zipfile.ZipFile(path) as z:
        return name, parse(z.read(name))


def fill(points, e0, n0, cols, rows, cell, grid):
    i = np.round((points[:, 0] - e0) / cell).astype(int)
    j = np.round((points[:, 1] - n0) / cell).astype(int)
    ok = (i >= 0) & (j >= 0) & (i < cols) & (j < rows) & (points[:, 2] > -50) & (points[:, 2] < 1000)
    grid[j[ok], i[ok]] = points[ok, 2]


def main():
    os.makedirs(OUT, exist_ok=True)
    if sys.argv[1] == "50":
        v = np.loadtxt("data/raw/dtm50/OSNI_OpenData_50m_DTM.csv", delimiter=",", skiprows=1)
        e0, n0 = int(v[:, 0].min()), int(v[:, 1].min())
        cols, rows = int((v[:, 0].max() - e0) / 50) + 1, int((v[:, 1].max() - n0) / 50) + 1
        g = np.full((rows, cols), np.nan)
        fill(v, e0, n0, cols, rows, 50, g)
        Terrain.write(f"{OUT}/ni50.nit", g, e0, n0, 50)
    else:
        name, e0, n0, e1, n1 = sys.argv[2], *map(int, sys.argv[3:7])
        cols, rows = (e1 - e0) // 10 + 1, (n1 - n0) // 10 + 1
        g = np.full((rows, cols), np.nan)
        jobs = []
        for f in os.listdir("data/raw/dtm10"):
            if f.endswith(".zip"):
                p = f"data/raw/dtm10/{f}"
                jobs += [(p, n) for n in zipfile.ZipFile(p).namelist() if n.endswith(".txt")]
        with ProcessPoolExecutor(4) as ex:
            for n, v in ex.map(sheet, jobs):
                off = np.unique(np.round(v[:200, 0] % 10, 2))
                print(n, len(v), "E", v[:, 0].min(), v[:, 0].max(), "N", v[:, 1].min(), v[:, 1].max(),
                      "Z", v[:, 2].min(), v[:, 2].max(), "offset", off[:3], flush=True)
                fill(v, e0, n0, cols, rows, 10, g)
        Terrain.write(f"{OUT}/{name}.nit", g, e0, n0, 10)
    print("grid", e0, n0, cols, rows, "filled %.1f%%" % (100 * np.mean(~np.isnan(g))), "max", np.nanmax(g))


if __name__ == "__main__":
    main()
