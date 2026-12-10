#!/bin/sh

ROOT="${ROOT:-.}"
failures=0

fail() {
	echo "FAIL: $*"
	failures=$((failures + 1))
}

SCAN='
function emit(kind, text) {
	if (text ~ /SPDX-(License-Identifier|FileCopyrightText)/) return
	if (dock && kind == "comment" && text ~ /^#[ \t]*(syntax|escape|check)=/ && text == line) return
	print f ":" ln ": " kind ": " text
}
function hashcomment(text,   rest, m) {
	if (text !~ /^# shellcheck (disable|enable|source|shell|external-sources)=/ && text !~ /^# hadolint ignore=/) { emit("comment", text); return }
	rest = substr(text, 2)
	m = match(rest, /[ \t]#/)
	if (m) emit("comment", substr(rest, m + 1))
}
function scan_xml(   i, n, s, e) {
	n = length(line)
	i = 1
	while (i <= n) {
		s = substr(line, i)
		if (xq == "c") {
			e = index(s, "-->")
			if (!e) return
			xq = ""; i += e + 2; continue
		}
		if (xq == "d") {
			e = index(s, "]]>")
			if (!e) return
			xq = ""; i += e + 2; continue
		}
		if (substr(s, 1, 4) == "<!--") { emit("comment", s); xq = "c"; i += 4; continue }
		if (substr(s, 1, 9) == "<![CDATA[") { xq = "d"; i += 9; continue }
		i++
	}
}
function scan_sh(   i, n, c, p, rest, d, tab) {
	n = length(line)
	if (hd != "") {
		rest = line
		if (hdtab) sub(/^\t+/, "", rest)
		if (rest == hd) hd = ""
		return
	}
	if (ln == 1 && substr(line, 1, 2) == "#!") return
	if (q != "" && line ~ /^[ \t]*#/) emit("embedded", line)
	i = 1
	while (i <= n) {
		c = substr(line, i, 1)
		if (q == "s") { if (c == "\047") q = ""; i++; continue }
		if (q == "d") {
			if (c == "\\") { i += 2; continue }
			if (c == "\"") q = ""
			i++; continue
		}
		if (c == "\\") { i += 2; continue }
		if (c == "\047") { q = "s"; i++; continue }
		if (c == "\"") { q = "d"; i++; continue }
		if (c == "#") {
			p = i > 1 ? substr(line, i - 1, 1) : ""
			if (p == "" || p ~ /[ \t;]/) { hashcomment(substr(line, i)); return }
		}
		if (substr(line, i, 2) == "<<" && substr(line, i + 2, 1) != "<" && (i == 1 || substr(line, i - 1, 1) != "<")) {
			rest = substr(line, i + 2)
			tab = rest ~ /^-/
			sub(/^-/, "", rest)
			sub(/^[ \t]*/, "", rest)
			if (match(rest, /^["\047]?[A-Za-z_][A-Za-z0-9_]*["\047]?/)) {
				d = substr(rest, 1, RLENGTH)
				gsub(/["\047]/, "", d)
				pend = d; pendtab = tab
			}
			i += 2; continue
		}
		i++
	}
	if (pend != "") { hd = pend; hdtab = pendtab; pend = "" }
}
function scan_py(   i, n, c, t, esc, lead) {
	n = length(line)
	if (ln == 1 && substr(line, 1, 2) == "#!") return
	i = 1
	while (i <= n) {
		c = substr(line, i, 1); t = substr(line, i, 3)
		if (q != "") {
			esc = !(mode == "toml" && substr(q, 1, 1) == "\047")
			if (length(q) == 3 && t == q) { q = ""; i += 3; continue }
			if (esc && c == "\\") { i += 2; continue }
			if (length(q) == 1 && c == q) q = ""
			i++; continue
		}
		if (c == "#") { emit("comment", substr(line, i)); return }
		if (t == "\"\"\"" || t == "\047\047\047" || c == "\"" || c == "\047") {
			lead = substr(line, 1, i - 1)
			if (mode == "py" && lead ~ /^[ \t]*[rRuU]?$/ && (lastcode == "" || lastcode ~ /:[ \t]*$/)) emit("docstring", line)
			q = (t == "\"\"\"" || t == "\047\047\047") ? t : c
			i += length(q); continue
		}
		i++
	}
}
function scan_yaml(   i, n, c, p) {
	n = length(line); q = ""
	i = 1
	while (i <= n) {
		c = substr(line, i, 1)
		p = i > 1 ? substr(line, i - 1, 1) : ""
		if (q == "s") {
			if (c == "\047" && substr(line, i + 1, 1) == "\047") { i += 2; continue }
			if (c == "\047") q = ""
			i++; continue
		}
		if (q == "d") {
			if (c == "\\") { i += 2; continue }
			if (c == "\"") q = ""
			i++; continue
		}
		if (c == "#" && (p == "" || p ~ /[ \t]/)) {
			if (!(substr(line, 1, i - 1) ~ /^[ \t]*(-[ \t]+)?uses:[ \t]+["\047]?[^ \t"\047@]+@[0-9a-fA-F]{40}["\047]?[ \t]+$/ && substr(line, i) ~ /^# v[0-9]+(\.[0-9]+)*[ \t]*$/)) emit("comment", substr(line, i))
			return
		}
		if ((c == "\047" || c == "\"") && (p == "" || p ~ /[ \t:\[{,=(-]/)) { q = c == "\047" ? "s" : "d"; i++; continue }
		i++
	}
}
function scan_rs(   i, n, c, c2, j, h, p1, p2) {
	n = length(line)
	i = 1
	while (i <= n) {
		c = substr(line, i, 1); c2 = substr(line, i, 2)
		if (depth > 0) {
			if (c2 == "/*") { depth++; i += 2; continue }
			if (c2 == "*/") { depth--; i += 2; continue }
			i++; continue
		}
		if (instr) {
			if (raw < 0) {
				if (c == "\\") { i += 2; continue }
				if (c == "\"") instr = 0
				i++; continue
			}
			if (c == "\"" && substr(line, i + 1, raw) == hashes) { instr = 0; i += 1 + raw; continue }
			i++; continue
		}
		if (c2 == "//") {
			c = substr(line, i + 2, 1)
			emit((c == "/" && substr(line, i + 3, 1) != "/") || c == "!" ? "doc" : "comment", substr(line, i))
			return
		}
		if (c2 == "/*") {
			c = substr(line, i + 2, 1)
			emit((c == "*" && substr(line, i + 3, 1) != "/") || c == "!" ? "doc" : "comment", substr(line, i))
			depth = 1; i += 2; continue
		}
		if (c == "\"") { instr = 1; raw = -1; i++; continue }
		p1 = i > 1 ? substr(line, i - 1, 1) : ""; p2 = i > 2 ? substr(line, i - 2, 1) : ""
		if (c == "r" && (p1 !~ /[A-Za-z0-9_]/ || ((p1 == "b" || p1 == "c") && p2 !~ /[A-Za-z0-9_]/))) {
			j = i + 1; h = ""
			while (substr(line, j, 1) == "#") { h = h "#"; j++ }
			if (substr(line, j, 1) == "\"") { instr = 1; raw = length(h); hashes = h; i = j + 1; continue }
		}
		if (c == "\047") {
			if (substr(line, i + 1, 1) == "\\") {
				j = i + 3
				while (j <= n && substr(line, j, 1) != "\047") j++
				i = j + 1; continue
			}
			if (substr(line, i + 2, 1) == "\047") { i += 3; continue }
		}
		i++
	}
}
BEGIN {
	for (k = 1; k < ARGC; k++) {
		f = ARGV[k]; b = f; sub(/.*\//, "", b)
		mode = "sh"; dock = 0
		if (b ~ /\.rs$/) mode = "rs"
		else if (b ~ /\.py$/) mode = "py"
		else if (b ~ /\.toml$/) mode = "toml"
		else if (b ~ /\.ya?ml$/) mode = "yaml"
		else if (b ~ /\.xml$/) mode = "xml"
		if (b ~ /^Dockerfile/ || b ~ /\.Dockerfile$/) dock = 1
		ln = 0; q = ""; xq = ""; hd = ""; pend = ""; depth = 0; instr = 0; raw = -1; lastcode = ""
		while ((rc = (getline line < f)) > 0) {
			ln++
			if (mode == "rs") scan_rs()
			else if (mode == "py" || mode == "toml") scan_py()
			else if (mode == "yaml") scan_yaml()
			else if (mode == "xml") scan_xml()
			else scan_sh()
			if (mode == "py" && q == "" && line ~ /[^ \t]/ && line !~ /^[ \t]*#/) lastcode = line
		}
		if (rc < 0) { print f ": unreadable" > "/dev/stderr"; exit 2 }
		close(f)
	}
}
'

scan() {
	awk "$SCAN" "$@"
}

count_kind() {
	printf '%s\n' "$1" | grep -c ": $2: "
}

expect_scan() {
	name=$1
	want=$2
	file=$3
	got=$(scan "$file")
	n=$(printf '%s' "$got" | grep -c .)
	if [ "$n" -ne "$want" ]; then
		fail "self-check $name: want $want finding(s), got $n"
		printf '%s\n' "$got" | sed 's/^/    /'
	fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/clean.sh" <<'EOF'
#!/bin/sh
echo "a # b" 'c # d' e\#f ${#x} $# x#y
n=${v#pre}
awk '
	{ print "#" }
'
cat <<'EOT'
# heredoc body
EOT
cat <<-EOT
	# tab heredoc
	EOT
# shellcheck disable=SC2016
	# shellcheck source=script/local/_compose.sh
echo x # shellcheck disable=SC2086
# shellcheck enable=require-variable-braces
# shellcheck shell=bash
# shellcheck external-sources=true
echo done
EOF
expect_scan clean.sh 0 "$TMP/clean.sh"

cat >"$TMP/dirty.sh" <<'EOF'
#!/bin/sh
# full line
echo x # trailing
echo y;# after semicolon
#shellcheck disable=SC2016
# shellcheck disable=SC2016 # reason after the directive
	# shellcheck source=lib.sh # reason
# hadolint tracks SHELL per stage
# shellcheck publishes linux.x86_64 binaries
# shellcheck disables nothing here
# shellcheck severity=error
awk '
	# embedded
	{ print }
'
EOF
expect_scan dirty.sh 11 "$TMP/dirty.sh"
got=$(scan "$TMP/dirty.sh")
[ "$(printf '%s\n' "$got" | grep -c ': comment: # reason')" -eq 2 ] || fail "self-check dirty.sh: reason after a directive not reported on its own"
[ "$(count_kind "$got" embedded)" -eq 1 ] || fail "self-check dirty.sh: awk comment not labelled embedded"

mkdir "$TMP/d"
cat >"$TMP/d/Dockerfile" <<'EOF'
# syntax=docker/dockerfile:1
# hadolint ignore=DL3006
FROM scratch
# hadolint tracks SHELL per stage
# real comment
RUN echo "#not" && \
    echo ok # trailing
EOF
expect_scan Dockerfile 3 "$TMP/d/Dockerfile"

cat >"$TMP/clean.py" <<'EOF'
#!/usr/bin/env python3
x = "a # b" + 'c # d'
y = """
# not a comment
"""
z = (
    "s1"
    "s2"
)
EOF
expect_scan clean.py 0 "$TMP/clean.py"

cat >"$TMP/dirty.py" <<'EOF'
"""Module doc."""
import os  # trailing


def f():
    """Func doc.

    # inside docstring
    """
    # full line
    return os
EOF
expect_scan dirty.py 4 "$TMP/dirty.py"

cat >"$TMP/clean.toml" <<'EOF'
a = "x # y"
b = 'C:\path # z'
c = """
# multi
"""
EOF
expect_scan clean.toml 0 "$TMP/clean.toml"

cat >"$TMP/dirty.toml" <<'EOF'
# top
a = 1 # trailing
EOF
expect_scan dirty.toml 2 "$TMP/dirty.toml"

cat >"$TMP/clean.yaml" <<'EOF'
a: "x # y"
b: 'it''s # z'
c: x#y
d: |
  echo "#" '#'
url: http://h/#frag
steps:
  - uses: actions/checkout@0123456789abcdef0123456789abcdef01234567 # v4
  - uses: "actions/setup-python@0123456789ABCDEF0123456789ABCDEF01234567" # v5.1.0
jobs:
  b:
    uses: owner/repo/.github/workflows/w.yaml@0123456789abcdef0123456789abcdef01234567 # v1.2
EOF
expect_scan clean.yaml 0 "$TMP/clean.yaml"

cat >"$TMP/dirty.yaml" <<'EOF'
# top
a: 1 # trailing
run: |
  # step comment
  echo ok
steps:
  - uses: actions/checkout@0123456 # v4
  - uses: actions/checkout@v4 # v4
  - uses: actions/checkout@0123456789abcdef0123456789abcdef012345678 # v4
  - uses: actions/checkout@0123456789abcdef0123456789abcdef01234567 # pinned
  - uses: actions/checkout@0123456789abcdef0123456789abcdef01234567 # v4 pinned
  - run: echo x@0123456789abcdef0123456789abcdef01234567 # v4
EOF
expect_scan dirty.yaml 9 "$TMP/dirty.yaml"

cat >"$TMP/clean.rs" <<'EOF'
#![allow(dead_code)]
#[derive(Debug)]
struct S<'a>(&'a str);
fn f() -> (&'static str, char, char, &'static str, &'static str) {
    ("// no", '/', '\'', r#"/* no " */"#, "a\"//b")
}
EOF
expect_scan clean.rs 0 "$TMP/clean.rs"

cat >"$TMP/dirty.rs" <<'EOF'
//! crate doc
/// item doc
fn f() {} // trailing
/* block
   still block */
/** block doc */
// SPDX-License-Identifier: Apache-2.0
EOF
expect_scan dirty.rs 5 "$TMP/dirty.rs"
got=$(scan "$TMP/dirty.rs")
[ "$(count_kind "$got" doc)" -eq 3 ] || fail "self-check dirty.rs: want 3 doc comments"

cat >"$TMP/clean.xml" <<'EOF'
<?xml version="1.0"?>
<launch>
  <arg name="a" default="x"/>
  <script><![CDATA[ a <!-- b --> c ]]></script>
  <t>&lt;!-- escaped --&gt;</t>
  <s><![CDATA[
<!-- multi line cdata -->
]]></s>
</launch>
EOF
expect_scan clean.xml 0 "$TMP/clean.xml"

cat >"$TMP/dirty.xml" <<'EOF'
<?xml version="1.0"?>
<!-- top -->
<package>
  <name>x</name> <!-- trailing -->
  <!-- multi
       line -->
  <a/><!-- one --><b/><!-- two -->
</package>
EOF
expect_scan dirty.xml 5 "$TMP/dirty.xml"

files=$(cd "$ROOT" && find . \
	\( -path ./.base -o -path ./.git -o -name target -o -path ./test/fixtures/param_lint -o -path ./compose.yaml \) -prune -o \
	-type f \( -name '*.rs' -o -name '*.sh' -o -name '*.bats' -o -name '*.bash' \
	-o -name '*.py' -o -name '*.yaml' -o -name '*.yml' -o -name '*.toml' \
	-o -name 'Dockerfile' -o -name 'Dockerfile.*' -o -name '*.Dockerfile' \
	-o -name 'justfile' -o -name 'justfile.*' -o -name '*.xml' \) -print | sort)

if [ -z "$files" ]; then
	fail "no files to scan under $ROOT"
else
	found=$(cd "$ROOT" && printf '%s\n' "$files" | tr '\n' '\000' | xargs -0 awk "$SCAN")
	rc=$?
	if [ "$rc" -ne 0 ]; then
		fail "scanner exited $rc"
	elif [ -n "$found" ]; then
		printf '%s\n' "$found"
		echo "COUNTS:"
		printf '%s\n' "$found" | cut -d: -f1 | sort | uniq -c | sort -rn
		echo "KINDS:"
		printf '%s\n' "$found" | awk -F': ' '{ print $2 }' | sort | uniq -c | sort -rn
		fail "$(printf '%s\n' "$found" | grep -c .) comment(s) found in $(printf '%s\n' "$found" | cut -d: -f1 | sort -u | grep -c .) file(s)"
	fi
fi

if [ "$failures" -eq 0 ]; then
	echo "PASS: no comments"
	exit 0
fi
echo "FAILED: $failures check(s) failed"
exit 1
