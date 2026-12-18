"""
elevation_tiles.py — read a body's elevation as the tile service serves it (read only)
=======================================================================================

Tiles live at ``<server>/<planet>/<version>/n<nside>/f<shard>/f<ipix>.bin``: a DSTL envelope (magic, CRC32, flags;
bit 0 = zlib) around ``tile_res²`` normalised u16 samples, row by row. A tile the shard's ``present.bin`` does not
announce is rebuilt the way the client does it: the matching quarter of its parent, upsampled bilinearly.

Every downloaded tile is kept in a disk cache of this tool's own (``--cache``). It is never the game's ``user://``
cache: a tool that wrote there could leave the game reading tiles of another map version.

Conventions (copied from scenes/planet/healpix.gd and planet_data.gd):
    HEALPix NESTED, 12 faces; within a face ix = even bits, iy = odd bits of the local number;
    sample (row r, column c) of tile (ix, iy) at level n: fx = ix + (c + 0.5) / tr, fy = iy + (r + 0.5) / tr;
    direction = (sinθ cosφ, z, -sinθ sinφ); lon = atan2(-d.z, d.x), lat = asin(d.y).
"""

import http.client
import json
import math
import os
import struct
import tempfile
import threading
import time
import zlib
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import urlsplit

import numpy as np

DEFAULT_SERVER = "https://planettech.dyingstar-game.space"
# Outside the game's user:// cache on purpose (see the module docstring).
DEFAULT_CACHE = os.path.join(tempfile.gettempdir(), "ds_shore_cliffs_tiles")
SHARD = 4096
JRLL = np.array([2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4])
JPLL = np.array([1, 3, 5, 7, 0, 2, 4, 6, 1, 3, 5, 7])

_tl = threading.local()


def http_get(url, tries=5):
    """GET over one HTTPS connection kept open per thread (no TLS handshake per tile).

    Returns ``(200, body)`` or ``(404, b"")``; anything else is retried, then raises.
    """
    u = urlsplit(url)
    err = None
    for k in range(tries):
        try:
            c = getattr(_tl, "conn", None)
            if c is None:
                c = _tl.conn = http.client.HTTPSConnection(u.netloc, timeout=30)
            c.request("GET", u.path, headers={"Connection": "keep-alive"})
            r = c.getresponse()
            body = r.read()
            if r.status == 200:
                return 200, body
            if r.status == 404:
                return 404, b""
            err = "HTTP %d" % r.status
        except Exception as e:  # network error: reopen the connection
            err = e
            try:
                _tl.conn.close()
            except Exception:
                pass
            _tl.conn = None
        time.sleep(0.5 * (k + 1))
    raise RuntimeError("%s: %s" % (url, err))


def unpack_dstl(blob):
    """The payload of a DSTL tile envelope (checked against its CRC32, inflated if flagged)."""
    magic, crc, flags = struct.unpack("<4sII", blob[:12])
    assert magic == b"DSTL", "not a tile"
    pay = blob[12:]
    assert (zlib.crc32(pay) & 0xFFFFFFFF) == crc, "CRC"
    return zlib.decompress(pay) if flags & 1 else pay


def compress_bits(v):
    """Even bits of v packed together (NESTED local number -> ix)."""
    v = np.asarray(v, dtype=np.int64)
    r = np.zeros_like(v)
    for b in range(16):
        r |= ((v >> (2 * b)) & 1) << b
    return r


def spread_bits(v):
    """Bits of v spread to the even positions (ix -> NESTED local number)."""
    v = np.asarray(v, dtype=np.int64)
    r = np.zeros_like(v)
    for b in range(16):
        r |= ((v >> b) & 1) << (2 * b)
    return r


