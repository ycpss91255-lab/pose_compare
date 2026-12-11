#!/usr/bin/env bats

setup() {
  load test_helper
  sandbox="${BATS_TEST_TMPDIR}/repo"
  calls="${BATS_TEST_TMPDIR}/calls"
  mkdir -p "${sandbox}/script/local"
  cp "${RS_SRC}/script/local/lint.sh" "${sandbox}/script/local/lint.sh"
  cat >"${sandbox}/script/local/_compose.sh" <<STUB
repo_root="${sandbox}"
rs_compose_run() {
  printf 'compose %s\n' "\$*" >>"${calls}"
}
STUB
  cat >"${sandbox}/script/build.sh" <<STUB
#!/usr/bin/env bash
printf 'build %s\n' "\$*" >>"${calls}"
STUB
  chmod +x "${sandbox}/script/build.sh" "${sandbox}/script/local/lint.sh"
  : >"${calls}"
  fmt_check='cargo fmt --all --check'
  clippy_check='cargo clippy --workspace --all-targets --locked -- -D warnings'
}

compose_calls() {
  grep '^compose ' "${calls}" || true
}

@test "lint.sh with no args runs both fmt and clippy in the devel image" {
  run "${sandbox}/script/local/lint.sh"
  cat "${calls}"
  [ "${status}" -eq 0 ]
  grep -qx 'build devel' "${calls}"
  [ "$(compose_calls | wc -l)" -eq 1 ]
  [[ "$(compose_calls)" == "compose devel ro -- "* ]]
  [[ "$(compose_calls)" == *"${fmt_check}"* ]]
  [[ "$(compose_calls)" == *"${clippy_check}"* ]]
}

@test "lint.sh fmt runs only the fmt check" {
  run "${sandbox}/script/local/lint.sh" fmt
  cat "${calls}"
  [ "${status}" -eq 0 ]
  grep -qx 'build devel' "${calls}"
  [ "$(compose_calls | wc -l)" -eq 1 ]
  [[ "$(compose_calls)" == "compose devel ro -- "* ]]
  [[ "$(compose_calls)" == *"${fmt_check}"* ]]
  [[ "$(compose_calls)" != *"cargo clippy"* ]]
}

@test "lint.sh clippy runs only the clippy check" {
  run "${sandbox}/script/local/lint.sh" clippy
  echo "${output}"
  cat "${calls}"
  [ "${status}" -eq 0 ]
  grep -qx 'build devel' "${calls}"
  [ "$(compose_calls | wc -l)" -eq 1 ]
  [[ "$(compose_calls)" == "compose devel ro -- "* ]]
  [[ "$(compose_calls)" == *"${clippy_check}"* ]]
  [[ "$(compose_calls)" != *"cargo fmt"* ]]
}

@test "lint.sh rejects an unknown check name with exit 2 and runs nothing" {
  run "${sandbox}/script/local/lint.sh" nope
  echo "${output}"
  cat "${calls}"
  [ "${status}" -eq 2 ]
  [ ! -s "${calls}" ]
}

@test "lint.sh rejects more than one argument with exit 2 and runs nothing" {
  run "${sandbox}/script/local/lint.sh" fmt clippy
  echo "${output}"
  cat "${calls}"
  [ "${status}" -eq 2 ]
  [ ! -s "${calls}" ]
}
