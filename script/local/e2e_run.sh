#!/usr/bin/env bash
set -eo pipefail
repo=$PWD
scripts="$repo/script/local"
example="$repo/example"
cd "$(mktemp -d)"
mkdir src
cp -a "$repo"/{Cargo.toml,Cargo.lock,core,ros,config,schema,launch} src/
echo "建置 pose_compare_ros…"
timeout --kill-after=5 17m colcon build --base-paths src --packages-up-to pose_compare_ros >&2
source install/setup.bash

echo "啟動 node…"
timeout --signal=INT --kill-after=5 80 ros2 run pose_compare_ros pose_compare \
  --ros-args --params-file "$example/pose_compare.param.yaml" >node.log 2>&1 &
node_pid=$!
cleanup() {
  kill -TERM "$node_pid" 2>/dev/null || true
  wait "$node_pid" || true
}
trap cleanup EXIT
echo "送出 ONCE 與合成姿態，等待比較結果與 StepStatus…"
if ! timeout --kill-after=5 65 python3 "$scripts/e2e_probe.py" "$example" actual.json; then
  echo "ROS probe 失敗或逾時"
  tail -n 30 node.log
  exit 1
fi
echo "比對預期輸出…"
timeout --kill-after=5 10 python3 "$scripts/e2e_compare.py" actual.json "$example/expected.json"
