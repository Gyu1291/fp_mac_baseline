#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
fmt=${1:?64 or 128}
top=${2:-fp_mac_array}
mkdir -p build/$top$fmt
cd build/$top$fmt
vivado -mode batch -source ../../fpga/synth.tcl -tclargs "$fmt" "$top" >synth.log 2>&1 || { tail -n 20 synth.log; exit 1; }
grep -E '^(DSP48E2 count|PASS synth)' synth.log
grep -A2 'WNS(ns)' timing.rpt | head -3
