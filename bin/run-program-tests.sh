#!/usr/bin/env bash

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh.
# The script stands in for the caller: it makes the two named pipes,
# records each call the program sends and answers it.

# Example:
# ./bin/run-program-tests.sh

bin_dir="$(dirname "$(realpath "$0")")"
fixtures="$(dirname "${bin_dir}")/program-tests"
work_dir="$(mktemp -d)"
exit_code=0

check() {
    if [ "$2" == "$3" ]; then
        echo "program tests: $1: ok"
    else
        echo "program tests: $1: expected '$3', got '$2'"
        exit_code=1
    fi
}

# Runs the built program in $1, answering can_move with $2 and every other call with "ok".
run_program() {
    export INTEROP_CALLS="$1/calls" INTEROP_REPLIES="$1/replies"
    mkfifo "${INTEROP_CALLS}" "${INTEROP_REPLIES}"
    "${bin_dir}/run-program.sh" "$1" > "$1/stdout" 2> "$1/stderr" &
    exec 3< "${INTEROP_CALLS}" 4<> "${INTEROP_REPLIES}"
    while IFS=$'\t' read -r name line <&3; do
        echo "${name}:${line}" >> "$1/received"
        case "${name}" in @*) continue ;; esac
        if [ "${name}" == "can_move" ]; then
            printf 'ok\t%s\n' "$2" >&4
        else
            echo "ok" >&4
        fi
    done
    exec 3<&- 4>&-
    wait $!
    echo $? > "$1/exit_code"
    unset INTEROP_CALLS INTEROP_REPLIES
}

cp -r "${fixtures}/maze" "${fixtures}/syntax-error" "${fixtures}/lines" "${fixtures}/line-limit" "${work_dir}"

"${bin_dir}/run-program.sh" "${work_dir}/maze" > /dev/null 2>&1
check "a program that hasn't been built doesn't run" "$?" "1"

"${bin_dir}/build-program.sh" "${work_dir}/maze" > "${work_dir}/build_output" 2>&1
check "the build passes" "$?" "0"
check "the build prints nothing" "$(cat "${work_dir}/build_output")" ""

run_program "${work_dir}/maze" "true"
check "the runner names its features" "$(grep '^@launched' "${work_dir}/maze/received")" "@launched:programs.stdout	programs.executed_lines"
check "each call carries its line" "$(grep -v '^@' "${work_dir}/maze/received" | tr '\n' ' ')" "program_started:0 move:5 move:5 can_move:14 move:14 "
check "the program's output is kept" "$(cat "${work_dir}/maze/stdout")" "Starting"
check "an exception names its line" "$(cat "${work_dir}/maze/stderr")" "main.sml:9: Exception- Div raised"
check "an exception gives exit code 1" "$(cat "${work_dir}/maze/exit_code")" "1"

"${bin_dir}/build-program.sh" "${work_dir}/lines" > /dev/null 2>&1
run_program "${work_dir}/lines" "true"
check "each line and each change is sent" "$(grep -E '^@(line_started|variable_changed)' "${work_dir}/lines/received" | tr '\n' ' ')" \
    "@line_started:4 @variable_changed:4	count	3 @line_started:5 @line_started:2 @variable_changed:2	n	3 @variable_changed:5	doubled	6 \
@line_started:6 @variable_changed:6	total	ref 0 @line_started:7 @line_started:7 @variable_changed:7	x	1 @variable_changed:7	total	ref 1 \
@line_started:7 @variable_changed:7	x	2 @variable_changed:7	total	ref 3 @line_started:9 @line_started:11 @variable_changed:11	x	1 \
@line_started:12 @variable_changed:12	x	2 @line_started:14 "

"${bin_dir}/build-program.sh" "${work_dir}/line-limit" > /dev/null 2>&1
run_program "${work_dir}/line-limit" "true"
check "lines stop at the limit" "$(grep -c '^@line_started' "${work_dir}/line-limit/received") $(tail -n 1 "${work_dir}/line-limit/received")" "10000 @lines_stopped:2"

"${bin_dir}/build-program.sh" "${work_dir}/syntax-error" > /dev/null 2> "${work_dir}/build_errors"
check "a compile error fails the build" "$?" "1"
check "a compile error names its line" "$(head -n 1 "${work_dir}/build_errors")" "main.sml:3: error: Value or constructor (prnt) has not been declared"

exit ${exit_code}
