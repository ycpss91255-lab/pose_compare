#!/bin/sh
# Checks the minimal CI workflow: required check `gate` runs `just test`.
# POSIX sh + grep/awk only (runs in alpine:3.20, no packages installed).
# Run from the repo root: sh tests/ci_gate_test.sh

WF=.github/workflows/main.yaml
failed=0

fail() {
    printf 'FAIL: %s\n' "$1"
    failed=1
}

# yaml_block KEY: from YAML on stdin, find KEY at the outermost indent and
# print the lines nested under it (an inline value is printed as one nested line).
yaml_block() {
    awk -v key="$1" -v q="'" '
    { lines[NR] = $0 }
    END {
        min = -1
        for (i = 1; i <= NR; i++) {
            l = lines[i]
            if (l ~ /^[ \t]*(#.*)?$/) continue
            match(l, /^ */)
            if (min < 0 || RLENGTH < min) min = RLENGTH
        }
        found = 0
        for (i = 1; i <= NR; i++) {
            l = lines[i]
            if (l ~ /^[ \t]*(#.*)?$/) continue
            match(l, /^ */)
            ind = RLENGTH
            if (found) {
                if (ind > min) print l
                else break
            } else if (ind == min) {
                s = substr(l, ind + 1)
                if (s ~ ("^[\"" q "]?" key "[\"" q "]?:([ \t]|$)")) {
                    found = 1
                    rest = s
                    sub(/^[^:]*:[ \t]*/, "", rest)
                    sub(/[ \t]*#.*$/, "", rest)
                    if (rest != "") {
                        pad = " "
                        for (j = 0; j < min; j++) pad = pad " "
                        print pad rest
                    }
                }
            }
        }
        if (found) exit 0
        exit 1
    }'
}

# top_level: print only the outermost-indent lines of YAML on stdin.
top_level() {
    awk '
    { lines[NR] = $0 }
    END {
        min = -1
        for (i = 1; i <= NR; i++) {
            l = lines[i]
            if (l ~ /^[ \t]*(#.*)?$/) continue
            match(l, /^ */)
            if (min < 0 || RLENGTH < min) min = RLENGTH
        }
        for (i = 1; i <= NR; i++) {
            l = lines[i]
            if (l ~ /^[ \t]*(#.*)?$/) continue
            match(l, /^ */)
            if (RLENGTH == min) print substr(l, min + 1)
        }
    }'
}

has_word() {
    grep -Eq "(^|[^A-Za-z0-9_-])$1([^A-Za-z0-9_-]|\$)"
}

if [ ! -f "$WF" ]; then
    fail "$WF does not exist"
    exit 1
fi

# --- triggers ---
if on_block=$(yaml_block on < "$WF"); then
    printf '%s\n' "$on_block" | has_word pull_request || fail "on: missing pull_request trigger"
    printf '%s\n' "$on_block" | has_word merge_group || fail "on: missing merge_group trigger"
    if push_block=$(printf '%s\n' "$on_block" | yaml_block push) \
        && branches=$(printf '%s\n' "$push_block" | yaml_block branches) \
        && printf '%s\n' "$branches" | has_word main; then
        :
    else
        fail "on: missing push trigger with branches including main"
    fi
else
    fail "missing top-level on: triggers"
fi

# --- gate job ---
if jobs_block=$(yaml_block jobs < "$WF"); then
    if gate_block=$(printf '%s\n' "$jobs_block" | yaml_block gate); then
        printf '%s\n' "$gate_block" | top_level \
            | grep -Eq "^name:[ \t]*[\"']?gate[\"']?[ \t]*(#.*)?\$" \
            || fail "jobs.gate: missing name: gate"
        printf '%s\n' "$gate_block" | grep -Eq 'just[ \t]+test([^A-Za-z0-9_-]|$)' \
            || fail "jobs.gate: no step runs just test"
    else
        fail "jobs: missing job key gate:"
    fi
else
    fail "missing top-level jobs:"
fi

if [ "$failed" -ne 0 ]; then
    exit 1
fi
echo PASS
