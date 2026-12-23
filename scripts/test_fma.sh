#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
f=${1:-64}
mkdir -p build/fma$f
cd build/fma$f
g++ -std=c++17 -O2 ../../tests/vectors.cpp -lquadmath -o vectors
./vectors "$f" "${COUNT:-6000}" > vectors.hex
xvlog --sv ../../rtl/fp_product.sv ../../rtl/fp_fma.sv ../../tb/tb_fma.sv >compile.log
xvlog "${XILINX_VIVADO:-/tools/Xilinx/Vivado/2022.2}/data/verilog/src/glbl.v" >>compile.log
xelab -timescale 1ns/1ps -L unisims_ver -mt 4 -generic_top "F=$f" tb_fma glbl -s sim >elab.log
xsim sim -runall >sim.log
grep 'PASS FMA' sim.log
