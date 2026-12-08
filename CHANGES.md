# 改动说明（相对 UUEPBS 2.7.1）

> 发布版本：**v1.4.2**（2026-12-05）｜1.31 的过场专用档 + 主网格体修正、1.32 的「动画按移动状态生效」、1.4 的**捏脸面板**、1.4.1 的过场头部穿模修正，1.4.2 新增**自动贴地**（DLL 版，抬升 + 可选双腿 IK）与 **贴地页**。

本改版在原版基础上增加了两套东西：**按动作模组分档的 Locomotion 状态层**，以及**程序化时间轴动画**（眨眼这类小动作）。
`source/` 是可直接编译的完整源码，`source-changes.diff` 是相对原版 2.7.1 源码的差异。

原版：XTGMods 的 UUEPBS 2.7.1（Nexus mod 622），源码与发布页 <https://github.com/XTGMods/UUEPBS/releases>。

## 一、功能概览

- **四个调整对象**：空手（武器收在背上）、刀、双刀、巨刃。同一个动作模组共用一份偏移。
- **四个移动状态**：待机 / 行走 / 奔跑 / 冲刺，按移动速度自动切换。
- 状态层**叠加**在原版滑条之上（旋转/位移相加，缩放相乘），原版功能不受影响。
- 切换对象/状态时在 DLL 里做**交叉淡入淡出**，时长可调。
- **时间轴动画**（新增 Animation 页）：一组骨骼一条轨道，串「驱动节点（N 秒内按缓动过渡到目标旋转/位移/缩放）」与「延迟节点（固定或随机区间）」，可循环；用来做眨眼这类周期性小动作。
- 动画**独立存档**在 `UUEPBS Presets\Animations\<名字>.json`，与滑条预设、Locomotion 状态文件分开；面板里手动**保存 / 加载**，不做自动保存。
- **过场（剧情 / 演出）里也生效**：过场里玩家用的不是本体 pawn 而是替身角色，名字含 `BP_Seq_Hun` 的替身会被临时按「玩家」注册（结束自动移除），其它 `Seq_*`（NPC / 敌人）不碰。过场用**单独一档「过场 · 待机」**，不和武器档混用。
- **只改主网格体（`OnlyMainMesh`，默认开）**：只改角色主网格体的 pose，其它共享同一骨架的网格（头、发、围巾、饰品）跳过。
  修的是「身体比例看起来被放大 2 倍」——附属网格各自也有 pose，再单独套一次玩家的缩放会叠加
  （用 soul ver.R 这类把布料物理挂到围巾网格上的 mod 时最明显）。运行中 `ubs primary on|off` 可随时切换。
- **捏脸面板（Face，新增）**：只列 `FACIAL_` 面部骨骼（Hun 骨架里有 843 根），按 12 个部位分组、
  名字翻成中文（左/右/中 + 上眼睑A、鼻梁、法令纹沟、咬肌、下巴侧…）。改的是和「详细面板」同一份
  姿态数据（同一个 EditBook），所以数值互通、存档一致，只是看得更直观。
- **自动贴地（Auto Ground，新增）**：腿拉长后脚不再插进地面、缩短后不再悬空。**DLL 版**（`AutoGroundMode = "dll"`，默认，默认开启）在每帧的最终姿态里做：`sculpt.cpp` 按 `thigh -> calf -> foot` 找出腿链，量出脚（含脚掌 / 脚尖）在编辑前后沉了多少（分量空间 Z），把整副姿态平移回去；腿链之外的骨骼跟着整体抬升，所以蹲下、台阶、过场都不用脚本额外处理。抬升上限默认 1000 厘米（等于不限制）。需要时勾上腿部 IK，再用两骨 IK 把另一条腿弯回自己的目标脚踝（左右腿不对称也不会一条悬空）；IK **默认关**，因为它会重新弯大腿 / 小腿，可能改掉玩家调好的腿型。`lua` 版是备用做法（脚本移动玩家网格）。只改视觉，胶囊体不变。**面板贴地页**：贴地开关 + 「额外抬升（厘米）」滑条（-20 ~ +20），腿部 IK 单独一个开关；改动存 `UUEPBS Presets\_ground.json`（优先于 config.lua，下次启动也生效），可一键清除覆盖，该文件不列进预设列表。高级微调仍在 config.lua：`AutoGroundIKOffsetX/Y/Z`（落点偏移）、`AutoGroundIKMinCm`（小误差不动）、`AutoGroundIKMaxBendDeg`（弯曲上限，超过就跳过该腿，避免把腿型拧变形）。离线测试 `tests/test_ground.cpp` 覆盖抬升量、补偿、只拉长一条腿时的 IK、骨长保持、IK 偏移 / 最小误差 / 弯曲上限，以及"关掉后完全还原"。
- 预设、自动保存（滑条与 Locomotion 层）、界面中英文。

