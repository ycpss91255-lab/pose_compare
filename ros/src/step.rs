//! How one ONCE request of the scheduler ends (pipeline_scheduler v0.1.1,
//! contract 5.1 / 5.2), from the result of [`crate::convert::handle`].
//! Pure, so it is tested without a ROS graph.
//!
//! - [`Outcome::Publish`] -> [`StepOutcome::Done`]: publish the message on
//!   `~/output/comparison`, then report DONE (no partial failure, so no
//!   `done_with`).
//! - [`Outcome::Failed`] -> [`StepOutcome::Failed`]: publish nothing, report
//!   FAILED with a reason that names the port `input/pose` and the cause.

use ros_env::vision_interfaces::msg::PoseComparisonArray;

use crate::convert::Outcome;

/// The input port (`~/input/pose`, paired by request_id).
pub const INPUT_PORT: &str = "pose";
/// The output port (`~/output/comparison`).
pub const OUTPUT_PORT: &str = "comparison";

/// How the node ends one ONCE request.
#[derive(Debug, Clone, PartialEq)]
pub enum StepOutcome {
    /// Publish this message, then report DONE.
    Done(PoseComparisonArray),
    /// Publish nothing; report FAILED with this reason (never empty).
    Failed(String),
}

/// Maps the request's [`Outcome`] to the step's end.
pub fn step_outcome(outcome: Outcome) -> StepOutcome {
    match outcome {
        Outcome::Publish(out) => StepOutcome::Done(out),
        Outcome::Failed { reason, .. } => {
            StepOutcome::Failed(format!("input/{INPUT_PORT}: {reason}"))
        }
    }
}
