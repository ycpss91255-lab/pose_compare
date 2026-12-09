#!/usr/bin/env python3
"""A fake scheduler for the pose_compare node (pipeline_scheduler v0.1.1
contract 1.2 / 1.3 / 1.4 / 1.5 / 5).

Usage: step_probe.py --sched <scheduler node> --plan <plan.json>
                     --outputs <file> --statuses <file>
                     [--out <output topic>]...

There is no standalone mode: the node computes only when the scheduler
commands it (StepCommand ONCE, or CONTINUOUS until STOP). This probe plays
the scheduler: it publishes on <sched>/step_command (reliable, volatile,
keep last 10) and <sched>/wiring (reliable, transient local, keep last 1),
records every StepStatus on <sched>/step_status (keep last 100) and every
PoseComparisonArray on each --out topic.

The plan is a JSON list of actions, run in order:
  {"wait_match": <s>}             until the node subscribes step_command,
                                  publishes step_status and every --out
                                  topic has a publisher (exit 2 on timeout)
  {"command": {"request_id": r, "step": s, "mode": 1|2|3|0|<n>,
               "timeout_ms": t}}  publish one StepCommand
  {"publish": <ObjectPoseArray as dict>, "topic": t}
                                  publish one ObjectPoseArray on t (waits up
                                  to 10 s for a subscriber first)
  {"wiring": [[step, port, topic], ...]}
                                  publish one Wiring (full table)
  {"spin": <s>}                   just listen
  {"until_status": {"request_id": r, "states": [..]}, "timeout": <s>}
                                  listen until such a StepStatus arrived
  {"until_outputs": <n>, "timeout": <s>}
                                  listen until n outputs arrived in total
command, publish and wiring listen "settle" seconds afterwards (default
0.1; a burst uses less).

Outputs go to --outputs as JSON lines {"topic": t, "msg": {...}}, statuses
to --statuses as JSON lines {request_id, step, state, detail, duration_ms}
(both appended, as they arrive). Exit 0 when the plan ran.
"""

import argparse
import json
import sys
import time

import rclpy
from rclpy.qos import DurabilityPolicy, HistoryPolicy, QoSProfile, ReliabilityPolicy
from rosidl_runtime_py.convert import message_to_ordereddict
from rosidl_runtime_py.set_message import set_message_fields
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus, Wiring, WiringEntry
from vision_interfaces.msg import ObjectPoseArray, PoseComparisonArray


def qos(depth, transient=False):
    return QoSProfile(
        reliability=ReliabilityPolicy.RELIABLE,
        durability=DurabilityPolicy.TRANSIENT_LOCAL if transient else DurabilityPolicy.VOLATILE,
        history=HistoryPolicy.KEEP_LAST,
        depth=depth,
    )


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sched", required=True)
    ap.add_argument("--plan", required=True)
    ap.add_argument("--outputs", required=True)
    ap.add_argument("--statuses", required=True)
    ap.add_argument("--out", action="append", default=[])
    a = ap.parse_args()
    if not a.sched.startswith("/") or a.sched.endswith("/"):
        print("step_probe: --sched must be an absolute node name, got %r" % a.sched, file=sys.stderr)
        return 2
    plan = json.load(open(a.plan, encoding="utf-8"))

    rclpy.init()
    node = rclpy.create_node("step_probe")
    outputs = open(a.outputs, "a", encoding="utf-8")
    statuses = open(a.statuses, "a", encoding="utf-8")
    got = {"outputs": 0, "statuses": []}

    def on_output(topic):
        def cb(m):
            got["outputs"] += 1
            outputs.write(json.dumps({"topic": topic, "msg": message_to_ordereddict(m)}) + "\n")
            outputs.flush()
        return cb

    def on_status(s):
        d = {
            "request_id": s.request_id,
            "step": s.step,
            "state": s.state,
            "detail": s.detail,
            "duration_ms": s.duration_ms,
        }
        got["statuses"].append(d)
        statuses.write(json.dumps(d) + "\n")
        statuses.flush()

    for t in a.out:
        node.create_subscription(PoseComparisonArray, t, on_output(t), qos(10))
    status_topic = a.sched + "/step_status"
    node.create_subscription(StepStatus, status_topic, on_status, qos(100))
    cmd = node.create_publisher(StepCommand, a.sched + "/step_command", qos(10))
    wiring = node.create_publisher(Wiring, a.sched + "/wiring", qos(1, transient=True))
    pubs = {}

    def spin(secs, done=lambda: False):
        end = time.monotonic() + secs
        while time.monotonic() < end and not done():
            rclpy.spin_once(node, timeout_sec=0.05)
        return done()

    for act in plan:
        if "wait_match" in act:
            def matched():
                return (
                    cmd.get_subscription_count() > 0
                    and node.count_publishers(status_topic) > 0
                    and all(node.count_publishers(t) > 0 for t in a.out)
                )
            if not spin(float(act["wait_match"]), matched):
                print(
                    "step_probe: node not matched: step_command subs=%d, step_status pubs=%d, %s"
                    % (
                        cmd.get_subscription_count(),
                        node.count_publishers(status_topic),
                        ", ".join("%s pubs=%d" % (t, node.count_publishers(t)) for t in a.out),
                    ),
                    file=sys.stderr,
                )
                return 2
            spin(0.5)  # let the subscriptions on our side match too
        elif "command" in act:
            c = act["command"]
            m = StepCommand()
            m.request_id = c.get("request_id", "")
            m.step = c["step"]
            m.mode = int(c["mode"])
            m.timeout_ms = int(c.get("timeout_ms", 5000))
            cmd.publish(m)
            spin(float(act.get("settle", 0.1)))
        elif "publish" in act:
            t = act["topic"]
            if t not in pubs:
                pubs[t] = node.create_publisher(ObjectPoseArray, t, qos(10))
                spin(10, lambda: pubs[t].get_subscription_count() > 0)
                spin(0.3)
            m = ObjectPoseArray()
            set_message_fields(m, act["publish"])
            pubs[t].publish(m)
            spin(float(act.get("settle", 0.1)))
        elif "wiring" in act:
            w = Wiring()
            for step, port, topic in act["wiring"]:
                e = WiringEntry()
                e.step, e.port, e.topic = step, port, topic
                w.entries.append(e)
            wiring.publish(w)
            spin(float(act.get("settle", 0.1)))
        elif "spin" in act:
            spin(float(act["spin"]))
        elif "until_status" in act:
            u = act["until_status"]
            spin(
                float(act.get("timeout", 15)),
                lambda: any(
                    s["request_id"] == u["request_id"] and s["state"] in u["states"]
                    for s in got["statuses"]
                ),
            )
        elif "until_outputs" in act:
            n = int(act["until_outputs"])
            spin(float(act.get("timeout", 15)), lambda: got["outputs"] >= n)
        else:
            print("step_probe: unknown action %r" % act, file=sys.stderr)
            return 2

    outputs.close()
    statuses.close()
    node.destroy_node()
    rclpy.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
