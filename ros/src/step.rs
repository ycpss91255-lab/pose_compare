use ros_env::vision_interfaces::msg::PoseComparisonArray;

use crate::convert::Outcome;

pub const INPUT_PORT: &str = "pose";
pub const OUTPUT_PORT: &str = "comparison";

#[derive(Debug, Clone, PartialEq)]
pub enum StepOutcome {
    Done(PoseComparisonArray),
    Failed(String),
}

pub fn step_outcome(outcome: Outcome) -> StepOutcome {
    match outcome {
        Outcome::Publish(out) => StepOutcome::Done(out),
        Outcome::Failed { reason, .. } => {
            StepOutcome::Failed(format!("input/{INPUT_PORT}: {reason}"))
        }
    }
}
