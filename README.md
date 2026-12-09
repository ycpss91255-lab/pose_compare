# pose_compare

Application: compare an object pose against a target pose (xyz first; rpy under evaluation)

Rust ROS 2 node（ROS 2 Humble、rclrs 0.8、Rust 1.85），由 ros_node-rs 範本建立。node 的外部行為（命名、參數、QoS、log、錯誤處理、就緒檢查）照 [doc/node-spec.md](doc/node-spec.md)。

## 用途

把偵測到的物體位姿（`ObjectPose`）和參數設定的目標位置比對，算出 xyz 各軸差距 `dx`、`dy`、`dz` 與直線距離 `distance`。

- 差距＝量測 − 目標，相機座標系，公尺；`distance` 是 (dx, dy, dz) 的歐氏長度。
- 一個目標套用到同一個請求裡的每個物體。
- 只比較位置；姿態角（rpy）不在這一版，評估見 #1。
- 沒有設定目標（`target.enabled` 為 `false`）時，請求回報 FAILED，不發布結果。

## 輸入輸出

| 方向 | topic | 型別 |
|---|---|---|
| 輸入 | `~/input/pose` | `vision_interfaces/msg/ObjectPoseArray` |
| 輸出 | `~/output/comparison` | `vision_interfaces/msg/PoseComparisonArray` |

介面固定用 vision_interfaces v0.1.0。一個請求一則訊息：

- 輸出的 `header`（`request_id`、`stamp`、`frame_id`）照抄輸入。
- 每個輸入的 pose 產生一個 `PoseComparison`，順序與輸入相同，`prompt_name`、`instance_id` 照抄，`dx`、`dy`、`dz`、`distance` 是 `pose.position` 與目標的差；`orientation`、`normal` 不使用。
- node 只在排程器指揮時處理（見「排程器」）；沒有指令時，收到輸入也不輸出。
- 請求失敗時不發布任何訊息，node 繼續執行，並以 WARN 記錄 `input/pose`、`request_id` 與原因（同一位置每秒最多一筆）：
  - 沒有目標 → FAILED（`NoTarget`），沒有 pose 時也一樣。
  - 有目標但請求裡沒有 pose → FAILED（`NoItems`）。

port 宣告在 `module.toml`（排程器的模組契約）：輸入 `pose`、輸出 `comparison`，與參數檔的 `topics.*`、`qos.*` 一致。

## 參數與預設值

預設值只寫在 `config/pose_compare.param.yaml`，並用 `schema/pose_compare.schema.json` 驗證；程式內沒有預設值。所有參數都必須有值，缺少或不合法時 node 以非 0 結束並寫出參數名稱。

| 參數 | 預設值 | 說明 |
|---|---|---|
| `topics.input.pose` | `~/input/pose` | 輸入 topic |
| `topics.output.comparison` | `~/output/comparison` | 輸出 topic |
| `qos.input.pose.*`、`qos.output.comparison.*` | `reliable`、`volatile`、`keep_last`、depth `10` | 各 port 的 QoS（`reliability`、`durability`、`history`、`depth`） |
| `target.enabled` | `false` | 是否有目標；`false` 時每個請求都 FAILED |
| `target.position.x` | `0.0` | 目標位置 x，公尺，相機座標系；只在 `target.enabled` 為 `true` 時使用 |
| `target.position.y` | `0.0` | 目標位置 y |
| `target.position.z` | `0.0` | 目標位置 z |
| `scheduler.step` | `pose_compare` | 這個 node 是哪一步（部署時設定） |
| `scheduler.node` | `/vision/pipeline_scheduler` | 排程器 node 全名，以 `/` 開頭、結尾不是 `/`（部署時設定） |
| `scheduler.wiring.enabled` | `true` | 是否接受排程器的接線公告（第 4 層） |
| `scheduler.input_buffer` | `8` | 配對輸入 port 最多保留幾個 request_id 的輸入 |

參數分層，後面蓋過前面：repo 參數檔 < 部署參數檔（launch 參數 `deploy_param_file`）< `-p`。

目標位置要寫成浮點數（`1.0`，不是 `1`），型別才會是 double。參數在 node 啟動時讀取。

## 從核心到 ROS

