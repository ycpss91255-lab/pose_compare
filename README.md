# pose_compare

Application: compare an object pose against a target pose (xyz first; rpy under evaluation)

Rust ROS 2 node（ROS 2 Humble、rclrs 0.8、Rust 1.85），由 ros_node-rs 範本建立。node 的外部行為（命名、參數、QoS、log、錯誤處理、就緒檢查）照 [doc/node-spec.md](doc/node-spec.md)。

## 用途

把偵測到的物體位姿（`ObjectPose`）和參數設定的目標位置比對，算出 xyz 各軸差距 `dx`、`dy`、`dz` 與直線距離 `distance`。

- 差距＝量測 − 目標（正負號暫定，見 #2），相機座標系，公尺；`distance` 是 (dx, dy, dz) 的歐氏長度。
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
  - 每個 pose 的 `pose.position` 都有 NaN 或 inf → FAILED（`AllNonFinite`），原因是 `all <n> items failed: <清單>`。
- `pose.position` 的 x、y、z 有 NaN 或 inf 的 pose 會被跳過，不輸出它的比對結果，其餘 pose 照常比對、順序不變。被跳過的 pose 列成 `prompt_name=<p> instance_id=<i> (non-finite position)`，以 `, ` 分隔，依輸入順序。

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

- rcl 本身不給這個順序：有兩個 `--params-file` 時，後一個檔案的值會蓋過命令列的 `-p`。所以 node 把命令列 `--ros-args` 區段裡的 `-p` 規則原樣再交給 node 一次（node 專屬參數，排在所有全域參數之上，參數檔也包括在內），值的型別照 rcl 的一般解析。
- 帶 node 名稱前綴的 `-p <node>:<name>:=<value>` 對 node 沒有效果：rclrs 0.8 只套用 `/**` 或 node 完整名稱下的 `-p` 規則，而 rcl 不接受前綴裡有 `/`。
- topic 名稱參數的值原樣交給 rcl（`~` 由 rcl 展開）。remap `-r ~/input/pose:=...` 只在 `topics.input.pose` 還是預設值時才對得上；用 `-p` 改 topic 名稱時，`-p` 優先於 `-r`。

目標位置要寫成浮點數（`1.0`，不是 `1`），型別才會是 double。參數在 node 啟動時讀取。

## 從核心到 ROS

- `core/`：純 Rust 核心 crate `pose_compare_core`，不依賴 ROS，單元測試不需要 ROS。`compare(&Position, &CompareConfig) -> Result<PoseComparison, CompareError>`；沒有目標時回傳 `CompareError::NoTarget`。
- `ros/`：ROS 外層（crate 與 ROS 套件 `pose_compare_ros`，ament_cargo）。
  - `pose_compare_ros::convert::compare_array(&ObjectPoseArray, &CompareConfig) -> Result<PoseComparisonArray, RequestError>`：把一個請求逐一交給 `compare`，跳過 `pose.position` 有非有限值的 pose；失敗原因是 `RequestError::NoTarget`、`RequestError::NoItems` 或 `RequestError::AllNonFinite`（列出被跳過的 `Skipped { index, prompt_name, instance_id }`）。
  - `pose_compare_ros::convert::handle`：處理一個請求（ONCE 的指令與 CONTINUOUS 的每則輸入都經過它），回傳 `Outcome::Publish { out, skipped }` 或 `Outcome::Failed`。
  - `pose_compare_ros::step::step_outcome`：把 `Outcome` 對應成 ONCE 的結束方式 `StepOutcome::Done`（發布後 DONE）、`StepOutcome::DoneWith`（有 pose 被跳過：發布後 DONE，detail 為 `input/pose: skipped: <清單>`）或 `StepOutcome::Failed`（FAILED，原因含 `input/pose`）。
  - `src/main.rs`：node `pose_compare`，讀參數、經排程器整合套件建立 port、處理指令、記錄失敗。
  - `src/bin/node_ready.rs`：就緒檢查指令。
