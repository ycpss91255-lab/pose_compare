#!/usr/bin/env bats

load test_helper

rs_apply_copy() {
  local dir="${BATS_FILE_TMPDIR}/$1"
  mkdir -p "${dir}"
  tar -C "${RS_SRC}" \
    --exclude=./.git --exclude=./target --exclude=./log \
    --exclude=./setup.local.toml --exclude=./compose.yaml \
    --exclude=./.env --exclude=./.env.generated --exclude=./.env.local \
    -cf - . | tar -C "${dir}" -xf -
  local rc=0
  (cd "${dir}" && ./script/setup.sh apply) >"${BATS_FILE_TMPDIR}/$1.log" 2>&1 || rc=$?
  echo "${rc}" >"${BATS_FILE_TMPDIR}/$1.status"
}

setup_file() {
  rs_apply_copy pose_compare
  rs_apply_copy pose_compare-wt
  rs_apply_copy demo_ws/pose_compare-wt
}

rs_generated_image_name() {
  local status_file="${BATS_FILE_TMPDIR}/$1.status"
  [ "$(cat "${status_file}")" = "0" ] || {
    tail -40 "${BATS_FILE_TMPDIR}/$1.log"
    return 1
  }
  sed -n 's/^IMAGE_NAME=//p' "${BATS_FILE_TMPDIR}/$1/.env.generated" | tail -n 1
}

@test "setup.sh apply in a copy named pose_compare gives IMAGE_NAME pose_compare" {
  run rs_generated_image_name pose_compare
  echo "IMAGE_NAME=${output} want pose_compare"
  [ "${status}" -eq 0 ]
  [ "${output}" = "pose_compare" ]
}

@test "setup.sh apply in a copy named pose_compare-wt gives IMAGE_NAME pose_compare-wt" {
  run rs_generated_image_name pose_compare-wt
  echo "IMAGE_NAME=${output} want pose_compare-wt"
  [ "${status}" -eq 0 ]
  [ "${output}" = "pose_compare-wt" ]
}

@test "two copies with different directory names get different IMAGE_NAMEs" {
  local main wt
  main="$(rs_generated_image_name pose_compare)"
  wt="$(rs_generated_image_name pose_compare-wt)"
  echo "pose_compare -> ${main}, pose_compare-wt -> ${wt}"
  [ -n "${main}" ]
  [ -n "${wt}" ]
  [ "${main}" != "${wt}" ]
}

@test "setup.sh apply in a copy at demo_ws/pose_compare-wt gives IMAGE_NAME pose_compare-wt" {
  run rs_generated_image_name demo_ws/pose_compare-wt
  echo "IMAGE_NAME=${output} want pose_compare-wt"
  [ "${status}" -eq 0 ]
  [ "${output}" = "pose_compare-wt" ]
}
