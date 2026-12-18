#!/usr/bin/env python3
"""Éclate un heights.pack en une arborescence de tuiles servable par nginx.

Phase 2 de docs/PLANET_CHUNK_STREAMING.md. Outil SÉPARÉ de l'exporteur, à dessein :

  · il ne complique pas l'exporteur, déjà le code le plus long et le plus lent ;
  · il se rejoue sans ré-exporter — changer de sharding ou de compression ne coûte plus
    des heures de TIN ;
  · il fonctionne sur v1 comme sur v2, donc les planètes encore en float32 dense peuvent
    être publiées sans être ré-exportées ;
  · il est testable sur des packs synthétiques.

ARBORESCENCE PRODUITE
---------------------
    <out>/<planet>/latest.json                    pointeur de version, Cache-Control: no-cache
    <out>/<planet>/<version>/manifest.json        copie du manifeste du pack
    <out>/<planet>/<version>/n<nside>/f<shard>/f<ipix>.bin      une tuile
    <out>/<planet>/<version>/n<nside>/f<shard>/present.bin      présence du shard

La version est dans le CHEMIN, donc chaque objet est immuable et se sert avec
`Cache-Control: immutable, max-age=1y`. Publier une nouvelle version n'invalide rien : on
écrit un nouvel arbre et on bascule le pointeur, ce qui rend le retour arrière trivial et
laisse les clients en vol finir sur leur version.

SHARDING
--------
Un répertoire par tranche de SHARD_TILES ipix. Sans lui, le niveau n1024 de tarsis_3
mettrait 12,6 M de fichiers dans 12 répertoires de face. En NESTED les ipix contigus sont
spatialement contigus, donc un shard est aussi une région du globe.

PRÉSENCE
--------
Sur un pack creux, 35 à 65 % des tuiles n'existent pas, et le client doit remonter d'un
niveau. Sans indication il devrait le découvrir par un 404 : deux allers-retours sur la
majorité des requêtes. Chaque shard porte donc `present.bin`, SHARD_TILES bits (512 o pour
4096 tuiles) disant lesquelles existent. Le client en tire l'information pour 4096 tuiles
voisines d'un coup, et ne demande jamais une tuile absente.

C'est le compromis retenu contre un manifeste global : celui de tarsis_3 pèserait 537 Mo en
sha256, alors que l'ensemble de travail d'un joueur fait ~580 Ko (§7 du document).

INTÉGRITÉ
---------
Chaque tuile porte un en-tête de 12 octets : magie, CRC32 de la charge utile, flags. TLS
couvre le transport, pas un cache disque corrompu ni un objet erroné servi par un CDN — et
la magie attrape le cas classique où une page d'erreur HTML se retrouve mise en cache à la
place d'une tuile.

USAGE
-----
    python3 tools/planettech/publish/publish_tiles.py assets/qgis/export/tarsis_3_chunks/heights.pack \\
        --out dist/ --compress
    python3 tools/planettech/publish/publish_tiles.py <pack> --out dist/ --verify
"""

import argparse
import json
import os
import struct
import sys
import random
import urllib.error
import urllib.request
import zlib


def _repo_root(start):
    """Remonte jusqu'au dépôt, repéré par project.godot.

    Compter les `dirname` marche jusqu'au jour où l'on déplace le fichier — ce qui vient
    d'arriver en passant de tools/ à tools/planettech/. Un marqueur ne se décale pas.
    Sur le serveur web on ne copie que tools/, sans project.godot : le dossier qui
    contient tools/planettech/ sert alors de racine.
    """
    d = start
    while d != os.path.dirname(d):
        if os.path.exists(os.path.join(d, "project.godot")) or os.path.isdir(
            os.path.join(d, "tools", "planettech")
        ):
            return d
        d = os.path.dirname(d)
    return start

sys.path.insert(0, _repo_root(os.path.dirname(os.path.abspath(__file__))))
# Le lecteur DSHP (altitude) s'appuie sur numpy, que le serveur de tuiles n'a pas forcément :
# publier des modificateurs ou un fichier entier n'en a pas besoin (publish_remote.py lance
# ce script SUR le serveur). analyze_pack_sparsity fait sys.exit sans numpy, d'où SystemExit.
try:
    from tools.planettech.analyze_pack_sparsity import Pack
