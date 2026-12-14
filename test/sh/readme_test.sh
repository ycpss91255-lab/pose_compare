#!/bin/sh

DOC="${DOC:-README.md}"
failures=0

fail() {
	echo "FAIL: $*"
	failures=$((failures + 1))
}

section() {
	awk -v want="## $1" '
		/^## / { insec = ($0 == want); next }
		insec
	' "$DOC"
}

has_heading() {
	grep -qxF "## $1" "$DOC"
}

need_in() {
	sec=$1
	shift
	if ! has_heading "$sec"; then
		fail "missing heading '## $sec'"
		return
	fi
	body=$(section "$sec")
	for s in "$@"; do
		printf '%s\n' "$body" | grep -qF -e "$s" ||
			fail "section '## $sec' does not mention '$s'"
	done
}

if [ ! -f "$DOC" ]; then
	fail "$DOC does not exist"
	echo "FAILED: $failures check(s) failed"
	exit 1
fi

first=$(grep -m1 '^# ' "$DOC")
[ "$first" = "# pose_compare" ] || fail "title is '$first', want '# pose_compare'"
for old in 'ros_node.param.yaml' 'ros_node.launch.xml' 'Prefixer' 'processing.prefix' 'Use this template'; do
	if grep -qF -e "$old" "$DOC"; then
		fail "template text '$old' still in $DOC"
	fi
done

need_in '用途' \
	'ObjectPose' \
	'dx' 'dy' 'dz' 'distance' \
	'FAILED'

need_in '輸入輸出' \
	'~/input/pose' \
	'vision_interfaces/msg/ObjectPoseArray' \
	'~/output/comparison' \
	'vision_interfaces/msg/PoseComparisonArray' \
	'prompt_name' \
	'instance_id' \
	'request_id' \
	'module.toml'

need_in '參數與預設值' \
	'config/pose_compare.param.yaml' \
	'schema/pose_compare.schema.json' \
	'target.enabled' \
	'false' \
	'target.position.x' \
	'target.position.y' \
	'target.position.z' \
	'topics.input.pose' \
	'topics.output.comparison' \
	'qos.' \
	'deploy_param_file'
if has_heading '參數與預設值'; then
	section '參數與預設值' | grep -F '<' | grep -F -- '-p' | grep -qE '部署' ||
		fail "section '## 參數與預設值' has no line giving the layer order (repo file < 部署 < -p)"
fi

need_in '從核心到 ROS' \
	'core/' \
	'pose_compare_core' \
	'compare' \
	'ros/' \
	'pose_compare_ros' \
	'compare_array' \
	'NoTarget' \
	'NoItems'

need_in '開發' 'just build' 'just test' 'just lint' 'Docker'
need_in '開發' '"network.ipc" = "private"' 'just docker setup apply'
need_in '開發' '"format": "finite"'
need_in '執行' \
	'ros2 launch pose_compare_ros pose_compare.launch.xml' \
	'ros2 run pose_compare_ros pose_compare' \
	'node_ready'

need_in '排程器' \
	'pipeline_scheduler' \
	'v0.2.0-rc2' \
	'StepCommand' \
	'StepStatus' \
	'ONCE' \
	'CONTINUOUS' \
	'scheduler.step' \
	'scheduler.node' \
	'scheduler.wiring.enabled' \
	'scheduler.input_buffer' \
	'input/pose' \
	'module.toml'

grep -qE '\]\((\./)?doc/node-spec\.md(#[^)]*)?\)' "$DOC" ||
	fail "no markdown link to doc/node-spec.md"

for pat in '/home/' '/Users/' '/root/'; do
	if grep -qF "$pat" "$DOC"; then
		fail "$DOC contains a home path ('$pat'): $(grep -nF "$pat" "$DOC" | head -n 3)"
	fi
done
bad=$(grep -oE '[^[:space:]`"(]+/(ros_node-rs|pose_compare):devel' "$DOC" | grep -vxF '<user>/pose_compare:devel')
[ -z "$bad" ] || fail "local image names must be '<user>/pose_compare:devel', found: $bad"

if [ "$failures" -ne 0 ]; then
	echo "FAILED: $failures check(s) failed"
	exit 1
fi
echo "PASS"
exit 0
