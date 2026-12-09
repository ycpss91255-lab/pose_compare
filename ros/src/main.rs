//! Node `pose_compare`: subscribes `~/input/pose`
//! (vision_interfaces/msg/ObjectPoseArray), publishes `~/output/comparison`
//! (vision_interfaces/msg/PoseComparisonArray). Each request is compared
//! with the target pose from parameters (pose_compare_ros::convert). Topic names,
//! each port's QoS and the target are mandatory parameters: their values
//! come from config/pose_compare.param.yaml (or a later layer), never from
//! code.

use std::process::ExitCode;
use std::time::Duration;

use pose_compare_ros::convert::{handle, Outcome};
use pose_compare_ros::pose_compare_core::{CompareConfig, Position};
use pose_compare_ros::qos::PortQos;
use pose_compare_ros::rclrs::*;
use pose_compare_ros::topics::Topic;
use ros_env::vision_interfaces::msg::{ObjectPoseArray, PoseComparisonArray};

const NODE_NAME: &str = "pose_compare";
const INPUT_PORT: &str = "pose";
const OUTPUT_PORT: &str = "comparison";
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

    let _endpoints = create_endpoints(
        &node,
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

/// Keeps the subscription alive (the publisher lives in its callback).
struct Endpoints {
    _subscription: Subscription<ObjectPoseArray>,
}

/// Creates every publisher and subscription of the node, in one place.
///
/// Hook: the scheduler integration kit's wiring announcement will set the
/// topics here (pipeline_scheduler module contract); not implemented yet.
fn create_endpoints(
    node: &Node,
    ports: Ports<'_>,
    config: CompareConfig,
) -> Result<Endpoints, RclrsError> {
    let (output, output_qos) = ports.output;
    let (input, input_qos) = ports.input;
    let publisher =
        node.create_publisher::<PoseComparisonArray>(output.as_str().qos(output_qos.profile()))?;
    let logger = node.logger().clone();
    let subscription = node.create_subscription(
        input.as_str().qos(input_qos.profile()),
        move |msg: ObjectPoseArray| match handle(&msg, &config) {
            Outcome::Publish(out) => {
                if let Err(e) = publisher.publish(out) {
                    // A failed message must not stop the node; repeats are throttled.
                    log_error!(
                        logger.throttle(Duration::from_secs(1)),
                        "output/comparison: publish failed: {e}"
                    );
                }
            }
            // Hook: the scheduler integration kit will report this as the
            // step status FAILED (StepStatus); for now it is only logged.
            Outcome::Failed { request_id, reason } => {
                log_warn!(
                    logger.throttle(Duration::from_secs(1)),
                    "input/{INPUT_PORT}: request {request_id} FAILED: {reason}"
                );
            }
        },
    )?;
    Ok(Endpoints {
        _subscription: subscription,
    })
}
