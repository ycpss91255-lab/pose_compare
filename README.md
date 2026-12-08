# ros_node-rs

Rust ROS 2 node 的 repo 範本：純 Rust 核心 crate＋ROS 2 Humble 外層 crate（rclrs 0.8，Rust 1.85）。附一個範例 node `ros_node`，以及其他 repo 可以直接 `FROM` 的共用映像。

node 的外部行為（命名、參數、QoS、log、錯誤處理、就緒檢查、目錄結構）規定在 [doc/node-spec.md](doc/node-spec.md)，本文件只說明怎麼使用這個 repo。

## 目錄結構

```text
core/      純 Rust 核心（crate node_core），只用 log crate，不依賴 ROS
ros/       ROS 外層（crate＋ROS 套件 node_ros，ament_cargo）
           src/main.rs        範例 node ros_node
           src/bin/node_ready.rs  就緒檢查指令
           share/config/      要安裝的參數檔 symlink
config/    參數檔 config/<node>.param.yaml（子目錄是 base 的 component）
schema/    參數檔的 JSON Schema
launch/    launch 檔
script/    just 指令的實作、lint 工具
test/      bats 測試、shell 測試、fixture
doc/       doc/node-spec.md 等文件
```

`node_ros` 提供給 node 使用的模組：`topics`（topic 名稱參數）、`qos`（QoS 參數）、`params`（讓 `-p` 優先於參數檔）、`logging`（`log` 轉送到 ROS logging）、`ready`（就緒檔）、`shutdown`（SIGINT／SIGTERM 正常結束）。

## 開發

所有建置與測試都在 Docker 裡跑，host 只需要 Docker 和 just。

| 指令 | 內容 |
|---|---|
| `just build` | 建 devel 映像，在容器裡 `cargo build`（輸出在 `target/`） |
| `just test` | 建 devel-test 映像，跑 `test/bats/` 的 unit、repo、image 三組測試，含 `cargo test --workspace` |
| `just lint` | 在 devel 映像裡跑 `cargo fmt --check` 和 `cargo clippy`（警告視為錯誤） |
| `just docker run` | 進入 devel 容器的互動 shell |

本機映像名稱是 `<user>/ros_node-rs:devel`（`<user>` 是 `.env.generated` 的 `DOCKER_HUB_USER`）。devel 容器的使用者和 host 帳號相同，`.env.generated` 的 `WS_PATH` 掛載在容器的 `~/work`。

CI（`.github/workflows/main.yaml`）的 `gate` 跑 `just test`。

## 執行

在 devel 容器裡（`just docker run`）用 colcon 建置，建在 repo 外面的 workspace，不會在 repo 裡留下 `build/`、`install/`：

```sh
source /opt/ros/humble/setup.bash
mkdir -p ~/node_ws && cd ~/node_ws
colcon build --base-paths ~/work/<repo 在 WS_PATH 下的路徑> --packages-up-to node_ros
source install/setup.bash

ros2 launch node_ros ros_node.launch.xml
ros2 launch node_ros ros_node.launch.xml deploy_param_file:=/path/to/deploy.param.yaml
ros2 run node_ros ros_node --ros-args \
  --params-file install/node_ros/share/node_ros/config/ros_node.param.yaml \
  -p processing.prefix:=X
```

