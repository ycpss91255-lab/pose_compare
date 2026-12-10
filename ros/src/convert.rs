use std::fmt;

use pose_compare_core::{compare, CompareConfig, CompareError, Position};
use ros_env::vision_interfaces::msg::{ObjectPoseArray, PoseComparison, PoseComparisonArray};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RequestError {
    NoTarget,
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

#[derive(Debug, Clone, PartialEq)]
pub enum Outcome {
    Publish(PoseComparisonArray),
    Failed {
        request_id: String,
        reason: RequestError,
    },
}

pub fn handle(msg: &ObjectPoseArray, config: &CompareConfig) -> Outcome {
    match compare_array(msg, config) {
        Ok(out) => Outcome::Publish(out),
        Err(reason) => Outcome::Failed {
            request_id: msg.header.request_id.to_string(),
            reason,
        },
    }
}
