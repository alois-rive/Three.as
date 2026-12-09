#!/usr/bin/env python3
"""Writes small NRRD volumes for NRRDLoader's tests (tests/volume_test.as):
one per encoding, type and byte order the loader reads, with known voxels.

  nrrd_raw_uchar.nrrd     uchar 4 x 3 x 2, raw, spacings 2 1 0.5, a
                          comment and an unknown field (kinds); voxel i = i
  nrrd_gzip_float.nrrd    float 3 x 3 x 3, gzip, little-endian,
                          left-posterior-superior, directions (2,0,0)
                          (0,-3,0) (0,0,1), an origin; voxel i = i * 0.5 - 3
  nrrd_gzip_short_be.nrrd short 2 x 2 x 2, gzip, big-endian; voxel i =
                          (i - 4) * 1000
  nrrd_raw_ushort_perm.nrrd ushort 3 x 2 x 2, raw, little-endian, axes
                          permuted (directions (0,2,0) (0,0,3) (1,0,0)),
                          left-anterior-superior; voxel i = 100 + i
  nrrd_ascii_double.nrrd  double 2 x 2 x 1, ascii: 1.5 -2.25 1e3 4
  nrrd_bz2.nrrd           a header with encoding bzip2 (rejected)
"""
import gzip
import os
import struct

import sample_paths

ASSETS = sample_paths.FIXTURES   # test fixtures only


def write(name, header_lines, payload):
    text = "\n".join(header_lines) + "\n\n"
    with open(os.path.join(ASSETS, name), "wb") as f:
        f.write(text.encode("ascii") + payload)


def main():
    write("nrrd_raw_uchar.nrrd", [
        "NRRD0004",
        "# a comment: with a colon",
        "type: unsigned char",
        "dimension: 3",
        "sizes: 4 3 2",
        "spacings: 2 1 0.5",
        "kinds: domain domain domain",
        "encoding: raw",
    ], bytes(range(24)))

    floats = [i * 0.5 - 3 for i in range(27)]
    write("nrrd_gzip_float.nrrd", [
        "NRRD0004",
        "type: float",
        "dimension: 3",
        "space: left-posterior-superior",
        "sizes: 3 3 3",
        "space directions: (2,0,0) (0,-3,0) (0,0,1)",
        "kinds: domain domain domain",
        "endian: little",
        "encoding: gzip",
        "space origin: (-10.5,20,30.25)",
    ], gzip.compress(struct.pack("<27f", *floats), mtime=0))

    shorts = [(i - 4) * 1000 for i in range(8)]
    write("nrrd_gzip_short_be.nrrd", [
        "NRRD0004",
        "type: short",
        "dimension: 3",
        "sizes: 2 2 2",
        "endian: big",
        "encoding: gz",
    ], gzip.compress(struct.pack(">8h", *shorts), mtime=0))

    write("nrrd_raw_ushort_perm.nrrd", [
        "NRRD0005",
        "type: uint16",
        "dimension: 3",
        "space: left-anterior-superior",
        "sizes: 3 2 2",
        "space directions: (0,2,0) (0,0,3) (1,0,0)",
        "endian: little",
        "encoding: raw",
    ], struct.pack("<12H", *[100 + i for i in range(12)]))

    write("nrrd_ascii_double.nrrd", [
        "NRRD0004",
        "type: double",
        "dimension: 3",
        "sizes: 2 2 1",
        "encoding: ascii",
    ], b"1.5 -2.25\n1e3\t4\n")

    write("nrrd_bz2.nrrd", [
        "NRRD0004",
        "type: uchar",
        "dimension: 3",
        "sizes: 1 1 1",
        "encoding: bzip2",
    ], b"\x00")


if __name__ == "__main__":
    main()