def face_xy_to_lonlat(face, fx, fy, ns):
    """Continuous face coordinates fx, fy in [0, ns] (arrays) -> lon, lat in degrees (the game's convention)."""
    fx = np.asarray(fx, dtype=np.float64)
    fy = np.asarray(fy, dtype=np.float64)
    jr = JRLL[face] * ns - fx - fy
    z = np.empty_like(jr)
    phi = np.empty_like(jr)
    n = (jr < ns)
    s = (jr > 3 * ns)
    e = ~(n | s)
    nr = np.where(n, jr, np.where(s, 4 * ns - jr, ns))
    z[n] = 1.0 - nr[n] ** 2 / (3.0 * ns * ns)
    z[s] = -1.0 + nr[s] ** 2 / (3.0 * ns * ns)
    z[e] = (2.0 * ns - jr[e]) * 2.0 / (3.0 * ns)
    kp = JPLL[face] * nr + fx - fy
    with np.errstate(divide="ignore", invalid="ignore"):
        phi = np.where(nr > 0, kp * np.pi / (4.0 * nr), 0.0)
    lat = np.degrees(np.arcsin(np.clip(z, -1, 1)))
    lon = np.degrees(np.arctan2(np.sin(phi), np.cos(phi)))  # atan2(-d.z, d.x) = phi
    return lon, lat


