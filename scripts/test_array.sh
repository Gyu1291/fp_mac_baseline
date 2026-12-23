#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
f=${1:-64}; r=${2:-2}; c=${3:-3}; k=${4:-13}; n=${5:-2}; test=${6:-array}
src=${VECTORS:-tiles}
prefix=''
if [[ $src == host ]]; then prefix=host_; fi
dir=build/${prefix}${test}${f}_${r}x${c}x${k}_${n}
mkdir -p "$dir"
cd "$dir"
if [[ $src == host ]]; then
    python3 ../../host/prepare.py input.bin --format "$f" --m "$((4*r*n-1))" --n "$((4*c*n-3))" --k "$k"
    OMP_NUM_THREADS=4 ../run --vectors input.bin
else
    g++ -std=c++17 -O2 ../../tests/tiles.cpp -lquadmath -o tiles
    ./tiles "$f" "$r" "$c" "$k" "$n" "$n"
fi
if [[ $test == kernel ]]; then
    mapfile -t sources < <(python3 ../../scripts/rtl_list.py)
    xvlog --sv -d FP_BEHAVIORAL_DSP -i ../../rtl -i ../../rtl/ibex/inc "${sources[@]}" ../../tb/tb_"$test".sv >compile.log || { tail compile.log;exit 1; }
else
    xvlog --sv -d FP_BEHAVIORAL_DSP ../../rtl/fp_product.sv ../../rtl/fp_fma.sv ../../rtl/fp_mac_array.sv ../../tb/tb_"$test".sv >compile.log || { tail compile.log;exit 1; }
fi
xelab -timescale 1ns/1ps -mt 4 -generic_top "F=$f" -generic_top "R=$r" -generic_top "C=$c" -generic_top "K=$k" -generic_top "NR=$n" -generic_top "NC=$n" tb_"$test" -s sim >elab.log || { tail elab.log;exit 1; }
xsim sim -runall >sim.log || { tail sim.log;exit 1; }
grep -F 'PASS ' sim.log || { tail sim.log;exit 1; }
