#!/usr/bin/env python3
"""Run actual .card callbacks on the TG68K CPU with behavioral RAM/MMIO.

Requires driver headers in amiga_sw/rtg/.deps, vasm, GHDL and Icarus.
An existing GHDL-generated TG68K netlist can be reused with --cpu-netlist.
This verifies callback behavior, not Picasso96Mode's own code or SDRAM timing.
"""
import argparse
from itertools import product
import os
from pathlib import Path
import tempfile

from sim_core import assemble_rom, build_cpu, run_rom

DRIVER = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu-netlist', type=Path)
    parser.add_argument('--profile', choices=('all', '1024x768', '1280x720'), default='all')
    parser.add_argument('--rtg-720p', dest='profile', action='store_const', const='1280x720')
    parser.add_argument('--vasm', default=os.environ.get(
        'VASM', str(Path(os.environ.get('VBCC', Path.home() / 'vbcc')) / 'bin/vasmm68k_mot')))
    parser.add_argument('--inc-asm', type=Path, default=DRIVER / '.deps/NDK_3.9/Include/include_i')
    parser.add_argument('--p96-private', type=Path, default=DRIVER / '.deps/Picasso96Develop/PrivateInclude')
    parser.add_argument('--p96-public', type=Path, default=DRIVER / '.deps/Picasso96Develop/Include')
    args = parser.parse_args()
    source = (DRIVER / 'minimig.card.asm').read_text()
    # Exercise the same source sizes under each fixed monitor profile.
    dimensions = [
        (1024, 768), (1280, 720), (512, 384), (640, 360), (320, 240), (320, 192),
        (336, 256), (416, 240), (640, 480), (960, 540), (800, 600), (640, 400),
        (1024, 721), (1025, 720), (1024, 720), (1025, 721), (1280, 721),
        (1280, 360), (1280, 352), (320, 256), (337, 257), (513, 385),
        (320, 208), (319, 192), (320, 191), (1, 1), (1024, 0), (0, 768),
        (0, 0), (1281, 720), (1024, 769), (65535, 65535),
        (479, 320), (480, 320), (481, 320), (416, 272), (417, 272),
        (1280, 240), (1280, 368), (644, 359), (641, 352),
        (16, 16), (15, 16), (16, 15), (16, 720), (341, 256), (342, 256),
        (426, 240), (427, 240), (640, 361), (320, 200), (640, 256),
    ]
    profiles = ('1024x768', '1280x720') if args.profile == 'all' else (args.profile,)
    records = []
    for profile, (w, h) in product(profiles, dimensions):
        wide = profile == '1280x720'
        width, height, physical_ht, physical_vt, hporch, hsync, vporch, vsync = (
            (1280, 720, 1650, 750, 110, 40, 5, 5) if wide else
            (1024, 768, 1344, 806, 24, 136, 3, 6))
        valid = 16 <= w <= width and 16 <= h <= height
        factor = min(3, width // w, height // h) if valid else 1
        sw = w & ~15
        encoding = 5 * (factor - 1) if valid else 65535
        index = factor - 1
        ht = (physical_ht + factor - 1)//factor
        vt = (physical_vt + factor - 1)//factor
        canvas_w = width // factor
        canvas_h = height // factor
        left = (width - sw*factor)//32 if valid else 0
        top = (height - h*factor)//2 if valid else 0
        logical_w, logical_h = (w, h) if valid else (width, height)
        hs = (hporch + factor - 1)//factor + canvas_w - logical_w
        vs = (vporch + factor - 1)//factor + canvas_h - logical_h
        physical_pixels = physical_ht * physical_vt
        clock = (66000000*ht*vt + physical_pixels//2)//physical_pixels
        records.append(f'    dc.w {w},{h},{encoding},{index}\n'
                       f'    dc.l {clock}\n'
                       f'    dc.w {ht},{vt},{ht-logical_w},{vt-logical_h},{hs},{vs}\n'
                       f'    dc.w {hsync//factor},{(vsync+factor-1)//factor}\n'
                       f'    dc.w {left},{left+sw*factor//16},{top},{top+h*factor if valid else 0},{sw}\n'
                       f'    dc.w {2 if wide else 0}\n')
    rom = '''    machine 68020
    include libraries/Picasso96.i
    include boardinfo.i
    include settings.i
CardData_ModeValid = gbi_CardData+26
CardData_VRepeat = gbi_CardData+28
CardData_VOrigin = gbi_CardData+30
CardData_VStop = gbi_CardData+32
CardData_SourceWidth = gbi_CardData+34
CardData_RasterBits = gbi_CardData+36
RTG_DISPLAY_SWITCH = $10
RTG_REPEAT = $14
RTG_STRIDE = $16
RTG_VIEW_HSTART = $18
RTG_VIEW_HSTOP = $1a
RTG_VIEW_VSTART = $1c
RTG_VIEW_VSTOP = $1e
RTG_ROW_BURSTS = $20
RTG_SPLIT_ROW = $12
RTG_RGB_FORMATS EQU (RGBFF_CLUT|RGBFF_R5G6B5|RGBFF_R5G5B5)
BUG macro
    endm
    org 0
    dc.l $2000,$100
    dcb.b $100-*,0
start:
    lea $1400,a0
    lea $1800,a4
    lea cases(pc),a3
    move.l #$b80100,gbi_RegisterBase(a0)
    move.l #$800000,gbi_MemoryBase(a0)
    lea wide_tooltypes(pc),a1
    bsr FindRaster
    cmpi.w #2,CardData_RasterBits(a0)
    bne fail
    lea default_tooltypes(pc),a1
    bsr FindRaster
    tst.w CardData_RasterBits(a0)
    bne fail
'''
    rom += """    move.w #16,CardData_SourceWidth(a0)
    move.w #1,CardData_VRepeat(a0)
    clr.w CardData_VOrigin(a0)
    move.w #128,CardData_VStop(a0)
    moveq #1,d0
    bsr SetSplitPosition
    cmpi.w #$7ff,$b80112
    bne fail
    moveq #32,d0
    bsr SetSplitPosition
    cmpi.w #32,$b80112
    bne fail
    move.w #512,CardData_SourceWidth(a0)
"""
    for factor in (1, 2, 3):
        last = 15
        rom += f'''    move.w #{factor},CardData_VRepeat(a0)
    move.w #16,CardData_VOrigin(a0)
    move.w #{16+16*factor},CardData_VStop(a0)
    move.w #{last},d0
    bsr SetSplitPosition
    cmpi.w #{16 + last * factor},$b80112
    bne fail
    move.w #{last+1},d0
    bsr SetSplitPosition
    cmpi.w #$7ff,$b80112
    bne fail
    move.w #21846,d0
    bsr SetSplitPosition
    cmpi.w #$7ff,$b80112
    bne fail
'''
    rom += '    move.w #CASE_COUNT-1,d4\n'
    rom += '''case_loop:
    lea default_tooltypes(pc),a1
    tst.w 38(a3)
    beq .profile_ready
    lea wide_tooltypes(pc),a1
.profile_ready:
    bsr FindRaster
    moveq #0,d6
format_loop:
    moveq #RGBFB_CLUT,d7
    tst.w d6
    beq .format_ready
    moveq #RGBFB_R5G6B5,d7
    cmpi.w #1,d6
    beq .format_ready
    moveq #RGBFB_R5G5B5,d7
.format_ready:
    movea.l a4,a1
    move.w (a3),gmi_Width(a1)
    move.w 2(a3),gmi_Height(a1)
    bsr ModeRepeat
    cmp.w 4(a3),d0
    bne fail
    move.l #25000000,d0
    bsr ResolvePixelClock
    cmp.w 6(a3),d0
    bne fail
    move.l 8(a3),d3
    cmp.l gmi_PixelClock(a1),d3
    bne fail
    move.w 12(a3),d3
    cmp.w gmi_HorTotal(a1),d3
    bne fail
    move.w 14(a3),d3
    cmp.w gmi_VerTotal(a1),d3
    bne fail
    move.w 16(a3),d3
    cmp.w gmi_HorBlankSize(a1),d3
    bne fail
    move.w 18(a3),d3
    cmp.w gmi_VerBlankSize(a1),d3
    bne fail
    move.w 20(a3),d3
    cmp.w gmi_HorSyncStart(a1),d3
    bne fail
    move.w 22(a3),d3
    cmp.w gmi_VerSyncStart(a1),d3
    bne fail
    move.w 24(a3),d3
    cmp.w gmi_HorSyncSize(a1),d3
    bne fail
    move.w 26(a3),d3
    cmp.w gmi_VerSyncSize(a1),d3
    bne fail
    bsr GetPixelClock
    cmp.l 8(a3),d0
    bne fail
    move.w gbi_MoniSwitch(a0),d2
    moveq #0,d0
    bsr SetGC
    cmpi.w #$ffff,4(a3)
    beq .invalid
    cmpi.w #1,CardData_ModeValid(a0)
    bne fail
    ; SetGC alone must apply the selected raster while preserving enable.
    or.w 38(a3),d2
    cmp.w $1210,d2
    bne fail
    moveq #1,d0
    bsr SetSwitch
    move.w 38(a3),d2
    ori.w #1,d2
    cmp.w $1210,d2
    bne fail
    move.w $b80110,d0
    cmpi.w #1,d0
    bne fail
    ; SetGC must seed full, aligned pitch even before SetPanning is called.
    move.w (a3),d3
    tst.w d6
    beq .initial_bytes
    add.w d3,d3
.initial_bytes:
    addi.w #15,d3
    andi.w #$fff0,d3
    lsr.w #4,d3
    cmp.w $1216,d3
    bne fail
    move.w $b80114,d0
    cmp.w 4(a3),d0
    bne fail
    move.w 28(a3),d0
    cmp.w $b80118,d0
    bne fail
    move.w 30(a3),d0
    cmp.w $b8011a,d0
    bne fail
    move.w 32(a3),d0
    cmp.w $b8011c,d0
    bne fail
    move.w 34(a3),d0
    cmp.w $b8011e,d0
    bne fail
    ; Split position uses the exact origin, even between 16-line boundaries.
    cmpi.w #800,(a3)
    bne .checked_split
    move.w #599,d0
    bsr SetSplitPosition
    move.w #683,d0
    tst.w 38(a3)
    beq .check_last
    move.w #659,d0
.check_last:
    cmp.w $b80112,d0
    bne fail
    move.w #600,d0
    bsr SetSplitPosition
    cmpi.w #$7ff,$b80112
    bne fail
    clr.w gbi_YSplit(a0)
.checked_split:
    move.l d7,-(sp)
    moveq #RGBFB_CLUT,d7
    bsr SetDAC
    move.w 36(a3),d0
    lsr.w #4,d0
    cmp.w $b80120,d0
    bne fail
    moveq #RGBFB_R5G6B5,d7
    bsr SetDAC
    move.w 36(a3),d0
    lsr.w #3,d0
    cmp.w $b80120,d0
    bne fail
    move.l (sp)+,d7
    bsr SetDAC
    move.w 36(a3),d0
    lsr.w #4,d0
    tst.w d6
    beq .fetch_bytes
    add.w d0,d0
.fetch_bytes:
    cmp.w $b80120,d0
    bne fail
    moveq #0,d0
    move.w (a3),d0
    moveq #0,d1
    moveq #0,d2
    movea.l #$800000,a1
    bsr SetPanning
    move.w (a3),d3
    tst.w d6
    beq .row_bytes
    add.w d3,d3
.row_bytes:
    addi.w #15,d3
    andi.w #$fff0,d3
    lsr.w #4,d3
    move.w $b80116,d0
    cmp.w d3,d0
    bne fail
    ; A wider virtual bitmap pitch must survive a subsequent SetDAC callback.
    moveq #0,d0
    move.w (a3),d0
    addi.w #32,d0
    moveq #0,d1
    moveq #0,d2
    movea.l #$800000,a1
    bsr SetPanning
    bsr SetDAC
    move.w (a3),d3
    addi.w #32,d3
    tst.w d6
    beq .virtual_bytes
    add.w d3,d3
.virtual_bytes:
    addi.w #15,d3
    andi.w #$fff0,d3
    lsr.w #4,d3
    cmp.w $1216,d3
    bne fail
    ; Exercise a native round trip and leave RTG enabled for the next SetGC.
    moveq #0,d0
    bsr SetSwitch
    move.w 38(a3),d2
    cmp.w $1210,d2
    bne fail
    moveq #1,d0
    bsr SetSwitch
    bra .next
.invalid:
    moveq #1,d0
    bsr SetSwitch
    move.w 38(a3),d2
    cmp.w $1210,d2
    bne fail
    tst.w CardData_ModeValid(a0)
    bne fail
    move.w $b80110,d0
    tst.w d0
    bne fail
.next:
    addq.w #1,d6
    cmpi.w #3,d6
    bne format_loop
    adda.w #40,a3
    dbra d4,case_loop
    move.w #$600d,$1000
loop:
    bra loop
fail:
    move.w #$dead,$1000
    bra fail
wide_tooltypes:
    dc.l memory_tooltype,wide_tooltype,0
default_tooltypes:
    dc.l memory_tooltype,0
memory_tooltype:
    dc.b "VIDEOMEMORY=4",0
wide_tooltype:
    dc.b "rtg720p",0
    even
cases:
'''
    # RAM mirrors accepted MMIO writes; production configuration is write-only.
    for offset in ('12', '14', '16', '18', '1a', '1c', '1e', '20'):
        rom = rom.replace('$b801' + offset, '$12' + offset)
    callbacks = [
        source[source.index('; The two HDMI rasters'):source.index('; Define RTG_DEBUG')],
        source[source.index('FindRaster:'):source.index('InitCard:')],
        source[source.index('SetSwitch:'):source.index('SetGC:')],
        source[source.index('SetGC:'):source.index('CalculateMemory:')],
        source[source.index('ResolvePixelClock:'):source.index('SetInterrupt:')],
        source[source.index('SetSplitPosition:'):source.index('ProgEnd:')],
    ]
    with tempfile.TemporaryDirectory(prefix='rtg-driver-fallback-') as name:
        folder = Path(name)
        asm = folder / 'rom.asm'
        cpu = args.cpu_netlist.resolve() if args.cpu_netlist else build_cpu(folder)
        # Keep each ROM below the status and BoardInfo RAM addresses.
        for start in range(0, len(records), 24):
            batch = records[start:start+24]
            asm.write_text(rom.replace('CASE_COUNT', str(len(batch))) +
                           ''.join(batch + callbacks))
            binary = assemble_rom(asm, folder, args.vasm, (
                '-I', str(args.inc_asm.resolve()) + '/',
                '-I', str(args.p96_private.resolve()) + '/',
                '-I', str(args.p96_public.resolve()) + '/'))
            if binary.stat().st_size >= 0x1000:
                raise RuntimeError('ROM overlaps test status/BoardInfo RAM')
            run_rom(binary, folder, cpu, driver=True)
        print(f'PASS: {len(records)} mode cases, three formats, clocks, timing, '
              'viewport bounds, source fetch length, RTG switch, stride and split bounds', flush=True)



if __name__ == '__main__':
    main()