def lonlat_to_face_xy(lon, lat, ns):
    """lon, lat (degrees, scalars) -> (face, fx, fy), continuous. HEALPix ang2pix without the rounding."""
    z = math.sin(math.radians(lat))
    phi = math.radians(lon) % (2 * math.pi)
    za = abs(z)
    tt = (phi * 2 / math.pi) % 4.0  # [0, 4)
    if za <= 2.0 / 3.0:
        temp1 = ns * (0.5 + tt)
        temp2 = ns * z * 0.75
        jp = temp1 - temp2  # ascending edge line
        jm = temp1 + temp2  # descending edge line
        ifp, ifm = int(jp // ns), int(jm // ns)
        if ifp == ifm:
            face = (ifp | 4)
        elif ifp < ifm:
            face = ifp
        else:
            face = ifm + 8
        fx = jm - (jm // ns) * ns
        fy = ns - (jp - (jp // ns) * ns)
        # In integers ix = jm mod ns, iy = ns - (jp mod ns) - 1; continuous: iy = ns - frac.
        return face % 12, fx, fy
    ntt = min(int(tt), 3)
    tp = tt - ntt
    tmp = ns * math.sqrt(3 * (1 - za))
    jp = tp * tmp
    jm = (1.0 - tp) * tmp
    jp, jm = min(jp, ns), min(jm, ns)
    if z > 0:
        return ntt, ns - jm, ns - jp
    return ntt + 8, jp, jm


def lonlat_to_face_xy_v(lon, lat, ns):
    """Array version of lonlat_to_face_xy."""
    lon = np.asarray(lon, np.float64)
    lat = np.asarray(lat, np.float64)
    z = np.sin(np.radians(lat))
    phi = np.mod(np.radians(lon), 2 * np.pi)
    za = np.abs(z)
    tt = np.mod(phi * 2 / np.pi, 4.0)
    face = np.zeros(lon.shape, np.int64)
    fx = np.zeros(lon.shape)
    fy = np.zeros(lon.shape)
    eq = za <= 2.0 / 3.0
    # Equatorial belt.
    t1 = ns * (0.5 + tt)
    t2 = ns * z * 0.75
    jp, jm = t1 - t2, t1 + t2
    ifp, ifm = np.floor(jp / ns).astype(np.int64), np.floor(jm / ns).astype(np.int64)
    fe = np.where(ifp == ifm, ifp | 4, np.where(ifp < ifm, ifp, ifm + 8)) % 12
    face[eq] = fe[eq]
    fx[eq] = (jm - np.floor(jm / ns) * ns)[eq]
    fy[eq] = (ns - (jp - np.floor(jp / ns) * ns))[eq]
    # Polar caps.
    ntt = np.minimum(np.floor(tt).astype(np.int64), 3)
    tp = tt - ntt
    tmp = ns * np.sqrt(np.maximum(3 * (1 - za), 0))
    jp2 = np.minimum(tp * tmp, ns)
    jm2 = np.minimum((1.0 - tp) * tmp, ns)
    no = (~eq) & (z > 0)
    so = (~eq) & (z <= 0)
    face[no] = ntt[no]
    fx[no] = (ns - jm2)[no]
    fy[no] = (ns - jp2)[no]
    face[so] = ntt[so] + 8
    fx[so] = jp2[so]
    fy[so] = jm2[so]
    return face, fx, fy


class Source:
    """One map version of one body on the tile service, with its disk cache.

    ``version=None`` resolves the version the ``unstable`` channel currently points at (pin it for repeatable runs).
    """

    def __init__(self, version=None, workers=16, cache_dir=DEFAULT_CACHE, planet="tarsis_3", server=DEFAULT_SERVER):
        self.server = server.rstrip("/")
        self.planet = planet
        if version is None:
            ch = json.loads(http_get(self.server + "/channels/unstable.json")[1])
            version = ch["planets"][planet]["data_version"]
        self.version = version
        self.url = "%s/%s/%s" % (self.server, planet, version)
        self.dir = os.path.join(cache_dir, planet, version)
        os.makedirs(self.dir, exist_ok=True)
        mf = os.path.join(self.dir, "manifest.json")
        if not os.path.exists(mf):
            with open(mf, "wb") as f:
                f.write(http_get(self.url + "/manifest.json")[1])
        with open(mf) as f:
            self.manifest = json.load(f)
        self.tr = int(self.manifest["tile_res"])
        self.R = float(self.manifest["radius"])
        self.mh = float(self.manifest["max_height"])
        self.ho = float(self.manifest["height_offset"])
        self.nmax = int(self.manifest["nside_max"])
        self._pres = {}
        self._mem = {}
        self._lock = threading.Lock()
        self.pool = ThreadPoolExecutor(workers)
        self.fetched = 0

    # ---------- presence ----------
    def present(self, n, ipix):
        """Whether the service stores tile ipix at level n (its shard's present.bin, cached)."""
        sh = ipix // SHARD
        key = (n, sh)
        if key not in self._pres:
            p = os.path.join(self.dir, "n%d" % n, "f%d" % sh, "present.bin")
            if not os.path.exists(p):
                code, b = http_get("%s/n%d/f%d/present.bin" % (self.url, n, sh))
                os.makedirs(os.path.dirname(p), exist_ok=True)
                with open(p, "wb") as f:
                    f.write(b if code == 200 else b"")
            with open(p, "rb") as f:
                b = f.read()
            if not b:
                bits = np.zeros(SHARD, bool)
            else:
                bits = np.unpackbits(np.frombuffer(b, np.uint8), bitorder="little").astype(bool)
            self._pres[key] = bits
        return bool(self._pres[key][ipix % SHARD])

    # ---------- raw tiles ----------
    def _raw_path(self, n, ipix):
        return os.path.join(self.dir, "n%d" % n, "f%d" % (ipix // SHARD), "f%d.u16" % ipix)

    def _fetch(self, n, ipix):
        p = self._raw_path(n, ipix)
        if os.path.exists(p):
            return
        code, b = http_get("%s/n%d/f%d/f%d.bin" % (self.url, n, ipix // SHARD, ipix))
        if code != 200:
            raise RuntimeError("tile announced but missing: n%d f%d" % (n, ipix))
        pay = unpack_dstl(b)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        tmp = p + ".tmp%d" % threading.get_ident()
        with open(tmp, "wb") as f:
            f.write(pay)
        os.replace(tmp, p)
        with self._lock:
            self.fetched += 1

    def prefetch(self, items):
        """items: list of (n, ipix). Downloads, in parallel, the present tiles that are not cached yet."""
        todo = []
        for n, ip in items:
            if self.present(n, ip) and not os.path.exists(self._raw_path(n, ip)):
                todo.append((n, ip))
        list(self.pool.map(lambda t: self._fetch(*t), todo))
        return len(todo)

    def tile(self, n, ipix):
        """Tile (tr × tr float32, metres) at level n; a missing one is rebuilt from its parent."""
        key = (n, ipix)
        t = self._mem.get(key)
        if t is not None:
            return t
        if self.present(n, ipix):
            self._fetch(n, ipix)
            raw = np.fromfile(self._raw_path(n, ipix), dtype="<u2").reshape(self.tr, self.tr)
            t = raw.astype(np.float32) / 65535.0 * self.mh + self.ho
        else:
            if n == 1:
                raise RuntimeError("level 1 missing")
            par = self.tile(n // 2, ipix >> 2)
            q = ipix & 3
            qx, qy = q & 1, (q >> 1) & 1
            half = self.tr // 2
            sub = par[qy * half:(qy + 1) * half, qx * half:(qx + 1) * half]
            # Bilinear upsample: sample centres at +0.5, edges clamped inside the quarter.
            u = (np.arange(self.tr) + 0.5) / 2.0 - 0.5
            i0 = np.clip(np.floor(u).astype(int), 0, half - 1)
            i1 = np.clip(i0 + 1, 0, half - 1)
            w = np.clip(u - np.floor(u), 0, 1).astype(np.float32)
            w = np.where(u < 0, 0.0, w).astype(np.float32)
            rows = sub[i0, :] * (1 - w)[:, None] + sub[i1, :] * w[:, None]
            t = (rows[:, i0] * (1 - w)[None, :] + rows[:, i1] * w[None, :]).astype(np.float32)
        if len(self._mem) > 200000:
            self._mem.clear()
        self._mem[key] = t
        return t

    # ---------- face blocks ----------
    def block(self, n, face, tx0, ty0, ntx, nty):
        """Image (nty * tr, ntx * tr) of tiles (tx0..tx0+ntx-1, ty0..ty0+nty-1) of a face at level n. Rows = y."""
        npf = n * n
        items = []
        for ty in range(ty0, ty0 + nty):
            for tx in range(tx0, tx0 + ntx):
                items.append((n, face * npf + int(spread_bits(tx) | (spread_bits(ty) << 1))))
        self.prefetch(items)
        tr = self.tr
        img = np.empty((nty * tr, ntx * tr), np.float32)
        k = 0
        for j in range(nty):
            for i in range(ntx):
                img[j * tr:(j + 1) * tr, i * tr:(i + 1) * tr] = self.tile(*items[k])
                k += 1
        return img

    def m_per_sample(self, n):
        """Mean sample spacing at level n, metres."""
        return self.R * math.sqrt(math.pi / 3.0) / (n * self.tr)


def sample_v(src, lon, lat, n):
    """Bilinear elevation (within the tile, edges clamped) at level n, for arrays lon / lat."""
    face, fx, fy = lonlat_to_face_xy_v(lon, lat, n)
    ix = np.clip(np.floor(fx).astype(np.int64), 0, n - 1)
    iy = np.clip(np.floor(fy).astype(np.int64), 0, n - 1)
    ip = face * n * n + spread_bits(ix) + (spread_bits(iy) << 1)
    tr = src.tr
    px = np.clip((fx - ix) * tr - 0.5, 0, tr - 1.000001)
    py = np.clip((fy - iy) * tr - 0.5, 0, tr - 1.000001)
    out = np.empty(lon.shape, np.float64)
    uniq, inv = np.unique(ip, return_inverse=True)
    src.prefetch([(n, int(u)) for u in uniq])
    for k, u in enumerate(uniq):
        m = inv == k
        t = src.tile(n, int(u))
        x, y = px[m], py[m]
        x0, y0 = np.floor(x).astype(int), np.floor(y).astype(int)
        x1, y1 = np.minimum(x0 + 1, tr - 1), np.minimum(y0 + 1, tr - 1)
        a, b = x - x0, y - y0
        out[m] = (t[y0, x0] * (1 - a) * (1 - b) + t[y0, x1] * a * (1 - b)
                  + t[y1, x0] * (1 - a) * b + t[y1, x1] * a * b)
    return out
