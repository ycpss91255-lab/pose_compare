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
            assert!(reason.starts_with("input/pose: "), "{reason:?}");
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
            assert!(reason.starts_with("input/pose: "), "{reason:?}");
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
            assert!(reason.starts_with("input/pose: "), "{reason:?}");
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

fn ids(out: &ros_env::vision_interfaces::msg::PoseComparisonArray) -> Vec<(String, u32)> {
    out.comparisons
        .iter()
        .map(|c| (c.prompt_name.to_string(), c.instance_id))
        .collect()
}

fn at(text: &str, needle: &str) -> usize {
    text.find(needle)
        .unwrap_or_else(|| panic!("{needle:?} not in {text:?}"))
}

#[test]
fn skipped_item_is_done_with_detail_prefixed_input_pose() {
    let msg = request(
        "r-s",
        vec![
            pose("cup", 3, 1.5, 0.25, 2.0),
            pose("box", 8, f64::NAN, 0.25, 2.0),
        ],
    );
    match outcome(&msg, &target()) {
        StepOutcome::DoneWith(out, detail) => {
            assert_eq!(ids(&out), vec![("cup".to_string(), 3)]);
            assert!(detail.starts_with("input/pose: skipped: "), "{detail:?}");
            at(
                &detail,
                "prompt_name=box instance_id=8 (non-finite position)",
            );
            assert!(!detail.contains("instance_id=3"), "{detail:?}");
        }
        other => panic!("want DoneWith, got {other:?}"),
    }
}

#[test]
fn done_with_lists_every_skipped_item_in_order() {
    let msg = request(
        "r-s2",
        vec![
            pose("box", 8, 0.0, f64::INFINITY, 0.0),
            pose("cup", 3, 1.5, 0.25, 2.0),
            pose("bag", 9, 0.0, 0.0, f64::NEG_INFINITY),
        ],
    );
    match outcome(&msg, &target()) {
        StepOutcome::DoneWith(_, detail) => assert_eq!(
            detail,
            "input/pose: skipped: prompt_name=box instance_id=8 (non-finite position), prompt_name=bag instance_id=9 (non-finite position)"
        ),
        other => panic!("want DoneWith, got {other:?}"),
    }
}

#[test]
fn all_finite_is_done_without_detail() {
    let msg = request(
        "r-f",
        vec![pose("a", 3, 1.5, 0.25, 2.0), pose("b", 4, 0.5, 1.25, 1.0)],
    );
    assert!(
        matches!(outcome(&msg, &target()), StepOutcome::Done(_)),
        "want Done"
    );
}

#[test]
fn all_skipped_is_failed_prefixed_input_pose_listing_items() {
    let msg = request(
        "r-all",
        vec![
            pose("box", 8, f64::NAN, 0.0, 0.0),
            pose("bag", 9, 0.0, f64::NAN, 0.0),
        ],
    );
    match outcome(&msg, &target()) {
        StepOutcome::Failed(reason) => {
            assert!(
                reason.starts_with("input/pose: all 2 items failed: "),
                "{reason:?}"
            );
            let first = at(
                &reason,
                "prompt_name=box instance_id=8 (non-finite position)",
            );
            let second = at(
                &reason,
                "prompt_name=bag instance_id=9 (non-finite position)",
            );
            assert!(first < second, "{reason:?}");
        }
        other => panic!("want Failed, got {other:?}"),
    }
}