- `config/`、`schema/`、`launch/`：參數檔、schema、launch 檔。`module.toml`：port 宣告。

## 排程器

node 由 pipeline_scheduler 指揮（v0.2.0-rc2 的模組契約與整合套件 `pipeline_scheduler_step`），沒有獨立運作模式：沒有排程器的指令時不輸出。

- node 訂閱 `<scheduler.node>/step_command`（`StepCommand`）與 `<scheduler.node>/wiring`（`Wiring`），發布 `<scheduler.node>/step_status`（`StepStatus`）；只處理 `step` 等於 `scheduler.step` 的指令。
- `ONCE`：收到即回報 `STARTED`；`input/pose` 依 `header.request_id` 和指令配對，輸入到齊後比對、發布一則 `PoseComparisonArray`，回報 `DONE`；有 pose 被跳過時以 `done_with` 回報 `DONE`，detail 為 `input/pose: skipped: <清單>`。沒有目標、沒有 pose 或全部 pose 都被跳過時不發布，回報 `FAILED`，detail 寫出 `input/pose` 與原因（全部被跳過時為 `input/pose: all <n> items failed: <清單>`）。輸入在 `timeout_ms` 內沒到時由套件回報 `FAILED`。
- `CONTINUOUS`：回報 `STARTED` 後，每則輸入都比對並發布；有 pose 被跳過時發布其餘結果並記 WARN `input/pose: request <id>: skipped: <清單>`；失敗只記 WARN log，不回報 `FAILED`。`STOP` 後回報 `DONE`，之後的輸入不再處理。
- 接線公告（第 4 層）：`scheduler.wiring.enabled` 為 `true` 時，公告中 `step` 等於 `scheduler.step` 的項目會改掉 `pose`、`comparison` 的 topic；為 `false` 時忽略公告。
- 四個 `scheduler.*` 參數（`scheduler.step`、`scheduler.node`、`scheduler.wiring.enabled`、`scheduler.input_buffer`）都必須有值，缺少或不合法時 node 啟動失敗並寫出參數名稱。
- port 宣告在 `module.toml`（輸入 `pose`、輸出 `comparison`）；pose_compare 不讀任何請求參數，所以沒有 `[request_params]`。
- 訊息套件 `pipeline_scheduler_msgs` 固定用 v0.2.0-rc2，和 vision_interfaces 一樣在映像裡建置。

## 執行期行為

- 就緒檔：node 啟動時先刪掉自己的舊就緒檔（容器重啟留下的檔案不算就緒），參數、port 與核心都初始化完成後才寫入，正常結束時刪除。
  - 目錄是環境變數 `ROS_NODE_READY_DIR`，沒設定或為空時是 `/tmp/ros_node_ready`；這是執行期慣例，不是 ROS 參數。
  - 檔名是 node 完整名稱去掉開頭的 `/`，其餘 `/` 換成 `.`（`/t/pose_compare` → `t.pose_compare`）。
  - 內容是 `<pid> <starttime>`，starttime 是 `/proc/<pid>/stat` 的第 22 欄，所以 PID 被別的程序重用時不會被當成就緒。檔案先寫在旁邊再改名，不會讀到寫了一半的內容。
  - `node_ready <node 完整名稱>`：就緒回傳 0，未就緒回傳 1，用法錯誤（`-h`、`--help`、沒有或多個參數、空名稱）回傳 2。只讀本機檔案，不查詢 ROS graph，適合當 Docker healthcheck。
- 訊號處理器安裝後，每次收到 SIGINT 或 SIGTERM 都會將停止工作排入 executor。即使訊號早於 spin 抵達，node 也會在 spin 開始後正常結束並刪除就緒檔。
- log：核心只用 `log` crate 記錄，node 把紀錄轉給自己的 ROS logger（送到 rosout）。
  - 等級對應：trace、debug → DEBUG，info → INFO，warn → WARN，error → ERROR；印出哪些由 ROS logger 的等級（`--log-level`）決定。
  - 同一個 `file:line` 每秒最多轉送一筆，不分等級，其餘丟棄。
  - 所有紀錄從同一個轉送位置送出，所以 ROS log 顯示的檔案、行號、函式是轉送模組，不是原本呼叫 `log::warn!` 的位置。

