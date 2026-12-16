#!/usr/bin/env bash
set -euo pipefail

board_dir=$1
shift
repo_dir=$(cd "$board_dir/../.." && pwd)
diamond_args=()
version_set=false

while (( $# )); do
    case $1 in
        --version|--version=*)
            if $version_set; then
                echo "Specify --version only once." >&2
                exit 2
            fi
            version_set=true
            if [[ $1 == --version ]]; then
                if (( $# < 2 )); then
                    echo "Usage: build.sh [--version NAME] [Diamond arguments]" >&2
                    exit 2
                fi
                shift
                export CORE_VERSION=$1
            else
                export CORE_VERSION=${1#--version=}
            fi
            ;;
        --)
            diamond_args+=("$@")
            break
            ;;
        *)
            diamond_args+=("$1")
            ;;
    esac
    shift
done

# All boards share the EightThirtyTwo libraries and generated boot ROM.
exec 9>"$repo_dir/fw/ctrl_boot_832/.diamond-build.lock"
flock 9
if [[ ${EIGHTTHIRTYTWO_READY:-0} != 1 ]]; then
    make -C "$repo_dir/fw" toolchain
fi
make -C "$repo_dir/fw/ctrl_boot_832"
cd "$board_dir"
grc --config=diamondc.grc diamondc build.tcl "${diamond_args[@]}"
