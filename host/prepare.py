#!/usr/bin/env python3
"""Seed-compatible input for the U55C Ozaki experiment. No board required."""
import argparse
from pathlib import Path
import random
import struct

def prepare(path, bits, m, n, k, seed):
    if min(m, n, k) < 1 or max(m, n, k) > 65535:
        raise ValueError("each dimension must be in [1, 65535]")
    rng = random.Random(seed)
    frac, bias = (52, 1023) if bits == 64 else (112, 16383)
    with path.open("wb") as f:
        f.write(struct.pack("<4s4I", b"FMA1", bits, m, n, k))
        for rows, cols in ((m, k), (k, n)):
            for _ in range(rows):
                row = bytearray()
                for _ in range(cols):
                    v = (rng.getrandbits(1) << (bits-1)) | (bias << frac) | rng.getrandbits(frac)
                    row.extend(v.to_bytes(bits//8, "little"))
                f.write(row)
    print(f"{path} binary{bits} M={m} N={n} K={k} seed={seed}")

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("path", type=Path)
    p.add_argument("--format", type=int, choices=(64,128), required=True)
    p.add_argument("--m", type=int, default=2048)
    p.add_argument("--n", type=int, default=2048)
    p.add_argument("--k", type=int, default=1024)
    p.add_argument("--seed", type=int, default=2026)
    a = p.parse_args()
    prepare(a.path, a.format, a.m, a.n, a.k, a.seed)
