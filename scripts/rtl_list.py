#!/usr/bin/env python3
"""Parse fpga/files.tcl to provide ordered RTL source lists for simulation scripts."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def _extract_tcl_list(text: str, var_name: str) -> list[str]:
    m = re.search(rf"set\s+{re.escape(var_name)}\s+\[list\s+(.*?)\]", text, re.S)
    if not m:
        return []
    body = re.sub(r"\\\n", " ", m.group(1))
    return [tok for tok in body.split() if tok]


def all_rtl_files() -> list[Path]:
    text = (ROOT / "fpga/files.tcl").read_text()
    names = (
        _extract_tcl_list(text, "ibex_prim_files")
        + _extract_tcl_list(text, "ibex_rtl_files")
        + _extract_tcl_list(text, "fp_rtl_files")
    )
    return [ROOT / "rtl" / n for n in names]


if __name__ == "__main__":
    for p in all_rtl_files():
        print(p)
