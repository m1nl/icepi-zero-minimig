#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

usage() {
    echo "Usage: ./build.sh [--version NAME | --version=NAME] [--copy-only]"
    echo "Build four FPGA cores, the RTG disk image and controller firmware into dist/."
    echo "--version sets both CORE and FW. Omit it to use their default versions."
    echo "--copy-only skips all builds and labels existing bitstreams without checking versions."
}

copy_only=false
version_args=()
while (( $# )); do
    case $1 in
        --version|--version=*)
            if (( ${#version_args[@]} )); then
                echo "Specify --version only once." >&2
                exit 2
            fi
            if [[ $1 == --version ]]; then
                if (( $# < 2 )) || [[ $2 == --* ]]; then
                    usage >&2
                    exit 2
                fi
                shift
                export CORE_VERSION=$1
            else
                export CORE_VERSION=${1#--version=}
            fi
            version_args=(--version "$CORE_VERSION")
            export FW_VERSION=$CORE_VERSION
            ;;
        --copy-only) copy_only=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done

# Use the boot ROM's version rules for both explicit names and Git defaults.
version=$(cd fw && python3 -B -c '
from build_version import build_name
try:
    print(build_name("CORE_VERSION"))
except ValueError as error:
    raise SystemExit(str(error))
')
file_version=${version//\//%2F}

# Diamond names files after the project title and implementation. Both
# IcePi projects use the same title, with distinct implementations.
bitfiles=(
    icepi-zero/Minimig_IcePi-Zero/minimig_icepi-zero_Minimig_IcePi-Zero.bit
    icepi-zero-xl/Minimig_IcePi-Zero-XL/minimig_icepi-zero_Minimig_IcePi-Zero-XL.bit
    fleaohm/Minimig_FleaOhm/minimig_fleaohm_Minimig_FleaOhm.bit
    flea-e5/Minimig_Flea_E5/minimig_flea_e5_Minimig_Flea_E5.bit
)

# Stage the set so a failed build cannot leave a partial release in dist.
mkdir -p dist
stage=$(mktemp -d dist/.build.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT

stage_file() {
    local src=$1 name=${2:-${1##*/}}
    if [[ ! -f $src || ! -s $src ]]; then
        echo "Missing or empty build output: $src" >&2
        exit 1
    fi
    cp -- "$src" "$stage/$name"
}

if ! "$copy_only"; then
    # EightThirtyTwo cleans its libraries on every build. Release the lock
    # before the board scripts acquire it for boot ROM generation and Diamond.
    {
        flock 9
        make -C fw toolchain
        make -C amiga_sw/rtg minimig-rtg.adf
        make -C fw/ctrl_832 832OSDU0.bin
    } 9>fw/ctrl_boot_832/.diamond-build.lock
fi
stage_file amiga_sw/rtg/minimig-rtg.adf
stage_file fw/ctrl_832/832OSDU0.bin

for path in "${bitfiles[@]}"; do
    board=${path%%/*}
    bit=fpga/$path
    if ! "$copy_only"; then
        echo "Building $board ($version)"
        touch "$stage/start"
        EIGHTTHIRTYTWO_READY=1 "./fpga/$board/build.sh" "${version_args[@]}"
        if [[ ! $bit -nt $stage/start ]]; then
            echo "$board did not produce a new $bit" >&2
            exit 1
        fi
    fi
    stage_file "$bit" "minimig-$board-$file_version.bit"
done
mv -v -- "$stage"/*.bit "$stage"/*.adf "$stage"/*.bin dist/
