#!/usr/bin/env python3
"""Arithmetic and schedule upper bounds, without assuming measured timing."""
from argparse import ArgumentParser
from math import isfinite

def ceildiv(n, d):
    return (n + d - 1) // d

def report(bits, r, c, dsp, m, n, k, mhz):
    units = 3
    tiles_m, tiles_n = ceildiv(m, 4*r), ceildiv(n, 4*c)
    slowest = ceildiv(tiles_m, units) * tiles_n
    peak = 2 * r * c * units * mhz / 1000
    out_words = 16 * r * ceildiv(c * bits, 512)
    # The longest CU job needs at least 16*K issue cycles and a serialized
    # output drain per tile. This leaves out pipeline fill and AXI stalls.
    cycles = slowest * (16*k + out_words)
    bound = 2 * m * n * k * mhz / (cycles * 1000)
    dsps = units*r*c*dsp
    print(f"FP{bits}  {units} x {r}x{c}  DSP={dsps} ({dsps/6582-1:+.2%} vs Ozaki)  "
          f"tiles={tiles_m}x{tiles_n}  peak={peak:.2f} GFLOPS  "
          f"shape upper bound={bound:.2f} GFLOPS")

if __name__ == "__main__":
    p = ArgumentParser()
    for arg, default in (("m",2048), ("n",2048), ("k",1024)):
        p.add_argument("--"+arg, type=int, default=default)
    p.add_argument("--mhz",type=float,default=175)
    a=p.parse_args()
    if not isfinite(a.mhz) or min(a.m,a.n,a.k,a.mhz)<=0:
        p.error("positive M, N, K and clock required")
    print(f"M={a.m} N={a.n} K={a.k}, assumed clock {a.mhz:g} MHz, ideal limits only")
    for design in ((64,8,17,16),(128,5,9,49)):
        report(*design, **vars(a))