except (ImportError, SystemExit):  # pragma: no cover - dépend de l'environnement
    Pack = None
from tools.planettech.publish import stream_channels

TILE_MAGIC = b"DSTL"
TILE_HEADER = 12
FLAG_DEFLATE = 1
## Tuiles par répertoire de shard. 4096 -> une carte de présence de 512 octets, et
## 3072 répertoires au niveau n1024 de tarsis_3 au lieu de 12.
SHARD_TILES = 4096

FLOOR_MAGIC = b"DSFL"
FLOOR_VERSION = 1
## Dernier niveau du plancher servi en un seul objet.
##
## Une tuile n8 fait 813 km de côté : ces niveaux ne servent pas au sol — mesuré sur une
## session réelle, 9 % d'entre eux seulement sont lus — mais à la planète vue de loin,
## où l'on en balaye la sphère entière. Or les demander une par une coûte 1020
## allers-retours, soit des minutes sur un vrai réseau pour 1,9 Mio. Un objet unique
## ramène cela à une requête, récupérée à l'approche de la planète.
FLOOR_NSIDE_MAX = 8


def tile_blob(payload, compress):
    """En-tête + charge utile. Le CRC porte sur les octets RÉELLEMENT transmis."""
    flags = 0
    if compress:
        packed = zlib.compress(payload, 6)
        if len(packed) < len(payload):
            payload, flags = packed, FLAG_DEFLATE
    return struct.pack("<4sII", TILE_MAGIC, zlib.crc32(payload) & 0xFFFFFFFF,
                       flags) + payload


def read_tile_blob(blob):
    """Inverse de tile_blob. Lève sur magie ou CRC invalide plutôt que rendre du bruit."""
    if len(blob) < TILE_HEADER:
        raise ValueError("tuile tronquée (%d octets)" % len(blob))
    magic, crc, flags = struct.unpack("<4sII", blob[:TILE_HEADER])
    if magic != TILE_MAGIC:
        raise ValueError("magie %r — ce n'est pas une tuile (page d'erreur mise en cache ?)"
                         % magic)
    payload = blob[TILE_HEADER:]
    if (zlib.crc32(payload) & 0xFFFFFFFF) != crc:
        raise ValueError("CRC invalide — objet corrompu")
    return zlib.decompress(payload) if flags & FLAG_DEFLATE else payload


def shard_of(ipix):
    return ipix // SHARD_TILES


## Suffixe du corps sous lequel se publie le pack de modificateurs d'une planète :
## <dist>/tarsis_3.mod/<version>/… à côté de <dist>/tarsis_3/<version>/… (l'altitude). Un
## corps à part entière pour les canaux, la promotion et --gc, qui n'ont rien à apprendre.
MODIFIER_SUFFIX = ".mod"
## Plancher des modificateurs. Plus profond que celui de l'altitude : le niveau le plus
## grossier porte les routes ENTIÈRES (PlanetData._whole_lines), et les zones FULL héritées
## (biomes.py « full_inherit ») vivent surtout dans les niveaux grossiers. Le client le
## récupère d'un bloc à l'ouverture (RemoteModifierPack).
MODIFIER_FLOOR_NSIDE_MAX = 16
## Le bake des lignes découpé par région (scenes/planet/road/line_bake.gd) : un conteneur DSMP
## dont le manifeste dit dataset "lines", publié sous <planète>.lines comme le fichier entier qu'il
## remplace. Son plancher est l'en-tête seul (n1) ; les régions (n16) se téléchargent à la demande.
LINES_DATASET = "lines"
LINES_SUFFIX = ".lines"