## 二、脚本（Lua）

### `UUEPBS/Scripts/main.lua`

- 新增 `UUEPBS_LOCO` 模块（用全局表，因为这个脚本已经接近 Lua 单 chunk 的 200 局部变量上限）：
  - `speedOf(pawn)`：读 CharacterMovement 的速度
  - `weaponKey(name)`：武器 actor 名 → 稳定的键（去掉 `_C`、实例号、`_L/_R`）
  - `typeOfSocket(socket)`：从收刀挂点名字读类型（`DoubleBlade`=双刀、`LongBlade`=巨刃、`*Blade`=刀）
  - `scan(pawn)`：遍历挂在角色身上的武器 actor，读 `bHidden` 与挂点 socket；并读动画蓝图的
    `WeaponType` 变量（`result.weapon_type`）
  - `update()`：判定「当前调整对象 + 移动状态 + 是否叠加」
  - `tick()`：状态或对象变化时重写 `bridge_in.txt`
  - `probe*`：武器类型探测（诊断用，`LocomotionProbeStage` 打开，默认关闭）

- **调整对象判定顺序**（`update()`）：
  1. 所有可见武器都挂在含 `Back` 的 socket 上 → `unarmed`（空手档）
  2. 否则用动画蓝图自己的 `WeaponType` 变量：拿武器时它恒等于 `EWeaponType - 1`
     （`0 = 刀`、`1 = 双刀`、`2 = 巨刃`；`3 = 手里没武器`）
  3. 刚拔刀那一两帧蓝图值还没更新（仍是 3）→ 回退到每把武器自己的类型
     （收刀挂点 + `config.lua` 的 `LocomotionWeaponTypeOf`）
  4. 再兜底：本次武器组合里学到的动作蒙太奇风格
  5. 类型仍然未知时，临时按武器名单独分一档（面板下拉里显示武器名）

- 桥接协议：`loco\t<context>\t<state>\t<layerOn>`，另有 `ltype\t<武器键>` 行把武器名送给面板显示。
- 控制台新增 `ubs loco`（查看/重载状态层）。
- 设置行新增 `blend=`（过渡时长）与 `language=`（界面语言）。
- **自动贴地**：`Scripts/uuepbs_ground.lua`（脚本版，来自 UUEPBS-ground）由 `UUEPBS_FN.ground` 持有，`tick()` 每帧喂骨骼数据；`AutoGroundMode = "dll"` 时由 DLL 自己算，脚本只把设置按 `ground=` / `ground_extra=` / `ground_ik=` / `ground_ik_offset_x|y|z=` / `ground_ik_min=` / `ground_ik_bend=` 送过去。
- `build_state()` 开头先调 `UUEPBS_FN.sync_ground_override()`：读 `<预设目录>\_ground.json`（面板贴地页写的 `on` / `leg_ik` / `extra_cm`）覆盖 `config.lua` 的值，所以面板改完下次启动仍然生效；文件不存在时用 config 的默认。

### `UUEPBS/Scripts/config.lua`

新增：

