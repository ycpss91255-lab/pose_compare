use pose_compare_core::{compare, CompareConfig, CompareError, PoseComparison, Position};

const EPS: f64 = 1e-9;

fn pos(x: f64, y: f64, z: f64) -> Position {
    Position { x, y, z }
}

fn with_target(target: Position) -> CompareConfig {
    CompareConfig {
        target: Some(target),
    }
}

fn assert_close(actual: f64, expected: f64, what: &str) {
    assert!(
        (actual - expected).abs() < EPS,
        "{what}: expected {expected}, got {actual}"
    );
}

fn assert_comparison(c: &PoseComparison, dx: f64, dy: f64, dz: f64, distance: f64) {
    assert_close(c.dx, dx, "dx");
    assert_close(c.dy, dy, "dy");
    assert_close(c.dz, dz, "dz");
    assert_close(c.distance, distance, "distance");
}

#[test]
fn offset_3_4_0_from_origin_gives_distance_5() {
    let c = compare(&pos(3.0, 4.0, 0.0), &with_target(pos(0.0, 0.0, 0.0))).unwrap();
    assert_comparison(&c, 3.0, 4.0, 0.0, 5.0);
}

#[test]
fn offset_1_0_1_from_origin_gives_distance_sqrt_2() {
    let c = compare(&pos(1.0, 0.0, 1.0), &with_target(pos(0.0, 0.0, 0.0))).unwrap();
    assert_comparison(&c, 1.0, 0.0, 1.0, 2.0_f64.sqrt());
}

fn assert_extreme_distance(x: f64, y: f64, z: f64, expected: f64) {
    let c = compare(&pos(x, y, z), &with_target(pos(0.0, 0.0, 0.0))).unwrap();
    let actual = c.distance;
    assert!(
        actual.is_finite() && (actual - expected).abs() <= 1e-12 * expected,
        "distance for ({x:e}, {y:e}, {z:e}): expected {expected:e}, got {actual:e}"
    );
}

#[test]
fn distance_for_large_positive_x() {
    assert_extreme_distance(1e200, 0.0, 0.0, 1e200);
}

#[test]
fn distance_for_large_negative_x() {
    assert_extreme_distance(-1e200, 0.0, 0.0, 1e200);
}

#[test]
fn distance_for_tiny_positive_x() {
    assert_extreme_distance(1e-200, 0.0, 0.0, 1e-200);
}

#[test]
fn distance_for_tiny_negative_x() {
    assert_extreme_distance(-1e-200, 0.0, 0.0, 1e-200);
}

#[test]
fn distance_for_three_large_axes() {
    assert_extreme_distance(1e200, -2e200, 3e200, 3.7416573867739413e200);
}

#[test]
fn distance_for_three_tiny_axes() {
    assert_extreme_distance(1e-200, -2e-200, 3e-200, 3.7416573867739413e-200);
}

#[test]
fn offset_from_non_origin_target() {
    let c = compare(&pos(2.0, 4.0, 5.0), &with_target(pos(1.0, 2.0, 3.0))).unwrap();
    assert_comparison(&c, 1.0, 2.0, 2.0, 3.0);
}

#[test]
fn actual_below_target_gives_negative_deltas() {
    let c = compare(&pos(0.0, 0.0, 0.0), &with_target(pos(1.0, 1.0, 1.0))).unwrap();
    assert_comparison(&c, -1.0, -1.0, -1.0, 3.0_f64.sqrt());
}

#[test]
fn actual_equal_to_target_gives_zero() {
    let c = compare(&pos(0.5, -0.25, 1.2), &with_target(pos(0.5, -0.25, 1.2))).unwrap();
    assert_comparison(&c, 0.0, 0.0, 0.0, 0.0);
}

#[test]
fn no_target_is_an_error() {
    let config = CompareConfig { target: None };
    let result = compare(&pos(1.0, 2.0, 3.0), &config);
    assert!(
        matches!(result, Err(CompareError::NoTarget)),
        "expected Err(NoTarget)"
    );
}
