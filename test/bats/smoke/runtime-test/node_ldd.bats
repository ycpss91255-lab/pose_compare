#!/usr/bin/env bats

setup() {
  load example_node_helper
  rt_setup
}

@test "runtime: node-ldd resolves shared libraries and symbol versions for every ELF executable" {
  local exe missing found=0 failed=0 node=0 ready=0
  shopt -s globstar dotglob
  for exe in /opt/app/install/**/lib/"${PKG}"/**/*; do
    [[ -f "${exe}" && -x "${exe}" ]] || continue
    [[ "$(od -An -N4 -tx1 "${exe}")" == " 7f 45 4c 46" ]] || continue
    found=1
    case "${exe##*/}" in
      pose_compare) node=1 ;;
      node_ready) ready=1 ;;
    esac
    LC_ALL=C run ldd "${exe}"
    missing="$(awk -v exe="${exe}" '
      /=> not found/ {print exe ": " $1; next}
      /not found/ {print (index($0, exe ": ") == 1 ? $0 : exe ": " $0)}
    ' <<<"${output}")"
    if [[ -n "${missing}" ]]; then
      echo "${missing}"
      failed=1
    elif [[ "${status}" -ne 0 ]]; then
      echo "${exe}: ${output}"
      failed=1
    fi
  done
  [[ "${found}" -eq 1 ]] || { echo "no ELF executables under lib/${PKG}"; return 1; }
  [[ "${node}" -eq 1 ]] || { echo "missing ELF executable pose_compare"; failed=1; }
  [[ "${ready}" -eq 1 ]] || { echo "missing ELF executable node_ready"; failed=1; }
  [[ "${failed}" -eq 0 ]]
}
