#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "e2e is a top-level recipe runnable without arguments" {
  run rs_just_recipes
  [ "$status" -eq 0 ]
  grep -Fxq e2e <<<"$output" || { echo "missing top-level e2e recipe"; return 1; }
  run just --justfile "${RS_SRC}/justfile" --working-directory "$RS_SRC" --dry-run e2e
  [ "$status" -eq 0 ]
}

@test "e2e example contains only three nonempty files totalling at most 16 KiB" {
  local dir="${RS_SRC}/example" file total=0
  for file in pose_compare.param.yaml input.json expected.json; do
    [[ -f "$dir/$file" && -s "$dir/$file" && ! -L "$dir/$file" ]] ||
      { echo "missing or invalid example/$file"; return 1; }
    total=$((total + $(wc -c <"$dir/$file")))
  done
  [ "$(find "$dir" -mindepth 1 | wc -l)" -eq 3 ]
  echo "example size: $total bytes"
  [ "$total" -le 16384 ]
}