class DsmpPack:
    """Lecteur DSMP v1 (terrainmodifier.pack) en lecture seule, par seek.

    Même interface que le lecteur DSHP pour publish() / verify() / floor_bundle() :
    `manifest`, `levels`, `has_tile`, `raw_tile`, plus `tile_ipix(nside)` — un pack de
    modificateurs est creux à l'extrême (les routes descendent à n8192, soit 805 M de
    pixels pour quelques centaines de milliers de tuiles), on ne le parcourt donc jamais
    pixel par pixel. Seul l'index est gardé en mémoire ; les tuiles sont lues à la demande.
    """

    sparse = True
    version = 1

    def __init__(self, path):
        self.path = path
        with open(path, "rb") as fh:
            head = fh.read(32)
            if head[:4] != b"DSMP":
                raise ValueError("%s : magic DSMP absent" % path)
            (ver, level_count, flags, index_start, self.blob_start,
             json_len, _rsv) = struct.unpack("<7I", head[4:32])
            if ver != 1:
                raise ValueError("DSMP v%d non supporté" % ver)
            if flags & 1:
                raise ValueError("DSMP compressé par tuile : non supporté")
            self.manifest = json.loads(fh.read(json_len).decode("utf-8"))
            dir_start = (32 + json_len + 15) // 16 * 16
            fh.seek(dir_start)
            directory = [struct.unpack("<IIQ", fh.read(16)) for _ in range(level_count)]
            self._index = {}
            for nside, count, idx_off in directory:
                fh.seek(index_start + idx_off)
                raw = fh.read(count * 16)
                entries = {}
                for k in range(count):
                    ipix, off, size = struct.unpack_from("<IQI", raw, k * 16)
                    entries[ipix] = (off, size)
                self._index[nside] = entries
        self.levels = sorted(self._index)
        self.nside_min = self.levels[0] if self.levels else 0
        self.nside_max = self.levels[-1] if self.levels else 0
        self.planet_name = str(self.manifest.get("planet_name", ""))
        #: "modifiers" (terrainmodifier.pack) ou "lines" (le bake des lignes par région).
        self.dataset = str(self.manifest.get("dataset", "modifiers"))
        self.body_suffix = LINES_SUFFIX if self.dataset == LINES_DATASET else MODIFIER_SUFFIX
        self.floor_nside_max = int(self.manifest.get("floor_nside_max", MODIFIER_FLOOR_NSIDE_MAX))
        self._fh = open(path, "rb")

    def has_tile(self, nside, ipix):
        return ipix in self._index.get(nside, ())

    def tile_ipix(self, nside):
        return sorted(self._index.get(nside, ()))

    def raw_tile(self, nside, ipix):
        off, size = self._index[nside][ipix]
        self._fh.seek(self.blob_start + off)
        return self._fh.read(size)

    def data_version(self):
        """Celle du linker ; à défaut (pack plus ancien), une empreinte du fichier."""
        v = str(self.manifest.get("data_version", ""))
        if v:
            return v
        import hashlib
        h = hashlib.blake2b(digest_size=8)
        with open(self.path, "rb") as fh:
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                h.update(chunk)
        return h.hexdigest()


## Suffixe du corps d'un fichier entier publié pour une planète : le bake des profils de ligne
## (grade_profiles.pack) part sous <dist>/tarsis_3.lines/<version>/. Un corps à lui, versionné sur
## ses propres octets : il se cuit APRÈS la publication des tuiles (l'outil de bake les lit en
## HTTP), et le ranger dans la version .mod republierait toutes les tuiles à chaque re-cuisson.
## dust_sea_map.bin (tools/bake_dust_sea_map.gd : la teinte du sol sous la mer de poussière) suit la même
## règle, sous <planète>.dust.
FILE_BODY_SUFFIX = {"grade_profiles.pack": ".lines", "dust_sea_map.bin": ".dust"}


def is_whole_file(path):
    """Un fichier publié entier (mode fichier) ? grade_profiles.pack l'était ; découpé par région
    (conteneur DSMP), il part en tuiles sous le même nom et le même corps."""
    if os.path.basename(path) not in FILE_BODY_SUFFIX:
        return False
    with open(path, "rb") as fh:
        return fh.read(4) != b"DSMP"


def file_version(path):
    """Version d'URL d'un fichier publié entier : son empreinte."""
    import hashlib
    h = hashlib.blake2b(digest_size=8)
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def planet_of_file(path):
    """La planète d'un fichier posé dans assets/qgis/export/<planète>_chunks/."""
    parent = os.path.basename(os.path.dirname(os.path.abspath(path)))
    return parent[:-len("_chunks")] if parent.endswith("_chunks") else ""


