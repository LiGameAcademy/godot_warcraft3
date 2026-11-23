# 游戏应用

先在仓库根运行 `python tools/workspace/sync_packages.py --app game`，再打开本目录的 `project.godot`。F5 校验资源后打开 Echo Isles 模式入口。选择东侧或西侧出生位，再点「单人对战 · 对 AI」。结算后可以原位重开，也可以交换出生位并重开。`-- --smoke-test` 使用默认双槽开局并在双方就绪后自动退出。

`app/` 是 GameDirector 与对局模块装配；`client/` 是玩家输入、选择、HUD、相机和调试；`scenes/` 与 `config/` 是产品资源。共享玩法在 `packages/gameplay/` 编辑，同步生成的 `addons/` 不手工修改。

双槽开局由 `GameMain.configure_echo_isles(opening, local_slot, opponent_ai)` 在场景入树前配置。席位 0/1 固定，`EchoIslesOpening` 只映射它们各自的地图出生标记，`GameSession.start_marker_owners` 记录本局实际映射。换位保留席位归属，PvE 的 AI 仍控制另一席位。

从仓库根目录复测。将 `GODOT` 设为 Godot 4.7.2 Mono 控制台程序，将 `EI_ASSET_CACHE` 设为已准备的 Echo Isles 缓存目录。

```powershell
python tools/workspace/sync_packages.py --app game --test integration/selftest_normal_startup.tscn
& $env:GODOT --headless --path apps/game res://tests/integration/selftest_normal_startup.tscn -- --asset-import-cache $env:EI_ASSET_CACHE --restart-swapped
```

用例通过正常 Boot 选择东侧开局，再经真实伤害入口触发结算，点击交换出生位重开。检查两局的席位归属、主城坐标、五名农民、初始账本和 AI 席位，并拒绝缺失或重叠的出生标记。

## 游戏资产启动
F5 与发布游戏都先校验新管线缓存；缺失、损坏或编译签名过期时停留在准备资源窗口，不自动回退到旧松散模型。开发时直接运行主场景，而不是绕过启动入口运行子场景。

窗口中可填写缓存目录，点击“检查此缓存”。编辑器还需填写随发布包生成的 `asset-import-runtime` 目录，以使用相同的编译签名和源解析运行时。原版目录、缓存目录和编辑器运行时目录保存在本机 `user://asset_import.cfg`；发布包始终使用其旁边的运行时。缓存有效后进入模式入口，输出 `ASSET_CACHE_READY` 和实际路径；下一次普通 F5 会复用记忆路径。

命令行 `--asset-import-cache`、`--asset-import-runtime` 优先于本机记忆。显式 `--warcraft-dir` 或 `--asset-import-manifest` 仍使用对应导入入口。后台编译在编辑器启动时将工程目录传给工作进程，发布游戏不需要玩家安装 Godot 编辑器。

验收：普通 F5 选择有效缓存后重启，确认自动进入；改为不存在的缓存目录，确认停留向导；导入期间取消并重试；进入后召唤水元素，确认使用模型而不是圆柱占位。过期缓存应重新导入，不能手改版本签名绕过校验。

`override.cfg` 的 `warcraft3/asset_root` 仍用于开发工具的松散资源位置，不替代游戏缓存校验。详见 [同步与验证](../../tools/workspace/README.md)。

## Echo Isles LAN 移动与经营开发入口

用相同代码和资产启动两个 Godot 4.7.2 Mono 调试进程。以下命令从游戏仓库根目录运行。`GODOT` 指向 Mono 可执行文件，`EI_ASSET_CACHE` 指向本机已准备的缓存。

```powershell
# 房主。等待终端输出 EI_LAN listening 后，再启动客机。
& $env:GODOT --path apps/game -- --asset-import-cache $env:EI_ASSET_CACHE --lan-dev-host
# 客机。同机使用回环地址，双机时替换为房主的 LAN 地址。
& $env:GODOT --path apps/game -- --asset-import-cache $env:EI_ASSET_CACHE --lan-dev-join 127.0.0.1
```

默认端口为 UDP 24681。若要换端口，两端传入同一个 `--lan-dev-port <端口>`。在俯视调试界面左键选中本方单位，再在下拉菜单选择指令。移动、建造和集结需要右键点地面，采金和伐木需要点对应的金色或绿色标记。训练和取消则在选中对应建筑或农民后右键确认。房主执行命令，客机显示本方单位、库存、人口和训练队列。

自动冒烟在两端追加 `--lan-dev-smoke`，并在引擎参数中使用 `--headless`。客机会依次检查越权、重复序号、旧局号和非法目标，再提交本方农民的合法移动。客机观测到权威到达位置后输出 `EI_LAN_SMOKE PASS` 并退出。房主日志记录命令结果和到达时的局号、版本与单位 ID。

经营回归在两端再追加 `--lan-economy-smoke`，可在房主的引擎参数中添加 `--time-scale 3` 缩短等待。客机从正常库存开始，通过网络执行扣费、取消、采集、建造和训练，成功后输出 `EI_LAN_ECONOMY PASS`。Echo Isles 使用对象表中的训练价格，第一名大法师也付费。

双机器人回归沿用经营回归的参数，并只在房主端追加 `--lan-bot-host`。房主会通过本地指令入口训练一名农民，客机同时通过 ENet 执行经营剧本。两端日志应分别出现 `EI_LAN_HOST_BOT PASS` 和 `EI_LAN_ECONOMY PASS`。房主账本只应发生自己的训练扣费和人口变化。

战斗可在下拉菜单选「攻击敌人」或「攻击移动」。右键点敌人或地面，滚轮缩放视图。调试入口用己方在场单位周围 1200 魔兽坐标单位作为视野范围，房主按该范围过滤敌方投影并复查指定攻击的目标。结算后房主可以发起交换出生位重开，客机点击「准备新一局」后在同一条连接加载新对局。

战斗双机器人回归在两端使用 `--lan-dev-smoke --lan-combat-smoke`。它在首局安排两名步兵接战并降低待攻击主城的初始生命，伤害与死亡仍由正常战斗规则推进。客机检查胜负、旧局指令拒绝、换位与库存重置，并验证新局攻移，成功输出 `EI_LAN_COMBAT PASS`。
