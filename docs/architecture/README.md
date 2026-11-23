# architecture/ — 架构总纲

> 分层、MapRoot 节点树、`scripts/` 目录全景、数据契约、悬崖重构历史。

## 文件

Echo Isles 首版见 [开发规范](EI_DEVELOPMENT_STANDARD.md) 和 [LAN 契约](LAN_MATCH.md)。

| 文件 | 内容 |
|------|------|
| [GAMEPLAY_MODULE_BOUNDARIES.md](GAMEPLAY_MODULE_BOUNDARIES.md) | 玩法系统划分、状态所有权、编队/AI 层级与跨模块接口 |
| [HUD_LAYOUT_REDESIGN.md](../design/game/HUD_LAYOUT_REDESIGN.md) | 当前 HUD 问题审查、响应式布局、英雄 UI、全局研究/生产、快捷键与控制组 |
| [GAMEPLAY_REFACTOR_PLAN.md](GAMEPLAY_REFACTOR_PLAN.md) | 当前实施策划：输入/命令/状态/行动职责、近期与双产品目录、文件映射和迁移验收 |
| [GAMEPLAY_TARGET_ARCHITECTURE.md](GAMEPLAY_TARGET_ARCHITECTURE.md) | Gameplay 架构审查、双产品目录与共享边界、运行时内容/Mod API 提案及分波次验收 |
| [STATE_OWNERS.md](STATE_OWNERS.md) | **D0** 状态所有者表（Content / MatchState / ViewState） |
| [DEPENDENCY_BOUNDS.md](DEPENDENCY_BOUNDS.md) | **D0** 依赖禁区与适配边界 |
| [PRODUCT_AUTOLOADS.md](PRODUCT_AUTOLOADS.md) | **D0** 双产品 Autoload / 启动差异 |
| [D2_COMMAND_VERTICAL.md](D2_COMMAND_VERTICAL.md) | **D2** 移动/攻击请求纵切 |
| [D4_DUAL_APPS.md](D4_DUAL_APPS.md) | **D4** 双应用与同步工具 |
| [D5_ENTITY_BEHAVIOR.md](D5_ENTITY_BEHAVIOR.md) | **D5** EntityId / BehaviorRegistry |
| [FEATURE_MODULE_REFACTOR.md](FEATURE_MODULE_REFACTOR.md) | 游戏按功能聚合的目录约定、生产模块迁移及后续批次 |
| [LAYERED_ARCHITECTURE.md](LAYERED_ARCHITECTURE.md) | 五层分层总纲（Data / Catalog / Logic / Presentation / Editor）+ 门禁 + 命名约定 |
| [MAP_ARCHITECTURE.md](MAP_ARCHITECTURE.md) | MapRoot 节点树 + 脚本职责全表 + 手动干预速查 + 重构优先级 |
| [MAP_DATA.md](MAP_DATA.md) | 地图数据契约（`Wc3Heightfield` / `Wc3TileVertex` JSON 键表 + 序列化示例） |
| [CLIFF_REFACTOR.md](../design/cliff/CLIFF_REFACTOR.md) | 悬崖分层重构历史（M0–M2 已完成于 tag `milestone/cliff-layered`） |
| [SCRIPTS_LAYOUT.md](SCRIPTS_LAYOUT.md) | `scripts/` 目录树 + 分层映射（catalog / data / logic / presentation / infra） |

## 阅读顺序

1. **Gameplay 升级**：TARGET → REFACTOR_PLAN → STATE_OWNERS / DEPENDENCY_BOUNDS
2. **[LAYERED_ARCHITECTURE.md](LAYERED_ARCHITECTURE.md)** — 地图五层总纲
3. **[SCRIPTS_LAYOUT.md](SCRIPTS_LAYOUT.md)** — `scripts/` 全景
4. **[MAP_ARCHITECTURE.md](MAP_ARCHITECTURE.md)** — 节点树 + 手动干预速查
5. **[MAP_DATA.md](MAP_DATA.md)** — 数据契约

架构门禁：`res://tests/architecture/selftest_dependency_bounds.tscn`

## 何时查这里

- 改任何代码前 → LAYERED §「分层门禁」
- 新增模块 → 照 SCRIPTS_LAYOUT 找目录（`scripts/map/{catalog,data,logic,presentation,infra}/`）
- 改场景树/构建顺序 → MAP_ARCHITECTURE §1.1 / §5
- 改 heightfield JSON 字段 → MAP_DATA
- 改自动加载 / Autoload → LAYERED §2（`AssetProvider` / `Wc3DefStore` / `EditorI18n`）

## 重构优先级（来自 MAP_ARCHITECTURE §7.3）

| 优先级 | 项 |
|--------|----|
| **P0** | 统一调试栅格（`MapLoader.set_view_grid_level` 为唯一入口） |
| **P0** | 文档与默认值对齐（`place_units=false`、编辑器 `auto_load_on_ready=false`） |
| **P1** | 统一 Layer 契约（Doodad/Unit 改为 `build(ctx)`） |
| **P1** | Pipeline 配置化（`_load_all` 步骤表） |
| **P1** | 泡沫参数单源（`Wc3WaterBuildOptions` 或挂 Context） |
| **P2** | 目录归位（`app/` `layers/` `domain/` `infra/` `view/`） |
| **P2** | 更细重建粒度（悬崖笔刷只重建 Cliffs+Water） |
| **P2** | Domain 输出结构化（TypedDict / 小 RefCounted） |
