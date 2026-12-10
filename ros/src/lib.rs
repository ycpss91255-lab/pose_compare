//! ROS 2 layer of pose_compare around `pose_compare_core`, built on rclrs.
//! Needs a sourced ROS environment (ROS_DISTRO, AMENT_PREFIX_PATH) with
//! vision_interfaces v0.1.0 to build.

pub use pose_compare_core;
pub use rclrs;

pub mod convert;
pub mod logging;
pub mod params;
pub mod qos;
pub mod ready;
pub mod shutdown;
pub mod step;
pub mod topics;