def publish_file(path, out_root, body, version):
    """<out>/<corps>/<version>/<nom> dans l'enveloppe DSTL (sans compression : le bake l'est
    déjà), et un manifest.json qui le décrit — stream_channels.tree_problems l'exige."""
    name = os.path.basename(path)
    root = os.path.join(out_root, body, version)
    os.makedirs(root, exist_ok=True)
    with open(path, "rb") as fh:
        data = fh.read()
    with open(os.path.join(root, name), "wb") as fh:
        fh.write(tile_blob(data, False))
    with open(os.path.join(root, "manifest.json"), "w", encoding="utf-8") as fh:
        json.dump({"file": name, "size": len(data), "data_version": version}, fh, indent=2)
    return len(data)


def verify_file(path, out_root, body, version):
    """0 si l'objet publié rend exactement les octets du fichier, 1 sinon."""
    served = os.path.join(out_root, body, version, os.path.basename(path))
    try:
        with open(served, "rb") as fh:
            got = read_tile_blob(fh.read())
    except (OSError, ValueError, zlib.error) as exc:
        print("  FICHIER %s illisible : %s" % (served, exc))
        return 1
    with open(path, "rb") as fh:
        if got != fh.read():
            print("  FICHIER %s diffère du fichier local" % served)
            return 1
    return 0


def _main_file(args):
    """Mode fichier : un fichier entier (grade_profiles.pack, dust_sea_map.bin) sous <planète><suffixe>."""
    name = os.path.basename(args.pack)
    planet = args.planet or planet_of_file(args.pack)
    if not planet:
        print("ERREUR : planète inconnue pour %s — passez --planet" % args.pack)
        return 1
    body = planet + FILE_BODY_SUFFIX[name]
    version = file_version(args.pack)
    print("%s — fichier %s, version %s" % (body, name, version))
    if args.verify:
        bad = verify_file(args.pack, args.out, body, version)
        print("  %d désaccord(s)" % bad)
        return 1 if bad else 0
    size = publish_file(args.pack, args.out, body, version)
    entry = {"data_version": version, "dataset": "file", "file": name}
    ptr = os.path.join(args.out, body, "latest.json")
    with open(ptr, "w", encoding="utf-8") as fh:
        json.dump(entry, fh, indent=2)
    chan = stream_channels.record(args.out, args.channel, body, entry)
    print("  %s publié : %.1f Mo" % (name, size / 1e6))
    print("  pointeur : %s" % ptr)
    print("  canal '%s' : %s" % (args.channel, chan))
    return 0


def open_pack(path):
    """Le bon lecteur selon la magie : DSHP (altitude) ou DSMP (modificateurs)."""
    with open(path, "rb") as fh:
        magic = fh.read(4)
    if magic == b"DSMP":
        return DsmpPack(path)
    if Pack is None:
        raise SystemExit("numpy requis pour publier un heights.pack (DSHP) : pip install numpy")
    return Pack(path)


def _floor_max(pack):
    return getattr(pack, "floor_nside_max", FLOOR_NSIDE_MAX)


def _shards_of(pack, nside):
    """[(base, end, [ipix présents])] des shards à écrire pour ce niveau.

    Un pack dense ou modérément creux (l'altitude) écrit TOUS ses shards, y compris une
    carte de présence vide : c'est ce que les clients connaissent. Un pack qui expose
    `tile_ipix` (les modificateurs) n'écrit que les shards habités — un shard sans
    present.bin répond 404, que RemoteTileSource.has_tile retient comme « vide ».
    """
    npix = 12 * nside * nside
    if hasattr(pack, "tile_ipix"):
        by_shard = {}
        for ipix in pack.tile_ipix(nside):
            by_shard.setdefault(shard_of(ipix), []).append(ipix)
        for shard in sorted(by_shard):
            base = shard * SHARD_TILES
            yield base, min(base + SHARD_TILES, npix), by_shard[shard]
        return
    for base in range(0, npix, SHARD_TILES):
        end = min(base + SHARD_TILES, npix)
        yield base, end, [i for i in range(base, end) if pack.has_tile(nside, i)]


