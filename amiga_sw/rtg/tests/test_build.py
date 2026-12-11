#!/usr/bin/env python3
"""Build the driver and ADF and verify packaging, no-op rebuilds and DEBUG changes.

Unlike the simulated-core suite, this test rebuilds the normal output files.
It finishes with DEBUG=0 artifacts and requires installed vasm and xdftool.
"""
import hashlib
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

DRIVER = Path(__file__).resolve().parents[1]
CARD = "minimig.card"
ADF = "minimig-rtg.adf"
ARTIFACTS = [CARD, ADF, "rtgcheck", "minimig.card.lst"]


def build(debug):
    subprocess.run(["make", "-C", str(DRIVER), "-j2", f"DEBUG={debug}"], check=True)


def card_hash():
    return hashlib.sha256((DRIVER / CARD).read_bytes()).hexdigest()


def check_image():
    tool = shlex.split(os.environ.get("XDFTOOL", "xdftool"))
    image = DRIVER / ADF
    assert image.stat().st_size == 880 * 1024, image
    assert image.read_bytes()[:4] == b"DOS\0", image
    listing = subprocess.check_output(tool + ["-r", str(image), "list"], text=True)
    assert listing.split()[0] == "MinimigRTG", listing
    with tempfile.TemporaryDirectory(prefix="rtg-adf-check-") as temporary:
        for disk_path, source in (("Libs/Picasso96/minimig.card", CARD),
                                  ("rtgcheck", "rtgcheck"), ("README", "README")):
            extracted = Path(temporary) / source
            subprocess.run(tool + ["-r", str(image), "read", disk_path, str(extracted)],
                           check=True)
            assert extracted.read_bytes() == (DRIVER / source).read_bytes(), disk_path
    print("PASS: OFS image contains the unified driver, diagnostic and README", flush=True)


def main():
    build(0)
    normal = card_hash()
    check_image()
    timestamps = [(DRIVER / name).stat().st_mtime_ns for name in ARTIFACTS]
    build(0)
    assert timestamps == [(DRIVER / name).stat().st_mtime_ns for name in ARTIFACTS], \
        "Unchanged build regenerated outputs"
    print("PASS: unchanged builds preserve all output timestamps", flush=True)
    try:
        build(1)
        assert card_hash() != normal, "DEBUG did not change the driver"
        check_image()
    finally:
        build(0)
    assert card_hash() == normal, "DEBUG=0 did not restore the release driver"
    check_image()
    print("PASS: DEBUG changes rebuild the driver and ADF; release outputs restored", flush=True)


if __name__ == "__main__":
    main()
