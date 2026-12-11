use ros_env::vision_interfaces::msg::PoseComparisonArray;

use crate::convert::{describe, Outcome};

pub const INPUT_PORT: &str = "pose";
pub const OUTPUT_PORT: &str = "comparison";

#[derive(Debug, Clone, PartialEq)]
pub enum StepOutcome {
    Done(PoseComparisonArray),
    DoneWith(PoseComparisonArray, String),
    Failed(String),
}

pub fn step_outcome(outcome: Outcome) -> StepOutcome {
    match outcome {
        Outcome::Publish { out, skipped } if skipped.is_empty() => StepOutcome::Done(out),
        Outcome::Publish { out, skipped } => StepOutcome::DoneWith(
            out,
            format!("input/{INPUT_PORT}: skipped: {}", describe(&skipped)),
        ),
        Outcome::Failed { reason, .. } => {
            StepOutcome::Failed(format!("input/{INPUT_PORT}: {reason}"))
        }
    }
}
