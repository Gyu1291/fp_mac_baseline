#!/usr/bin/env python3
"""Collect local evidence from the OOC, simulation and system_link runs."""
import json
from pathlib import Path
import re
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
build = root / 'build'

def require(value, context):
    if not value:
        raise SystemExit("Missing or invalid result in " + str(context))

def collect(f, r, c, dsps):
    work = build / f'fp_mac_array{f}'
    util = (work / 'util.rpt').read_text().splitlines()
    top = next(line for line in util if '(top)' in line)
    values = [int(x.strip()) for x in top.split('|')[3:-1]]
    lut, _, _, _, ff, _, _, _, dsp = values
    require(dsp == r*c*dsps, work/'util.rpt')
    timing = (work / 'timing.rpt').read_text().splitlines()
    idx = next(i for i, line in enumerate(timing) if 'WNS(ns)' in line and 'TNS(ns)' in line)
    slack = timing[idx+2].split()
    link = (build / f'check{f}/check.log').read_text()
    require("Step system_link: Completed" in link, 'system_link')
    name = f'fp{f}_mac_kernel'
    for cu in range(3):
        for j, arg in enumerate(('matrix_a','matrix_b','matrix_c')):
            bank = 8*cu+j
            require(f'{name}_{cu+1}, k_port: {arg}, sptag: HBM[{bank}]' in link, f'{name} HBM[{bank}]')
    hw = build / f'hw{f}'
    require("Integrity check passed" in (hw / 'package.log').read_text(), hw)
    with ZipFile(hw / (name+'.xo')) as xo:
        from rtl_list import all_rtl_files
        rtl_by_name = {p.name: p for p in all_rtl_files()}
        rtl_by_name[name+'.v'] = hw/(name+'.v')
        for member in xo.namelist():
            if member.endswith(('.sv', '.v')) and '/src/' in member:
                fname = Path(member).name
                if fname in rtl_by_name:
                    require(xo.read(member) == rtl_by_name[fname].read_bytes(), rtl_by_name[fname])
    tests = []
    for name in [f'fma{f}', f'array{f}_{r}x{c}x1024_1', f'host_kernel{f}_{r}x{c}x19_2']:
        text = (build / name / 'sim.log').read_text()
        match = re.search(r'^PASS .+$', text, re.MULTILINE)
        require(match and 'Fatal:' not in text, name)
        tests.append(match.group())
    return dict(precision=f, rows=r, cols=c, dsp_per_mac=dsps,
                array_ooc=dict(dsp=dsp, lut=lut, ff=ff, wns_ns=float(slack[0]), whs_ns=float(slack[4])),
                projected_three_array_dsp=3*dsp, tests=tests, xo_source_match=True,
                system_link_hbm_mappings_checked=9)

if __name__ == '__main__':
    data = dict(part='xcu55c-fsvh2892-2L-e', target_mhz=175, period_ns=5.714,
                scope='One synthesized MAC array per precision. No placement, routing or board measurements.',
                targets=[collect(64,8,17,16), collect(128,5,9,49)])
    print(json.dumps(data, indent=2))
