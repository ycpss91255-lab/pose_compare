#!/usr/bin/env bats
# pose_compare#2: the repo param file config/pose_compare.param.yaml and its
# schema schema/pose_compare.schema.json (doc/node-spec.md, "參數").
#
#   topics.input.pose:         ~/input/pose
#   topics.output.comparison:  ~/output/comparison
#   qos.{input.pose,output.comparison}.*: reliable, volatile, keep_last, 10
#                              (between processing stages)
#   target.enabled:            false   -- no target: every request FAILED
#   target.position.{x,y,z}:   numbers (metres, camera frame); used only
#                              when target.enabled is true
#   scheduler.step:            non-empty string: the step this node is
#                              (pipeline_scheduler v0.1.1 contract 1.2, 4, 5)
#   scheduler.node:            the scheduler node's full name: starts with /,
#                              does not end with / (contract 1.5)
#   scheduler.wiring.enabled:  bool: accept the Wiring announcement (4, 8.)
#   scheduler.input_buffer:    integer > 0: request ids kept per paired
#                              input port (5.1)
# The four scheduler.* must be set in the param file (no default in code,
# contract 5.1); deployments set scheduler.step / scheduler.node.
#
# The schema requires every parameter and rejects unknown ones. QoS value
# rules are checked in 07_param_layers_qos.bats. In this suite because
# param_schema.sh needs PyYAML and jsonschema (devel-test image).

setup() {
  load test_helper
  REPO_CONFIG="${RS_SRC}/config/pose_compare.param.yaml"
  SCHEMA="${RS_SRC}/schema/pose_compare.schema.json"
  PS="${RS_SRC}/script/lint/param_schema.sh"
}

require_files() {
  [ -f "${REPO_CONFIG}" ] || { echo "missing config/pose_compare.param.yaml"; return 1; }
  [ -f "${SCHEMA}" ] || { echo "missing schema/pose_compare.schema.json"; return 1; }
}

# param_get <dotted.name>: the repo file's value as JSON (fails if absent).
param_get() {
  python3 -c '
import json, sys, yaml
v = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
for k in sys.argv[2].split("."):
    v = v[k]
print(json.dumps(v))
' "${REPO_CONFIG}" "$1"
}

# variant <out> <dotted.name> [<yaml value>]: a copy of the repo file with
# one parameter set to the value, or removed when no value is given.
variant() {
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
node = d["/**"]["ros__parameters"]
*path, last = sys.argv[3].split(".")
for k in path:
    node = node.setdefault(k, {})
if len(sys.argv) > 4:
    node[last] = yaml.safe_load(sys.argv[4])
else:
    del node[last]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "${REPO_CONFIG}" "$@"
}

# schema_check <param file>: run param_schema.sh against the repo schema.
schema_check() {
  run "${PS}" "$1" "${SCHEMA}"
  echo "exit=${status}"
  echo "${output}"
}

# --- repo param file ---------------------------------------------------------------

@test "repo param file: topics.input.pose = ~/input/pose, topics.output.comparison = ~/output/comparison" {
  require_files
  [ "$(param_get topics.input.pose)" = '"~/input/pose"' ]
  [ "$(param_get topics.output.comparison)" = '"~/output/comparison"' ]
}

@test "repo param file: qos of input.pose and output.comparison is reliable, volatile, keep_last, depth 10" {
  require_files
  local port got
  for port in input.pose output.comparison; do
    got="$(param_get "qos.${port}" 2>&1)" || { echo "missing qos.${port}: ${got}"; return 1; }
    echo "qos.${port}=${got}"
    python3 -c '
import json, sys
q = json.loads(sys.argv[1])
want = {"reliability": "reliable", "durability": "volatile", "history": "keep_last", "depth": 10}
sys.exit(0 if q == want else "got %r" % (q,))
' "${got}" || return 1
  done
}

@test "repo param file leaves the target unset: target.enabled is false" {
  require_files
  [ "$(param_get target.enabled)" = false ]
}

@test "repo param file has target.position.x/y/z as numbers (floats, so -p ...:=1.0 keeps the type)" {
  require_files
  local k v
  for k in x y z; do
    v="$(param_get "target.position.${k}")"
    echo "target.position.${k}=${v}"
    [[ "${v}" =~ ^-?[0-9]+\.[0-9]+$ ]] || return 1
  done
}

