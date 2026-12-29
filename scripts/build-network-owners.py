#!/usr/bin/env python3
"""Builds the offline table that names who owns an internet address.

Reads IPtoASN's public-domain tables (PDDL v1.0, https://iptoasn.com) and
writes CleanerKit/Sources/CleanerKit/Resources/network-owners.bin: raw DEFLATE
over a little-endian table of address ranges, each pointing at an owner
(its AS number and registered name). Every address is covered: gaps between
rows and the space after the last row are written as unrouted.

    usage: scripts/build-network-owners.py [v4.tsv.gz v6.tsv.gz]
"""
import gzip
import ipaddress
import os
import struct
import sys
import urllib.request
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(ROOT, "CleanerKit/Sources/CleanerKit/Resources/network-owners.bin")
SOURCES = {
    "v4": "https://iptoasn.com/data/ip2asn-v4-u32.tsv.gz",
    "v6": "https://iptoasn.com/data/ip2asn-v6.tsv.gz",
}
UNROUTED = 0xFFFFFFFF


def read(path_or_url):
    if path_or_url.startswith("https://"):
        with urllib.request.urlopen(path_or_url) as response:
            return gzip.decompress(response.read()).decode("utf-8")
    with gzip.open(path_or_url, "rt", encoding="utf-8") as handle:
        return handle.read()


def rows(text, parse):
    for line in text.splitlines():
        start, end, asn, _country, name = line.split("\t", 4)
        owner = None if asn == "0" else (int(asn), name.strip())
        yield parse(start), parse(end), owner


def covered(entries, last_address):
    """Start points with their owner, the gaps and the tail marked unrouted."""
    expected = 0
    for start, end, owner in entries:
        if start > expected:
            yield expected, None
        yield start, owner
        expected = end + 1
    if expected <= last_address:
        yield expected, None


def merged(entries):
    previous = object()
    for start, owner in entries:
        if owner != previous:
            yield start, owner
            previous = owner


def main():
    v4_source, v6_source = sys.argv[1:3] if len(sys.argv) == 3 else (SOURCES["v4"], SOURCES["v6"])
    v6_int = lambda text: int(ipaddress.IPv6Address(text))
    v4 = list(merged(covered(rows(read(v4_source), int), 2**32 - 1)))
    v6 = list(merged(covered(rows(read(v6_source), v6_int), 2**128 - 1)))

    owners = sorted({owner for _, owner in v4 + v6 if owner})
    index = {owner: position for position, owner in enumerate(owners)}

    table = bytearray(b"SNO2")
    table += struct.pack("<III", len(v4), len(v6), len(owners))
    for start, owner in v4:
        table += struct.pack("<II", start, index.get(owner, UNROUTED))
    for start, owner in v6:
        table += start.to_bytes(16, "big") + struct.pack("<I", index.get(owner, UNROUTED))
    for asn, name in owners:
        encoded = name.encode("utf-8")
        table += struct.pack("<IH", asn, len(encoded)) + encoded

    compressor = zlib.compressobj(9, zlib.DEFLATED, -15)
    with open(OUTPUT, "wb") as output:
        output.write(compressor.compress(bytes(table)) + compressor.flush())
    print(f"{len(v4)} v4 ranges, {len(v6)} v6 ranges, {len(owners)} owners -> {OUTPUT}")


if __name__ == "__main__":
    main()