```lua
Language = "auto",               -- auto / en / zh
OnlyMainMesh = true,             -- 只改主网格体的 pose（修「比例被放大 2 倍」），ubs primary on|off 可切换
LocomotionEnabled = true,
LocomotionPollMs = 150,
LocomotionIdleSpeed = 30,        -- cm/s
LocomotionWalkSpeed = 300,
LocomotionRunSpeed = 700,
LocomotionBlendMs = 250,         -- 过渡时长（毫秒），窗口里可临时调
LocomotionCinematic = true,      -- 过场动画期间是否继续套用 Locomotion 层
LocomotionCutsceneActor = "BP_Seq_Hun", -- 过场里「玩家替身」的名字（包含匹配），命中的全部生效
LocomotionCutsceneContext = "cutscene", -- 过场用哪一档数据："cutscene" = 专用过场档，"keep" = 沿用进场前那档
LocomotionDebug = false,         -- 每 2 秒把武器 actor / hidden / socket 打到 UE4SS.log
LocomotionProbeStage = 0,        -- 武器类型探测（诊断），0 = 关闭
LocomotionProbeValueProps = { ... },
LocomotionWeaponTypeOf = { ... }, -- 个别武器强制指定类型（兜底用）
```

## 三、原生（C++）

| 文件 | 改动 |
|---|---|
| `src/core/anim.cpp/.hpp` | **新增**：时间轴动画的数据模型（轨道 / 驱动节点 / 延迟节点 / 缓动曲线）、逐帧求值（随机延迟每次进入节点重抽）、JSON 读写、`Animations` 文件夹的加载 / 保存 / 删除 / 枚举 |
| `src/core/bridge.cpp/.hpp` | 解析 `loco` 行（调整对象 + 状态 + 叠层开关 + 是否过场）与 `ltype` 行（武器键） |
| `src/core/presets.cpp/.hpp` | 预设 JSON 新增 `locomotion` 段（按调整对象嵌套，格式版本 4）；带状态书的 save/load 重载；`list()` 过滤 `_session` / `_ground` / `_locomotion_*` 这类内部文件，不列成预设；骨骼解析逻辑抽成 `parse_bone_edit` 复用 |
| `src/core/registry.cpp/.hpp` | 每个调整对象 × 4 个状态各一本「状态书」；当前对象/状态/叠层开关、预览、过渡时长；姿态钩子每帧算出当前书并按 smoothstep 交叉淡入淡出后叠加（旋转/位移相加、缩放相乘）；绑定 revision 混入过渡序号，过渡期间逐帧重规划。另外保存时间轴动画数据与每帧推进结果，在滑条 + Locomotion 层之上再叠加动画层；`anim_live()` 给面板提供播放头。贴地：`set_ground_options` / `ground_options`，`track()` 把设置交给 `RigSculptor::set_ground`，`RigSummary` 增加 `ground_legs` / `ground_lift` 给贴地页显示 |
| `src/core/sculpt.hpp` | 状态数常量（4）与状态书容器 |
| `src/core/sculpt.cpp/.hpp` | 自动贴地：按名字找 `thigh → calf → foot` 腿链（跳过 ik / twist / skirt / cloth / weapon / camera 字样），每帧量出最深落脚点的下沉量后抬升整副姿态，可选两骨 IK 把腿弯回目标脚踝（落点偏移 / 最小误差 / 弯曲上限）；`bind()` 规划全部骨骼，贴地时重建子树；关掉后完全还原 |
| `src/dllmain.cpp` | 桥接状态 → Registry；按调整对象加载/自动保存 `_locomotion_<对象>_<状态>.json`（含旧版 `_locomotion_<状态>.json` 迁移到空手档）；启动时把 `Animations\*.json` 读进 Registry（不开面板也会播）；过场标志写入 Registry（`set_cinematic`，状态页显示用）；解析贴地设置行 `ground=` / `ground_extra=` / `ground_ik=` / `ground_ik_offset_x|y|z=` / `ground_ik_min=` / `ground_ik_bend=`；`ubs loco`；`blend=`、`language=` |
| `src/ui/panel_view.cpp/.hpp` | 新增 **Locomotion** 页：调整对象下拉 + 状态下拉 + 与 Detailed 相同的骨骼编辑器 + Preview + Blend 滑条 + Clear this state；骨骼编辑器抽象出 `active_book()` 复用原 Detailed 代码；预设保存/加载带上状态层。新增 **Animation** 页：动画列表 / 新建 / 删除、骨骼多选、轨道与节点编辑（增删 / 上下移动 / 混合排序）、缓动、时间轴条与播放头、全局播放/暂停/重播、按动画启用、**保存 / 加载**（有未保存修改时确认）。新增 **贴地（Auto Ground）** 页：贴地 / 腿部 IK 开关 + 「额外抬升（厘米）」滑条 + 状态行 + 「清除保存的覆盖」；改动即时 `set_ground_options` 并写 `_ground.json` |
| `src/ui/i18n.cpp/.hpp` | 新增：`tr()` 查表 + `Language` 解析（auto/en/zh）。**界面全中文**：标签页、按钮、状态名（待机/行走/奔跑/冲刺）、骨骼编辑器、动画面板、贴地页、全部工具提示、状态页技术信息、窗口标题都走这张表；未翻译的字符串自动回退英文 |
| `src/ui/fonts.cpp/.hpp` | 新增：从系统 `msyh.ttc` 合并中文字形到挂件字体（`MergeMode`），解决中文显示成方框 |
| `src/ui/skin.cpp` | 字体构建处调用上面的 CJK 合并 |
| `src/win/slider_window.cpp` | 窗口隐藏时清除预览状态，避免预览泄漏到正常游玩 |

