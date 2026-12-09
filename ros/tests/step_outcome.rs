//! pose_compare#2, scheduler integration (pipeline_scheduler v0.1.1,
//! contract 5.1 / 5.2): how one request ends a ONCE step
//! (`pose_compare_ros::step::step_outcome`), tested without a running ROS
//! graph.
//!
//! The node maps the existing `convert::handle` result:
//! - `Outcome::Publish(out)` -> `StepOutcome::Done(out)`: the node publishes
//!   `out` on `~/output/comparison`, then `StepRequest::done()` (StepStatus
//!   DONE, empty detail). pose_compare has no partial failure, so no
//!   `done_with`.
//! - `Outcome::Failed { .. }` (NoTarget, NoItems) -> `StepOutcome::Failed(reason)`:
//!   nothing is published, `StepRequest::failed(reason)` (StepStatus FAILED).
//!   The reason names the port `input/pose` and the cause (the
//!   `RequestError` text) and is never empty (an empty reason would turn
//!   into the package's generic "failed").

use pose_compare_core::{CompareConfig, Position};
use pose_compare_ros::convert::{compare_array, handle, RequestError};
use pose_compare_ros::step::{step_outcome, StepOutcome};
use ros_env::builtin_interfaces::msg::Time;
use ros_env::geometry_msgs::msg::{Point, Pose, Quaternion, Vector3};
use ros_env::vision_interfaces::msg::{ObjectPose, ObjectPoseArray, RequestHeader};

fn pose(prompt_name: &str, instance_id: u32, x: f64, y: f64, z: f64) -> ObjectPose {
    ObjectPose {
        prompt_name: prompt_name.into(),
        instance_id,
        pose: Pose {
            position: Point { x, y, z },
            orientation: Quaternion {
                x: 0.0,
                y: 0.0,
                z: 0.0,
                w: 1.0,
            },
        },
        normal: Vector3 {
            x: 0.0,
            y: 0.0,
            z: -1.0,
        },
    }
}

fn request(request_id: &str, poses: Vec<ObjectPose>) -> ObjectPoseArray {
    ObjectPoseArray {
        header: RequestHeader {
            request_id: request_id.into(),
            stamp: Time {
                sec: 12,
                nanosec: 500_000_000,
            },
            frame_id: "cam".into(),
        },
        poses,
    }
}

fn target() -> CompareConfig {
    CompareConfig {
        target: Some(Position {
            x: 0.5,
            y: 0.25,
            z: 1.0,
        }),
    }
}

fn no_target() -> CompareConfig {
    CompareConfig { target: None }
}

fn outcome(msg: &ObjectPoseArray, cfg: &CompareConfig) -> StepOutcome {
    step_outcome(handle(msg, cfg))
}

#[test]
fn success_is_done_with_the_message_to_publish() {
    let cfg = target();
    let msg = request("r-1", vec![pose("a", 3, 1.5, 0.25, 2.0)]);
    let want = compare_array(&msg, &cfg).expect("target set and poses given");
    match outcome(&msg, &cfg) {
        StepOutcome::Done(out) => assert_eq!(out, want),
        other => panic!("want Done, got {other:?}"),
    }
}

#[test]
fn no_target_is_failed_naming_the_port_and_the_reason() {
    match outcome(
        &request("r-nt", vec![pose("a", 3, 1.5, 0.25, 2.0)]),
        &no_target(),
    ) {
        StepOutcome::Failed(reason) => {
            assert!(reason.contains("input/pose"), "{reason:?}");
            assert!(
                reason.contains(&RequestError::NoTarget.to_string()),
                "{reason:?}"
            );
        }
        other => panic!("want Failed, got {other:?}"),
    }
}

#[test]
fn no_target_and_no_poses_is_failed_with_no_target() {
    match outcome(&request("r-nt2", vec![]), &no_target()) {
        StepOutcome::Failed(reason) => {
            assert!(reason.contains("input/pose"), "{reason:?}");
            assert!(
                reason.contains(&RequestError::NoTarget.to_string()),
                "{reason:?}"
            );
        }
        other => panic!("want Failed, got {other:?}"),
    }
}

#[test]
fn no_items_is_failed_naming_the_port_and_the_reason() {
    match outcome(&request("r-ni", vec![]), &target()) {
        StepOutcome::Failed(reason) => {
            assert!(reason.contains("input/pose"), "{reason:?}");
            assert!(
                reason.contains(&RequestError::NoItems.to_string()),
                "{reason:?}"
            );
        }
        other => panic!("want Failed, got {other:?}"),
    }
}

#[test]
fn a_failed_reason_is_never_empty() {
    for (msg, cfg) in [
        (request("r-a", vec![]), no_target()),
        (request("r-b", vec![]), target()),
    ] {
        match outcome(&msg, &cfg) {
            StepOutcome::Failed(reason) => assert!(!reason.trim().is_empty()),
            other => panic!("want Failed, got {other:?}"),
        }
    }
}
