//! Pure-Rust core of pose_compare (no ROS, D9).

/// A point in the camera frame, in meters.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Position {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

/// Comparison settings. `target` is the target position in meters; `None` means no target is configured.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CompareConfig {
    pub target: Option<Position>,
}

/// xyz offset of the actual position from the target, in meters.
/// Sign (provisional, pose_compare#2): `d = actual − target`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PoseComparison {
    pub dx: f64,
    pub dy: f64,
    pub dz: f64,
    /// Euclidean distance between actual and target, in meters.
    pub distance: f64,
}

/// Why a comparison could not be made.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CompareError {
    /// No target position is configured (the outer node reports FAILED).
    NoTarget,
}

/// Compares `actual` with the configured target: `d = actual − target` (sign provisional), plus the Euclidean distance.
pub fn compare(actual: &Position, config: &CompareConfig) -> Result<PoseComparison, CompareError> {
    let target = config.target.ok_or(CompareError::NoTarget)?;
    let dx = actual.x - target.x;
    let dy = actual.y - target.y;
    let dz = actual.z - target.z;
    Ok(PoseComparison {
        dx,
        dy,
        dz,
        distance: (dx * dx + dy * dy + dz * dz).sqrt(),
    })
}
