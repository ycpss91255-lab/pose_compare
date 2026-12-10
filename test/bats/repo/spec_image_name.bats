#!/usr/bin/env bats

setup() {
  load test_helper
}

rs_spec_repo_from_image_helper() {
  bash -c 'source "$1/test/bats/image/test_helper.bash" && echo "${RS_SPEC_REPO}"' _ "${RS_SRC}"
}

@test "image specs: RS_SPEC_REPO defaults to pose_compare-spec" {
  run env -u RS_SPEC_REPO bash -c "$(declare -f rs_spec_repo_from_image_helper); rs_spec_repo_from_image_helper"
  echo "RS_SPEC_REPO=[${output}]"
  [ "${status}" -eq 0 ]
  [ "${output}" = pose_compare-spec ]
}

@test "image specs: RS_SPEC_REPO can still be overridden from the environment" {
  run env RS_SPEC_REPO=override-spec bash -c "$(declare -f rs_spec_repo_from_image_helper); rs_spec_repo_from_image_helper"
  echo "RS_SPEC_REPO=[${output}]"
  [ "${status}" -eq 0 ]
  [ "${output}" = override-spec ]
}

@test "no file outside .base and doc/node-spec.md names ros_node-rs-spec" {
  local hits
  hits="$(grep -rIl --exclude-dir=.git --exclude-dir=target --exclude-dir=log \
    --exclude-dir=.base --exclude-dir=.claude --exclude-dir=build --exclude-dir=install \
    --exclude=node-spec.md --exclude=spec_image_name.bats \
    ros_node-rs-spec "${RS_SRC}" || true)"
  echo "files naming ros_node-rs-spec: [${hits}]"
  [ -z "${hits}" ]
}