def floor_bundle(pack, compress, nside_max=None):
    """Concatène les niveaux grossiers en un objet unique, index en tête.

    Les charges utiles sont les octets EXACTEMENT servis pour une tuile isolée, si bien
    que le client se contente de les écrire dans son cache : rien à décoder de plus, et
    un plancher et une tuile ne peuvent pas diverger.
    """
    if nside_max is None:
        nside_max = _floor_max(pack)
    entries, blobs, off = [], [], 0
    for nside in pack.levels:
        if nside > nside_max:
            continue
        for _base, _end, present in _shards_of(pack, nside):
            for ipix in present:
                blob = tile_blob(pack.raw_tile(nside, ipix), compress)
                entries.append((nside, ipix, off, len(blob)))
                blobs.append(blob)
                off += len(blob)
    head = struct.pack("<4sII", FLOOR_MAGIC, FLOOR_VERSION, len(entries))
    index = b"".join(struct.pack("<IIII", *e) for e in entries)
    # Les offsets sont relatifs au début des charges utiles, que l'index précède et dont
    # la taille dépend du nombre d'entrées : on ne peut donc les décaler qu'ici.
    base = len(head) + len(index)
    index = b"".join(struct.pack("<IIII", n, i, o + base, ln)
                     for n, i, o, ln in entries)
    return head + index + b"".join(blobs)


def read_floor_bundle(blob):
    """Inverse de floor_bundle. Rend [(nside, ipix, octets servis)]."""
    if len(blob) < 12:
        raise ValueError("plancher tronqué (%d octets)" % len(blob))
    magic, ver, count = struct.unpack("<4sII", blob[:12])
    if magic != FLOOR_MAGIC:
        raise ValueError("magie %r — ce n'est pas un plancher" % magic)
    if ver != FLOOR_VERSION:
        raise ValueError("version de plancher %d non gérée" % ver)
    out = []
    for k in range(count):
        n, i, off, ln = struct.unpack("<IIII", blob[12 + 16 * k:28 + 16 * k])
        if off + ln > len(blob):
            raise ValueError("entrée %d hors du plancher" % k)
        out.append((n, i, blob[off:off + ln]))
    return out