## 四、时间轴动画面板（新增）

- 一条**轨道** = 一组骨骼 + 一串节点 + 循环开关 + 子级联动方式。
- 节点两种：
  - **驱动节点**：时长、缓动（线性 / 平滑 / 渐入 / 渐出 / 渐入渐出）、目标旋转 / 位移 / 缩放；从上一个节点的结束值插值过来。
  - **延迟节点**：固定秒数，或随机区间（每次进入节点时重新抽）。
- 节点可任意增删、上下移动、混合排序；面板里的时间轴条按节点时长分段，绿色竖线是实时播放头。
- 全局**播放 / 暂停 / 重播**；每条动画有**启用**开关；**多条动画可以同时运行**，不同骨骼互不影响，若撞到同一根骨骼则叠加（旋转相加、缩放相乘）。
- 每条动画可以勾选**在哪些移动状态生效**（待机 / 行走 / 奔跑 / 冲刺，默认全勾）。只有一个状态会跑，其它状态自动停；从被排除的状态回到勾选状态时，动画从第一个节点重新开始。存进 JSON 的 `states` 字段（旧文件没有这个字段 = 全部状态）。
- 文件：`<Win64>\UUEPBS Presets\Animations\<名字>.json`，与滑条预设、`_locomotion_*` 完全分开；面板里手动保存 / 加载，**不做自动保存**。
- 示例：包内 `Extras\Animations\blink.json`（随机延迟 2~6 秒 → 闭眼 0.08 秒 → 睁眼 0.16 秒，循环），复制到上述文件夹即可用。

## 五、自动贴地（Auto Ground）

DLL 改的是**最终姿态**，骨盆仍停在动画给出的位置，所以腿一拉长脚就陷进地面、缩短就悬空。贴地在姿态算完之后补这一笔，只改视觉，胶囊体 / 碰撞不变。

