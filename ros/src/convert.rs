use std::fmt;

use pose_compare_core::{compare, CompareConfig, CompareError, Position};
use ros_env::vision_interfaces::msg::{ObjectPoseArray, PoseComparison, PoseComparisonArray};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Skipped {
    pub index: usize,
    pub prompt_name: String,
    pub instance_id: u32,
}

pub fn describe(items: &[Skipped]) -> String {
    items
        .iter()
        .map(|s| {
            format!(
                "prompt_name={} instance_id={} (non-finite position)",
                s.prompt_name, s.instance_id
            )
        })
        .collect::<Vec<_>>()
        .join(", ")
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RequestError {
    NoTarget,
    NoItems,
    AllNonFinite(Vec<Skipped>),
}

impl fmt::Display for RequestError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NoTarget => f.write_str("no target pose set (target.enabled is false)"),
            Self::NoItems => f.write_str("the request has no pose to compare"),
            Self::AllNonFinite(skipped) => {
                write!(
                    f,
                    "all {} items failed: {}",
                    skipped.len(),
                    describe(skipped)
                )
            }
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
    compare_items(msg, config).map(|(out, _)| out)
}

fn compare_items(
    msg: &ObjectPoseArray,
    config: &CompareConfig,
) -> Result<(PoseComparisonArray, Vec<Skipped>), RequestError> {
    if config.target.is_none() {
        return Err(RequestError::NoTarget);
    }
    if msg.poses.is_empty() {
        return Err(RequestError::NoItems);
    }
    let mut comparisons = Vec::new();
    let mut skipped = Vec::new();
    for (index, p) in msg.poses.iter().enumerate() {
        let pos = &p.pose.position;
        if !(pos.x.is_finite() && pos.y.is_finite() && pos.z.is_finite()) {
            skipped.push(Skipped {
                index,
                prompt_name: p.prompt_name.to_string(),
                instance_id: p.instance_id,
            });
            continue;
        }
        let d = compare(
            &Position {
                x: pos.x,
                y: pos.y,
                z: pos.z,
            },
            config,
        )?;
        comparisons.push(PoseComparison {
            prompt_name: p.prompt_name.clone(),
            instance_id: p.instance_id,
            dx: d.dx,
            dy: d.dy,
            dz: d.dz,
            distance: d.distance,
        });
    }
    if comparisons.is_empty() {
        return Err(RequestError::AllNonFinite(skipped));
    }
    Ok((
        PoseComparisonArray {
            header: msg.header.clone(),
            comparisons,
        },
        skipped,
    ))
}

#[derive(Debug, Clone, PartialEq)]
pub enum Outcome {
    Publish {
        out: PoseComparisonArray,
        skipped: Vec<Skipped>,
    },
    Failed {
        request_id: String,
        reason: RequestError,
    },
}

pub fn handle(msg: &ObjectPoseArray, config: &CompareConfig) -> Outcome {
    match compare_items(msg, config) {
        Ok((out, skipped)) => Outcome::Publish { out, skipped },
        Err(reason) => Outcome::Failed {
            request_id: msg.header.request_id.to_string(),
            reason,
        },
    }
}