- `core/`：純 Rust 核心 crate `pose_compare_core`，不依賴 ROS，單元測試不需要 ROS。`compare(&Position, &CompareConfig) -> Result<PoseComparison, CompareError>`；沒有目標時回傳 `CompareError::NoTarget`。
- `ros/`：ROS 外層（crate 與 ROS 套件 `pose_compare_ros`，ament_cargo）。
  - `pose_compare_ros::convert::compare_array(&ObjectPoseArray, &CompareConfig) -> Result<PoseComparisonArray, RequestError>`：把一個請求逐一交給 `compare`，失敗原因是 `RequestError::NoTarget` 或 `RequestError::NoItems`。
  - `pose_compare_ros::convert::handle`：處理一個請求（ONCE 的指令與 CONTINUOUS 的每則輸入都經過它），回傳 `Outcome::Publish` 或 `Outcome::Failed`。
  - `pose_compare_ros::step::step_outcome`：把 `Outcome` 對應成 ONCE 的結束方式 `StepOutcome::Done`（發布後 DONE）或 `StepOutcome::Failed`（FAILED，原因含 `input/pose`）。
  - `src/main.rs`：node `pose_compare`，讀參數、經排程器整合套件建立 port、處理指令、記錄失敗。
  - `src/bin/node_ready.rs`：就緒檢查指令。
- `config/`、`schema/`、`launch/`：參數檔、schema、launch 檔。`module.toml`：port 宣告。

## 排程器

node 由 pipeline_scheduler 指揮（v0.1.1 的模組契約與整合套件 `pipeline_scheduler_step`），沒有獨立運作模式：沒有排程器的指令時不輸出。

- node 訂閱 `<scheduler.node>/step_command`（`StepCommand`）與 `<scheduler.node>/wiring`（`Wiring`），發布 `<scheduler.node>/step_status`（`StepStatus`）；只處理 `step` 等於 `scheduler.step` 的指令。
- `ONCE`：收到即回報 `STARTED`；`input/pose` 依 `header.request_id` 和指令配對，輸入到齊後比對、發布一則 `PoseComparisonArray`，回報 `DONE`。沒有目標或沒有 pose 時不發布，回報 `FAILED`，detail 寫出 `input/pose` 與原因。輸入在 `timeout_ms` 內沒到時由套件回報 `FAILED`。
- `CONTINUOUS`：回報 `STARTED` 後，每則輸入都比對並發布；失敗只記 WARN log，不回報 `FAILED`。`STOP` 後回報 `DONE`，之後的輸入不再處理。
- 接線公告（第 4 層）：`scheduler.wiring.enabled` 為 `true` 時，公告中 `step` 等於 `scheduler.step` 的項目會改掉 `pose`、`comparison` 的 topic；為 `false` 時忽略公告。
- 四個 `scheduler.*` 參數（`scheduler.step`、`scheduler.node`、`scheduler.wiring.enabled`、`scheduler.input_buffer`）都必須有值，缺少或不合法時 node 啟動失敗並寫出參數名稱。
- port 宣告在 `module.toml`（輸入 `pose`、輸出 `comparison`）；pose_compare 不讀任何請求參數，所以沒有 `[request_params]`。
- 訊息套件 `pipeline_scheduler_msgs` 固定用 v0.1.1，和 vision_interfaces 一樣在映像裡建置。

## 開發

所有建置與測試都在 Docker 裡跑，host 只需要 Docker 和 just。

| 指令 | 內容 |
|---|---|
| `just build` | 建 devel 映像，在容器裡 `cargo build` |
| `just test` | 建 devel-test 映像，跑 `test/bats/` 的測試，含 `cargo test --workspace`（核心單元測試不需要 ROS） |
| `just lint` | 在 devel 映像裡跑 `cargo fmt --check` 和 `cargo clippy`（警告視為錯誤） |
| `just docker run` | 進入 devel 容器的互動 shell |

本機映像名稱是 `<user>/pose_compare:devel`。映像裡已經裝好 vision_interfaces v0.1.0（Dockerfile 以 tag 取得並檢查 commit）。CI（`.github/workflows/main.yaml`）的 `gate` 跑 `just test`。

## 執行

在 devel 容器裡（`just docker run`）用 colcon 建置，建在 repo 外面的 workspace：

```sh
source /opt/ros/humble/setup.bash
mkdir -p ~/node_ws && cd ~/node_ws
colcon build --base-paths ~/work/<repo 在 WS_PATH 下的路徑> --packages-up-to pose_compare_ros
source install/setup.bash

ros2 launch pose_compare_ros pose_compare.launch.xml
ros2 launch pose_compare_ros pose_compare.launch.xml deploy_param_file:=<部署參數檔>
ros2 run pose_compare_ros pose_compare --ros-args \
  --params-file install/pose_compare_ros/share/pose_compare_ros/config/pose_compare.param.yaml \
  -p target.enabled:=true -p target.position.x:=0.5 -p target.position.y:=0.0 -p target.position.z:=1.0
```

就緒檢查：`node_ready <node 完整名稱>` 在 node 初始化完成後回傳 0（例：`ros2 run pose_compare_ros node_ready /pose_compare`），規則見 [doc/node-spec.md「就緒與健康檢查」](doc/node-spec.md#就緒與健康檢查)。