- **找腿链**（`sculpt.cpp`）：按骨骼名认 `thigh` / `calf`（小腿）/ `foot`，名字里带 `ik`、`twist`、`skirt`、`cloth`、`weapon`、`camera` 的一律跳过，避免把裙摆、武器挂点、IK 辅助骨当成腿。
- **量下沉**：每帧在最终姿态里取每只脚的落脚点（脚 + 脚掌 / 脚尖），和「编辑前的参考姿态」比，得到分量空间 Z 的下沉量；取所有腿里**沉得最深**的那只作为整体抬升量，再加 `extra_cm`（面板滑条 / `AutoGroundExtraCm`）。上限由 `max_cm` 夹住，默认 1000 厘米 = 不限制。
- **抬升**：整副姿态（所有骨骼）沿分量空间 Z 平移，父级缺失的骨骼单独补，保证整套网格一起走。
- **可选两骨 IK**（默认关，`AutoGroundLegIK`）：抬升之后另一条腿可能悬空，用 `thigh → calf → foot` 两骨 IK 把脚踝弯回它自己的目标点（目标 = 原落脚点 + `ik_offset`）。落点误差小于 `ik_min_cm` 就跳过；单腿要转的角度超过 `ik_max_bend_deg` 也跳过（宁可脚略悬空，也不把玩家调好的腿型拧变形）；脚掌朝向保留 IK 之前的值，只让大腿 / 小腿转。
- **换编辑就重建**：`bind()` 发现这次编辑涉及腿或腿的祖先骨骼时，规划**全部**骨骼（否则贴地抬不到整副姿态）；没有腿部编辑的网格直接返回，不付这个成本。
- **面板贴地页**：贴地开关、腿部 IK 开关、一个「额外抬升（厘米）」滑条；改动即时生效并写 `_ground.json`（`on` / `leg_ik` / `extra_cm`）供下次启动读回；「清除保存的覆盖」删除该文件。页面顶部显示正在算的网格数、腿链数、当前抬升量。
- **优先级**：`_ground.json` > `config.lua`。`presets.cpp` 的 `list()` 过滤掉 `_ground`，所以它不会出现在预设下拉里。
- **测试**：`tests/test_ground.cpp`（合成骨架：root / pelvis / spine / thigh-calf-foot-ball ×2 / head）覆盖抬升、IK、落点偏移、最小误差、弯曲上限、只拉长一条腿、骨长保持、关掉后完全还原。

## 六、过场动画（剧情演出）

游戏在过场里画的不是玩家本体那个 pawn，而是另外生成的替身角色，所以原来「只跟踪玩家本体」的做法在过场里完全没有效果。

- **过场判定**（`main.lua` → `update()`）：优先 `PlayerController.bCinematicMode`；读不到时退回「视角目标变成了相机类 actor」；另外长时间 montage（> 3 秒）也算过场。
- **过场里不关叠层**（`config.lua` → `LocomotionCinematic = true`），并且切到**专门的「过场」档**（`LocomotionCutsceneContext = "cutscene"`）：状态固定「待机」，DLL 用的是 `book["cutscene"]["idle"]` 这一份数据。
  - 面板 Locomotion 页的「武器类型」下拉里第二项就是「过场（剧情演出）」，随时可选、可调，不用等它激活过。
  - 过场数据独立存档 `_locomotion_cutscene_idle.json`，预设里也是单独一段 `locomotion.cutscene`。
  - 设成 `"keep"` 则退回旧行为（沿用进入过场前解析出的那一档，过场里武器被隐藏/卸下也不重判）。
- **替身按名字认**（`config.lua` → `LocomotionCutsceneActor = "BP_Seq_Hun"`，包含匹配）：过场里名字命中的角色**全部**按「玩家」身份把骨骼网格注册给 DLL，过场结束后自动移除。
  - 实测同一套替身常同时存在好几个实例（外观资源完全一样，分不出也不用分），所以不做距离/外观筛选，命中几个就注册几个。
  - 过场里还有 `BP_Seq_ChiLian_C_*` 这类其它角色的替身——它们**永远不碰**，否则 NPC 也会被改。
- **状态页**会显示当前是否在过场里；Locomotion 页在过场中提示「层保持开启」。
- 调试注意：`LocomotionDebug = true` 只多打一行「命中了哪几个替身」，**不做任何采集**。过场里对大量网格做批量反射调用（读属性、逐网格遍历）实测会把游戏读崩，这类诊断代码已全部移除。

## 七、行为差异