## 開發

所有建置與測試都在 Docker 裡跑，host 只需要 Docker 和 just。

| 指令 | 內容 |
|---|---|
| `just build` | 建 devel 映像，在容器裡 `cargo build` |
| `just test` | 建 devel-test 映像，跑 `test/bats/` 的測試，含 `cargo test --workspace`（核心單元測試不需要 ROS） |
| `just lint` | 在 devel 映像裡跑 `cargo fmt --check` 和 `cargo clippy`（警告視為錯誤） |
| `just docker run` | 進入 devel 容器的互動 shell |

本機映像名稱是 `<user>/<目錄名>:devel`：`<user>` 是 `.env.generated` 的 `DOCKER_HUB_USER`，`<目錄名>` 是 repo 根目錄的目錄名（`setup.toml` 第一條 `[[image.rules]]` 是 `@basename`），主 checkout 就是 `<user>/pose_compare:devel`。映像裡已經裝好 vision_interfaces v0.1.0（Dockerfile 以 tag 取得並檢查 commit）。CI（`.github/workflows/main.yaml`）的 `gate` 跑 `just test`。

git worktree 的目錄名是 `<repo>-<suffix>`，映像與 compose project 跟著變成 `<user>/<repo>-<suffix>`，和主 checkout 及其他 worktree 分開，平行跑測試不會互相覆蓋，不需要另外放 `setup.local.toml`。

不要對本 repo 使用 base 的 `prune.sh --worktree-orphans` 清除遺留映像：它把名稱含 `-` 的映像都當成 worktree 映像，並只在 `<workspace>/worktree/<name>/` 找對應的 worktree（`<workspace>` 預設是 `.env.generated` 的 `WS_PATH`）；worktree 不在 `<workspace>/worktree/` 底下時，還在用的 worktree 映像也會被列為遺留。移除 worktree 後，改為手動清除它遺留的映像：先列出，確認哪些屬於已移除的 worktree，再逐一刪除：

```sh
docker images '<user>/pose_compare-*'
docker rmi <user>/pose_compare-<suffix>:<tag>
```

CI 與發布的映像名稱由 `.github/workflows/main.yaml` 的 `image_name`、`archive_name_prefix` 決定，不受目錄名影響。

`just test` 的各段：

1. 建 devel-test 映像（ROS 2 Humble、Rust、bats）。
2. 在該映像跑 `test/bats/unit/`：repo 唯讀掛載，spec 把 workspace 複製到容器內的暫存目錄建置；cargo 離線執行（映像已先抓好 crate），`CARGO_TARGET_DIR` 指向容器內的 `/tmp/target`。
3. 在 test-tools 映像跑 `test/bats/repo/`（justfile、CI workflow、`test/sh/` 的檢查）。
4. 在 test-tools 映像跑 `test/bats/image/`：掛載目前 docker context 的 socket，建 Dockerfile 的 stage 再檢查；映像只在本機標記為 `pose_compare-spec:*`（可用 `RS_SPEC_REPO` 改），不推送。其中一個 spec 需要網路（crates.io）。

`just test` 的測試容器（compose 的 `test` 服務）使用 private IPC：`setup.toml` 的 `["stage:devel-test"]` 設 `"network.ipc" = "private"`。測試裡的 ROS 節點用 Fast DDS 共享記憶體傳輸，在 host IPC 下會把 `fastrtps_*` 檔寫進主機 `/dev/shm`，節點異常結束就留下並累積，也會經共享記憶體和主機或其他容器的 DDS 參與者互通。private IPC 讓這些檔案留在容器自己的 `/dev/shm`，容器移除時一起清掉，容器內節點之間仍走共享記憶體。`/dev/shm` 大小是 Docker 預設 64 MB，可用 `[resources] shm_size` 調整（只對非 host IPC 的服務生效）。devel 服務（`just docker run`）維持 `[network]` 的 `ipc = "host"`，執行期預設不變。`compose.yaml` 由 `setup.toml` 產生，升級到這個版本後要重新跑一次 `just docker setup apply`，測試容器才會改用 private IPC。

