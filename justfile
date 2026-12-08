# Interim runner until ros_node-rs#1 template lands: local dev image (docker/dev.Dockerfile), workspace bind-mounted.
image := "pose_compare-dev:interim"
docker_run := "docker run --rm -u " + `id -u` + ":" + `id -g` + " -v " + justfile_directory() + ":/ws -w /ws -e CARGO_HOME=/ws/.cargo-home -e CARGO_TARGET_DIR=/ws/target " + image

# Build the interim dev image (cached by Docker).
[private]
dev-image:
    docker build -q -t {{image}} -f {{justfile_directory()}}/docker/dev.Dockerfile {{justfile_directory()}}/docker

# Run all core unit tests inside Docker (no ROS needed), then check the CI workflow.
test *args: dev-image
    {{docker_run}} cargo test --workspace {{args}}
    docker run --rm -v {{justfile_directory()}}:/ws -w /ws alpine:3.20 sh tests/ci_gate_test.sh

# Format check + clippy inside Docker.
lint: dev-image
    {{docker_run}} sh -c "cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings"
