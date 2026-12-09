#!/usr/bin/env python3
"""Writes examples/loader_nrrd/head.nrrd, the LoaderNrrd example's volume:
three.js's examples/models/nrrd/I.nrrd (MIT, 256 x 256 x 113 shorts, 7.1
MB gzipped) at half its resolution, 128 x 128 x 56 (each voxel the rounded
mean of a 2 x 2 x 2 block; the last slice dropped), 0.9 MB. The header
keeps I.nrrd's fields, with the sizes halved, the space directions doubled
and the origin moved to the first block's centre, so the volume keeps its
size and place in RAS space.

    curl -LO https://raw.githubusercontent.com/mrdoob/three.js/dev/examples/models/nrrd/I.nrrd
    python3 tools/make_nrrd_head.py I.nrrd      # in packages/gallery
"""
import array
import gzip
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "examples", "loader_nrrd", "head.nrrd")


def main(src):
    data = open(src, "rb").read()
    split = data.find(b"\n\n")
    header = data[:split].decode("ascii")
    fields = dict(re.findall(r"^([^#][^:]*):\s*(.*)$", header, re.M))
    nx, ny, nz = (int(s) for s in fields["sizes"].split())
    assert fields["type"] == "short" and fields["encoding"] == "gzip" and fields["endian"] == "little"
    voxels = array.array("h")
    voxels.frombytes(gzip.decompress(data[split + 2:]))
    assert len(voxels) == nx * ny * nz

    hx, hy, hz = nx // 2, ny // 2, nz // 2
    out = array.array("h")
    plane = nx * ny
    for z in range(hz):
        for y in range(hy):
            base = 2 * z * plane + 2 * y * nx
            rows = [voxels[base + dz * plane + dy * nx: base + dz * plane + dy * nx + nx]
                    for dz in (0, 1) for dy in (0, 1)]
            for x in range(hx):
                s = sum(r[2 * x] + r[2 * x + 1] for r in rows)
                out.append(int(round(s / 8)))

    directions = [[float(c) for c in v.split(",")] for v in re.findall(r"\(([^)]*)\)", fields["space directions"])]
    origin = [float(c) for c in re.findall(r"\(([^)]*)\)", fields["space origin"])[0].split(",")]
    # The first block's centre: half a voxel along each direction.
    origin = [origin[k] + 0.5 * sum(d[k] for d in directions) for k in range(3)]
    doubled = [[2 * c for c in d] for d in directions]
    lines = [
        "NRRD0004",
        "# three.js's examples/models/nrrd/I.nrrd at half resolution",
        "# (packages/gallery/tools/make_nrrd_head.py).",
        "type: short",
        "dimension: 3",
        "space: " + fields["space"],
        f"sizes: {hx} {hy} {hz}",
        "space directions: " + " ".join("(" + ",".join(repr(c) for c in d) + ")" for d in doubled),
        "kinds: domain domain domain",
        "endian: little",
        "encoding: gzip",
        "space origin: (" + ",".join(repr(c) for c in origin) + ")",
    ]
    with open(OUT, "wb") as f:
        f.write(("\n".join(lines) + "\n\n").encode("ascii"))
        f.write(gzip.compress(out.tobytes(), 9, mtime=0))
    print("wrote", os.path.relpath(OUT), os.path.getsize(OUT), "bytes")


if __name__ == "__main__":
    main(sys.argv[1])
