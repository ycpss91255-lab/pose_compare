#!/usr/bin/env bats

setup() {
  load test_helper
}

PUBLISH_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/publish-worker\\.ya?ml@")))'

jobs_matching() {
  local f
  while IFS= read -r f; do
    yq "$1 | .[].key" "${f}" | sed "s|^|${f#"${RS_SRC}/"}: |"
  done < <(rs_workflow_files)
}

@test "no workflow job is named publish-rust-base" {
  run jobs_matching '.jobs | to_entries | map(select(.key == "publish-rust-base"))'
  echo "jobs named publish-rust-base: [${output}]"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "no workflow job calls base's publish-worker" {
  run jobs_matching "${PUBLISH_SEL}"
  echo "publish-worker callers: [${output}]"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "no workflow job builds or tags the rust-base stage (with.target / with.tag_suffix)" {
  run jobs_matching '.jobs | to_entries | map(select(((.value.with.target // "") == "rust-base") or ((.value.with.tag_suffix // "") | test("rust-base"))))'
  echo "jobs with target rust-base or a rust-base tag suffix: [${output}]"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "no workflow job is granted packages: write" {
  run jobs_matching '.jobs | to_entries | map(select((.value.permissions.packages // "") == "write"))'
  echo "jobs with packages: write: [${output}]"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}