`just test` 的額外參數交給 bats（例：`just test --filter gate`）；`just build` 的額外參數交給 `cargo build`（例：`just build --release`），輸出在 `target/`。

程式碼與設定檔不寫註解，說明寫在 commit 訊息與本 README；`test/sh/no_comments_test.sh` 檢查 `.base/` 以外的檔案。例外：shebang、`# syntax=`、SPDX 行、工具指令（`# shellcheck ...`、`# hadolint ignore=...`），以及用 SHA 固定的 action 後面的版本標記（`# v4`）。

檢查工具：

- `script/lint/param_no_default.sh <dir>...`：程式碼裡不能寫參數預設值。掃描各目錄下的 `*.rs`，找 rclrs 0.8 `ParameterBuilder` 寫入預設值的呼叫（`.default(`、`.default_from_iter(`、`.default_string_array(`），比對前先把註解與字串、字元字面值塗掉。違規時每行印出 `<file>:<line>: <reason>` 並回傳 1；乾淨回傳 0；路徑不存在、沒有參數或 find／awk 出錯回傳 2。限制：純文字比對，任何 `.default(` 方法呼叫都算；`.` 和方法名要在同一行；以位元組處理，非 ASCII 字元字面值會被當成 lifetime；只認方法呼叫語法（`ParameterBuilder::default(b, v)` 抓不到）；`.discriminate(...)` 的 closure 不檢查。
- `script/lint/param_schema.sh <param.yaml> <schema.json>` 或 `script/lint/param_schema.sh --repo <dir>`：用 JSON Schema（Autoware 格式，draft-07）驗證參數檔；`--repo` 檢查 `<dir>/config/<node>.param.yaml` 對 `<dir>/schema/<node>.schema.json`，缺 schema 算失敗。合法回傳 0；違規回傳 1，每筆印出 `<file>: <field path>: <reason>`；用法錯誤、檔案不存在、YAML／JSON 無法解析或 schema 不合法回傳 2。需要 python3、PyYAML 與 jsonschema（devel-test 映像已安裝）。數值欄位預設接受 `.nan`、`.inf`、`-.inf`；不允許非有限值的欄位要標註 `"format": "finite"`（例：`"max_range": { "type": "number", "format": "finite" }`），參數檔該欄位為 NaN 或 inf 時驗證失敗並寫出欄位名稱。沒有標註的欄位不受影響，可以用 `.inf` 表示「沒有上限」；其他 `format` 值不檢查。

維護時要同步的地方：

- `config/` 最上層的每個 `*.param.yaml` 在 `ros/share/config/` 都要有一個指向它的 symlink，安裝時才會複製到 `share/pose_compare_ros/config/`；少了會讓 `07_param_layers_qos.bats` 失敗。`config/` 還放 base 的元件目錄，所以不整個安裝。
- `module.toml` 的 port 要和參數檔的 `topics.<dir>.<port>`、`qos.<dir>.<port>` 一致。
- Rust 版本 1.85 是 rclrs 0.8 的最低版本，devel 映像固定同一版。
- ROS 2 Humble 使用 `BASE_IMAGE=ros:humble-ros-base` 與 `RUNTIME_IMAGE=ros:humble-ros-core`。更換 ROS 版本時，請同步更新 `setup.toml` 和 `.github/workflows/main.yaml` 的兩個值，因為 CI 的 build-worker 不讀 `setup.toml`。
- `just docker build runtime` 使用 builder 的 release 安裝結果，沿用 `/opt/ros/humble` 下的 vision_interfaces 與 pipeline_scheduler_msgs。進入容器時會自動載入 `/opt/app/install/setup.bash`。
- `just test --filter runtime-test` 與 CI 會建置 `runtime-test` stage，在 runtime 上檢查 ros-env 各套件的 C typesupport 函式庫，對每個 ELF 執行檔跑 `ldd` 檢查相依函式庫與符號版本，並分別用 `ros2 run`、`ros2 launch` 啟動節點並等待就緒。任一檢查失敗就會中止建置。
- `setup.toml` 的 `@basename` 要排在 `[[image.rules]]` 第一條：在 `<name>_ws` 目錄下，`prefix:docker_`、`suffix:_ws` 會把每個 repo 都解析成 `<name>`。

