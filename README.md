# Minimig AGA
Ported to IcePi Zero and FleaFPGA Ohm

For support, join [Icy Electronics Discord](https://discord.gg/vzrqfhcvWr). Then open [#minimig channel](https://discord.com/channels/1381526195925024780/1529492140198199479).

### Foreword

[minimig](http://en.wikipedia.org/wiki/Minimig) (short for Mini Amiga) is an open source re-implementation of an Amiga using a field-programmable gate array (FPGA). Original minimig author is Dennis van Weeren.

[Amiga](http://en.wikipedia.org/wiki/Amiga_500) was an amazing personal computer, announced around 1984, which - at the time - far surpassed any other personal computer on the market, with advanced graphic & sound capabilities, not to mention its great OS with preemptive multitasking capabilities.

This minimig variant has been upgraded with [AGA chipset](http://en.wikipedia.org/wiki/Amiga_Advanced_Graphics_Architecture) capabilites, which allows it to emulate the latest Amiga models ([Amiga 1200](http://en.wikipedia.org/wiki/Amiga_1200), [Amiga 4000](http://en.wikipedia.org/wiki/Amiga_4000) and (partially) [Amiga CD32](http://en.wikipedia.org/wiki/Amiga_CD32)). Ofcourse it also supports previous OCS/ECS Amigas like [Amiga 500](http://en.wikipedia.org/wiki/Amiga_500), [Amiga 600](http://en.wikipedia.org/wiki/Amiga_600) etc.

## Core features supported

* chipset variants : OCS, ECS, AGA
* chipRAM : 0.5MB - 2.0MB
* slowRAM : 0.0MB - 1.5MB
* fastRAM : 0.0MB - 24MB
* CPU core : 68000, 68010, 68020
* kickstart : 1.2 - 3.2 (256kB, 512kB & 1MB kickstart ROMs currently supported)
* floppy disks : 1-4 floppies (supports ADF floppy image format), with normal & turbo speeds
* hard disks : 1-2 hard disk images (supports whole disk images, partition images, using whole SD card and using SD card partition)
* optional IDE CD-ROM with ISO / CUE mounting and disc changes without rebooting
* video standard : PAL / NTSC
* supports HDMI video output with sound
* peripherals : 2 x USB HID ports with FPGA USB controllers
* has an implementation of the [Akiko](https://en.wikipedia.org/wiki/Amiga_custom_chips#Akiko) chunky to planar converter
* RTG framebuffer video with a Picasso96 driver and uniform 1×, 2× or 3× pixel repetition

## IcePi Core identification

IcePi Zero, Zero XL and FleaFPGA Ohm expose a shared, read-only Zorro II
device. The provisional manufacturer and product IDs are `$139C/$31`.
Use `FindConfigDev(NULL, 0x139c, 0x31)`, check that the board is configured
and read 16-bit words relative to `cd_BoardAddr`. Leave the device available
to other software. AmigaOS assigns the 64 KiB window at boot.

| Offset | Meaning |
| --- | --- |
| `$00` | Signature `$4943` (IC) |
| `$02` | Interface version `$0001` |
| `$04` | Model 1 for Zero, 2 for Zero XL, 3 for FleaFPGA Ohm |
| `$06` | Hardware features in bits 0 through 4, respectively RTG, Akiko C2P, Toccata, USB HID and IDE packet support |

The feature bits describe the FPGA build. They stay the same when the user
changes the OSD configuration. Ignore reserved bits. The device is present
even without Fast RAM or RTG. Check bit 0 before reading the separate RTG
signature at `$B8010E`.

The Amiga-side drive-sound upload window at `$EB0000–$EFFFFF` has been
removed. IcePi Zero XL enables 832 drive-sound playback. The controller loads
`DRIVESND.BIN` from the SD-card root and streams samples from its own SDRAM
buffer. The OSD shows the sound controls when the samples load successfully.
IcePi Zero and FleaFPGA Ohm keep drive-sound playback disabled.
Paula and Toccata audio work independently.

## RTG video (Picasso96)

RTG uses a framebuffer in Fast RAM. On IcePi Zero, IcePi Zero XL, Flea E5 and FleaFPGA Ohm, one HDMI profile applies to all Picasso96 modes. Both rasters share the board's RTG pixel clock. Native Amiga video is selected at boot until Picasso96 enables RTG.

The default is **1024×768**. Add the **`RTG720P`** tooltype to the Minimig monitor icon for **1280×720**. Install driver 1.18 together with the updated core reporting `$4903` at `$B8010E`.

Use an FPGA build with RTG support, the matching `minimig.card` driver, a 68020 CPU configuration and enough Fast RAM for both RTG and AmigaOS. The driver reserves 4 MiB by default, reducing its reservation if allocation fails. The optional `VIDEOMEMORY` monitor tooltype can request a different amount.

### Building the RTG driver

On Linux, install GNU make 4.3 or newer, bash, curl, 7z, Python 3, and `xdftool` from amitools. The `vasmm68k_mot` assembler must already be installed; its default location is `~/vbcc/bin/vasmm68k_mot`.

Run from the repository root:

```sh
make -C amiga_sw/rtg
```

Missing Amiga NDK and public/private P96 headers are downloaded automatically into `amiga_sw/rtg/.deps` and reused by subsequent builds. The assembler is not downloaded. To use another vbcc installation, pass `VBCC=/path/to/vbcc` to make.

The build produces one `minimig.card` driver for both rasters, its assembler listing and the read-only `rtgcheck` diagnostic. The 880 KiB OFS transfer image `minimig-rtg.adf` (volume `MinimigRTG`) contains the driver at `Libs/Picasso96/minimig.card`, along with the diagnostic and driver README.

Serial debug logging is disabled by default. Build with `make -C amiga_sw/rtg DEBUG=1` to enable it, or `DEBUG=0` to disable it again. Changing this option rebuilds the driver and ADF without requiring `make clean`.

Run the driver callbacks on the simulated TG68K/RTG core with
`make -C amiga_sw/rtg test`. Both raster profiles are checked; see
[driver test coverage and requirements](amiga_sw/rtg/tests/README.md).

### Installing the RTG driver

1. Install Picasso96 on the Amiga. The driver works with P96 2.0. If the installer requires a board choice, select PicassoIV to obtain a monitor executable.
2. Mount `amiga_sw/rtg/minimig-rtg.adf` and copy the matching driver from an Amiga Shell:

   ```text
   Copy MinimigRTG:Libs/Picasso96/minimig.card LIBS:Picasso96/minimig.card
   ```

3. Rename the installed monitor executable and its icon from `DEVS:Monitors/PicassoIV` and `PicassoIV.info` to `DEVS:Monitors/Minimig` and `Minimig.info`. The monitor executable comes from the P96 installer.
4. In Workbench, select the **Minimig** icon in `DEVS:Monitors` and open **Information**. Replace the existing `BOARDTYPE` entry with `BOARDTYPE=minimig`. Choose one of the profiles below, save the icon and reboot.

### Choose an HDMI profile

Driver 1.18 reads the monitor tooltypes at startup. The profile determines the HDMI signal for **every** RTG mode, including games and Workbench. Pick a profile your display accepts at the refresh rate shown for your board.

| HDMI profile | Monitor tooltypes, one per line | IcePi Zero, XL and Flea E5 | FleaFPGA Ohm | Full-screen source sizes |
| --- | --- | --- | --- | --- |
| 1024×768 (default) | `BOARDTYPE=minimig` | 60.93 Hz | 49.85 Hz | 1024×768 or 512×384 |
| 1280×720 | `BOARDTYPE=minimig`<br>`RTG720P` | 53.33 Hz | 43.64 Hz | 1280×720 or 640×360 |

For example, to use 720p and reserve 4 MiB of Fast RAM for video, enter these three separate tooltypes in the monitor icon:

```text
BOARDTYPE=minimig
RTG720P
VIDEOMEMORY=4
```

`RTG720P` is a standalone flag. Remove it to return to 1024×768. `VIDEOMEMORY` is optional and accepts 1 through 7 MiB. After changing tooltypes, save the icon, reboot and retest your modes. Both profiles use the same driver binary. Picasso96 reports timings based on a 66 MHz pixel clock. FleaFPGA Ohm runs at 54 MHz.

### Create modes in Picasso96Mode

1. Open **Picasso96Mode** and attach a setting to the **Minimig** board. You create the mode list here. The transfer ADF supplies the driver and diagnostic.
2. Enter the **source resolution** you want Workbench or an application to use. For a full-screen desktop with larger text, start with **512×384** on the default profile or **640×360** on the 720p profile. The driver doubles each pixel in both directions.
3. Create a mode for each color format you need at that resolution. Choose **8-bit CLUT** for indexed color, **15-bit RGB555** or **16-bit RGB565** for direct color. Direct color uses twice as much framebuffer memory as CLUT. The driver supplies the timing and scaling automatically.
4. Test each mode before saving. Check that the pointer and the bottom and right edges of the desktop are visible. Save the working modes, then open `Prefs:ScreenMode` to select and test the Workbench mode.

If the board is missing, check the monitor's `BOARDTYPE` and the installed driver path. Run `MinimigRTG:rtgcheck` from the mounted ADF to inspect the RTG ID, status, available Fast RAM and installed driver.

### How custom modes fit the screen

The driver accepts sizes from 16×16 up to the selected profile's width and height. It tries **3×3**, then **2×2**, then **1×1**, using the largest factor that fits both requested dimensions. This preserves pixel proportions. The table shows the visible image after cropping and scaling. Black borders fill the remaining HDMI area.

| Source in Picasso96Mode | Default 1024×768 | With `RTG720P` 1280×720 |
| --- | --- | --- |
| 320×200 | 3× → 960×600 | 3× → 960×600 |
| 320×240 | 3× → 960×720 | 3× → 960×720 |
| 320×256 | 3× → 960×768 | 2× → 640×512 |
| 512×384 | 2× → **1024×768** | 1× → 512×384 |
| 640×360 | 1× → 640×360 | 2× → **1280×720** |
| 640×480 | 1× → 640×480 | 1× → 640×480 |
| 800×600 | 1× → 800×600 | 1× → 800×600 |
| 1024×768 | 1× → **1024×768** | Too tall |
| 1280×720 | Too wide | 1× → **1280×720** |

**Choose a width divisible by 16** to keep the entire desktop visible. The driver trims partial 16-pixel blocks from the right edge while preserving the bitmap stride. All source lines are visible.

The driver centers the image horizontally in 16-pixel steps and vertically in single lines. For 800×600 the default profile leaves 112 pixels on each side and 84 lines above and below. The 720p profile leaves 240 pixels on each side and 60 lines above and below.

### RTG limitations and fallback modes

* Use a core with programmable viewports and explicit stride. The wide profile requires the raster selector in bit 1 of `$B80110`.
* Out-of-range sizes disable RTG scanout. Editor clock callbacks still return defined timing values.
* Screen dragging requires enough data on both sides of the split to prefill the RTG FIFOs. The driver disables splits that are too close to an edge.
* Horizontal panning is unsupported. Dragged screens must share raster, pixel format and repetition settings. Split positions retain single-output-line precision in hardware.
* Vertical repetition rereads every displayed row from SDRAM; there is no full-line replay buffer.
* Rendering uses the CPU; the driver provides no hardware blitter or hardware sprite acceleration. Double buffering is controlled by the application through P96.

See [the driver README](amiga_sw/rtg/README) for additional details and version history.

## USB support

Please keep in mind that the board is FPGA-based, and the USB HID controller is implemented in gateware. There is no dedicated USB controller chip on the board itself. As a result, some USB HID devices may not be compatible with the board.

I have tested the following devices and can confirm they work properly:
- 8BitDo Pro 3 utilizing bundled 2.4G wireless dongle
- 8BitDo Ultimate 2C wireless utilizing bundled 2.4G wireless dongle (non-Bluetooth version)
- Logitech, Inc. Unifying Receiver w/ Y-R0012
- Logitech, Inc. Unifying Receiver w/ K400r
- SpeedLink COMPETITION PRO Extra USB Joystick
- Legacy Logitech low-speed mouse
- IBM Corp. NetVista Full Width Keyboard
- Keychron C3 Pro
- Keychron K2

Not working:
- 8BitDo 8BitDo Retro Keyboard Receiver (2dc8:5201)
- 8BitDo 8BitDo Retro 87 Adapter X (2dc8:202e)

The 8BitDo retro keyboard does not send report events even after successful enumeration. It appears the keyboard exposes two interfaces (mouse + keyboard), and both must be enumerated before reports start being received. There are also reports that this keyboard supports only NKRO and not 6KRO, despite BOOT protocol support (typically associated with 6KRO) being required by the HID standard. Further work may be done to add support for this keyboard, but no guarantees can be made given the extent of changes that may be required.

Other low-speed and full-speed USB 2.0 HID devices should generally work as well. However, avoid composite devices that include built-in USB hub or keyboard + mouse functionality. The two ports share one USB host, and each port supports a single directly attached device.

### Updating USB HID microcode

Use the updated FPGA bitstream and its matching `832OSDU0.bin`. Copy the
generated `usb_hid_host_rom.bin` to the SD-card root as `USBHID.BIN`, then
power cycle the board.
The controller loads the image on the first successful SD mount and restarts
both USB ports. The boot splash confirms the upload with
**USB HID firmware loaded from USBHID.BIN**.

`USBHID.BIN` contains 1–2,048 bytes of raw UKP microcode. The loader zero-pads
shorter images. To restore the built-in microcode, remove `USBHID.BIN` from the
card and power cycle the board.

See the [USB HID host README](rtl/usb_hid_host/README.md#microcode-processor) for
microcode development details.

## Usage

To name configuration slots in Load/Save, add `MINMGAA.TXT` to the SD-card root, then restart:

```ini
0=Default A500
1=A1200 Workbench
2=A500 Games
3=CD32
4=Diagnostics
```

Use `slot=title`, where slot `0` is Default and `1`–`4` are numbered slots. Titles support up to 63 ASCII characters; long selected titles scroll after a short pause. Unnamed slots show `0: Default` or `N: Configuration slot N`. Unused slots show `(empty)`. The Misc page shows the active configuration.

### Hardware

To use this Minimig core, you will at the minimum need an SD/SDHC card, formatted with the FAT32 filesystem, USB HID keyboard / mouse and a HDMI monitor / TV.

IcePi Zero and IcePi Zero XL cores are compatible with the [IcePi Carrier](https://github.com/MiSTle-Dev/Boards/tree/main/icepi_carrier) board so you can use more USB ports or have better USB compatibility. The core only receives HID reports over SPI from FPGA Companion firmware. See [companion board SPI wiring](#companion-board-spi-wiring) for the regular and alternative connections.

FleaFPGA Ohm core retains original [pin assignments](https://github.com/Basman74/Minimig_ECS/blob/master/Minimig_setup_README.pdf) except for analog audio and 30/15kHz video output select. Ping me if you need IcePi carrier-compatible build.

### Installing from binary release for IcePi Zero

* download latest release from GitHub
* copy `832OSDU0.bin` file to root directory of your SD card
* flash bitstream to flash memory using openFPGALoader
```
$ openFPGALoader -b icepi-zero --write-flash fpga/icepi-zero/Minimig_IcePi-Zero/minimig_icepi-zero_Minimig_IcePi-Zero.bit
```
* alternatively, use web flasher available here http://ofl.trabucayre.com/ - Chrome works best, for Windows use Zadig (https://zadig.akeo.ie/) to install WinUSB driver
* don't forget to place kickstart ROM of your choosing on the root of the SD card (these are still copyrighted, so either copy the ROM from your real Amiga, or buy AmigaForever)
* place some ADF (floppy disk images) of your favourite games / demos / programs on your SD card
* optionally place minimig.bal, minimig.art & minimig.cop files on the root of your SD card for a nice bootup animation
* enjoy minimig! :)

### Installing from binary release for FleaFPGA Ohm

* download latest release from GitHub
* copy `832OSDU0.bin` file to root directory of your SD card
* refer to original instructions in the [FleaFPGA-JTAG flasher repository](https://github.com/XarkLabs/FleaFPGA-JTAG) on how to flash bitstream

### Building Minimig AGA from source

* checkout the source 
* download / install [Lattice Diamond](https://www.latticesemi.com/en/Products/DesignSoftwareAndIP/FPGAandLDS/LatticeDiamond)
* ensure `diamondc` and `grc` are on your `PATH` when using the board build scripts
* compile firmware and prepare boot ROM
```
git submodule update --init --recursive
make -C fw
```
* copy `832OSDU0.bin` file to root directory of your SD card
* build the core using a board script or the corresponding Lattice Diamond GUI project
* run `./build.sh --version 0.1.0` to build the [RTG disk image](#building-the-rtg-driver), controller firmware and cores for IcePi Zero, IcePi Zero XL, FleaOhm and Flea E5. The version applies to both CORE and FW. The script puts `minimig-rtg.adf`, `832OSDU0.bin` and four `minimig-<board>-0.1.0.bit` files in `dist/`.
* run `./build.sh --copy-only --version 0.1.0` to package all six existing files without rebuilding. Use the version they were built with. The script labels the bitstreams without checking embedded versions.
* for IcePi Zero flash bitstream to flash memory using openFPGALoader
```
$ openFPGALoader -b icepi-zero --write-flash fpga/icepi-zero/Minimig_IcePi-Zero/minimig_icepi-zero_Minimig_IcePi-Zero.bit
```
* for FleaFPGA Ohm open XCF file in Diamond from File List, right click on first row, Device Properties, pick bit file and click Load from file button and **save XCF file**, then:
```
diamond/3.14/bin/lin64/ddtcmd -oft -fullvme -if fpga/fleaohm/Minimig_FleaOhm/Minimig_FleaOhm.xcf  -nocompress -noheader -of fpga/fleaohm/Minimig_FleaOhm/Minimig_FleaOhm.vme
```
* for FleaFPGA Ohm flash .vme according to instructions from [FleaFPGA-JTAG flasher repository](https://github.com/XarkLabs/FleaFPGA-JTAG)
* don't forget to place kickstart ROM of your choosing on the root of the SD card (these are still copyrighted, so either copy the ROM from your real Amiga, or buy AmigaForever)
* place some ADF (floppy disk images) of your favourite games / demos / programs on your SD card
* optionally place minimig.bal, minimig.art & minimig.cop files on the root of your SD card for a nice bootup animation
* enjoy minimig! :)

#### CORE and FW build versions

The startup screen, serial log, and OSD About screen show **CORE** from the FPGA bitstream and **FW** from the SD-card controller binary. Each displays its own local build date in `YYYY-MM-DD` format.

```sh
./fpga/icepi-zero/build.sh --version release-1
./fpga/icepi-zero-xl/build.sh --version release-1
./fpga/fleaohm/build.sh --version release-1
make -C fw/ctrl_832 FW_VERSION=release-2
```

Omit the name to use a tag pointing at the built commit, or the first 12 characters of its Git commit ID. If several tags point at that commit, the build uses the first in bytewise alphabetical order. Automatic names gain `-dirty` for staged or unstaged tracked changes, including in submodules. Untracked files are ignored. Explicit names are used verbatim and accept up to 42 characters from ASCII letters, digits, `.`, `_`, `-`, `+`, and `/`.

The boot ROM build uses GNU Make 4.3 or later and Python 3. The board scripts use `flock` to serialize access to the shared ROM and regenerate it before launching Diamond. For a GUI build, first run `make -C fw/ctrl_boot_832`, or add `CORE_VERSION=release-1` to that command. Finish ROM generation before launching Diamond and avoid regenerating it during a GUI build. The ROM reserves `0x1FC0–0x1FFF` for CORE metadata, and the build checks that the boot image and stack fit below it. New firmware running on older bitstreams displays `CORE unavailable`.

### Wiring diagram for IcePi Zero

![GPIO IcePi Minimig](doc/icepi/GPIO-IcePi-Minimig.png)

### Companion board SPI wiring

IcePi Zero and IcePi Zero XL support two companion board SPI layouts. GPIO numbers below follow Raspberry Pi GPIO numbering; physical pin numbers refer to the 40-pin header. Connect the companion's SPI outputs to the selected inputs below and connect a common ground. Signals use 3.3 V logic.

| Signal from companion to FPGA | Regular wiring | Alternative wiring |
| --- | --- | --- |
| SPI clock (SCLK) | GPIO24, pin 18 | GPIO11, pin 23 |
| SPI chip select (CSN, active low) | GPIO18, pin 12 | GPIO8, pin 24 |
| SPI data (MOSI) | GPIO25, pin 22 | GPIO10, pin 19 |
| Layout select | GPIO17, pin 11: low or unconnected | GPIO17, pin 11: pulled high to 3.3 V |

Regular wiring is the default: GPIO17 has an internal pull-down. It matches the SPI clock, chip-select and MOSI connections in the diagram above and leaves the joystick pins available.

For alternative wiring, pull **GPIO17 (physical pin 11) high** and keep it high while using that layout. This places SCLK, CSN and MOSI on the same header pins as a regular Raspberry Pi's default SPI0 signals (GPIO11/SCLK, GPIO8/CE0 and GPIO10/MOSI). These pins normally serve joystick B's second fire button, up and left respectively, so those three physical joystick inputs are unavailable in this layout.

The FPGA acts as an SPI receiver and only accepts HID reports from the companion. MISO and IRQ are unused by this core and do not need connecting, even though the diagram labels them. In the alternative layout, GPIO9 (pin 21), normally Raspberry Pi SPI0 MISO, remains joystick B's right input; leave it disconnected from the companion's SPI interface.

### Wiring diagram for FleaFPGA Ohm

Please refer to documentation hosted in [FleaFPGA - Minimig repository](https://github.com/Basman74/Minimig_ECS).

### Additional remarks

You will also need a Kickstart ROM image file, which you can obtain by copying Kickstart ROM IC from your actual Amiga, or by buying an [Amiga Forever](http://www.amigaforever.com/) software pack. The Kickstart image should be placed on the root of the SD card with the name KICK.ROM. Minimig also supports the [AROS](http://aros.sourceforge.net/) Kickstart ROM replacement.

The minimig can read any ADF floppy images you place on the SD card. I recommend at least Workbench 1.3 or 3.1 (AmigaOS), some of the Amigas great games (I recommend Ruff'n'Tumble) or some of the amazing demos from the vast Amiga demoscene (like State of the Art from Spaceballs).

The minimig can also use HDF harddisk images, which can be created with [WinUAE](http://www.winuae.net/).

### CD-ROM images (ISO / CUE)

One IDE slot can be configured as an optional **CD-ROM** in **Storage / IDE**.
Apply the device configuration and reset once, then use the slot's image menu to
**Insert ISO / CUE** or **Eject**. Discs can be inserted, replaced or ejected
without rebooting the Amiga.

Copy ISO images, or CUE files with their associated BIN files, to the SD card.
AmigaOS needs a compatible CD-ROM driver and filesystem. Data discs are supported;
CD audio playback is not available.

### Recommended minimig config

* for ECS games / demos : CPU=68000, Turbo=NONE, Chipset=ECS, chipRAM=0.5MB, slowRAM=0.5MB, Kickstart 1.3
* for A1200-era AGA games / demos : CPU=68020, Turbo=NONE, Chipset=AGA, chipRAM=2MB, slowRAM=0MB, fastRAM=2MB or more, Kickstart 3.1
* for modern AGA games / demos (Outrun port by Reassembler / DoomAttack) : CPU=68020, Chipset=AGA, chipRAM=2MB, slowRAM=0MB, fastRAM=FULL, Turbo=FULL, Overclock=ON, Kickstart 3.1

For Workbench usage, you can try turning TURBO=FULL for a speed increase.

IcePi Zero has successfully booted with `Overclock=ON`, though timing closure remains incomplete. See the [FPGA timing notes](TIMING.md) for details.

### Notes regarding games compatiblity

* Pinball Fantasies AGA - use CPU=68020, Chipset=AGA, chipRAM=2MB and fastRAM=2MB, Kickstart 3.1 ; with more fastRAM, it hangs

### Controlling minimig

Keyboard special keys:

* F12, Print Screen - OSD menu (F12 does not work with IcePi Carrier board)
* Hold Windows key and direction keys - move mouse (Workbench only)
* Hold Windows key and press left ALT - left mouse click (Workbench only)

## Links & more info

Rok Krajnc's page [somuch.guru](http://somuch.guru/).

Further info about minimig can be found on the [Minimig Discussion Forum](http://www.minimig.net/).

The Turbo Chameleon 64 - [Individual Computers](http://wiki.icomp.de/wiki/Chameleon)

MiST board support & other cores on the [MiST Project Page](https://github.com/mist-devel/mist-board/wiki)

## Credits

This project contains code written by:

* Jakub Bednarski
* Sascha Boing
* Tobias Gubener
* Till Harbaum
* Rok Krajnc
* Alastair M. Robinson
* Gyorgy Szombathelyi
* Dennis van Weeren
* Mateusz Nalewajski

All code is copyright © 2005 - 2026 and the property of its respective authors.

## License

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.

## Sources

This sourcecode is based on Rok's previous project ([minimig-de1](https://github.com/rkrajnc/minimig-de1)), and it continues from there. It was split into a new project to allow changes that would never fit in the FPGA on the DE1 board.

Original minimig sources from Dennis van Weeren with updates by Jakub Bednarski are published on [Google Code](http://code.google.com/p/minimig/).

Some minimig updates are published on the [Minimig Discussion Forum](http://www.minimig.net/), done by Sascha Boing.

ARM firmware updates and minimig-tc64 port changes by Christian Vogelsang ([minimig_tc64](https://github.com/cnvogelg/minimig_tc64)) and A.M. Robinson ([minimig_tc64](https://github.com/robinsonb5/minimig_tc64)).

MiST board & firmware by Till Harbaum ([MiST](https://github.com/mist-devel)).

TG68K.C core by Tobias Gubener ([TG68K.C](https://github.com/TobiFlex/TG68K.C)).