1. 原版滑条、简化面板、预设、NPC 记忆等行为不变。
2. 状态层和动画都只叠加到**玩家角色**的网格上，不作用于 NPC。
3. 武器收在背上时用「空手」档；拿在手里时按动作模组（刀/双刀/巨刃）分档。
4. 播放任何 montage（攻击/闪避/冲刺技）期间状态层不叠加、状态冻结，结束后恢复；时间轴动画照常播放。
5. 预设文件版本由 2/3 提升到 4（含 `locomotion` 段）；旧版本预设仍可加载。
6. 状态数据自动保存为 `UUEPBS Presets\_locomotion_<对象>_<状态>.json`，重启后恢复。
7. 动画是独立文件，需手动保存；启动时自动加载已有文件。
8. 内置 DLL 的版本号仍显示 2.7.1，便于对照原版；包名带 Locomotion 以区分。
9. 过场（剧情 / 演出）期间叠层继续生效，用的是**独立的「过场 · 待机」档**（不再沿用武器档）；过场里名字含 `BP_Seq_Hun` 的替身被临时当作玩家，其它 `Seq_*` 不受影响。
10. 默认只修改角色**主网格体**的 pose（`OnlyMainMesh`），其它共享同一骨架的网格不再被单独套一次缩放。
11. 贴地默认开启、抬升不设限；腿部 IK 默认关闭。面板「贴地」页的设置存 `UUEPBS Presets\_ground.json`，优先于 `config.lua`，该文件不算预设。

## 八、本版修正与致谢

### 修正：贴地页与形变面板的中文文案

- 贴地页改成「两个开关 + 一个滑条」之后，`i18n.cpp` 里还留着旧版页面的 key（抬升上限、落点偏移、最小误差、最大弯曲），另外两段英文 key 与 `panel_view.cpp` 实际画出来的字符串不一致——中文界面会静默退回英文。
- 现在 key 与代码逐字一致：删掉 11 条不再使用的旧 key，补上形变面板漏翻的两句（「还没有调整任何形变。」「没有符合搜索的形变。」），并去掉重复的 `Preset name`。
- 贴地页底部提示原来写「改动会存到 `_ground.json`，下次启动生效」，与真实行为不符（面板调用 `set_ground_options` 后立即生效），改成「改动立即生效，并保存到……下次启动继续使用」。
- 改 UI 文案前后建议跑一次 `Audit-CppI18nKeys.js`（本项目使用的小工具，逐条比对代码里的 `tr(...)` 字符串和翻译表，报告「用了但没翻译 / 翻译了但没人用 / 重复 key」），避免同类问题再出现。

### 修正：身体比例被放大 2 倍

- **现象**：装了某些外观/布料类 mod（例如 soul ver.R）之后，角色**身体部分的比例明显是其它部分的 2 倍**。
- **根因**（由 ranaragua 指出）：游戏里一个角色有多具共享同一骨架（`Hun_Skin_Skeleton`）的网格——主网格体、头、头发、围巾、饰品。
  原本只有主网格体有自己的 pose；soul ver.R 为了做布料物理，把需要物理的部分拆到了围巾网格上，
  于是 `meshScarf` 也有了 pose。UUEPBS 是逐个网格改 pose 的，于是缩放被套了两次。
- **做法**：只修改角色**主网格体**的 pose，其它共享同一骨架的网格跳过。
  主网格体按和 `build_rigs` 相同的规则挑：profile 的 `PrimaryComponent` → `actor.Mesh` → 骨骼数最多的那具。
  玩家本体（`build_rigs`）和过场替身（`collect_cinematic_rigs`）两处都改了。
- **开关**：`config.lua` → `OnlyMainMesh = true`（默认开）；运行中 `ubs primary on|off` 立刻切换；
  `ubs status` 会显示 `main mesh only: on/off`。
- **代价**：如果某个附属网格不是跟随主网格体驱动的，开着它时该网格就不再跟着滑条动 —— 这种游戏里把它关掉。

### 致谢

- **ranaragua**（soul ver.R 的作者）：主动在评论区帮忙定位了这个根因，并给出了「只改主网格体的 pose、不动其它 pose」这个做法。
  本版的 `OnlyMainMesh` 就是按这个思路实现的。感谢他无私分享定位过程和经验。
