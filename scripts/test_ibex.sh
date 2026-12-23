#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
f=${1:-64}; r=${2:-2}; c=${3:-3}
python3 fw/build_fw.py
dir=build/ibex_ctrl_${f}_${r}x${c}
mkdir -p "$dir"
cd "$dir"
mapfile -t sources < <(python3 ../../scripts/rtl_list.py)
xvlog --sv -d FP_BEHAVIORAL_DSP -i ../../rtl -i ../../rtl/ibex/inc "${sources[@]}" ../../tb/tb_ibex_control.sv >compile.log 2>&1 || { tail -n 30 compile.log; exit 1; }
xelab -timescale 1ns/1ps -mt 4 -generic_top "F=$f" -generic_top "R=$r" -generic_top "C=$c" tb_ibex_control -s sim >elab.log 2>&1 || { tail -n 30 elab.log; exit 1; }
xsim sim -runall -testplusarg "CUSTOM_FW=../../build/fw/custom_demo_fw.hex" >sim.log 2>&1 || { tail -n 30 sim.log; exit 1; }
if grep -qE 'Fatal:|Error:|FATAL|ERROR' sim.log; then cat sim.log; exit 1; fi
grep -F 'PASS ' sim.log
