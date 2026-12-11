#!/usr/bin/env bats

setup() {
  load test_helper
  load node_helper
  SCHED_NODE=""
  STUB_DIR="${BATS_TEST_TMPDIR}/stub"
  SAMPLES="${STUB_DIR}/samples"
  CALLS="${STUB_DIR}/calls"
  mkdir -p "${STUB_DIR}"
  : >"${CALLS}"
  cat >"${STUB_DIR}/ros2" <<'STUB'
#!/usr/bin/env bash
dir="$(dirname "$0")"
echo "$*" >>"${dir}/calls"
n="$(grep -c . "${dir}/calls")"
kind="$(sed -n "${n}p" "${dir}/samples")"
[[ -n "${kind}" ]] || kind="$(tail -n 1 "${dir}/samples")"
sleep 0.2
case "${kind}" in
  empty) exit 0 ;;
  missing) echo "Unable to find node '${!#}'" >&2; exit 1 ;;
  same) sub=/t/pose_compare/input/pose pub=/t/pose_compare/output/comparison ;;
  changed) sub=/w/pose pub=/w/comparison ;;
esac
printf '%s\n  Subscribers:\n    %s: vision_interfaces/msg/ObjectPoseArray\n  Publishers:\n    %s: vision_interfaces/msg/PoseComparisonArray\n' \
  "${!#}" "${sub}" "${pub}"
STUB
  chmod +x "${STUB_DIR}/ros2"
  PATH="${STUB_DIR}:${PATH}"
}

samples() {
  printf '%s\n' "$@" >"${SAMPLES}"
}

hold() {
  local start="${SECONDS}"
  run hold_topics "${IN_TOPIC}" "${OUT_TOPIC}"
  ELAPSED=$((SECONDS - start))
  echo "status=${status} elapsed=${ELAPSED}s calls=$(grep -c . "${CALLS}")"
  echo "${output}"
}

@test "hold_topics: the stub ros2 is the one being sampled" {
  samples same
  hold
  [ "$(grep -c . "${CALLS}")" -ge 2 ]
}

@test "hold_topics: valid samples that keep the topics pass" {
  samples same
  hold
  [ "${status}" -eq 0 ]
}

@test "hold_topics: empty samples (node not seen) are not a topic change" {
  samples empty same empty same empty same
  hold
  [ "${status}" -eq 0 ]
}

@test "hold_topics: failed samples (ros2 exits non-zero) are not a topic change" {
  samples missing same missing same missing same
  hold
  [ "${status}" -eq 0 ]
}

@test "hold_topics: invalid samples do not count towards the 2 valid samples" {
  samples same empty
  hold
  [ "${status}" -ne 0 ]
  [ "${ELAPSED}" -le 30 ]
  [[ "${output}" == *"1 valid sample"* ]]
}

@test "hold_topics: no valid sample at all fails within 30 s and reports 0 valid samples" {
  samples empty
  hold
  [ "${status}" -ne 0 ]
  [ "${ELAPSED}" -le 30 ]
  [[ "${output}" == *"0 valid sample"* ]]
}

@test "hold_topics: a valid sample with other topics fails" {
  samples same changed
  hold
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"want sub [${IN_TOPIC}] pub [${OUT_TOPIC}]"* ]]
}

@test "hold_topics: a changed valid sample after invalid ones still fails" {
  samples empty missing changed
  hold
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"want sub [${IN_TOPIC}] pub [${OUT_TOPIC}]"* ]]
}