@test "repo param file has no parameters besides topics, qos, target and scheduler" {
  require_files
  local keys
  keys="$(python3 -c '
import sys, yaml
print(" ".join(sorted(yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"])))
' "${REPO_CONFIG}")"
  echo "top-level parameter groups: [${keys}]"
  [ "${keys}" = "qos scheduler target topics" ]
}

# --- schema ---------------------------------------------------------------------------

@test "the repo param file passes the schema" {
  require_files
  schema_check "${REPO_CONFIG}"
  [ "${status}" -eq 0 ]
}

@test "schema requires target.enabled and target.position.{x,y,z}" {
  require_files
  local p f
  for p in target.enabled target.position.x target.position.y target.position.z; do
    f="${BATS_TEST_TMPDIR}/no_${p}.param.yaml"
    variant "${f}" "${p}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted without ${p}"; return 1; }
    # A missing key is reported at its parent's path:
    # "<file>: /**.ros__parameters.<parent>: '<key>' is a required property".
    grep -qF "/**.ros__parameters.${p%.*}: '${p##*.}' is a required property" <<<"${output}" ||
      { echo "does not report ${p} as a required property at ${p%.*}"; return 1; }
  done
}

@test "schema accepts target.enabled true with a position" {
  require_files
  local f="${BATS_TEST_TMPDIR}/enabled.param.yaml"
  variant "${f}" target.enabled true
  schema_check "${f}"
  [ "${status}" -eq 0 ]
}

@test "schema rejects a non-bool target.enabled" {
  require_files
  local v f n=0
  for v in '"yes"' 1 '"true"'; do
    n=$((n + 1))
    f="${BATS_TEST_TMPDIR}/enabled_${n}.param.yaml"
    variant "${f}" target.enabled "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted target.enabled: ${v}"; return 1; }
    grep -qF "/**.ros__parameters.target.enabled: " <<<"${output}" ||
      { echo "does not name /**.ros__parameters.target.enabled"; return 1; }
  done
}

@test "schema rejects a non-number target.position.x/y/z" {
  require_files
  local k f
  for k in x y z; do
    f="${BATS_TEST_TMPDIR}/pos_${k}.param.yaml"
    variant "${f}" "target.position.${k}" '"0.5"'
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted target.position.${k}: \"0.5\""; return 1; }
    grep -qF "/**.ros__parameters.target.position.${k}: " <<<"${output}" ||
      { echo "does not name /**.ros__parameters.target.position.${k}"; return 1; }
  done
}

@test "schema rejects unknown keys under target and target.position" {
  require_files
  local p f
  for p in target.offset target.position.w; do
    f="${BATS_TEST_TMPDIR}/extra_${p}.param.yaml"
    variant "${f}" "${p}" 1.0
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted ${p}"; return 1; }
  done
}

@test "schema rejects ports other than input.pose and output.comparison" {
  require_files
  local p f
  for p in topics.input.data topics.output.data qos.input.data; do
    f="${BATS_TEST_TMPDIR}/port_${p}.param.yaml"
    variant "${f}" "${p}" '"~/input/data"'
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted ${p}"; return 1; }
  done
}

@test "schema requires topics.input.pose and topics.output.comparison" {
  require_files
  local p f
  for p in topics.input.pose topics.output.comparison; do
    f="${BATS_TEST_TMPDIR}/no_${p}.param.yaml"
    variant "${f}" "${p}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted without ${p}"; return 1; }
  done
}

# --- scheduler.* (pipeline_scheduler v0.1.1 contract 1.5, 4, 5) -------------------

