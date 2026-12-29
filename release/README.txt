AEGIS OF EMBER / 余烬守望
Version 1.9.2-windows - Windows x86_64

An offline, single-player castle defense game. No account, server, payment,
telemetry, or mandatory network connection is used.

INSTALL / 安装与升级
Extract the ZIP into a user-writable folder and run DefenderGame.exe.
All runtime assets are embedded in the EXE; no separate PCK, editor,
source code, or network download is required. The package contains only
DefenderGame.exe, this README, GAME_LICENSE.txt and GODOT_COPYRIGHT.txt.
The executable is unsigned. Only use downloads from the project release page.
To upgrade, close the game, back up savedata/, and extract the new release
into a NEW folder. Copy savedata/ into that folder before launching.
Do not place an older DefenderGame.pck beside the new executable.
解压到可写目录，运行 DefenderGame.exe。资源已内嵌，无需另装编辑器。
升级前关闭游戏并备份 savedata，再将存档复制到新版本的解压目录。
请勿将旧 DefenderGame.pck 放入新目录。此版本未进行数字签名。

VERSION 1.9.2 / 本版更新（config15 / schema6）
The menu suggests tactics for the next boss or enemy formation.
The boss banner distinguishes a paused cast, an interrupt and a cancelled
echo. If the boss falls while defenses are frozen, check the timer beside
your weapon. Battle preloading, bolt collisions and crowd rendering have
been optimized. Damage, fire rate and the save format are unchanged.
主菜单按关卡给出首领或敌阵的应对建议。战斗横幅区分冰冻暂停、蓄力打断和
余雷取消。首领离场后，城防设施的冰封倒计时仍会显示在装备栏。
优化首关预载、密集齐射碰撞和群体阴影绘制。伤害、射速与存档格式保持不变。

VERSION 1.9.1 / 更新记录（config15 / schema6）
The menu spreads battle loading across frames and reuses UI icons.
Compressed textures reduce memory use. Overlapping spells, bolt hits
and damage numbers reuse drawing data. Bolts check nearby targets first in
crowded battles. Combat rules and the save format are unchanged.
主菜单分帧预载战场，复用控件图标，缩短从战斗返回菜单的等待。
战场与特效贴图采用显存压缩。连续施法、弩箭命中与伤害数字绘制减少重复工作。
密集齐射按区域筛选潜在目标。战斗数值、命中顺序、技能时序与存档格式保持不变。

VERSION 1.9.0 / 更新记录（config15 / schema6）
Compare bow traits in research. Watch for new boss combos at half health.
From stage 31, inspect the enemy formation and clear bonus before battle.
Returning bosses arrive with their escorts from stage 40. Watch their
windup and interrupt with lightning. The menu preloads the next battle.
研究页可比较四弓特性。首领半血后会发动连招，雷系法术可打断施法。
从第 31 关起可预览敌阵和通关加成。等级达到 99 后继续积累精英阶位。
第 40 关起首领与护卫同波进场。主菜单会提前加载当前关卡的战斗资源。

VERSION 1.8.4 / 更新记录（config14 / schema6）
Honor descriptions now use live milestones. First clears credit crystals
before honors. Saves recover from a lone backup. Combat reuses geometry,
preloads enemies by stage and reduces idle processing while paused.
荣誉说明随配置更新。首通水晶当局计入荣誉，极低血量获胜也能正确记录。
仅剩备份时仍可恢复进度。按关卡预载角色图集，减少密集战斗和暂停时的开销。

VERSION 1.8.3 / 更新记录（config14 / schema6）
The main menu explains spell effects and mana costs. The combat HUD shows
how to select, cast or cancel a spell. Hints adapt to UI scale and language.
主菜单新增三系法术效果与阶位提示。战斗中，未选法术时显示快捷键，
选中后显示拖动施法与取消操作。中英文提示适配界面缩放，兼容原有存档。

VERSION 1.8.2 / 更新记录（config14 / schema6）
Agility now improves every Phantom Bow level. Burn effects expire correctly.
Piercing shots register multiple contacts. Boss warnings and damage labels
stay visible in crowded battles. Portable saves remain compatible.
幻影长弓每级敏捷都能提高射速。修复燃烧续期、穿透漏判与连续瞄准记录。
优化首领预警、飘字和研究面板，兼容原有存档。

VERSION 1.8.1 / 历史更新（config13 / schema6）
Each bow now fires its own fixed bolt design: gold, red, green or cyan.
Critical hits and poison no longer recolor bolts in flight.
四弓分别使用金、红、绿、青制式箭矢；暴击和毒伤不再改变飞行箭颜色。
Maximum firing rates are 15 volleys/s for Guardian and Phantom bows,
and 10 volleys/s for Power and Hurricane bows. Flight speed is unchanged.
守望/幻影满级每秒15轮，震击/飓风每秒10轮；箭速不变。
Agility research shows volleys/s and milliseconds; lower nodes fit fully.
敏捷详情显示每秒轮数和毫秒间隔；修正攻击研究底部节点裁切。
Legacy owned bows now satisfy their unlock research, fixing the misleading
save-error message when forging the Power Bow without charging another unlock.
兼容旧档已拥有的长弓，修复震击长弓锻造误报保存失败，不重复扣解锁费。
Real save failures still roll back the upgrade and currency deduction.
真正保存失败仍回滚等级和扣款，前置条件不足等错误分别提示。
Includes the creature and boss animation improvements from version 1.8.0.
保留1.8.0的小怪与Boss动作强化。现有schema6存档兼容，无需重开档。

MINIMUM TARGET
Windows 10 x64; dual-core CPU; 4 GB RAM; Intel UHD 630 or equivalent
Direct3D 11 / OpenGL 3.3-capable GPU; 1 GB free storage.

RECOMMENDED
Windows 10/11 x64; quad-core CPU; 8 GB RAM; GTX 750 / GT 1030 or better.

CONTROLS
Mouse move: aim
Hold left mouse button: continuous fire
1 / 2 / 3: select Fire / Ice / Lightning
Left mouse button with a spell selected: aim and release to cast
Right mouse button: cancel spell
Esc: cancel spell or pause
Loss of window focus pauses combat; resume explicitly when ready.

PLAYER DATA
Three save slots and settings are stored in savedata/ beside the game EXE.
Keep the game in a user-writable folder; copy savedata/ to transfer progress.
Limited local logs and user-requested diagnostic ZIP files use the current
Windows user's Godot application-data directory. No automatic upload occurs.
The game does not require administrator rights and does not write the registry.

LICENSES
See GAME_LICENSE.txt for the game's code, original content license and
third-party audio credits. Audio credits are also embedded in the executable.
See GODOT_COPYRIGHT.txt for Godot Engine and bundled third-party notices.
