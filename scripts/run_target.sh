#!/usr/bin/env bash
# Run inside a detached tmux window. The second argument is the run directory.
set -euo pipefail
cd "$(dirname "$0")/.."
f=${1:?precision required}
case "$f" in 64|128) ;; *) exit 2;; esac
job=${2:?job directory required}/fp$f
mkdir "$job"
exec >"$job/console.log" 2>&1
finish() {
    local rc=$?
    printf '%s\n' "$rc" >"$job/exit.tmp"
    mv "$job/exit.tmp" "$job/exit"
    printf 'FP%s finished with exit %s at %s\n' "$f" "$rc" "$(date -Is)"
}
trap finish EXIT
printf '%s\n' "$$" >"$job/pid"
printf 'FP%s started at %s\n' "$f" "$(date -Is)"
out="build/hw$f"
kernel="fp${f}_mac_kernel"
make "package$f"
sha256sum "$out/$kernel.xo" "$out/link.cfg" >"$job/inputs.sha256"
make "hardware$f"
test -s "$out/$kernel.xclbin"
sha256sum --check "$job/inputs.sha256"
xclbinutil --info --input "$out/$kernel.xclbin" >"$job/xclbin.info"
grep -Fq "$kernel" "$job/xclbin.info"
sha256sum "$out/$kernel.xclbin" >"$job/output.sha256"