@test "repo param file sets exactly scheduler.step, .node, .wiring.enabled, .input_buffer" {
  require_files
  run python3 -c '
import sys, yaml
s = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]["scheduler"]
print(s)
assert sorted(s) == ["input_buffer", "node", "step", "wiring"], sorted(s)
assert sorted(s["wiring"]) == ["enabled"], s["wiring"]
' "${REPO_CONFIG}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "repo param file: scheduler.step is a non-empty string, scheduler.node an absolute node name" {
  require_files
  local step node
  step="$(param_get scheduler.step)"
  node="$(param_get scheduler.node)"
  echo "scheduler.step=${step} scheduler.node=${node}"
  [[ "${step}" =~ ^\"[^\"]+\"$ ]]
  [[ "${node}" =~ ^\"/.*[^/]\"$ ]]
}

@test "repo param file: scheduler.wiring.enabled is a bool, scheduler.input_buffer an integer > 0" {
  require_files
  local en buf
  en="$(param_get scheduler.wiring.enabled)"
  buf="$(param_get scheduler.input_buffer)"
  echo "scheduler.wiring.enabled=${en} scheduler.input_buffer=${buf}"
  [[ "${en}" == true || "${en}" == false ]]
  [[ "${buf}" =~ ^[1-9][0-9]*$ ]]
}

@test "schema requires every scheduler.* parameter" {
  require_files
  local p f
  for p in scheduler.step scheduler.node scheduler.wiring.enabled scheduler.input_buffer; do
    f="${BATS_TEST_TMPDIR}/no_${p}.param.yaml"
    variant "${f}" "${p}" || return 1
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted without ${p}"; return 1; }
    grep -qF "/**.ros__parameters.${p%.*}: '${p##*.}' is a required property" <<<"${output}" ||
      { echo "does not report ${p} as a required property at ${p%.*}"; return 1; }
  done
}

@test "schema accepts other valid scheduler values" {
  require_files
  local pv f n=0
  for pv in 'scheduler.step "seg_a"' 'scheduler.node "/vision/pipeline_scheduler"' \
    'scheduler.node "/pipeline_scheduler"' 'scheduler.wiring.enabled true' \
    'scheduler.wiring.enabled false' 'scheduler.input_buffer 1' 'scheduler.input_buffer 64'; do
    n=$((n + 1))
    f="${BATS_TEST_TMPDIR}/ok_${n}.param.yaml"
    variant "${f}" "${pv%% *}" "${pv#* }"
    schema_check "${f}"
    [ "${status}" -eq 0 ] || { echo "rejected ${pv}"; return 1; }
  done
}

@test "schema rejects an empty or non-string scheduler.step" {
  require_files
  local v f n=0
  for v in '""' 3; do
    n=$((n + 1))
    f="${BATS_TEST_TMPDIR}/step_${n}.param.yaml"
    variant "${f}" scheduler.step "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.step: ${v}"; return 1; }
    grep -qF "/**.ros__parameters.scheduler.step: " <<<"${output}" ||
      { echo "does not name /**.ros__parameters.scheduler.step"; return 1; }
  done
}

@test "schema rejects a scheduler.node that is not an absolute node name" {
  require_files
  local v f n=0
  for v in '""' pipeline_scheduler '"/"' '"/vision/pipeline_scheduler/"' 3; do
    n=$((n + 1))
    f="${BATS_TEST_TMPDIR}/node_${n}.param.yaml"
    variant "${f}" scheduler.node "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.node: ${v}"; return 1; }
    grep -qF "/**.ros__parameters.scheduler.node: " <<<"${output}" ||
      { echo "does not name /**.ros__parameters.scheduler.node"; return 1; }
  done
}

@test "schema rejects a non-bool scheduler.wiring.enabled" {
  require_files
  local v f n=0
  for v in '"true"' 1; do
    n=$((n + 1))
    f="${BATS_TEST_TMPDIR}/wiring_${n}.param.yaml"
    variant "${f}" scheduler.wiring.enabled "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.wiring.enabled: ${v}"; return 1; }
    grep -qF "/**.ros__parameters.scheduler.wiring.enabled: " <<<"${output}" ||
      { echo "does not name /**.ros__parameters.scheduler.wiring.enabled"; return 1; }
  done
}

@test "schema rejects scheduler.input_buffer 0, -1, 2.5 and a string" {
  require_files
  local v f n=0
  for v in 0 -1 2.5 '"8"'; do
    n=$((n + 1))
    f="${BATS_TEST_TMPDIR}/buf_${n}.param.yaml"
    variant "${f}" scheduler.input_buffer "${v}"
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted scheduler.input_buffer: ${v}"; return 1; }
    grep -qF "/**.ros__parameters.scheduler.input_buffer: " <<<"${output}" ||
      { echo "does not name /**.ros__parameters.scheduler.input_buffer"; return 1; }
  done
}

@test "schema rejects unknown keys under scheduler and scheduler.wiring" {
  require_files
  local p f
  for p in scheduler.bogus scheduler.wiring.bogus; do
    f="${BATS_TEST_TMPDIR}/extra_${p}.param.yaml"
    variant "${f}" "${p}" 1
    schema_check "${f}"
    [ "${status}" -eq 1 ] || { echo "accepted ${p}"; return 1; }
  done
}
