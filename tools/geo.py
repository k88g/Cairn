"""Shared geodesy and terrain helpers. Mirrors Core/Sources/CairnCore (Swift), so each checks the other."""
import math
import struct
import numpy as np

# Irish Grid (TM65 / EPSG:29903 family), Airy Modified 1849
A, B = 6377340.189, 6356034.447
F0, LAT0, LON0, E0, N0 = 1.000035, math.radians(53.5), math.radians(-8.0), 200000.0, 250000.0
WA, WB = 6378137.0, 6356752.314245
# OSNI/OSi published Helmert, WGS84(ETRS89) -> Ireland 1965
TX, TY, TZ = -482.530, 130.596, -564.557
RX, RY, RZ = 1.042, 0.214, 0.631
S = -8.150


def _cart(lat, lon, a, b):
    e2 = 1 - (b * b) / (a * a)
    v = a / np.sqrt(1 - e2 * np.sin(lat) ** 2)
    return v * np.cos(lat) * np.cos(lon), v * np.cos(lat) * np.sin(lon), v * (1 - e2) * np.sin(lat)


def _geod(x, y, z, a, b):
    e2 = 1 - (b * b) / (a * a)
    p = np.hypot(x, y)
    lat = np.arctan2(z, p * (1 - e2))
    for _ in range(6):
        v = a / np.sqrt(1 - e2 * np.sin(lat) ** 2)
        lat = np.arctan2(z + e2 * v * np.sin(lat), p)
    return lat, np.arctan2(y, x)


def _helmert(x, y, z, sign=1):
    s = math.radians(1 / 3600)
    rx, ry, rz, m = sign * RX * s, sign * RY * s, sign * RZ * s, 1 + sign * S * 1e-6
    return (sign * TX + m * x - rz * y + ry * z,
            sign * TY + rz * x + m * y - rx * z,
            sign * TZ - ry * x + rx * y + m * z)


def _meridional(lat):
    n = (A - B) / (A + B)
    d, s = lat - LAT0, lat + LAT0
    return B * F0 * ((1 + n + 1.25 * n**2 + 1.25 * n**3) * d
                     - (3 * n + 3 * n**2 + 21 / 8 * n**3) * np.sin(d) * np.cos(s)
                     + (15 / 8 * n**2 + 15 / 8 * n**3) * np.sin(2 * d) * np.cos(2 * s)
                     - 35 / 24 * n**3 * np.sin(3 * d) * np.cos(3 * s))


def to_grid(lat, lon):
    """WGS84 degrees -> Irish Grid easting, northing (metres)."""
    lat, lon = np.radians(np.asarray(lat, float)), np.radians(np.asarray(lon, float))
    lat, lon = _geod(*_helmert(*_cart(lat, lon, WA, WB)), A, B)
    e2 = 1 - (B * B) / (A * A)
    sn, cs, tn = np.sin(lat), np.cos(lat), np.tan(lat)
    v = A * F0 / np.sqrt(1 - e2 * sn**2)
    r = A * F0 * (1 - e2) / (1 - e2 * sn**2) ** 1.5
    h2 = v / r - 1
    d = lon - LON0
    n = (_meridional(lat) + N0 + v / 2 * sn * cs * d**2
         + v / 24 * sn * cs**3 * (5 - tn**2 + 9 * h2) * d**4
         + v / 720 * sn * cs**5 * (61 - 58 * tn**2 + tn**4) * d**6)
    e = (E0 + v * cs * d + v / 6 * cs**3 * (v / r - tn**2) * d**3
         + v / 120 * cs**5 * (5 - 18 * tn**2 + tn**4 + 14 * h2 - 58 * tn**2 * h2) * d**5)
    return e, n


def grid_ref(e, n, digits=5):
    letters = "ABCDEFGHJKLMNOPQRSTUVWXYZ"
    sq = letters[(4 - int(n // 100000)) * 5 + int(e // 100000)]
    k = 10 ** (5 - digits)
    return f"{sq} {int(e % 100000 // k):0{digits}d} {int(n % 100000 // k):0{digits}d}"


def dist(lat1, lon1, lat2, lon2):
    """Great-circle metres."""
    p = np.radians
    a = np.sin(p(lat2 - lat1) / 2) ** 2 + np.cos(p(lat1)) * np.cos(p(lat2)) * np.sin(p(lon2 - lon1) / 2) ** 2
    return 2 * 6371008.8 * np.arcsin(np.sqrt(a))


class Terrain:
    """NIT1 file: magic, cols, rows, originE, originN, cell (int32 LE), then int16 decimetres.
    Rows run south to north; origin is the centre of the south-west cell; -32768 is no data."""

    def __init__(self, path):
        with open(path, "rb") as f:
            magic, self.cols, self.rows, self.e0, self.n0, self.cell = struct.unpack("<4s5i", f.read(24))
            assert magic == b"NIT1"
            self.z = np.frombuffer(f.read(), "<i2").reshape(self.rows, self.cols)

    @staticmethod
    def write(path, z, e0, n0, cell):
        d = np.where(np.isnan(z), -32768, np.round(z * 10)).astype("<i2")
        with open(path, "wb") as f:
            f.write(struct.pack("<4s5i", b"NIT1", z.shape[1], z.shape[0], e0, n0, cell))
            f.write(d.tobytes())

    def at(self, e, n):
        e, n = np.atleast_1d(e).astype(float), np.atleast_1d(n).astype(float)
        x, y = (e - self.e0) / self.cell, (n - self.n0) / self.cell
        i, j = np.floor(x).astype(int), np.floor(y).astype(int)
        ok = (i >= 0) & (j >= 0) & (i < self.cols - 1) & (j < self.rows - 1)
        i, j = np.where(ok, i, 0), np.where(ok, j, 0)
        fx, fy = x - i, y - j
        a, b, c, d = self.z[j, i], self.z[j, i + 1], self.z[j + 1, i], self.z[j + 1, i + 1]
        ok &= (a > -32768) & (b > -32768) & (c > -32768) & (d > -32768)
        v = ((a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy) / 10
        return np.where(ok, v, np.nan)
