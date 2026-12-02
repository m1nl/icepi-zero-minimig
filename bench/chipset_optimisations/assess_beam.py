#!/usr/bin/env python3
"""Compare isolated ECP5 mapping of the original and revised beam counter."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BASELINE = '6d543cac729f1664635e960a9f9cd7530627abec'
METRICS = ('LUT4', 'CCU2C', 'TRELLIS_FF', 'PFUMX', 'L6MUX21', 'DP16KD',
           'TRELLIS_DPR16X4')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=Path('/tmp/minimig-beam-area'))
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    sources = {
        'before': subprocess.check_output(
            ['git', 'show', f'{BASELINE}:rtl/minimig/agnus_beamcounter.v'],
            cwd=ROOT, text=True),
        'after': (ROOT / 'rtl/minimig/agnus_beamcounter.v').read_text(),
    }

    def assess(item):
        version, wide = item
        target = output / f'{version}_wide{wide}'
        target.mkdir(exist_ok=True)
        (target / 'beam.v').write_text(sources[version])
        script = f'''read_verilog beam.v
chparam -set wide_hblank {wide} agnus_beamcounter
synth_ecp5 -top agnus_beamcounter -json netlist.json
stat
'''
        (target / 'synth.ys').write_text(script)
        with (target / 'yosys.log').open('w') as log:
            subprocess.run(['yosys', '-Q', '-T', '-s', 'synth.ys'], cwd=target,
                           stdout=log, stderr=subprocess.STDOUT, check=True)
        netlist = json.loads((target / 'netlist.json').read_text())
        counts = Counter(cell['type'] for cell in
                         netlist['modules']['agnus_beamcounter']['cells'].values())
        metrics = {name: counts[name] for name in METRICS}
        metrics['LUT4_plus_2_CCU2C'] = counts['LUT4'] + 2 * counts['CCU2C']
        metrics['all_cells'] = dict(sorted(counts.items()))
        return target.name, metrics

    cases = [(version, wide) for wide in (0, 1) for version in sources]
    with ThreadPoolExecutor(max_workers=2) as pool:
        results = dict(pool.map(assess, cases))
    metadata = {
        'baseline': BASELINE,
        'yosys': subprocess.check_output(['yosys', '-V'], text=True).strip(),
        'source_sha256': {name: hashlib.sha256(text.encode()).hexdigest()
                          for name, text in sources.items()},
        'limitations': 'Isolated default synth_ecp5 mapping, all module outputs kept; '
                       'not Synplify, not placed/routed area or timing. '
                       'LUT4+2*CCU2C estimates LUT positions, not packed slices.',
        'results': results,
    }
    (output / 'results.json').write_text(json.dumps(metadata, indent=2) + '\n')
    for case, metrics in results.items():
        print(case + ': ' + json.dumps({k: v for k, v in metrics.items()
                                       if k != 'all_cells'}), flush=True)


if __name__ == '__main__':
    main()