- 範例 node 訂閱 `~/input/data`、發布 `~/output/data`（std_msgs/String），輸出是 `processing.prefix` 加上輸入。
- 參數分層：repo 參數檔 < 部署參數檔（launch 參數 `deploy_param_file`）< `-p`。所有參數都必須有值，程式內沒有預設值，缺少或不合法時 node 以非 0 結束並寫出參數名稱。
- topic 名稱由 `topics.input.<port>`、`topics.output.<port>` 決定，QoS 由 `qos.<input|output>.<port>.{reliability,durability,history,depth}` 決定，預設值都在 `config/ros_node.param.yaml`。
- 就緒檢查：`node_ready <node 完整名稱>` 在 node 初始化完成後回傳 0（例：`ros2 run node_ros node_ready /ros_node`）。規則見 [doc/node-spec.md「就緒與健康檢查」](doc/node-spec.md#就緒與健康檢查)。

給 base 的 Docker healthcheck 用時（欄位依 base#1940，該 issue 尚未完成）：`node_ready` 執行時需要 ROS 的 shared library，所以要先 source ROS 環境：

```toml
[services.seggpt_rs.healthcheck]
test = ["CMD", "bash", "-c", "source /opt/ros/humble/setup.bash && <install>/lib/node_ros/node_ready /vision/seggpt_rs"]
interval = "5s"
timeout = "2s"
retries = 3
start_period = "30s"
```

`<install>` 換成容器裡 colcon install 目錄下的 `node_ros`。

## 從範本建立 node repo

1. 在 GitHub 上按 **Use this template** 建立新 repo，clone 下來後先跑 `just test`，確認全部通過。
2. 改 repo 名稱：`setup.toml` 的 `[[image.rules]] rule = "string:ros_node-rs"`，以及 `.github/workflows/main.yaml` 裡的 `image_name`、`archive_name_prefix`。`publish-rust-base` job 發布的是共用映像，node repo 不需要。
3. 把範例 node `ros_node` 改成你的 node 名稱 `<node>`（ROS 套件名稱維持 `node_ros`）：
   - `ros/Cargo.toml` 的 `[[bin]] name`，`ros/src/main.rs` 的 `NODE_NAME`。
   - `config/ros_node.param.yaml`、`schema/ros_node.schema.json`、`launch/ros_node.launch.xml` 改名為 `<node>.*`，並更新 launch 檔裡的 `exec`、`name` 和參數檔路徑。
   - `ros/share/config/` 底下每個參數檔要有一個同名的 symlink（cargo ament-build 只安裝這裡的檔案）：
     ```sh
     ln -s ../../../config/<node>.param.yaml ros/share/config/<node>.param.yaml
     ```
     舊的 `ros/share/config/ros_node.param.yaml` 要刪掉。
4. 把 `core/` 的範例處理（`Prefixer`）換成你的核心邏輯，參數和 port 照 [doc/node-spec.md](doc/node-spec.md) 加進參數檔與 schema。
5. `test/` 裡的測試是針對範例 node 和 repo 名稱寫的：照 TDD 先把測試改成新的名稱和行為，再改程式，最後 `just test`、`just lint` 都要通過。

## 共用映像

CI 在 main 上發布 `ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base`（linux/amd64＋linux/arm64）；打 tag 時發布 `ghcr.io/ycpss91255-lab/ros_node-rs:<tag>-rust-base`，沒有 `latest`。

內容：ROS 2 Humble（ros:humble-ros-base）、Rust 1.85（含 rustfmt、clippy）、rosidl_generator_rs、colcon-cargo、colcon-ros-cargo、cargo-ament-build。

- 沒有 user 層，以 root 執行；`ENTRYPOINT []`，不會自動載入 ROS 環境，要自己 `source /opt/ros/humble/setup.bash`：
  ```sh
  docker run --rm ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base \
    bash -c 'source /opt/ros/humble/setup.bash && cargo --version'
  ```
- 用 base 範本的 repo 把它設成 `BASE_IMAGE` 時，要避開 base#2590（apt mirror 被重複替換）：在 `setup.toml` 的 `[[build.args]]` 和 CI 的 `build_args` 都設 `APT_MIRROR_UBUNTU=archive.ubuntu.com`。
  ```toml
  [[build.args]]
  key = "APT_MIRROR_UBUNTU"
  value = "archive.ubuntu.com"
  ```
  ```yaml
  build_args: |
    BASE_IMAGE=ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base
    APT_MIRROR_UBUNTU=archive.ubuntu.com
  ```

## 介面套件

自訂訊息（例如 `vision_interfaces`）用固定 tag 的原始碼，和 node 放在同一個 colcon workspace 一起建置；映像裡的 rosidl_generator_rs 會產生 Rust 型別。

```sh
git clone --branch v0.1.0 --depth 1 https://github.com/ycpss91255-lab/vision_interfaces.git src/vision_interfaces
```

使用的套件在 `package.xml` 加上 `<depend>vision_interfaces</depend>`，Cargo 依賴 `ros-env = "0.3"`，程式裡：

```rust
use ros_env::vision_interfaces;
```

然後 `source /opt/ros/humble/setup.bash && colcon build`。

## QoS 注意事項

- repo 參數檔的預設是處理階段之間用的 reliable、volatile、keep_last、depth 10。
- 直接訂閱感測器資料的 port 要照規範用 `SensorDataQoS`（best_effort、volatile、keep_last、depth 5）：在參數檔設定該 port 的 `qos.input.<port>.*`。reliable 的 subscriber 收不到 best effort publisher 的資料。
- 兩端 QoS 不相容時 ROS 不會報錯，只是收不到訊息；可以用 `ros2 topic info -v <topic>` 查看兩端實際的 QoS。
