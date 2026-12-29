#!/usr/bin/env bash

# Synopsis:
# Run a program that bin/build-program.sh has compiled, once.

# Arguments:
# $1: absolute path to the folder that holds main.sml

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are passed through to the program.

# Output:
# The program's own stdout, stderr and exit code.

# Example:
# ./bin/run-program.sh /absolute/path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh /absolute/path/to/program/folder/" >&2
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf '@launched\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' >&9
fi

cd "${1%/}" || exit 1

if [ ! -f .build/program ]; then
    echo "The program has not been built. Run bin/build-program.sh first." >&2
    exit 1
fi

exec poly -q --error-exit --eval 'PolyML.SaveState.loadState ".build/program"; !runProgram ();'
