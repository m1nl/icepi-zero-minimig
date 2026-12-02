# Focused chipset optimization comparisons

Run from the repository root with Python 3 and Icarus Verilog:

```sh
python3 bench/chipset_optimisations/run.py
python3 bench/chipset_optimisations/run.py mouse --board fleaohm
python3 bench/chipset_optimisations/run.py --check-mutations
```

Optional positional cases are `blitter`, `sprite` and `mouse`. Products and
reference sources go to `/tmp/minimig-chipset-optimisations`; use `--output`
to select another directory. IcePi Zero XL shares the IcePi Zero input defines.
The mouse case includes the chosen board's defines and the real OSD dependencies.

The runner retrieves the original production modules from Git commit
`6d543cac729f1664635e960a9f9cd7530627abec`, renames their modules, and compares
those complete sources with the working RTL. That commit must be available in
local history. No reference depends on the neighboring NanoMig repository.
For Icarus 13 compatibility, the mouse case moves three existing forward
register declarations before their uses in temporary copies of both versions.
Production files are not changed by the runner.

- **Blitter:** all 32,768 signed modulos and 16 control combinations at five
  pointer boundaries (2,621,440 cases), followed by 20,000 deterministic random
  cycles through the actual pointer/modulo banks. Checks next-pointer arithmetic,
  line-mode sign, address output, register writes, bank selection and enables.
- **Sprite:** the full shifter and generic synchronous sprite RAM, with all four
  FMODE encodings, one/two/four-clock pixel intervals, stalls, bank reloads,
  draining beyond 64 shifts, live FMODE changes, reset/rearming and 40,000
  deterministic random cycles. Compares serialized output, selected bits,
  attach and control state. The generic RAM models logical latency; it does not
  model the board's vendor EBR primitive.
- **Mouse:** all four-pin transitions and all 256 initial byte values for both
  axes/ports, digital/analog second-port mappings, clock-enable hold and JOYTEST
  priority/partial writes (393,216 cases). Exhausts each byte's mouse/docking
  inputs in both JOY0DAT modes (131,072 cases), and checks both adjacent JOY1DAT
  branches (512 cases). Synchronized pin values and mouse-input counters are
  forced at the boundaries of the changed logic; external input transport and
  OSD behavior are outside this comparison.

Unreset state is seeded consistently once, including the equivalent sprite
index/drained encoding. These tests establish behavior from that state, rather
than FPGA power-up behavior. `--check-mutations` also requires the benches to
reject a removed blitter correction operand, removed sprite drain masking and
removed joystick mouse-bit masking. Logs record the deliberate failures.

These are module comparisons, not full-design regressions. They do not measure
resource savings or establish placed/routed timing or board functionality.

## Beam-counter compare/select proof (#8)

```sh
python3 bench/chipset_optimisations/check_beam.py
```

Requires Yosys. The runner compares the full production beam-counter module
with the same baseline commit listed above, for both `wide_hblank` settings.
It converts registers into matching Q inputs and next-state outputs, then
uses SAT to prove that all common outputs and next-state functions agree for
arbitrary input/state values. Register clocks and asynchronous reset controls/
values are compared too. No initial-state assumptions or gold-X masking are
used. This covers normal/shadow selection, programmable/default timing,
PAL/NTSC, interlace tracking, reset and maximum-value `+1` comparisons.
The script also requires a deliberately inverted default HSSTRT comparator
to fail for each parameter setting. Sources, scripts and proof/counterexample
logs go to `/tmp/minimig-beam-compare` by default.

This is equivalence of the RTL state transition and output functions; it does
not model propagation of simulation `#1` delays or establish routed timing.

### Isolated ECP5 area comparison

```sh
python3 bench/chipset_optimisations/assess_beam.py
```

Yosys 0.70 (`28ba3cb92-dirty`), default `synth_ecp5`, with all beam-counter
module outputs retained:

| wide_hblank | Version | LUT4 | CCU2C | Flip-flops | PFUMX | L6MUX21 | LUT4 + 2×CCU2C |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 (production) | Original | 822 | 27 | 284 | 272 | 135 | 876 |
| 0 (production) | Compare before select | 602 | 26 | 284 | 112 | 48 | 654 |
| 1 | Original | 852 | 26 | 284 | 284 | 145 | 904 |
| 1 | Compare before select | 673 | 26 | 284 | 159 | 81 | 725 |

The production setting saves 220 ordinary LUT4s (26.8%) and one carry cell;
the rough occupied-LUT-position estimate drops by 222 (25.3%). Both wider mux
counts fall, and register counts are unchanged. Neither version uses RAM.
This supports retaining the change as an area optimization in this mapping.

The comparison uses identical relative source filenames and synthesis options.
Source snapshots, hashes, scripts, logs, mapped netlists and complete cell counts
are saved to `/tmp/minimig-beam-area`; `--output` changes the destination.
`LUT4 + 2×CCU2C` estimates LUT positions, not packed slices. These isolated Yosys
counts do not establish savings in the production Synplify flow, integrated
placement/routing or timing closure.