def publish(pack, out_root, planet, version, compress):
    root = os.path.join(out_root, planet, version)
    os.makedirs(root, exist_ok=True)
    with open(os.path.join(root, "manifest.json"), "w", encoding="utf-8") as fh:
        json.dump(pack.manifest, fh, indent=2)

    written = raw_bytes = out_bytes = 0
    for nside in pack.levels:
        for base, end, present in _shards_of(pack, nside):
            sdir = os.path.join(root, "n%d" % nside, "f%d" % shard_of(base))
            os.makedirs(sdir, exist_ok=True)
            bits = bytearray((end - base + 7) // 8)
            for ipix in present:
                i = ipix - base
                bits[i >> 3] |= 1 << (i & 7)
                payload = pack.raw_tile(nside, ipix)
                blob = tile_blob(payload, compress)
                with open(os.path.join(sdir, "f%d.bin" % ipix), "wb") as fh:
                    fh.write(blob)
                written += 1
                raw_bytes += len(payload)
                out_bytes += len(blob)
            with open(os.path.join(sdir, "present.bin"), "wb") as fh:
                fh.write(bits)

    bundle = floor_bundle(pack, compress)
    with open(os.path.join(root, "floor.bin"), "wb") as fh:
        fh.write(bundle)
    return written, raw_bytes, out_bytes, len(bundle)


def verify(pack, out_root, planet, version):
    """Relit l'arborescence et la compare au pack. Rend le nombre de désaccords.

    Publier sans relire, c'est découvrir un décalage de sharding une fois les clients
    dessus : ici un octet de travers se voit tout de suite.
    """
    root = os.path.join(out_root, planet, version)
    bad = checked = 0
    for nside in pack.levels:
        for base, end, _present in _shards_of(pack, nside):
            sdir = os.path.join(root, "n%d" % nside, "f%d" % shard_of(base))
            try:
                with open(os.path.join(sdir, "present.bin"), "rb") as fh:
                    bits = fh.read()
            except OSError:
                print("  MANQUE %s/present.bin" % sdir)
                bad += 1
                continue
            for ipix in range(base, end):
                i = ipix - base
                here = bool(bits[i >> 3] >> (i & 7) & 1)
                if here != pack.has_tile(nside, ipix):
                    print("  PRESENCE n%d f%d: arbre=%s pack=%s"
                          % (nside, ipix, here, pack.has_tile(nside, ipix)))
                    bad += 1
                    continue
                if not here:
                    continue
                checked += 1
                path = os.path.join(sdir, "f%d.bin" % ipix)
                try:
                    with open(path, "rb") as fh:
                        got = read_tile_blob(fh.read())
                except (OSError, ValueError, zlib.error) as exc:
                    print("  ILLISIBLE %s: %s" % (path, exc))
                    bad += 1
                    continue
                if got != pack.raw_tile(nside, ipix):
                    print("  CONTENU n%d f%d diffère du pack" % (nside, ipix))
                    bad += 1

    bad += _verify_floor(pack, root)
    return bad, checked


def _verify_floor(pack, root):
    """Le plancher doit livrer EXACTEMENT ce que livrent les tuiles isolées.

    C'est la seule propriété qui compte : un client qui a le plancher et un client qui a
    téléchargé tuile par tuile doivent voir le même terrain. Deux chemins vers la même
    donnée, c'est deux occasions de diverger — celle-ci est fermée ici.
    """
    path = os.path.join(root, "floor.bin")
    try:
        with open(path, "rb") as fh:
            entries = read_floor_bundle(fh.read())
    except (OSError, ValueError) as exc:
        print("  PLANCHER illisible (%s): %s" % (path, exc))
        return 1
    bad = 0
    seen = set()
    for nside, ipix, blob in entries:
        seen.add((nside, ipix))
        try:
            got = read_tile_blob(blob)
        except (ValueError, zlib.error) as exc:
            print("  PLANCHER n%d f%d illisible: %s" % (nside, ipix, exc))
            bad += 1
            continue
        if got != pack.raw_tile(nside, ipix):
            print("  PLANCHER n%d f%d diffère du pack" % (nside, ipix))
            bad += 1
    for nside in pack.levels:
        if nside > _floor_max(pack):
            continue
        for _base, _end, present in _shards_of(pack, nside):
            for ipix in present:
                if (nside, ipix) not in seen:
                    print("  PLANCHER n%d f%d manquante" % (nside, ipix))
                    bad += 1
    return bad


def _http(url, timeout=10):
    """Rend (code, corps, en-têtes). Un 404 est une réponse, pas une exception : sur un
    pack creux il est ATTENDU pour une tuile absente."""
    req = urllib.request.Request(url, headers={"User-Agent": "publish_tiles/verify"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read(), dict(r.headers)
    except urllib.error.HTTPError as e:
        return e.code, e.read(), dict(e.headers)


def verify_http(pack, base, planet, version, samples=40, seed=1):
    """Compare l'arborescence SERVIE au pack local.

    --verify contrôle ce qui a été écrit sur le disque ; celui-ci contrôle ce qu'un client
    recevra vraiment — chemins, en-têtes, encodage de transport, et le fait qu'une tuile
    absente réponde bien 404 plutôt qu'une page d'erreur avec un code 200.
    """
    base = base.rstrip("/")
    root = "%s/%s/%s" % (base, planet, version)
    bad = checked = absent_ok = 0
    rng = random.Random(seed)

    code, body, hdr = _http("%s/%s/latest.json" % (base, planet))
    if code != 200:
        print("  ECHEC latest.json -> HTTP %d" % code)
        return 1, 0
    ptr = json.loads(body)
    if ptr.get("data_version") != version:
        print("  ECHEC pointeur : latest.json dit %r, le pack dit %r"
              % (ptr.get("data_version"), version))
        bad += 1
    cc = hdr.get("Cache-Control", "(absent)")
    if "no-cache" not in cc and "no-store" not in cc:
        print("  ATTENTION latest.json Cache-Control=%r — il doit être re-lu à chaque "
              "fois, sinon un client resterait sur une version périmée." % cc)

    code, body, _h = _http("%s/manifest.json" % root)
    if code != 200:
        print("  ECHEC manifest.json -> HTTP %d" % code)
        bad += 1
    elif json.loads(body) != pack.manifest:
        print("  ECHEC manifest servi != manifeste du pack")
        bad += 1

    tile_hdr = None
    for nside in pack.levels:
        npix = 12 * nside * nside
        picks = rng.sample(range(npix), min(samples, npix))
        inhabited = None
        if hasattr(pack, "tile_ipix"):
            # Creux : des pixels tirés au hasard tombent presque tous dans le vide. On
            # tire autant de tuiles réellement publiées, et l'on sait quels shards existent.
            stored = pack.tile_ipix(nside)
            picks += rng.sample(stored, min(samples, len(stored)))
            inhabited = {shard_of(i) for i in stored}
        for ipix in picks:
            sdir = "%s/n%d/f%d" % (root, nside, shard_of(ipix))
            base_i = shard_of(ipix) * SHARD_TILES
            code, bits, _h = _http("%s/present.bin" % sdir)
            if code == 404 and inhabited is not None and shard_of(ipix) not in inhabited:
                # Shard vide d'un pack creux : il n'est pas publié, et le 404 est la réponse
                # que le client attend (RemoteTileSource.has_tile le retient comme vide).
                absent_ok += 1
                continue
            if code != 200:
                print("  ECHEC %s/present.bin -> HTTP %d" % (sdir, code))
                bad += 1
                continue
            i = ipix - base_i
            served_present = bool(bits[i >> 3] >> (i & 7) & 1)
            if served_present != pack.has_tile(nside, ipix):
                print("  ECHEC présence n%d f%d : servi=%s pack=%s"
                      % (nside, ipix, served_present, pack.has_tile(nside, ipix)))
                bad += 1
                continue

            code, blob, hdr = _http("%s/f%d.bin" % (sdir, ipix))
            if not served_present:
                # Une tuile absente DOIT répondre 404. Un 200 signifierait qu'on sert
                # autre chose sous son nom.
                if code == 404:
                    absent_ok += 1
                else:
                    print("  ECHEC tuile absente n%d f%d -> HTTP %d (404 attendu)"
                          % (nside, ipix, code))
                    bad += 1
                continue
            if code != 200:
                print("  ECHEC tuile n%d f%d -> HTTP %d" % (nside, ipix, code))
                bad += 1
                continue
            checked += 1
            if tile_hdr is None:
                tile_hdr = hdr
            try:
                payload = read_tile_blob(blob)
            except (ValueError, zlib.error) as exc:
                print("  ECHEC enveloppe n%d f%d : %s" % (nside, ipix, exc))
                bad += 1
                continue
            if payload != pack.raw_tile(nside, ipix):
                print("  ECHEC contenu n%d f%d diffère du pack" % (nside, ipix))
                bad += 1

    if tile_hdr:
        print("  en-têtes d'une tuile :")
        for k in ("Content-Type", "Cache-Control", "Content-Encoding", "ETag",
                  "Content-Length"):
            print("      %-17s %s" % (k, tile_hdr.get(k, "(absent)")))
        tcc = tile_hdr.get("Cache-Control", "")
        if "immutable" not in tcc:
            print("  ATTENTION les tuiles n'ont pas Cache-Control: immutable. L'URL porte "
                  "la version, donc l'objet ne change jamais : sans cela chaque client "
                  "revalidera inutilement.")
    print("  %d tuiles vérifiées, %d absences confirmées en 404, %d désaccord(s)"
          % (checked, absent_ok, bad))
    return bad, checked


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("pack")
    ap.add_argument("--out", required=True, help="racine de publication")
    ap.add_argument("--planet", help="nom du corps (défaut : celui du manifeste)")
    ap.add_argument("--compress", action="store_true", help="deflate chaque tuile")
    ap.add_argument("--verify", action="store_true",
                    help="ne publie pas : relit l'arborescence et la compare au pack")
    ap.add_argument("--verify-http", metavar="URL",
                    help="ne publie pas : compare l'arborescence SERVIE à cette URL "
                         "(ex. http://127.0.0.1/dist) au pack local")
    ap.add_argument("--samples", type=int, default=40,
                    help="tuiles tirées par niveau pour --verify-http (défaut 40)")
    ap.add_argument("--channel", default=stream_channels.PUBLISH_CHANNEL,
                    choices=stream_channels.CHANNELS,
                    help="canal alimenté par cette publication (défaut : %s). Les crans "
                         "supérieurs se remplissent par promotion, pas par publication."
                         % stream_channels.PUBLISH_CHANNEL)
    args = ap.parse_args(argv)

    if is_whole_file(args.pack):
        return _main_file(args)
    pack = open_pack(args.pack)
    modifiers = isinstance(pack, DsmpPack)
    if modifiers:
        planet = args.planet or (pack.planet_name + pack.body_suffix)
        version = pack.data_version()
        print("%s — DSMP (%s), niveaux n%d..n%d, %d tuiles, version %s"
              % (planet, "lignes par région" if pack.dataset == LINES_DATASET else "modificateurs",
                 pack.nside_min, pack.nside_max,
                 sum(len(pack.tile_ipix(n)) for n in pack.levels), version))
    else:
        planet = args.planet or pack.planet_name
        version = str(pack.manifest.get("data_version", "")) or "nodataversion"
        if version == "nodataversion":
            print("ATTENTION : le manifeste ne porte pas de data_version. La version d'URL "
                  "sera 'nodataversion' et deux exports différents s'écraseraient. "
                  "Ré-exportez avec un exporteur qui l'écrit.")
        print("%s — DSHP v%d, %s%s, niveaux n%d..n%d, version %s"
              % (planet, pack.version, "uint16" if pack.u16 else "float32",
                 ", creux" if pack.sparse else "", pack.nside_min, pack.nside_max, version))

    if args.verify_http:
        bad, _checked = verify_http(pack, args.verify_http, planet, version, args.samples)
        return 1 if bad else 0

    if args.verify:
        bad, checked = verify(pack, args.out, planet, version)
        print("  %d tuiles vérifiées, %d désaccord(s)" % (checked, bad))
        return 1 if bad else 0

    written, raw_bytes, out_bytes, floor_bytes = publish(
        pack, args.out, planet, version, args.compress)
    entry = {"data_version": version, "nside_min": pack.nside_min,
             "nside_max": pack.nside_max,
             "shard_tiles": SHARD_TILES,
             "floor_nside_max": _floor_max(pack)}
    if modifiers:
        # Pas de tile_res : une tuile de modificateurs (ou une région du bake des lignes) est un
        # blob de taille variable. RemoteTileSource ouvre un tel corps sur ce champ.
        entry["dataset"] = pack.dataset
    else:
        entry["tile_res"] = pack.tile_res
    # Pointeur par corps : le repli quand aucun canal n'est en place, et ce que lisaient
    # les clients avant les canaux.
    ptr = os.path.join(args.out, planet, "latest.json")
    with open(ptr, "w", encoding="utf-8") as fh:
        json.dump(entry, fh, indent=2)
    # Un export n'alimente que le premier cran. Les suivants se remplissent par
    # promotion, ce qui garantit qu'aucune version n'atteint les joueurs sans avoir
    # traversé les crans intermédiaires.
    chan = stream_channels.record(args.out, args.channel, planet, entry)
    ratio = (100.0 * out_bytes / raw_bytes) if raw_bytes else 100.0
    print("  %d tuiles publiées, %.1f Mo (%.0f%% de la charge brute)"
          % (written, out_bytes / 1e6, ratio))
    print("  plancher n1..n%d en un objet : floor.bin, %.2f Mio en une requête"
          % (_floor_max(pack), floor_bytes / 1048576.0))
    print("  pointeur : %s" % ptr)
    print("  canal '%s' : %s" % (args.channel, chan))
    print("  promotion : python3 tools/planettech/publish/stream_channels.py --dist %s --to %s --planet %s"
          % (args.out, stream_channels.CHANNELS[stream_channels.CHANNELS.index(args.channel) + 1]
             if args.channel != stream_channels.CHANNELS[-1] else args.channel, planet))
    print("  nginx : immutable/max-age=1y sur <version>/, no-cache sur latest.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
