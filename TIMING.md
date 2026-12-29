# FPGA timing and IcePi Zero overclock boot

**Adding the three `MULTICYCLE ... 1X` constraints in `4eb4ee7` allowed
IcePi Zero to boot on hardware with overclock enabled.** On 2026-12-12,
the same core 0.0.21 RTL had stopped at a green screen with placement costs
3 and 1. We kept cost 3 and tightened the deadlines for `ram_req`,
`sel_rtg_d` and `sel_akiko_d`. Keep these constraints even when they
increase the reported timing score. The boot test passed with negative
slack still present.

## Summary of timing changes

| Area | Change and timing rationale |
|---|---|
| [SDRAM](rtl/sdram/sdram_ctrl.v) | Decode initialization commands in `ph10` for issue through `sd_cmd_next` in `ph11`. Register `readcache_fill` alongside the incoming data. |
| [CPU cache](rtl/sdram/cpu_cache_small.v) | Simplify RAM address selection and cache-line prediction. Prepare write data, byte masks and non-bank address bits early. Keep bank selection tied to write acceptance. Predecode FSM returns to idle and RAM write enables, and prepare both read ways during tag comparison. |
| [CFIDE](rtl/host/cfide.vhd) | Register USB loader requests and defer pointer updates. Register the SPI divider terminal count and separate reload, enable and decrement logic. SPI transaction initiation still uses the live host request. |
| [TG68K wrapper](rtl/soc/TG68K.vhd) | Guard RTG and Akiko accesses against instruction fetches. Constrain the three early request decoders to 1X and limit routing delay on the RTG ACK and CPU enable nets. |
| [RTG video](rtl/rtg/rtg_video.v) | Test bit 5 of the saturating 32-cycle drain counter. Allow 2X on selected owner and opposite-bank paths into the address registers. Keep same-bank row updates at 1X. |
| [FleaOhm audio](fpga/fleaohm/fleaohm.lpf) | Allow 2X from PWM `muxtoggle` to `scaledin[*]`. Both update on the same enable every 31 system clocks. |

IcePi Zero uses Diamond placement cost 1 (`-t 1`). IcePi Zero XL and Flea E5
use cost 3 (`-t 3`). FleaOhm uses cost 5 (`-t 5`). All four share the TG68K and RTG timing
preferences. The **1X CPU decoder change** restored boot on IcePi Zero.
The later **2X RTG changes** apply to framebuffer address updates.

The FleaOhm sweep used one fresh map of core 0.1.0 at `233e9ff` for costs
1, 2, 4 and 5. Cost 5 had the best worst-case decoder slack (−7.615 ns)
and the largest SDRAM output setup margin (+0.352 ns). Setup and hold
violations remain. This route has not been tested on FleaOhm hardware.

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
For this historical comparison, check for `-t 3` in the `.p2t` and zero
unrouted connections in the `.par`.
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

## IcePi Zero RTG acknowledgement routing

The worst single-cycle path in the working `4eb4ee7` build ran from
`rtg_reg_ack_d` through the shared CPU clock enable to `last_data_in[1]`.
Routing took 90% of its 12.269 ns delay. We kept the ACK and read-data
pipeline intact and reran cost-3 placement and routing on the same mapped
NCD with three additional `MAXDELAY NET` preferences. The new bitstream
also booted on hardware.

| Net | Target (ns) | Original worst delay (ns) | New worst delay (ns) |
|---|---:|---:|---:|
| `rtg_reg_ack_d` | 1.000 | 2.826 | 1.612 |
| `un28_clkena` | 2.500 | 3.763 | 3.558 |
| `un3_clkena_in` | 2.000 | 3.787 | 1.549 |

TRACE showed that the original path improved from −3.393 to +1.528 ns.
Of 647 RTG ACK paths into the kernel, 198 still failed setup, down from
417. The worst now ends at `opcode[5]` with −1.560 ns slack. Worst decoder
slack regressed from −8.084 to −8.765 ns. Timing remains open.

The LPFs for IcePi Zero, IcePi Zero XL, FleaOhm and Flea E5 share these
three preferences. The timing comparison and hardware boot result above
apply only to the standard IcePi Zero. Synplify generates the two enable
net names. After synthesis changes, check that each preference still scores
one net in TRACE and that the nets still drive the CPU enable.

The tested MAXDELAY bitstream had SHA-256
`6f6d107fed1cbb1f1d21b9444bbf4ee4caa18bf92d2ac91a8e072d5e9c215c8d`.

## RTG address timing

In [rtg_video.v](rtl/rtg/rtg_video.v), `owner` selects both the inputs to
the shared address calculation and the bank that captures `next_addr` on
an SDRAM ACK. Frame initialization loads both addresses directly from their
configured bases. The [IcePi Zero LPF](fpga/icepi-zero/icepi-zero.lpf)
contains two groups of 2X preferences.

* `52831a0` covers `owner` to `addr_top[*]` and `addr_bottom[*]`. Fetches
  drain before ownership changes, and the next ACK comes at least four
  clocks after slot allocation. Live requests and SDRAM address paths
  retain their single-cycle deadlines.
* `0f334c3` covers `row_left_bottom[*]` and `row_base_bottom[*]` to
  `addr_top[*]`, plus the symmetric top-to-bottom paths. A Yosys SAT
  check varied each source independently and proved that the opposite
  address register's next value stayed unchanged. The same check found
  real dependencies within each bank. Revisit these exceptions if the
  selection, write enables or initialization sequence changes.

We tested the four cross-bank preferences by rerunning TRACE on the
unchanged cost-3 routes for core 0.1.0 at `a009a36`. Both 2X and
`BLOCK PATH` removed the same reported setup failures. We chose 2X to
retain a finite setup deadline and hold checks.

| Board | RTG setup failures before → after | Worst cross-bank setup | Worst cross-bank hold |
|---|---:|---:|---:|
| IcePi Zero | 165 → 116 | +8.023 ns | +1.162 ns |
| FleaOhm | 6 → 5 | +8.745 ns | +1.166 ns |

These counts exclude TG68K and HDMI ×5. On IcePi Zero, 28 same-bank
row-to-address failures remained. Changing the preferences on an existing
route changes which paths TRACE flags. A fresh placement can change the
delays themselves.
