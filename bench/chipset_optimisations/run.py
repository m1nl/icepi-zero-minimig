#!/usr/bin/env python3
"""Focused comparisons against the production RTL before optimisations 9/10/12."""
import argparse
import re
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BASELINE = '6d543cac729f1664635e960a9f9cd7530627abec'
MODULES = {'blitter': 'agnus_blitter_adrgen', 'sprite': 'denise_sprites_shifter',
           'mouse': 'userio'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cases', nargs='*', choices=list(MODULES), default=list(MODULES))
    parser.add_argument('--check-mutations', action='store_true',
                        help='also require a deliberate bug in each candidate to fail')
    parser.add_argument('--board', choices=['icepi-zero', 'fleaohm'], default='icepi-zero')
    parser.add_argument('--output', type=Path, default=Path('/tmp/minimig-chipset-optimisations'))
    args = parser.parse_args()
    args.output = args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=True)
    for case in args.cases:
        module = MODULES[case]
        relative = f'rtl/minimig/{module}.v'
        source = subprocess.check_output(['git', 'show', f'{BASELINE}:{relative}'],
                                         cwd=ROOT, text=True)
        # Preserve the complete original module, including author notices.
        source = source.replace(f'module {module}', f'module {module}_gold', 1)
        candidate = ROOT / relative
        if case == 'mouse':
            # Icarus 13 rejects three existing forward references. Move only
            # declarations in temporary copies, identically in both versions.
            def declare_before_use(text):
                names = ('potcap', 'cd32pad1_reg', 'cd32pad2_reg')
                moved = []
                for name in names:
                    pattern = rf'^reg[^\n;]*\b{name}\s*;[^\n]*\n'
                    match = re.search(pattern, text, re.MULTILINE)
                    if match is None:
                        raise ValueError(f'Missing declaration: {name}')
                    moved.append(match.group())
                    text = text[:match.start()] + text[match.end():]
                position = text.index('// local signals')
                return text[:position] + ''.join(moved) + text[position:]
            source = declare_before_use(source)
            candidate = args.output / 'userio_candidate.v'
            candidate.write_text(declare_before_use((ROOT / relative).read_text()))
        golden = args.output / f'{module}_gold.v'
        golden.write_text(source)
        binary = args.output / case
        sources = [ROOT / 'bench/chipset_optimisations' / f'{case}_tb.sv',
                   candidate, golden]
        if case == 'sprite':
            sources.append(ROOT / 'rtl/minimig/sprite_ram.v')
        if case == 'mouse':
            sources.extend(ROOT / name for name in (
                'rtl/minimig/userio_osd.v', 'rtl/minimig/userio_osd_spi.v',
                'rtl/fifo/sync_fifo.v'))
        command = ['iverilog', '-g2012', '-I', str(ROOT / 'rtl/minimig'),
                   '-I', str(ROOT / 'fpga' / args.board), '-I', str(ROOT / 'rtl/soc'),
                   '-s', f'{case}_tb', '-o', str(binary), *map(str, sources)]
        subprocess.run(command, check=True)
        subprocess.run(['vvp', str(binary)], check=True)
        if args.check_mutations:
            changes = {
                'blitter': ('bltptr_out + op_mod + op_c', 'bltptr_out + op_mod'),
                'sprite': (' & ~drained', ''),
                'mouse': ("joy1enable ? 16'hfcfc : 16'hffff", "16'hffff"),
            }
            old, new = changes[case]
            text = candidate.read_text()
            if old not in text:
                raise ValueError(f'Mutation target missing: {case}')
            mutant = args.output / f'{module}_mutant.v'
            mutant.write_text(text.replace(old, new))
            mutant_command = [str(binary) + '_mutant' if arg == str(binary) else
                              str(mutant) if arg == str(candidate) else arg
                              for arg in command]
            subprocess.run(mutant_command, check=True)
            result = subprocess.run(['vvp', str(binary) + '_mutant'], text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            (args.output / f'{case}_mutation.log').write_text(result.stdout)
            if result.returncode == 0 or 'FATAL:' not in result.stdout:
                raise RuntimeError(f'{case} bench failed to reject planted bug')
            print(f'PASS {case}: planted bug rejected', flush=True)


if __name__ == '__main__':
    main()
