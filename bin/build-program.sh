#!/usr/bin/env bash

# Synopsis:
# Compile a program once, without running it.

# Arguments:
# $1: absolute path to the folder that holds main.sml

# Output:
# Writes the compiled program to .build/program in that folder.
# A compile error goes to stderr with its line, and the exit code is 1.

# Example:
# ./bin/build-program.sh /absolute/path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh /absolute/path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

cd "${1%/}" || exit 1

bin_dir="$(dirname "$(realpath "$0")")"

exec poly -q --error-exit \
    --use "${bin_dir}/events.sml" \
    --use "${bin_dir}/lines.sml" \
    --use "${bin_dir}/stdout.sml" \
    --use "${bin_dir}/build-program.sml" > /dev/null
