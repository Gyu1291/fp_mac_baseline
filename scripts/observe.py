"""Follow both detached hardware targets without changing or restarting either one."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

FORMATS = (64, 128)


def stage(log):
    phase = '시작'
    detail = ''
    steps = dict(system_link='시스템 연결', cf2sw='인터페이스 생성',
                 rtd2_system_diagram='연결도 생성', vpl='하드웨어 준비',
                 create_project='프로젝트 생성', create_bd='블록 설계 생성',
                 update_bd='블록 설계 갱신', generate_target='IP 생성',
                 config_hw_runs='합성 준비', synth='합성', impl='구현 준비')
    labels = {'logic optimization': '논리 최적화', 'logic placement': '배치',
              'logic routing': '배선', 'bitstream generation': '비트스트림 생성'}
    with log.open(errors='replace') as data:
        for line in data:
            if m := re.search(r'Run (?:run_link|vpl): Step (\w+): (\w+)', line):
                if m[1] == 'impl' and m[2] == 'Completed':
                    phase, detail = 'xclbin 생성', ''
                elif m[2] == 'Started':
                    phase, detail = steps.get(m[1], m[1]), ''
            elif m := re.search(r'Block-level synthesis.*?(\d+) of (\d+) jobs complete', line):
                phase, detail = '합성', f' {m[1]}/{m[2]}'
            elif m := re.search(r'\] Starting (logic optimization|logic placement|logic routing|bitstream generation)', line):
                phase, detail = labels[m[1]], ''
            elif m := re.match(r'\[\d\d:\d\d:\d\d\] Phase ([\d.]+)', line):
                detail = ' ' + m[1]
            elif 'Run completed. Additional information' in line:
                phase, detail = '결과 검증', ''
    return phase + detail


def read_target(job, f):
    d = job / f'fp{f}'
    log = d / 'console.log'
    if (d / 'exit').exists():
        code = int((d / 'exit').read_text())
        return ('failed', '실패') if code else ('completed', '완료')
    pid = int((d / 'pid').read_text())
    try:
        args = Path(f'/proc/{pid}/cmdline').read_bytes().split(b'\0')
    except FileNotFoundError:
        args = []
    if str(job).encode() not in args:
        if (d / 'exit').exists():
            return read_target(job, f)
        return 'failed', '프로세스 종료'
    return 'running', stage(log)


def attach(job, fmt=None):
    root = Path(__file__).resolve().parents[1]
    if fmt is not None:
        f = int(fmt)
        if f not in FORMATS:
            raise ValueError(f'Unsupported format: {fmt}')
        formats = [f]
        work = root / f'build/base{f}'
        config = root / f'buildturn_base{f}.toml'
    else:
        formats = list(FORMATS)
        work = root / 'build/base'
        config = root / 'buildturn.toml'
    work.mkdir(parents=True, exist_ok=True)
    if not (work / '.git').exists():
        subprocess.run(['git', 'init', '-q', work], check=True)
    if not job.is_relative_to(work / 'jobs'):
        raise ValueError(f'Expected an existing local build under {work / "jobs"}')
    record = {'job': str(job), 'root': str(root), 'formats': formats, 'inputs': {}}
    for f in formats:
        d = job / f'fp{f}'
        record['inputs'][str(f)] = (d / 'inputs.sha256').read_text()
    shutil.copyfile(__file__, work / 'observe.py')
    (work / 'attached.json').write_text(json.dumps(record, indent=2) + '\n')
    cmd = [Path.home() / 'buildturn/.venv/bin/buildturn', '-c', config]
    subprocess.run(cmd + ['check'], check=True)
    subprocess.run(cmd + ['start', '--observe', '--attach', job], check=True)


def main(action, directory, fmt=None):
    job = Path(directory).resolve()
    if action == 'attach':
        return attach(job, fmt)
    pinned = json.loads(Path('attached.json').read_text())
    if pinned['job'] != str(job):
        raise ValueError('Attached build has changed')
    formats = pinned.get('formats', list(FORMATS))
    targets = {f: read_target(job, f) for f in formats}
    states = {item[0] for item in targets.values()}
    # Keep monitoring the other target even if one of the links fails early.
    state = 'running' if 'running' in states else 'failed' if 'failed' in states else 'completed'
    if action == 'probe':
        label = ' · '.join(f'FP{f} {item[1]}' for f, item in targets.items())
        print(json.dumps(dict(state=state, stage=label, targets=targets), ensure_ascii=False))
        return
    if action != 'verify' or state != 'completed':
        raise ValueError('Build must finish successfully')
    root = Path(pinned['root'])
    for f in formats:
        d = job / f'fp{f}'
        if (d / 'inputs.sha256').read_text() != pinned['inputs'][str(f)]:
            raise ValueError('Build input manifest changed')
        for name in ['inputs.sha256', 'output.sha256']:
            subprocess.run(['sha256sum', '--check', d / name], cwd=root, check=True)
        if f'fp{f}_mac_kernel' not in (d / 'xclbin.info').read_text():
            raise ValueError('Wrong kernel')
        impl = root / f'build/hw{f}/_x/link/vivado/vpl/prj/prj.runs/impl_1'
        for step in ['route_design', 'write_bitstream']:
            if not (impl / f'.{step}.end.rst').is_file() or (impl / f'.{step}.error.rst').exists():
                raise ValueError(f'FP{f} missing successful {step}')


if __name__ == '__main__':
    main(*sys.argv[1:])
