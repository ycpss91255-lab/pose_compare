//! Node `pose_compare`: subscribes `~/input/pose`
//! (vision_interfaces/msg/ObjectPoseArray), publishes `~/output/comparison`
//! (vision_interfaces/msg/PoseComparisonArray). Each request is compared
//! with the target pose from parameters (pose_compare_ros::convert). Topic names,
//! each port's QoS, the target and the scheduler settings are mandatory
//! parameters: their values come from config/pose_compare.param.yaml (or a
//! later layer), never from code.
//!
//! The node runs only under the scheduler (pipeline_scheduler v0.1.1,
//! integration crate pipeline_scheduler_step; no standalone mode): a ONCE
//! command compares the input of its request and reports DONE or FAILED;
//! in CONTINUOUS mode every input is compared and a failure is only logged.

use std::process::ExitCode;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use pipeline_scheduler_step::ros::{ContinuousStart, OutputPort, StepNode, StepRequest};
use pose_compare_ros::convert::{handle, Outcome, RequestError};
use pose_compare_ros::pose_compare_core::{CompareConfig, Position};
use pose_compare_ros::qos::PortQos;
use pose_compare_ros::rclrs::*;
use pose_compare_ros::step::{step_outcome, StepOutcome, INPUT_PORT, OUTPUT_PORT};
use pose_compare_ros::topics::Topic;
use ros_env::vision_interfaces::msg::{ObjectPoseArray, PoseComparisonArray};

const NODE_NAME: &str = "pose_compare";
const TARGET_ENABLED_PARAM: &str = "target.enabled";
const TARGET_X_PARAM: &str = "target.position.x";
const TARGET_Y_PARAM: &str = "target.position.y";
const TARGET_Z_PARAM: &str = "target.position.z";

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{NODE_NAME}: {e}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<(), Box<dyn std::error::Error>> {
    let context = Context::default_from_env()?;
    let mut executor = context.create_basic_executor();
    // `-p` beats both param files (repo < deployment < -p).
    let node = executor.create_node(
        NODE_NAME.arguments(pose_compare_ros::params::cli_param_args(std::env::args())),
    )?;
    // The core's `log` records go to this node's ROS logger (rosout).
    pose_compare_ros::logging::install(&node)?;
    // An old ready file goes now; a new one only once initialisation is done.
    let mut readiness = pose_compare_ros::ready::Readiness::begin(&node)?;

    // Every handle stays alive until spin returns: rclrs undeclares a
    // parameter when its handle is dropped.
    let input = pose_compare_ros::topics::input(&node, INPUT_PORT)?;
    let output = pose_compare_ros::topics::output(&node, OUTPUT_PORT)?;
    let input_qos = pose_compare_ros::qos::input(&node, INPUT_PORT)?;
    let output_qos = pose_compare_ros::qos::output(&node, OUTPUT_PORT)?;
    let target = Target::declare(&node)?;

    // Reads and checks scheduler.*; a missing or invalid one fails the start.
    let step = StepNode::new(&node)?;
    create_endpoints(
        &node,
        &step,
        Ports {
            input: (&input, &input_qos),
            output: (&output, &output_qos),
        },
        target.config(),
    )?;

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    pose_compare_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// The target pose parameters (`target.enabled`, `target.position.{x,y,z}`),
/// read once at start.
struct Target {
    enabled: MandatoryParameter<bool>,
    x: MandatoryParameter<f64>,
    y: MandatoryParameter<f64>,
    z: MandatoryParameter<f64>,
}

impl Target {
    fn declare(node: &Node) -> Result<Self, String> {
        Ok(Self {
            enabled: mandatory(node, TARGET_ENABLED_PARAM)?,
            x: mandatory(node, TARGET_X_PARAM)?,
            y: mandatory(node, TARGET_Y_PARAM)?,
            z: mandatory(node, TARGET_Z_PARAM)?,
        })
    }

    /// No target unless `target.enabled` is true.
    fn config(&self) -> CompareConfig {
        let target = self.enabled.get().then(|| Position {
            x: self.x.get(),
            y: self.y.get(),
            z: self.z.get(),
        });
        CompareConfig { target }
    }
}

/// Declares the mandatory parameter `name` (no default in code); the error
/// names the parameter.
fn mandatory<T: ParameterVariant>(
    node: &Node,
    name: &str,
) -> Result<MandatoryParameter<T>, String> {
    node.declare_parameter::<T>(name)
        .mandatory()
        .map_err(|e| format!("parameter '{name}': {e}"))
}

/// Topic and QoS of the input and the output port.
struct Ports<'a> {
    input: (&'a Topic, &'a PortQos),
    output: (&'a Topic, &'a PortQos),
}

