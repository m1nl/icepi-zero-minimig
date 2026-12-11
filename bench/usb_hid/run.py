#!/usr/bin/env python3
"""Exercise the production cfide loader with the real USB core and RAM."""

import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
USB = ROOT / "rtl/usb_hid_host"


def main():
    with TemporaryDirectory(prefix="minimig-usb-hid-") as directory:
        work = Path(directory)
        sim = work / "fpga/sim"
        sim.mkdir(parents=True)

        # Match the ROM path in the board instance and initialize unused entries.
        rom = work / "rtl/usb_hid_host/rom/usb_hid_host_rom.mem"
        rom.parent.mkdir(parents=True)
        image = (USB / "rom" / rom.name).read_text().splitlines()
        rom.write_text("\n".join(image + ["00"] * (2048 - len(image))) + "\n")

        with (work / "cfide.v").open("w") as translated:
            subprocess.run([
                os.environ.get("GHDL", "ghdl"), "--synth", "--std=08", "--latches",
                "--out=verilog", "-ghaveusbhid=1",
                ROOT / "bench/sd/fifo_stub.vhd", ROOT / "rtl/host/cfide.vhd", "-e", "cfide",
            ], cwd=work, stdout=translated, check=True)
        subprocess.run([
            "iverilog", "-g2012", "-s", "firmware_upload_tb", "-o", work / "upload",
            work / "cfide.v", USB / "rtl/usb_hid_host.sv", USB / "rtl/ukp.sv",
            USB / "rtl/hid.sv", USB / "rtl/usb_hid_host_dual_rom.v", HERE / "firmware_upload_tb.sv",
        ], cwd=work, check=True)
        subprocess.run(["vvp", work / "upload"], cwd=sim, check=True)


if __name__ == "__main__":
    main()
