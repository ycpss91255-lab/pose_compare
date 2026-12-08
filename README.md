# pose_compare
Application: compare an object pose against a target pose (xyz first; rpy under evaluation)

> 狀態：目前只有純 Rust 核心 crate `pose_compare_core`（`core/`）。ROS 外層節點、參數檔、`module.toml`、CI `gate` 等 ros_node-rs#1 範本出來後再接（見 #2）。

## 用途

比對偵測到的物體位置與設定的目標位置，算出 xyz 各軸差距與直線距離。rpy（姿態角）比較不在此版範圍，評估見 #1。

## 輸入輸出（核心）

核心不 import ROS；外層節點負責 ROS 訊息（`ObjectPose` → `Position`，`PoseComparison` → 訊息）的轉換。

```rust
pub fn compare(actual: &Position, config: &CompareConfig) -> Result<PoseComparison, CompareError>
```

| 型別 | 欄位 | 說明 |
|---|---|---|
| `Position`（輸入） | `x`, `y`, `z` | 物體位置，公尺，相機座標系 |
| `CompareConfig`（設定） | `target: Option<Position>` | 目標位置；`None` 表示沒有設定目標 |
| `PoseComparison`（輸出） | `dx`, `dy`, `dz` | 各軸差距，公尺 |
| | `distance` | 實際與目標的直線（歐氏）距離，公尺 |
| `CompareError`（錯誤） | `NoTarget` | 沒有設定目標位置 |

- **正負號（暫定）**：`d = 實際 − 目標`，即物體相對目標偏多少。尚待 #2 確認。
- **座標系（暫定）**：核心假設實際與目標在同一座標系，不做座標系檢查或轉換。
- **沒有目標 → FAILED**：沒有設定目標時，`compare` 回傳 `Err(CompareError::NoTarget)`；外層節點將其回報為 FAILED。

## 參數

等 ros_node-rs#1 的 `config/pose_compare.param.yaml`（含 schema）。預設值只會寫在該參數檔，此處不另列。目標位置（暫定 `target.position.{x,y,z}`，公尺）不設預設值，否則永遠不會回報 FAILED；可選參數的寫法待 ros_node-rs#2 的 schema 規則確認。

## 開發

所有指令在 Docker 內執行（暫用 `docker/dev.Dockerfile`，範本出來後改用範本的映像）：

```sh
just test   # 核心單元測試，不需要 ROS
just lint   # cargo fmt --check + clippy -D warnings
```
