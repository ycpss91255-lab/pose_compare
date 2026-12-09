//! pose_compare#2: the ROS layer's pure conversion
//! `pose_compare_ros::convert::compare_array`, tested without a running ROS graph.
//!
//! One request in (`ObjectPoseArray`), one request out
//! (`PoseComparisonArray`):
//! - the header (request_id, stamp, frame_id) is copied unchanged;
//! - each pose gives one comparison, in input order, with its prompt_name
//!   and instance_id copied; dx/dy/dz/distance are
//!   `pose_compare_core::compare` of `pose.position` against the target
//!   (orientation and normal are not used);
//! - no target -> `RequestError::NoTarget` (also when there are no poses);
//! - target set but no poses -> `RequestError::NoItems`.
//!
//! The outer node publishes on `Ok` and, on `Err`, sends nothing and logs
//! the error's text (it names the reason).

use pose_compare_ros::convert::{compare_array, RequestError};
use pose_compare_core::{compare, CompareConfig, Position};
use ros_env::builtin_interfaces::msg::Time;
use ros_env::geometry_msgs::msg::{Point, Pose, Quaternion, Vector3};
use ros_env::vision_interfaces::msg::{ObjectPose, ObjectPoseArray, RequestHeader};

const EPS: f64 = 1e-12;

fn header(request_id: &str) -> RequestHeader {
    RequestHeader {
        request_id: request_id.into(),
        stamp: Time {
            sec: 12,
            nanosec: 500_000_000,
        },
        frame_id: "cam".into(),
    }
}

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
        header: header(request_id),
        poses,
    }
}

fn target(x: f64, y: f64, z: f64) -> CompareConfig {
    CompareConfig {
        target: Some(Position { x, y, z }),
    }
}

fn no_target() -> CompareConfig {
    CompareConfig { target: None }
}

fn three_poses() -> Vec<ObjectPose> {
    vec![
        pose("a", 3, 1.5, 0.25, 2.0),
        pose("b", 0, 0.5, 1.25, 1.0),
        pose("a", 7, -0.5, 0.0, 0.75),
    ]
}

#[test]
fn one_comparison_per_pose_in_input_order() {
    let out = compare_array(&request("r-1", three_poses()), &target(0.5, 0.25, 1.0))
        .expect("target set and poses given");
    let ids: Vec<(String, u32)> = out
        .comparisons
        .iter()
        .map(|c| (c.prompt_name.to_string(), c.instance_id))
        .collect();
    assert_eq!(
        ids,
        vec![
            ("a".to_string(), 3),
            ("b".to_string(), 0),
            ("a".to_string(), 7)
        ]
    );
}

#[test]
fn header_is_copied_unchanged() {
    let msg = request("r-hdr", three_poses());
    let out = compare_array(&msg, &target(0.0, 0.0, 0.0)).expect("target set and poses given");
    assert_eq!(out.header, msg.header);
}

#[test]
fn values_equal_core_compare_of_pose_position() {
    let cfg = target(0.5, 0.25, 1.0);
    let msg = request("r-val", three_poses());
    let out = compare_array(&msg, &cfg).expect("target set and poses given");
    assert_eq!(out.comparisons.len(), msg.poses.len());
    for (p, c) in msg.poses.iter().zip(&out.comparisons) {
        let pos = &p.pose.position;
        let want = compare(
            &Position {
                x: pos.x,
                y: pos.y,
                z: pos.z,
            },
            &cfg,
        )
        .expect("target set");
        assert!((c.dx - want.dx).abs() < EPS, "dx {} want {}", c.dx, want.dx);
        assert!((c.dy - want.dy).abs() < EPS, "dy {} want {}", c.dy, want.dy);
        assert!((c.dz - want.dz).abs() < EPS, "dz {} want {}", c.dz, want.dz);
        assert!(
            (c.distance - want.distance).abs() < EPS,
            "distance {} want {}",
            c.distance,
            want.distance
        );
    }
}

#[test]
fn known_values_measured_minus_target() {
    let out = compare_array(
        &request("r-known", vec![pose("a", 3, 1.5, 0.25, 2.0)]),
        &target(0.5, 0.25, 1.0),
    )
    .expect("target set and poses given");
    let c = &out.comparisons[0];
    assert!((c.dx - 1.0).abs() < EPS, "dx {}", c.dx);
    assert!(c.dy.abs() < EPS, "dy {}", c.dy);
    assert!((c.dz - 1.0).abs() < EPS, "dz {}", c.dz);
    assert!(
        (c.distance - 2f64.sqrt()).abs() < EPS,
        "distance {}",
        c.distance
    );
}

#[test]
fn orientation_and_normal_are_not_used() {
    let plain = pose("a", 1, 1.0, 2.0, 3.0);
    let mut turned = plain.clone();
    turned.pose.orientation = Quaternion {
        x: 0.0,
        y: 1.0,
        z: 0.0,
        w: 0.0,
    };
    turned.normal = Vector3 {
        x: 1.0,
        y: 0.0,
        z: 0.0,
    };
    let cfg = target(0.1, 0.2, 0.3);
    let a = compare_array(&request("r-o", vec![plain]), &cfg).expect("ok");
    let b = compare_array(&request("r-o", vec![turned]), &cfg).expect("ok");
    assert_eq!(a.comparisons, b.comparisons);
}

#[test]
fn no_target_fails_even_with_poses() {
    let err = compare_array(&request("r-nt", three_poses()), &no_target()).unwrap_err();
    assert_eq!(err, RequestError::NoTarget);
}

#[test]
fn no_target_fails_with_no_target_when_there_are_no_poses() {
    let err = compare_array(&request("r-nt-empty", vec![]), &no_target()).unwrap_err();
    assert_eq!(err, RequestError::NoTarget);
}

#[test]
fn empty_array_with_target_is_no_items_failure() {
    let err = compare_array(&request("r-empty", vec![]), &target(0.0, 0.0, 1.0)).unwrap_err();
    assert_eq!(err, RequestError::NoItems);
}

#[test]
fn failure_text_names_the_reason() {
    let no_target = RequestError::NoTarget.to_string();
    let no_items = RequestError::NoItems.to_string();
    assert!(no_target.contains("target"), "NoTarget text: {no_target}");
    assert!(no_items.contains("pose"), "NoItems text: {no_items}");
    assert_ne!(no_target, no_items);
}