/// Creates every port of the node through the scheduler integration crate,
/// in one place: the crate applies the scheduler's Wiring announcement
/// (layer 4, `scheduler.wiring.enabled`) on top of the layers 1–3 topics.
fn create_endpoints(
    node: &Node,
    step: &StepNode,
    ports: Ports<'_>,
    config: CompareConfig,
) -> Result<(), Box<dyn std::error::Error>> {
    let (output, output_qos) = ports.output;
    let (input, input_qos) = ports.input;
    let publisher = Arc::new(step.output::<PoseComparisonArray>(
        OUTPUT_PORT,
        output.as_str(),
        output_qos.profile(),
    )?);
    let logger = node.logger().clone();
    let continuous = Arc::new(AtomicBool::new(false));

    // Paired by header.request_id for ONCE; in CONTINUOUS mode every input
    // is compared as it arrives.
    {
        let publisher = Arc::clone(&publisher);
        let logger = logger.clone();
        let continuous = Arc::clone(&continuous);
        step.paired_input::<ObjectPoseArray, _, _>(
            INPUT_PORT,
            input.as_str(),
            input_qos.profile(),
            |msg: &ObjectPoseArray| msg.header.request_id.to_string(),
            move |msg: ObjectPoseArray| {
                if !continuous.load(Ordering::SeqCst) {
                    return;
                }
                // CONTINUOUS: a failure is only logged, never FAILED (contract 5.2).
                match handle(&msg, &config) {
                    Outcome::Publish(out) => publish(&publisher, out, &logger),
                    Outcome::Failed { request_id, reason } => {
                        log_failed(&logger, &request_id, reason)
                    }
                }
            },
        )?;
    }

    // ONCE: STARTED is sent by the crate; called once the input of the
    // request has arrived.
    step.on_command(move |req: StepRequest| {
        let Some(msg) = req.input::<ObjectPoseArray>(INPUT_PORT) else {
            req.failed(&format!("input/{INPUT_PORT}: no input for the request"));
            return;
        };
        let outcome = handle(&msg, &config);
        if let Outcome::Failed { request_id, reason } = &outcome {
            log_failed(&logger, request_id, *reason);
        }
        match step_outcome(outcome) {
            StepOutcome::Done(out) => match publisher.publish(out) {
                Ok(()) => req.done(),
                Err(e) => req.failed(&format!("output/{OUTPUT_PORT}: publish failed: {e}")),
            },
            StepOutcome::Failed(reason) => req.failed(&reason),
        }
    });

    let on_start = Arc::clone(&continuous);
    let on_stop = continuous;
    step.on_continuous(
        move |_run: ContinuousStart| on_start.store(true, Ordering::SeqCst),
        move |_request_id: &str| on_stop.store(false, Ordering::SeqCst),
    );
    Ok(())
}

/// Publishes on the output port; a failed publish is logged (throttled).
fn publish(publisher: &OutputPort<PoseComparisonArray>, out: PoseComparisonArray, logger: &Logger) {
    if let Err(e) = publisher.publish(out) {
        log_error!(
            logger.throttle(Duration::from_secs(1)),
            "output/{OUTPUT_PORT}: publish failed: {e}"
        );
    }
}

/// Logs a failed request (WARN, throttled), naming the port and the reason.
fn log_failed(logger: &Logger, request_id: &str, reason: RequestError) {
    log_warn!(
        logger.throttle(Duration::from_secs(1)),
        "input/{INPUT_PORT}: request {request_id} FAILED: {reason}"
    );
}
