//! One request in, one request out: `ObjectPoseArray` ->
//! `PoseComparisonArray` through `pose_compare_core::compare`. Pure (no
//! node, no parameters), so it is tested without a ROS graph.
//!
//! - The header (request_id, stamp, frame_id) is copied unchanged.
//! - Each pose gives one comparison, in input order, with its prompt_name
//!   and instance_id copied. Only `pose.position` is compared; orientation
//!   and normal are not used (rpy is not in this version).
//! - No target -> [`RequestError::NoTarget`], checked first (also when
//!   there are no poses); target set but no poses ->
//!   [`RequestError::NoItems`].

use std::fmt;

use pose_compare_core::{compare, CompareConfig, CompareError, Position};
use ros_env::vision_interfaces::msg::{ObjectPoseArray, PoseComparison, PoseComparisonArray};

/// Why a request fails: nothing is published for it (FAILED).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RequestError {
    /// No target pose is set (`target.enabled` is false).
    NoTarget,
    /// A target is set, but the request has no pose to compare.
    NoItems,
}

impl fmt::Display for RequestError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NoTarget => f.write_str("no target pose set (target.enabled is false)"),
            Self::NoItems => f.write_str("the request has no pose to compare"),
        }
    }
}

impl std::error::Error for RequestError {}

impl From<CompareError> for RequestError {
    fn from(e: CompareError) -> Self {
        match e {
            CompareError::NoTarget => Self::NoTarget,
        }
    }
}

/// Compares every pose of the request with the target of `config`.
pub fn compare_array(
    msg: &ObjectPoseArray,
    config: &CompareConfig,
) -> Result<PoseComparisonArray, RequestError> {
    if config.target.is_none() {
        return Err(RequestError::NoTarget);
    }
    if msg.poses.is_empty() {
        return Err(RequestError::NoItems);
    }
    let comparisons = msg
        .poses
        .iter()
        .map(|p| {
            let pos = &p.pose.position;
            let d = compare(
                &Position {
                    x: pos.x,
                    y: pos.y,
                    z: pos.z,
                },
                config,
            )?;
            Ok(PoseComparison {
                prompt_name: p.prompt_name.clone(),
                instance_id: p.instance_id,
                dx: d.dx,
                dy: d.dy,
                dz: d.dz,
                distance: d.distance,
            })
        })
        .collect::<Result<Vec<_>, RequestError>>()?;
    Ok(PoseComparisonArray {
        header: msg.header.clone(),
        comparisons,
    })
}

/// What the node does with one request.
#[derive(Debug, Clone, PartialEq)]
pub enum Outcome {
    /// Publish this message on `~/output/comparison`.
    Publish(PoseComparisonArray),
    /// The request failed: nothing is published.
    Failed {
        request_id: String,
        reason: RequestError,
    },
}

/// One request -> [`Outcome`]: the only thing the subscription calls.
pub fn handle(msg: &ObjectPoseArray, config: &CompareConfig) -> Outcome {
    match compare_array(msg, config) {
        Ok(out) => Outcome::Publish(out),
        Err(reason) => Outcome::Failed {
            request_id: msg.header.request_id.to_string(),
            reason,
        },
    }
}
