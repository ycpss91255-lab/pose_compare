# Interim dev image until ros_node-rs#1 template lands: Rust toolchain + rustfmt/clippy for `just test` / `just lint`.
FROM rust:1-bookworm
RUN rustup component add rustfmt clippy
