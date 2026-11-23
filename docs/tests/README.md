# tests/ — 测试索引

## Echo Isles 首版自动入口

在仓库根运行 `tools/workspace/Test-Apps.ps1 -Godot $Godot -App game` 验证同步、导入与应用启动。用 `python tools/workspace/test_apps.py --godot <Godot控制台路径> --app game --case <用例>` 运行单项。每例核对退出码、实际完成断言和引擎日志。

## 本机日志路径

从课程项目内的配对游戏仓库启动时，以下路径都以课程项目的 `tmp/` 为起点。独立检出游戏仓库时，使用游戏仓库自己的 `tmp/`。每次运行创建单独的目录，入口会打印完整路径。

| 用途 | 日志目录 |
| --- | --- |
| Godot 测试 | `tmp/godot-tests/<用例或测试套件>/run-*/` |
| Windows 导出 | `tmp/windows-packaging/<候选 ID>/run-*/` |
| 双机器人联机 | `tmp/lan-bots/<跑次>/<host 或 guest>/run-*/` |

`Test-Apps.ps1`、`test_apps.py` 和 `Test-GodotKernelBridge.ps1` 自动使用测试目录。手工启动 Godot 测试、Windows 导出或联机进程时，从游戏仓库根用同一个启动器。第一个 `--` 后面是 Godot 参数，游戏自己的参数仍放在第二个 `--` 后面。预先准备导出目标的父目录，并传入 EXE 的绝对路径。

```powershell
python tools/workspace/sync_packages.py --app game --test unit/selftest_shop_service.tscn
python tools/workspace/run_godot.py run --kind test --name shop --godot $Godot -- --headless --path apps/game res://tests/unit/selftest_shop_service.tscn
python tools/workspace/run_godot.py run --kind package --name ei-candidate --godot $Godot -- --headless --path $Stage --export-debug 'Windows Desktop' $ExportExe

# 在两个终端运行，房主开始监听后启动客机
python tools/workspace/run_godot.py run --kind bots --name ei-candidate-movement --role host --godot $CandidateExe -- --headless -- --asset-import-cache $Cache --lan-dev-host --lan-dev-port 34761 --lan-dev-smoke
python tools/workspace/run_godot.py run --kind bots --name ei-candidate-movement --role guest --godot $CandidateExe -- --headless -- --asset-import-cache $Cache --lan-dev-join 127.0.0.1 --lan-dev-port 34761 --lan-dev-smoke
```

启动器记录 `godot.engine.log` 和 `godot.console.log`，并保留退出码。冻结候选的 ZIP、历史日志和验收报告继续使用各自原有路径。

| 用例路径 | 证据边界 |
| --- | --- |
| `integration/selftest_normal_startup.tscn` | 正常 Boot、缓存与会话就绪。 |
| `integration/selftest_opponent_campaign.tscn` | AI 正常经济、自产军队与自然结算。 |
| `unit/selftest_melee_victory.tscn`、`unit/selftest_match_session.tscn` | 清场与一次性结果。 |
| `integration/selftest_match_end_game.tscn` | 实际场景结算；重开参数见 [人族对战用例](../test-cases/MELEE_ACCEPTANCE.md)。 |

LAN 入口就绪后增加命令拒绝、状态乱序、断线和旧局隔离用例，实体双机另行取证。

> `tests/` 目录全景 + headless 跑法。

## 目录结构

```text
tests/
├── README.md                              (headless 跑法精简版)
├── unit/                                  单元测试
│   ├── selftest_unit_regen.gd
│   ├── selftest_terrain_logic.gd
│   ├── selftest_ground_mesh.gd
│   ├── selftest_map_data.gd
│   ├── selftest_map_document.gd
│   ├── selftest_cliff_trans_catalog.gd
│   ├── selftest_def_store_cliff.gd
│   ├── selftest_editor_commands.gd
│   ├── selftest_paint_ground_rebuild.gd
│   ├── selftest_ramp_data.gd
│   ├── selftest_ramp_logic.gd
│   └── selftest_ramp_present.gd
├── cliff/                                 直崖回归
│   ├── selftest_cliff_variants.gd
│   ├── selftest_cliff_level3.gd
│   └── selftest_cliff_ground_tex.gd
├── water/                                 水体
│   └── selftest_shoreline.gd
└── integration/                           集成测试
    ├── selftest_doodads.gd
    └── selftest_path_grid.gd
```

## 跑法

源自 [`tests/README.md`](../../tests/README.md)：

```bash
# 单个
godot --headless --path . -s res://tests/unit/selftest_terrain_logic.gd

# 全部（按模块归类）
godot --headless --path . -s res://tests/unit/selftest_ramp_logic.gd
godot --headless --path . -s res://tests/unit/selftest_ramp_present.gd
godot --headless --path . -s res://tests/unit/selftest_ramp_data.gd
godot --headless --path . -s res://tests/cliff/selftest_cliff_variants.gd
godot --headless --path . -s res://tests/cliff/selftest_cliff_level3.gd
godot --headless --path . -s res://tests/cliff/selftest_cliff_ground_tex.gd
godot --headless --path . -s res://tests/unit/selftest_def_store_cliff.gd
godot --headless --path . -s res://tests/unit/selftest_cliff_trans_catalog.gd
godot --headless --path . -s res://tests/water/selftest_shoreline.gd
godot --headless --path . -s res://tests/unit/selftest_building_catalog.gd
godot --headless --path . -s res://tests/unit/selftest_build_flow.gd
```

> 注：`.claude/settings.json` 已允许 `Bash(godot --headless --path . -s res://tests/unit/selftest_ramp_logic.gd)`。

## 测试覆盖一览

| 区域 | 覆盖 |
|------|------|
| Data | `selftest_map_data.gd`（heightfield JSON 往返） |
| Catalog | `selftest_cliff_trans_catalog.gd` / `selftest_def_store_cliff.gd` / `selftest_building_catalog.gd`（F2 建筑数据）/ `selftest_build_flow.gd`（F2 资源/退款/流程数据）|
| Logic - Terrain | `selftest_terrain_logic.gd` / `selftest_ground_mesh.gd` / `selftest_paint_ground_rebuild.gd` |
| Logic - Cliff | `selftest_cliff_variants.gd` / `selftest_cliff_level3.gd` / `selftest_cliff_ground_tex.gd` |
| Logic - Ramp | `selftest_ramp_data.gd` / `selftest_ramp_logic.gd` / `selftest_ramp_present.gd` |
| Logic - Water | `selftest_shoreline.gd` |
| Document | `selftest_map_document.gd` / `selftest_editor_commands.gd` |
| Integration | `selftest_doodads.gd` / `selftest_path_grid.gd` |

## 何时查这里

- 改 Logic / Catalog / Data → 跑对应 `unit/selftest_*`
- 改 Cliff → 跑 `cliff/selftest_cliff_*`
- 改 Water → 跑 `water/selftest_shoreline.gd`
- 改 Editor commands → 跑 `unit/selftest_editor_commands.gd`
- 改 Document → 跑 `unit/selftest_map_document.gd`
