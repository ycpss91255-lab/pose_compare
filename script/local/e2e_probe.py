import json
import sys
import time
from pathlib import Path

import rclpy
import yaml
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus
from rosidl_runtime_py.convert import message_to_ordereddict
from rosidl_runtime_py.set_message import set_message_fields
from vision_interfaces.msg import ObjectPoseArray, PoseComparisonArray


ONCE = 1
STARTED = 1
DONE = 2


def probe(node, example):
    params = yaml.safe_load((example / "pose_compare.param.yaml").read_text())
    scheduler = params["/**"]["ros__parameters"]["scheduler"]
    prefix = scheduler["node"]
    poses = ObjectPoseArray()
    set_message_fields(poses, json.loads((example / "input.json").read_text()))
    command = StepCommand(request_id=poses.header.request_id, step=scheduler["step"],
                          mode=ONCE, timeout_ms=5000)
    commands = node.create_publisher(StepCommand, prefix + "/step_command", 10)
    inputs = node.create_publisher(ObjectPoseArray, "/pose_compare/input/pose", 10)
    outputs = []
    statuses = []

    def on_status(status):
        if status.step == command.step and status.state != STARTED:
            if status.state != DONE:
                raise RuntimeError(f"StepStatus {status.state} {status.detail}")
            statuses.append(status)

    results = node.create_subscription(
        PoseComparisonArray, "/pose_compare/output/comparison", outputs.append, 10
    )
    states = node.create_subscription(StepStatus, prefix + "/step_status", on_status, 10)

    def wait_for(ready, seconds, description):
        deadline = time.monotonic() + seconds
        while not ready():
            if time.monotonic() >= deadline:
                raise TimeoutError(f"等待 {description} 逾時")
            rclpy.spin_once(node, timeout_sec=0.05)

    def matched():
        return (commands.get_subscription_count() and inputs.get_subscription_count()
                and node.count_publishers(results.topic_name) and node.count_publishers(states.topic_name))

    wait_for(matched, 30, "ROS topics")
    time.sleep(0.5)
    commands.publish(command)
    inputs.publish(poses)
    wait_for(lambda: statuses, 15, "StepStatus")
    wait_for(lambda: outputs, 5, "PoseComparisonArray")
    actual = message_to_ordereddict(outputs[0])
    actual["step_status"] = {"request_id": statuses[0].request_id, "state": "DONE"}
    return actual


if __name__ == "__main__":
    rclpy.init()
    node = rclpy.create_node("pose_compare_e2e")
    try:
        result = probe(node, Path(sys.argv[1]))
        Path(sys.argv[2]).write_text(json.dumps(result))
    finally:
        node.destroy_node()
        rclpy.shutdown()
