# 余烬守望 · Aegis of Ember

《余烬守望》是一款 Windows x64 离线单机城防游戏。用弩机拦截敌群，搭配火、冰、雷三系法术守住城墙。每 10 关迎战一位首领，第 31 关起进入无尽关卡。

**[v1.9.2 发布说明](https://github.com/bei-li16/DefenderGame/releases/tag/v1.9.2)** · [性能实测与复测方法](docs/combat-performance-validation.md) · [中文设计文档](docs/DefenderGame-design-architecture.pdf)

## 下载 v1.9.2

| 文件 | 用途 |
|---|---|
| **[Windows x64 完整游戏包（ZIP）](https://github.com/bei-li16/DefenderGame/releases/download/v1.9.2/Aegis-of-Ember-1.9.2-Windows-x64.zip)** | 推荐下载。包含游戏、操作说明和许可文件。 |
| [独立程序 DefenderGame.exe](https://github.com/bei-li16/DefenderGame/releases/download/v1.9.2/DefenderGame.exe) | 游戏资源已内嵌，无需安装 Godot 或另行下载 PCK。ZIP 已包含此程序。 |
| [工程设计与软件架构（v1.9.2 中文 PDF）](https://github.com/bei-li16/DefenderGame/releases/download/v1.9.2/DefenderGame-design-architecture.pdf) | 介绍四弓、三系法术、首领与成长公式，说明首领预警、资源预载与密集战斗优化。 |
| [SHA256SUMS.txt](https://github.com/bei-li16/DefenderGame/releases/download/v1.9.2/SHA256SUMS.txt) | 包含本版 EXE、ZIP 和 PDF 的 SHA-256 校验值。 |

**首次运行**　建议先校验下载文件。将 ZIP 解压到有写入权限的新文件夹，运行 `DefenderGame.exe`。如果只下载了 EXE，也请将它放在可写目录中。

**从旧版升级**　先关闭游戏并备份旧目录的 `savedata/`。在首次启动新版前，将整个 `savedata/` 文件夹复制到新版 EXE 旁。请勿复制旧版 `DefenderGame.pck`。本版沿用存档格式 6，可继续原有进度。

## v1.9.2 首领战术与密集战斗优化

- **主菜单战术**　根据首领和无尽关阵型显示应对建议。未建造魔法塔和熔岩壕沟时，霜痕巨人的冰霜新星不会直接伤墙。
- **战斗反馈**　首领横幅区分冰冻暂停、蓄力打断与余雷取消。首领退场时若城防仍被冰封，可在装备栏查看剩余时间。
- **战场预载**　提前准备战斗场景，分帧加载贴图。切换存档后清退不再需要的资源，快速切回时复用正在加载的贴图。
- **密集战斗**　弩箭按目标圆心索引筛选碰撞，小怪共用地面阴影层，减少重复计算动画姿态与伤害数字布局的开销。

本版保持配置 15、存档格式 6、30 Hz 战斗逻辑和默认 60 FPS 上限。武器射速、伤害、技能效果和关卡数值不变。

在 GTX 1060、1080p 高画质下进行六轮对照，百怪场景帧间隔 P99 从 27.06 降至 21.88 毫秒，平均每帧绘制调用从 494 降至 388 次。普通战斗仍有偶发长帧，工作集中位数从 270.02 增至 277.27 MiB。详见[测试环境、各场景数据和复测步骤](docs/combat-performance-validation.md)。

## v1.9.1 菜单与战斗性能更新

- **进场与返回**　主菜单按关卡分帧加载战场与怪物图集，返回时提前读取菜单背景。预载期间即可点击继续，未加载完的资源仍有短暂等待。
- **密集齐射**　百怪同屏时按区域筛选弩箭路径上的敌人。击退后立即更新可命中区域，保留穿透顺序与伤害计算。
- **连续施法**　复用本局技能数值、命中火花绘制数据和伤害数字排版。熔岩与防御塔的部分光效合并绘制。
- **资源与界面**　战场、城防、法术与图标启用高质量纹理压缩，修正压缩补边造成的位置偏移。统一部分提示与战斗读数字号，退出战斗时解除窗口输入监听。

本版沿用配置 15、存档格式 6、30 Hz 战斗逻辑和默认 60 FPS 上限。四弓、法术、研究与关卡数值不变。查看[各场景帧时间、内存与长测结果](docs/v1.9.1-validation.md)。

## v1.9.0 武器战术与首领连招

本版使用战斗配置 15，保留存档格式 6。旧存档中的金币、研究、经验和已领取的奖励可继续使用。[查看本版回归测试和性能对比](docs/v1.9.0-validation.md)。

| 武器 | 新专长 | 推荐用法 |
|---|---|---|
| 守望长弓 | 命中首领时，每轮齐射最多恢复 1 点魔力 | 持续瞄准首领，为雷系打断预留魔力 |
| 震击长弓 | 弩箭直击忽略 50% 护甲，忽略量向下取整 | 对付重甲前排，配合强力射击击退 |
| 飓风长弓 | 对飞行目标的弩箭直伤提高 15% | 瞄准空袭队中间，让三箭覆盖多条路线 |
| 幻影长弓 | 第二、第三次命中分别增加 10%、20% 弩箭直伤 | 冻住前排，让后续敌人进入同一条射线 |

- **战斗表现**　弓臂、弓弦和装箭随实际射击间隔运动。待发箭与飞行箭使用相同制式。命中特效跟随入射方向，击杀效果区分伤害来源。
- **首领**　生命降至一半后，余烬督军战吼使在场小怪加速 25%，持续 1.5 秒。霜痕巨人的防御冰封从 3 秒延长到 4 秒。风暴女王在雷暴 1 秒后追加一次半伤余波。雷击可打断蓄力，冻结、眩晕或击杀可取消余波。首领血条旁会显示阶段和倒计时。
- **研究与教学**　四弓对比页会计入现有研究和荣誉。可直接装备或前往解锁，缺少前置时可跳转到对应节点。切回研究页时保留选择和滚动位置。教学新增控场与首领攻略。
- **无尽与成长**　第 31 关起每十关轮换三组敌阵和一场首领战。主菜单与选关卡片显示本关奖励加成。达到 99 级后，每累计 9,900 经验增加一个精英阶位。阶位根据已有经验计算，只展示成长进度。

- **无尽首领战**　第 40 关起，首领在最后一波中与护卫一起入场。观察蓄力提示，先清理护卫或用雷系打断。第 31 关起提高通关金币，轮换回来的首领也有统一的基础掉落下限。
- **切换和渲染**　主菜单分帧预载当前关卡，进入战斗后释放菜单背景，切关时复用共有动画。批量绘制同制式弩箭和敌人血条，减少百怪同屏时的 CPU 负担。图形窗口默认最高 60 FPS，避免垂直同步失效时反复绘制。战斗逻辑仍为每秒 30 步。

### 本版包含的 v1.8.4 存档、荣誉与性能修复

- 首通水晶计入当局荣誉，大法师的三个门槛为 30、90、160 颗。中英文说明与实际判定共用配置。
- 低血量获胜也会覆盖旧败局。重复结算不会再发奖励，管理员同时调整两项余额只保存一次。仅剩有效备份时仍可恢复存档。
- 按关卡预载角色图集，复用动画几何和界面文本，减少穿透箭碰撞查询与暂停时的空闲唤醒。保留原有 30 Hz 战斗逻辑和存档格式 6。

## v1.8.3 更新内容

- **主菜单战术提示**　火焰灼烧、寒冰减速和雷电打断配有对应图标。需要节省魔力时，可在顶部切换到低阶法术。
- **战斗操作提示**　未选法术时提示用 1、2、3 选技和 Esc 暂停。选中后提示左键拖动、松开施法，右键或 Esc 取消。暂停和结算时隐藏操作提示。
- **界面适配**　中英文提示随可用空间调整排版，选技时保持战斗计时位置稳定。修复离开战斗场景后仍可能处理窗口失焦事件的问题。

## v1.8.2 更新内容

- **幻影长弓**　基础射速由每秒 4.29 轮调整为 3.75 轮，修复最后一级敏捷没有收益的问题。敏捷 5 级时每秒 10 轮，6 级时每秒 15 轮，满级射速与上一版相同。
- **命中与灼烧**　高速穿透箭按接触顺序命中多个目标，命中特效跟随实际接触点。熔岩护城河刷新灼烧时保留下一次伤害的触发时间，重新点燃时清除已过期的伤害值。
- **操作与界面**　修正连续瞄准时的输入记录，解决界面缩放导致的战场裁切和留白。改进拖放施法、右键或 Esc 取消、移出窗口停射及失焦暂停。
- **战斗反馈与性能**　强化首领攻击倒计时和危险区域提示，合并连续伤害数字，减少重复音效。优化碰撞查询和战斗快照，降低暂停及最小化时的 CPU 占用。完整游戏包比 v1.8.1 缩小约 14.7%。

v1.8.2 和 v1.8.3 均使用战斗配置 14。v1.8.2 已验证第 1 至 100 关的连续成长路线，以及旧档震击长弓锻造和重启读档。详见 [百关成长实测](docs/growth-validation.md) 和 [v1.8.2 发布说明](https://github.com/bei-li16/DefenderGame/releases/tag/v1.8.2)。

## SHA-256 校验（Windows PowerShell）

本版 EXE 未进行数字签名。请从上表下载 `SHA256SUMS.txt`，与需要校验的文件放在同一文件夹，保留原文件名。只下载游戏包时，文件夹中有 ZIP 和校验清单即可。解压或运行前，在该文件夹打开 PowerShell，执行以下命令。

```powershell
Get-Content -LiteralPath .\SHA256SUMS.txt | ForEach-Object {
    $expected, $file = $_ -split '\s+', 2
    if ($file -eq 'DefenderGame.exe' -and !(Test-Path -LiteralPath $file) -and (Test-Path -LiteralPath .\Windows\DefenderGame.exe)) {
        $file = 'Windows\DefenderGame.exe'
    }
    if ($file -eq 'DefenderGame-design-architecture.pdf' -and !(Test-Path -LiteralPath $file) -and (Test-Path -LiteralPath ..\docs\DefenderGame-design-architecture.pdf)) {
        $file = '..\docs\DefenderGame-design-architecture.pdf'
    }
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        $actual = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
        if ($actual -eq $expected) { "通过  $file" } else { "不匹配  $file" }
    } else {
        "未找到  $file"
    }
}
```

- **通过**　文件与本版校验清单一致。
- **未找到**　未下载的文件可忽略。若已下载，请检查文件名和 PowerShell 当前目录。
- **不匹配**　请勿打开该文件。请从上表重新下载同一版本的文件和校验清单，再次核对。

## 游戏机制与实现

### 战斗与成长

- **关卡**　前 30 关采用固定编排，之后按难度曲线生成敌人组合、数量、波次和出怪时长。首领按余烬督军、霜痕巨人、风暴女王的顺序轮换。详见 [无尽关卡规则](docs/endless-stages.md)。
- **武器**　初始装备守望长弓。用金币解锁震击长弓（强化击退）、飓风长弓（初始三箭齐射）和幻影长弓（穿透）。通过主菜单顶部的弓图标或研究详情的“装备”按钮切换，选择会自动保存。四把弓各有固定箭型和颜色。详见 [v1.8.1 弩箭与旧档锻造修复](docs/bolt-and-forge-fixes.md)。
- **法术**　火、冰、雷各有三阶，分别研究并在主菜单装备。高阶法术消耗更多法力。三阶火、冰、雷法术在 3 秒内分别发射 56、52、60 发，落点独立随机。详见 [三级技能链说明](docs/skill-chains-reimplementation.md)。
- **研究**　攻击、魔法、防御、武器和后勤共 32 个节点。攻击页包含力量、敏捷、强力射击、毒箭、致命一击、多重箭和高级猎人。详情页可对比升级前后的实战属性，旧版武器精通费用一次性退还。详见 [攻击研究说明](docs/attack-research-reimplementation.md)。
- **持续升级**　力量、九种技能的伤害、魔力上限、城墙生命、两种设施的伤害和三把弓的锻造共 17 项可持续提升。技能范围与控制时长最多按研究 20 级计算。详见 [无尽研究说明](docs/endless-research.md)。
- **城防与奖励**　防御研究可解锁熔岩护城河和魔法塔，分别提供范围灼烧和自动狙击。霜痕巨人的冰霜新星会暂时冻结两种设施。八条荣誉链提供长期加成，后勤研究可增加金币和经验收益，奖励账本防止重复发奖。

### 操作与存档

- 选关页每页显示 20 关，可按编号定位已解锁关卡。胜利保存后可直达下一关或进入研究。已通关第 30 关的旧存档可以继续挑战第 31 关。
- 界面可在简体中文和英文之间切换。支持窗口、无边框和全屏模式，可调整分辨率和界面缩放。游戏内提供教学，战斗窗口失焦时自动暂停。
- 发行版在 EXE 旁的 `savedata/` 保存三个独立存档槽和一份共享设置，支持临时写入、摘要校验、备份恢复和存档格式 1 至 6 的迁移。自动测试使用隔离目录。
- 玩法配置采用 JSON，发行包内置回退配置。战斗每秒模拟 30 步，使用确定性随机数流。调试版可导出回放和事件摘要。日志在本地轮换，玩家可手动导出诊断 ZIP，游戏不会自动上传。

### 画面与声音

- 三系技能与弩箭共使用 24 段录音，发动和命中独立触发。弩弦与击靶使用独立声部，密集播放时限流和限幅。菜单、战斗和首领战的分层配乐交叉淡化。详见 [战斗音效重制](docs/combat-audio.md) 和 [视听与体验优化](docs/presentation-polish.md)。
- `Gamematerials/` 包含手绘场景和三系特效图集，分别表现火球爆燃与余烬、冰锥碎裂与冰牢、分叉雷击与电弧。`参考/` 下的图片不会打入发行包。详见 [三系视听重制](docs/elemental-vfx.md)。
- 小怪和首领使用 9 套共 216 帧动作，包含移动、攻击、受击或专属施法、倒地。三位首领分别使用爪击与吐息、重拳与冰霜砸地、挥棒与触手引雷。最后一只敌人倒地后再显示结算。详见 [角色动作重制](docs/creature-animation.md) 和 [角色素材提示词](docs/creature-animation-prompts.md)。
- 灰青色城墙在弩机上下保持共线，向两座圆塔外延伸至屏幕边缘之外。弩机底座固定，上部随瞄准方向转动并在发射时回弹。水晶塔放电、熔岩气泡与墙面碎屑提供战场反馈。详见 [城墙修正](docs/straight-wall-art.md)、[城防视听强化](docs/fortress-art.md) 和 [城防素材提示词](docs/fortress-art-prompts.md)。
- 城防指挥所展示战前敌军摘要。菜单、研究、战斗和结算界面共用石铁风格控件，九枚分阶图标与战斗中的技能按钮、冷却数字相对应。详见 [界面设计](docs/production-ui.md) 和 [界面素材生成记录](docs/production-ui-prompts.md)。

## 源码与开发

本仓库按分支保存不同技术方案。克隆仓库后，在根目录运行 `git switch windows-godot` 即可切换到当前游戏源码。

| 分支 | 用途 |
|---|---|
| `windows-godot` | 《余烬守望》Windows x64 单机版，使用 Godot 4.7.2 和 GDScript |
| `windows-unity` | Unity 6.3 LTS、C# 和 Windows x64 技术方案 |
| `main` | 归档 2026-09-01 的移动跨平台需求、产品研究和架构基线 |

Windows 版聚焦离线单机玩法，范围检查排除移动端、服务器、账号和支付系统。开发环境与完整验收流程见 [开发指南](docs/development-guide.md)，历史视听和界面验收见 [实施状态第 16 至 23 节](docs/implementation-status.md)。

### 从源码运行

在工程根目录打开 PowerShell，将示例中的 Godot 路径改为本机安装位置。首次运行先导入资源。

```powershell
$Godot = 'D:\Software\Godot-4.7.2\Godot_v4.7.2-stable_win64.exe'
$GodotConsole = 'D:\Software\Godot-4.7.2\Godot_v4.7.2-stable_win64_console.exe'
& $GodotConsole --headless --path . --import
& $Godot --path .
```

### 验证与构建

关闭游戏后，在同一个 PowerShell 会话中按需运行。正式构建需要干净的 Git 工作区和匹配 Godot 4.7.2 的 Windows x86_64 导出模板。

```powershell
& $GodotConsole --headless --path . --script res://tests/run_all.gd
& $GodotConsole --headless --path . --script res://tests/stage_autoplay.gd
& $GodotConsole --headless --path . --script res://tests/growth_acceptance.gd -- --full
& $GodotConsole --headless --path . --script res://tests/performance_stress.gd
& $GodotConsole --headless --path . --script res://tests/resolution_layout.gd
& $GodotConsole --headless --path . --script res://tests/settings_acceptance.gd
& $GodotConsole --headless --path . --script res://tests/application_transaction_acceptance.gd
& $GodotConsole --headless --path . --script res://tests/inputmap_acceptance.gd
& $GodotConsole --headless --path . --script res://tests/diagnostic_acceptance.gd
& .\tools\run_save_crash_acceptance.ps1 -GodotConsole $GodotConsole
& .\tools\run_windows_runtime_acceptance.ps1 -GodotExecutable $Godot
& .\tools\run_pack_preflight.ps1 -GodotConsole $GodotConsole
& .\tools\check_release_readiness.ps1 -GodotConsole $GodotConsole
& .\tools\build_windows.ps1 -Configuration Release -GodotConsole $GodotConsole
```

正式构建生成 `Builds/Windows/DefenderGame.exe`、`Builds/Aegis-of-Ember-<版本号>-Windows-x64.zip` 和 `Builds/SHA256SUMS.txt`。构建清单包含 EXE 和 ZIP，发布配套 PDF 时另加文档摘要。在 `Builds/` 目录也可运行上面的校验命令。EXE、PCK 和 ZIP 不纳入 Git。发行文件见 [GitHub Releases](https://github.com/bei-li16/DefenderGame/releases)。

v1.9.2 工程设计文档提供 [TeX 源文件](docs/DefenderGame-design-architecture.tex) 和 [PDF 在线预览](docs/DefenderGame-design-architecture.pdf)。项目代码与原创内容采用 [MIT 许可](release/GAME_LICENSE.txt)。
