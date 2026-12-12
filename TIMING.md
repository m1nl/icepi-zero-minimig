# IcePi Zero overclock boot failure

On 2026-12-12, an IcePi Zero running core 0.0.21 booted on hardware with
overclock enabled after we gave three TG68K request decoders a one-cycle
timing requirement. The same RTL had stopped at a green screen with placement
costs 3 and 1. **This is a working hardware reference. Timing remains open.**

## What changed at the clock edge

The LPF sets `clk_sys` to 114.3 MHz, about 8.75 ns per cycle. Overclock
advances bus requests by one clock without changing the PLL.
[TG68K.vhd](rtl/soc/TG68K.vhd) latches `overclock_d` when overclock, Turbo
Kickstart and Turbo Chip RAM are all enabled. The two turbo inputs stay low
while the ROM overlay is active.

At a CPU advance (`clkena`), the wrapper clears the registered requests and
loads `slower` with `0111`. The next two rising edges shift it to `0011` and
`0001`. The wrapper samples the address selects at each edge. In overclock
mode, `req_enable` opens after the first edge, when `slower(2)` clears.
Normal mode waits for the second edge, when `slower(1)` clears. A stale
first sample can therefore select the wrong device in overclock mode.

The broad 3X and 4X multicycle preferences allowed more time than this first
sample has. We added explicit **1X** paths from
`virtual_top/tg68k/pf68K_Kernel_inst/*` to `ram_req`, `sel_rtg_d` and
`sel_akiko_d` under `virtual_top/tg68k/`. The host interface is disabled
on these boards. The chipset still waits for `slower(0)`. We kept the
existing kernel and cache preferences.

## How we diagnosed it

1. A build from `be821e1` had booted, but earlier results varied between
   builds. We used `98aefb7` as the controlled baseline. It includes the
   cache prediction and combined-write changes and the RTG/Akiko fetch guard.
   The guard alone did not restore boot. Changing placement cost alone also
   failed. Cost 1 improved some ALU paths while the worst TG68K-to-cache
   slack fell from −1.724 to −2.602 ns.
2. In a temporary version of the [TG68K MMIO test](bench/rtg_hdmi/rtg_cpu_mmio_tb.v),
   we held address bits `[23:21]` at their previous values across the first
   sample on a RAM-to-RTG transition. Normal mode passed. With overclock,
   an RTG write left incorrect registers and a separate read test returned
   `203C` instead of `8321` on the fetch at `0000023E`. This demonstrated
   a failure mechanism. We did not capture the failing bus cycle on hardware.
3. We restored cost 3 and changed only the LPFs. The synthesized EDIF files
   matched apart from the timestamp. The generated IcePi Zero preferences
   differed only by the three 1X entries and the timestamp. We ran TRACE
   again on the old routed NCD using the new preferences so both routes
   were measured against the same deadlines. We excluded HDMI ×5 throughout.

## Cost-3 results

All measurements are in ns. Full setup slack includes control logic.
For the address delay columns only, we excluded paths through
`virtual_top/un2_cpu_internal` in a temporary TRACE run. The worst path
can start at a different register after placement.

| Destination | Failed boot, full slack | Booted, full slack | Failed boot, address delay | Booted, address delay |
|---|---:|---:|---:|---:|
| `ram_req` | −12.961 | −7.604 | 21.970 | 13.840 |
| `sel_rtg_d` | −11.391 | −8.044 | 18.941 | 12.204 |
| `sel_akiko_d` | −11.059 | −8.084 | 17.445 | 12.368 |

The worst RAM address delay dropped **8.130 ns**. Initial congestion barely
changed (23.33% to 23.27%). Cache setup slack worsened for `cpu_sm_state`
(−1.724 to −3.173 ns) and `cpu_cache_ack` (−0.783 to −2.916 ns). This
supports the early-decode hypothesis. A single boot cannot identify the
exact failing path or establish reliable operation across boards and builds.

All three worst full decoder paths now pass through `cpu_internal`.
This signal includes `skipFetch`, which can depend on ALU carry for
`DBcc` in [the TG68K kernel](rtl/tg68k/TG68KdotC_Kernel.vhd). Removing
the second `cpu_internal` check in `ramcs_n` could admit a cancelled
request. The working build retains that check.

## Repeating the comparison

Use Diamond 3.14.0.75.2, patch 132427, for the LFE5U-25F speed grade 6.
Run `./fpga/icepi-zero/build.sh --version=0.0.21` at each revision and
save the routed `.ncd`, `.prf`, `.par`, `.twr` and `.bit` before rebuilding.
Check for `-t 3` in the `.p2t` and zero unrouted connections in the `.par`.
Confirm all three 1X preferences score paths in the TWR. With the new PRF
and both routed NCDs copied into a scratch directory, run the following
in a Diamond shell.

```sh
trce -v 1 -gt -sp 6 -o before.twr before.ncd decoder.prf
trce -v 1 -gt -sp 6 -o after.twr after.ncd decoder.prf
```

For the address diagnostic, repeat with a copy of the PRF containing
`BLOCK NET "virtual_top/un2_cpu_internal" ;` after verifying the net name
in the routed design. **Keep this exclusion out of the LPF and signoff
report.** With `-e 32000`, each decoder reached the reporting limit on
both routes. Compare delays and slack rather than relying on error totals.

The tested bitstream had SHA-256
`d2f766416b59b23c1c4253abecb2145f3ea4f7fb57ef1b1208b81e66b7ee0949`.
The same LPF change covers IcePi Zero XL, FleaOhm and Flea E5. Only the
standard IcePi Zero was rebuilt and boot-tested in this comparison.
Repeated cold boots and memory stress tests remain to be verified.
