#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Position {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CompareConfig {
    pub target: Option<Position>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PoseComparison {
    pub dx: f64,
    pub dy: f64,
    pub dz: f64,
    pub distance: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CompareError {
    NoTarget,
}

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
