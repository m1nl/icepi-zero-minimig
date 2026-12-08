#!/usr/bin/env python3
"""Generate version metadata for the FPGA boot ROM and SD-card firmware."""

import argparse
from datetime import date
import os
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
DEFINITIONS = Path(__file__).with_suffix(".h").read_text()


def definition(name):
    return re.search(rf"^#define {name} (.+)$", DEFINITIONS, re.MULTILINE)[1]


CORE_ADDRESS = int(definition("CORE_VERSION_ADDRESS"), 0)
MAGIC = definition("CORE_VERSION_MAGIC").strip('"').encode("ascii")
NAME_SIZE = int(definition("CORE_VERSION_NAME_SIZE"))
DATE_SIZE = int(definition("CORE_VERSION_DATE_SIZE"))
MAX_NAME = int(definition("BUILD_VERSION_MAX_NAME"))


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT, *args])


def build_name(override_variable):
    override = os.environ.get(override_variable)
    if override is not None:
        name = os.fsencode(override)
    else:
        commit = git("rev-parse", "--verify", "HEAD").strip()
        tags = git("tag", "--points-at", commit).splitlines()
        name = min(tags, default=commit[:12])

    if not re.fullmatch(rb"[A-Za-z0-9._+/\-]{1,%d}" % MAX_NAME, name):
        raise ValueError(
            f"invalid version name {name!r}; use 1–{MAX_NAME} ASCII letters, "
            "digits, or . _ - + /"
        )

    if override is None and git(
        "status", "--porcelain=v1", "--untracked-files=no", "--ignore-submodules=untracked"
    ):
        name += b"-dirty"
    return name.decode("ascii")


def write_if_changed(path, data):
    if path.exists() and path.read_bytes() == data:
        return
    fd, filename = tempfile.mkstemp(dir=path.parent)
    temporary = Path(filename)
    try:
        with os.fdopen(fd, "wb") as output:
            output.write(data)
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)


def build_rom(args):
    boot = args.boot.read_bytes()
    link_map = args.map.read_text()
    bss = re.search(r"^0x([0-9a-fA-F]+)\s+__bss_end__$", link_map, re.MULTILINE)
    if bss is None:
        raise ValueError(f"{args.map}: missing __bss_end__")
    stack_top = int(bss[1], 16) + args.stack_size
    if len(boot) > CORE_ADDRESS or stack_top > CORE_ADDRESS:
        raise ValueError(
            f"boot image end {len(boot):#x} or stack top {stack_top:#x} "
            f"overlaps CORE metadata at {CORE_ADDRESS:#x}"
        )
    metadata = args.metadata.read_bytes()
    if len(metadata) != len(MAGIC) + NAME_SIZE + DATE_SIZE:
        raise ValueError(f"{args.metadata}: unexpected CORE metadata size")
    write_if_changed(args.output, boot.ljust(CORE_ADDRESS, b"\0") + metadata)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("core", "firmware", "rom"):
        commands.add_parser(command).add_argument("output", type=Path)
    rom = commands.choices["rom"]
    rom.add_argument("boot", type=Path)
    rom.add_argument("map", type=Path)
    rom.add_argument("metadata", type=Path)
    rom.add_argument("--stack-size", type=lambda value: int(value, 0), required=True)
    args = parser.parse_args()

    try:
        if args.command == "rom":
            build_rom(args)
            return

        build_date = date.today().isoformat()
        if args.command == "core":
            name = build_name("CORE_VERSION").encode("ascii")
            data = MAGIC + name.ljust(NAME_SIZE, b"\0")
            data += build_date.encode("ascii").ljust(DATE_SIZE, b"\0")
        else:
            name = build_name("FW_VERSION")
            data = (
                f'#define MM_FIRMWARE_VERSION "{name}"\n'
                f'#define MM_FIRMWARE_DATE "{build_date}"\n'
                f'#define MM_VERSTRING "$VER: 832OSDU0 {name} ({build_date})"\n'
            ).encode("ascii")
        write_if_changed(args.output, data)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"build_version: {error}\n")


if __name__ == "__main__":
    main()
