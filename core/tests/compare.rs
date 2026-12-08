//! 第一刀：已知姿態與目標 → xyz 差距正確（pose_compare#2）。
//! 正負號（暫定）：d = 實際 − 目標；位置單位公尺，相機座標系。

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
