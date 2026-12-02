#!/usr/bin/env python3
"""Prove beam-counter compare/select rewrites against the original production RTL."""
import argparse
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BASELINE = '6d543cac729f1664635e960a9f9cd7530627abec'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=Path('/tmp/minimig-beam-compare'))
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    original = subprocess.check_output(
        ['git', 'show', f'{BASELINE}:rtl/minimig/agnus_beamcounter.v'],
        cwd=ROOT, text=True)
    candidate = (ROOT / 'rtl/minimig/agnus_beamcounter.v').read_text()
    (output / 'gold.v').write_text(original)
    (output / 'gate.v').write_text(candidate)
    target = '(hpos == HSSTRT_VAL[8:0])'
    if candidate.count(target) != 1:
        raise ValueError('Missing unique mutation target')
    (output / 'mutant.v').write_text(candidate.replace(target, '(hpos != HSSTRT_VAL[8:0])'))
    # Paths in the Yosys scripts are relative to the output directory.
    for wide in (0, 1):
        for variant in ('gate', 'mutant'):
            stem = f'{variant}_wide{wide}'
            script = f'''read_verilog gold.v
chparam -set wide_hblank {wide} agnus_beamcounter
rename agnus_beamcounter gold
read_verilog {variant}.v
chparam -set wide_hblank {wide} agnus_beamcounter
rename agnus_beamcounter gate
proc
expose -evert-dff -shared gold gate
miter -equiv -flatten gold gate miter
hierarchy -top miter
select -assert-none t:$dff t:$adff
sat -verify -prove trigger 0 -show-inputs -show-outputs
'''
            (output / f'{stem}.ys').write_text(script)
            result = subprocess.run(['yosys', '-Q', '-T', '-s', f'{stem}.ys'],
                                    cwd=output, text=True, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT)
            (output / f'{stem}.log').write_text(result.stdout)
            if variant == 'gate':
                if result.returncode or 'SAT proof finished - no model found: SUCCESS!' not in result.stdout:
                    raise RuntimeError(f'Equivalence failed: {output / (stem + ".log")}')
                print(f'PASS beam wide_hblank={wide}: outputs and next state equivalent', flush=True)
            else:
                if result.returncode == 0 or 'proof did fail' not in result.stdout:
                    raise RuntimeError(f'Planted bug not rejected: {output / (stem + ".log")}')
                print(f'PASS beam wide_hblank={wide}: planted bug rejected', flush=True)


if __name__ == '__main__':
    main()