CI（`.github/workflows/main.yaml`）：

- `gate` 是唯一的必要檢查，是一般 job（不是 reusable call，也沒有 matrix），名稱才會剛好是 `gate`；用 `if: always()`，build 失敗或取消時 gate 也失敗，不會被跳過（跳過的必要檢查算通過）。
- build 支援 amd64 與 arm64，各自在原生的 GitHub-hosted runner 上建置；build 不推送映像。
- merge queue 的 payload 沒有 head repository，所以 `merge_group_same_repo` 傳 `'true'`，merge queue 上也會建置：只有維護者能把 PR 放進 merge queue。
- release job 需要 `contents: write` 才能建立 GitHub Release，這個權限只給該 job。
- `base-version-monitor.yaml` 每週檢查 base 是否有比 `.base/.version` 新的穩定版，有就在本 repo 開追蹤 issue。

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

launch 檔不設定 namespace：node 跑在呼叫端 push 的 namespace（例如 `push-ros-namespace`），不會放到全域 namespace。

就緒檢查：`node_ready <node 完整名稱>` 在 node 初始化完成後回傳 0（例：`ros2 run pose_compare_ros node_ready /pose_compare`），規則見 [doc/node-spec.md「就緒與健康檢查」](doc/node-spec.md#就緒與健康檢查)。

## E2E

在 repo 根目錄執行：

```sh
just e2e
```

指令在 Docker 的 test 容器（bridge 網路、private IPC）中用 colcon 建置 `pose_compare_ros`，以 `example/pose_compare.param.yaml` 啟動節點，再送出 `ONCE` 指令與 `example/input.json` 的兩組合成姿態。收到比較結果和最終狀態後，逐欄比對 `example/expected.json`。

首次執行可能需要下載及建置映像，因此映像建置時限為 30 分鐘。整體時限預設為 35 分鐘，包含建置映像的時間。可用 `E2E_TIMEOUT_SECONDS` 指定整體時限（正整數秒），例如 `E2E_TIMEOUT_SECONDS=2400 just e2e`。失敗、逾時或中斷時會印出原因和 `E2E FAIL`，並以非零狀態結束。

預期輸出（欄位：實際值／預期值／絕對容差）：

```text
建置映像…
啟動 test 容器…
建置 pose_compare_ros…
啟動 node…
送出 ONCE 與合成姿態，等待比較結果與 StepStatus…
比對預期輸出…
header.request_id：e2e-001／e2e-001／0
header.frame_id：cam／cam／0
comparisons.length：2／2／0
comparisons[0].prompt_name：cup／cup／0
comparisons[0].instance_id：3／3／0
comparisons[0].dx：1.0／1.0／1e-09
comparisons[0].dy：1.0／1.0／1e-09
comparisons[0].dz：0.0／0.0／1e-09
comparisons[0].distance：1.4142135623730951／1.4142135623730951／1e-09
comparisons[1].prompt_name：box／box／0
comparisons[1].instance_id：8／8／0
comparisons[1].dx：-1.0／-1.0／1e-09
comparisons[1].dy：2.0／2.0／1e-09
comparisons[1].dz：2.0／2.0／1e-09
comparisons[1].distance：3.0／3.0／1e-09
step_status.state：DONE／DONE／0
step_status.request_id：e2e-001／e2e-001／0
E2E PASS
```
