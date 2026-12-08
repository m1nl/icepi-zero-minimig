#!/usr/bin/env bash
board_dir=$(dirname "$(readlink -f "$0")")
exec bash "$board_dir/../build-diamond.sh" "$board_dir" "$@"
