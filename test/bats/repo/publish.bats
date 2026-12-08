#!/usr/bin/env bats
# pose_compare#2: a node repo publishes no shared image. The template's
# `publish-rust-base` job (base's publish-worker pushing the `rust-base`
# stage to ghcr.io/<org>/<repo>:<ref>-rust-base) belongs to ros_node-rs
# only (template README, "從範本建立 node repo" step 2); kept here it would
# push ghcr.io/<org>/pose_compare:main-rust-base on every merge. So no
# workflow job publishes the rust-base stage, calls the publish-worker, or
# is granted packages: write for it.

setup() {
  load test_helper
}

PUBLISH_SEL='.jobs | to_entries | map(select((.value.uses // "") | test("^ycpss91255-lab/base/\\.github/workflows/publish-worker\\.ya?ml@")))'

# "<file>: <job id>" for every job matching yq selector <sel> (to_entries form).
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
