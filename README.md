# UUEPBS + Locomotion Layer（非官方改版）

**非官方改版**：基于 [XTGMods 的 UUEPBS 2.7.1](https://www.nexusmods.com/phantombladezero/mods/622)（Universal Unreal Engine Player Body Sliders），在原版滑条之上增加了**按动作模组分档的骨骼偏移层**、程序化时间轴动画、捏脸面板和**自动贴地**。实测环境：《影之刃零》(PBZ / Phantom Blade Zero, UE 5.7) + UE4SS v3.0.1 Beta。

> **Unofficial fork** of UUEPBS 2.7.1 by XTGMods. It adds per-moveset bone-offset layers, a procedural timeline, a face-sculpting tab and Auto Ground on top of the original sliders.
> Built and tested against Phantom Blade Zero (UE 5.7) + UE4SS v3.0.1 Beta. Not endorsed by the original author.

## 仓库内容 / Repository layout

| 路径 | 内容 |
|---|---|
| `source/` | 完整 C++ 源码（CMake 工程，含 `tests/` 与 `tools/`） |
| `UUEPBS/` | Lua 脚本、配置与游戏配置；`native\UUEPBS.dll` **不在仓库里**，请自行编译，或用发布包里的构建 |
| `source-changes.diff` | 相对原版 2.7.1 源码的完整差异（可直接 `git apply` 到原版） |
| `docs/` | 中文 / 英文说明与更新日志（Nexus 页面文案） |
| `Extras/` | 动画示例 `blink.json` |

**编译**（需要 CMake ≥ 3.22、VS 2022、Dear ImGui v1.92.1）：

```bat
cmake -B build -G "Visual Studio 17 2022" -A x64 -DIMGUI_DIR=<imgui-1.92.1 目录>
cmake --build build --config Release
```

产物 `build/Release/UUEPBS.dll` 复制到 `UUEPBS/native/UUEPBS.dll` 即可，详见下文「从源码构建」。

> 版本：**v1.4.2**（2026-12-05）｜本版新增：**自动贴地**（DLL 版：抬升 + 双腿 IK）；1.4.1 的捏脸面板与过场头部穿模修正都在

基于 **XTGMods** 的 [UUEPBS 2.7.1](https://www.nexusmods.com/phantombladezero/mods/622)（Universal Unreal Engine Player Body Sliders）修改而来，在原版基础上增加了一套「按动作模组分档的骨骼偏移层」。

> ⚠️ **非官方改版**：这不是 XTGMods 发布的版本，未经原作者背书。
> 原版说明见 `README-original.md`，原版作者：XTGMods（Nexus Mods）。
> 原版源码与发布页：<https://github.com/XTGMods/UUEPBS/releases>
> 本改版实测环境：《影之刃零》(PBZ / Phantom Blade Zero, UE 5.7) + UE4SS v3.0.1 Beta。

---

## 新增功能

| 功能 | 说明 |
|---|---|
| **Locomotion 标签页** | 按「调整对象 + 移动状态」分档编辑骨骼偏移，编辑器和 Detailed Panel 完全一样：Scale / Rotate / Move / Children 模式 / 左右镜像 / 搜索 / 只看已编辑 |
| **四个调整对象** | **空手**（武器收在背上）、**刀**、**双刀**、**巨刃**。同一个动作模组共用一份调整，不用一把武器调一遍 |
| **四个移动状态** | 待机 / 行走 / 奔跑 / 冲刺，按移动速度自动切换（阈值可配） |
| **时间轴动画** | 新增 **Animation** 页：一组骨骼 = 一条轨道，串起「驱动节点（在 N 秒内按线性/平滑/渐入/渐出过渡到目标旋转、位移、缩放）」和「延迟节点（固定或随机区间）」，可循环。用来做眨眼这类周期性小动作 |
| **动画独立存档** | 动画存在 `<Win64>\UUEPBS Presets\Animations\<名字>.json`，和滑条预设、Locomotion 状态文件完全分开；面板里手动「保存 / 加载」，改一下不会自动写盘 |
| **动画按状态生效** | 每条动画可以勾选只在哪些移动状态下运行（待机 / 行走 / 奔跑 / 冲刺，默认全勾）。被排除的状态里自动停，回到勾选状态时从第一个节点重新开始 |
| **捏脸面板** | 新增 **Face** 页：只列 FACIAL_ 面部骨骼，按 12 个部位分组、名字翻成中文。改的是和「详细面板」同一份姿态数据（数值互通、存档一致），只是更直观 |
| **叠加而非覆盖** | 状态层加在普通滑条之上：旋转和位移相加，缩放相乘；原版滑条照常可用 |
| **交叉淡入淡出** | 切换对象或状态都有过渡，不再是硬跳；时长可调 |
| **过场动画也生效** | 剧情 / 演出过场里叠层和动画照常作用，而且**单独一档**（下拉里的「过场」），不用跟任何武器档共用数值。过场里游戏用的不是本体那个 pawn，而是替身角色（名字含 `BP_Seq_Hun`）：过场期间把它们临时按「玩家」注册，结束自动移除。其它 `Seq_*`（NPC / 敌人）一律不碰，名字可在 `config.lua` 里改 |
| **预设集成** | 保存/加载预设会带上全部对象的全部状态数据（预设文件新增 `locomotion` 段，格式版本 4）；旧预设不含该段时不动状态层 |
| **自动保存** | 各对象各状态分别存为 `<Win64>\UUEPBS Presets\_locomotion_<对象>_<状态>.json`，重启后恢复 |
| **中文界面** | 界面全中文：标签页、按钮、状态名（待机 / 行走 / 奔跑 / 冲刺）、骨骼编辑器、全部工具提示、状态页信息都翻译了。`Language = "auto"` 跟随系统；也可在 Status 页下拉里切英文/中文 |
| **控制台** | `ubs loco` 查看当前对象与状态；`ubs loco reload` 重新读取状态文件；`ubs primary on\|off` 切换「只改主网格体」 |
| **只改主网格体** | 默认只改角色主网格体的 pose，其它共享同一骨架的网格（头、发、围巾、饰品）跳过。修的是「身体比例看起来被放大 2 倍」：这些网格各自也有 pose，再单独套一次缩放就会叠加（用 soul ver.R 这类把布料物理挂到围巾网格的 mod 时最明显）。`config.lua` → `OnlyMainMesh`，或运行中 `ubs primary on\|off` |
| **自动贴地** | 腿拉长后脚不再插进地面、缩短后不再悬空。**DLL 版**（默认）在每帧的最终姿态里算：按 thigh→calf→foot 找腿链，量出脚（含脚掌/脚尖）沉了多少，把整副姿态平移回去，再用两骨 IK 把另一条腿弯回地面——所有被改的角色都管，站姿/蹲姿/过场都跟得上。`config.lua` → `AutoGround` / `AutoGroundMode`，或运行中 `ubs ground on|off` / `ubs ground <cm>` |
| **贴地页** | 新增 **Auto Ground** 页：贴地 / 腿部 IK 两个开关 + 一个「额外抬升（厘米）」滑条（默认开启、不设限制）；改动存到预设目录的 `_ground.json`，下次启动仍然生效（优先于 `config.lua`），可一键清除覆盖 |

---

## 安装

1. 游戏已安装 **UE4SS**（建议 experimental-latest；本改版在 v3.0.1 Beta 上验证）。
2. 把包里的 `UUEPBS` 文件夹解压到游戏的 Mods 目录：
   - 常规游戏：`<游戏目录>\<项目目录>\Binaries\Win64\ue4ss\Mods\`
   - 《影之刃零》(PBZ) 实测：`<游戏目录>\platform\steam\ue4ss\Mods\`
3. 启动游戏，按 **F6** 打开面板。

如果之前装过原版 UUEPBS：直接用本包的 `UUEPBS` 文件夹覆盖即可（建议先备份原版）。

> **用 mod 管理器安装时**：管理器只认识 `UUEPBS` 这一个文件夹。请用 `... mm.zip`（包里只有 `UUEPBS`），
> 或者手动解压，别把带 `source\` / 文档的完整包直接丢给管理器——它会报「不知道该把这些文件放哪」。
> 本版起安装包里**不再包含任何预设**（`UUEPBS Presets` 属于玩家自己的数据，装进去会覆盖你调好的数值）。

---

## 使用

1. F6 打开面板 → 切到 **Locomotion**
2. 选**调整对象**（空手 / 刀 / 双刀 / 巨刃）和**移动状态**（待机 / 行走 / 奔跑 / 冲刺）
3. 勾 **Preview this state**：站着不动也能实时看到当前档位的偏移（只在打开该页时生效）
4. 选骨骼 → 调 **Rotate / Move / Scale**，和 Detailed Panel 完全一样
5. 调完取消 Preview、关闭窗口；拿着对应武器走/跑/冲刺即可看到效果
6. 想要过渡更柔或更快：拖 **Blend (ms)** 滑条（0 = 瞬切）

> 推荐工作流：先各状态调一点明显不同的量（例如 `spine_04` 的 Yaw），跑动中确认档位切换是否正确，再细调。
> 全程可用 `Preview` + 站立姿势，不需要边跑边抓鼠标。

### 时间轴动画（眨眼这类动作）

1. F6 → **动画（Animation）** 页
2. 顶上选一条动画（包里 `Extras\Animations\blink.json` 是一个可用的眨眼模板，复制到 `UUEPBS Presets\Animations\` 就能直接看到）
3. 一条**轨道**＝一组骨骼：点骨骼按钮，搜索并勾选（例如 `FACIAL_L_EyelidUpperA` / `FACIAL_R_EyelidUpperA`）
4. 轨道下面是**节点序列**，按顺序执行：
   - **驱动节点**：时长 + 缓动（线性 / 平滑 / 渐入 / 渐出 / 渐入渐出）+ 目标旋转/位移/缩放
   - **延迟节点**：固定秒数，或随机区间（随机延迟每次进入节点时重新抽）
5. 节点可以任意增删、上下移动、混合排序；勾 **循环** 让整条轨道周而复始
6. 上方有 **播放 / 暂停 / 重播**（全局）和每条动画的 **启用**；时间轴条上的绿色竖线是当前播放头
7. **生效状态**：这一行四个勾选框决定这条动画在哪些移动状态下运行（待机 / 行走 / 奔跑 / 冲刺，默认全勾）。
   全部不勾 = 永远不运行；从被排除的状态回到勾选状态时，动画从第一个节点重新开始
8. 改完点 **保存** 写入文件；点 **加载** 从文件重新读（有未保存修改时会先确认）

> 多条动画可以同时启用、同时运行：不同骨骼各动各的，若撞到同一根骨骼则**叠加**（旋转相加、缩放相乘）。
> 动画只作用于**玩家角色**。

### 捏脸（Face 页）

> 前置：config.lua 的 `ExtraEditMeshes = { { name = "meshhead", face_only = true } }` 必须保留（默认就有）。
> 脸型骨骼在**头部网格自己的 pose** 上，不是跟随主网格体的；这一项让"只改主网格体"不把头部排除掉，
> 否则捏脸调了也看不出效果。
> `face_only = true` 同时让头部**只吃面部骨骼**：身体的比例/缩放不再套到头上，所以过场里不会出现头部穿模。

1. F6 → **捏脸（Face）** 页
2. 只会列出 `FACIAL_` 开头的面部骨骼（Hun 骨架里共 843 根），按 **12 个部位**分组：
   颅顶与面部根 / 额头 / 发际 / 太阳穴与鬓角 / 耳朵 / 眼睛 / 鼻子 / 嘴与口腔 / 面颊 / 下颌 / 下巴 / 脖子
3. 默认是**集合模式**：同一部位带 01/02/03 编号的骨骼合成一条（后面括号里是合并了几根），
   一次调一组——捏脸主要用这个。想逐根微调就勾上 **细节（按编号）**
4. 名字已经翻成中文：`左` `右` `中` + 部位，例如
   `左上眼睑A`、`右鼻翼厚度`、`中法令纹沟`、`左咬肌`、`右下颌线`、`中喉结`；
   带 `12IPV` 的那一层会标成「（内层）」
5. 支持**搜索**（中英文都能搜）、**只看已改**、**部位筛选**
6. 选中一条（或一根）后照常拖 **缩放 / 旋转 / 位移**；集合模式下会把这组所有骨骼设成同一个值
7. **镜像到另一侧**：默认勾上，改左边会按骨架实测同步到右边（FACIAL_L_* <-> FACIAL_R_*），左右自动对称；
   勾选框右边会显示对应的另一侧骨骼名。集合模式下整组一起镜像
8. 这里改的就是「详细面板」里的同一份姿态数据——数值互通、自动保存一致，**不会多存一份**

> 建议：先按部位一轮一轮来（先眼睛、再鼻子、再嘴），改完一个部位点一下「只看已改」检查，
> 别一上来在 843 根骨骼里乱改。眉毛、睫毛卡片这类不在 FACIAL_ 里的，去「详细面板」按名字搜。

### 捏脸预设（单独保存）

捏脸页底部是**捏脸预设**区，和身体滑条预设、Locomotion、动画完全分开：

- 存的位置：<Win64>\UUEPBS Presets\Faces\<名字>.json
- 只存 FACIAL_ 面部骨骼的编辑；身体滑条、Locomotion 层、动画都不属于捏脸预设
- **保存**：填名字 → 「保存捏脸预设」（同名会覆盖）
- **加载**：下拉选一个 → 「加载」→ **只替换面部骨骼**，身体编辑原样保留
- **删除**：选中后「删除」
- 平时不手动保存也不会丢：面部编辑本来就在自动保存的 _last_session.json 里；
  捏脸预设是给你「一套脸型存多份、随时切换」用的

### 贴地（Auto Ground 页）

> 腿被拉长后脚会陷进地面，缩短后又会悬空——DLL 改的是最终姿态，骨盆还停在动画放的位置。
> 贴地把这个偏差补回去：按 `thigh → calf → foot` 找腿链，量出脚沉了多少，把整副姿态抬回去。

1. F6 → **贴地（Auto Ground）** 页
2. **Auto Ground on**：总开关，默认开
3. **额外抬升（厘米）**：唯一的滑条（-20 ~ +20），在算出来的抬升量上再加一点——腿还陷着就往正调，想压低就往负调
4. **Bend legs (two-bone IK)**：勾上后，抬升时用两骨 IK 把另一条腿也弯回地面（左右腿不对称、台阶 / 斜坡时另一只脚不悬空）。
   **默认关**——IK 会重新弯大腿 / 小腿，可能把你调好的腿型改掉，需要时再勾
5. 改完立即生效；改动存到 `UUEPBS Presets\_ground.json`，下次启动自动读回（优先于 `config.lua`）
6. 想回到 `config.lua` 的默认值：点 **清除保存的覆盖**（删掉 `_ground.json`，重启后生效）

> 页面顶部会显示当前有几个网格、几条腿链在算、当前抬升量。
> `_ground.json` 只是面板的配置存档，不会出现在预设列表里；贴地只改视觉，胶囊体不变。

---

## 判定逻辑（重要）

**移动状态**（`Scripts/main.lua` → `UUEPBS_LOCO.update`）

- 速度阈值（cm/s）：`< 30` = 待机，`< 300` = 行走，`< 700` = 奔跑，`≥ 700` = 冲刺
- 新状态需保持 120ms 才生效（去抖）
- 任何 montage 播放期间：**冻结状态**且**关闭叠层**

**过场动画（剧情 / 演出）**

- 过场判定：`PlayerController` 的 `bCinematicMode`（读不到时退回「视角目标变成相机类 actor」），另外长 montage（> 3 秒）也算
- 过场里**叠层继续生效**，并切到**专门的「过场」档**（武器类型下拉里第二项），状态固定「待机」。
  所以剧情演出可以单独调，不用跟任何一个武器档共用数值（`config.lua` → `LocomotionCutsceneContext`，
  设成 `"keep"` 则退回旧行为：沿用进过场前那一档）
- 新装的默认「过场」档是空的，过场里看起来和调之前一样；想让它生效就到 Locomotion 页选「过场」+「待机」调一遍
- 过场里游戏用的不是玩家本体，而是替身角色：**名字含 `BP_Seq_Hun` 的全部按玩家处理**（`config.lua` → `LocomotionCutsceneActor` 可改）
- 其它 `Seq_*` 是 NPC / 敌人，**永远不碰**；过场结束后替身自动从跟踪列表里移除

**当前调整对象**

1. 遍历角色身上挂的武器 actor（名字含 `Weapon`、`bHidden == false`）；全部挂在含 `Back` 的 socket 上 → **空手**档
2. 否则读**动画蓝图自己的 `WeaponType` 变量**。实测（PBZ）拿武器时它恒等于 `EWeaponType - 1`：

   | `AnimInstance.WeaponType` | 含义 |
   |---|---|
   | 0 | 刀（`Blade`） |
   | 1 | 双刀（`DoubleBlade`） |
   | 2 | 巨刃（`GreatBlade`） |
   | 3 | 手里没武器 |

3. 刚拔刀那一两帧蓝图值还没更新（仍是 3）→ 回退到「每把武器自己的类型」，来自收刀挂点名字，
   或用 `config.lua` 的 `LocomotionWeaponTypeOf` 手工指定
4. 再兜底：本次武器组合里学到的动作蒙太奇风格
5. 仍未知时，临时按武器名单独分一档（下拉里显示武器名），可在 `config.lua` 里指定类型

> 这套判定是**针对 PBZ 实测**的。换游戏时：
> - 速度阈值改 `config.lua`
> - 调整对象判定改 `main.lua` 的 `UUEPBS_LOCO.update`（`scan.weapon_type` 那一段），或改用游戏自己的变量
> - 排查时把 `LocomotionDebug` 设成 `true`，`UE4SS.log` 里会每 2 秒打印武器 actor / hidden / 挂点 / `WeaponType`

---

## 配置（`UUEPBS/Scripts/config.lua`）

| 键 | 默认 | 说明 |
|---|---|---|
| `MenuKey` | `"F6"` | 开关面板 |
| `RefreshKey` | `"F7"` | 重新扫描角色 / 重试姿态钩子 |
| `Language` | `"auto"` | 界面语言：`auto` / `en` / `zh`（也可在 Status 页切换） |
| `LocomotionEnabled` | `true` | 状态层总开关 |
| `LocomotionPollMs` | `150` | 状态采样间隔（毫秒） |
| `LocomotionIdleSpeed` | `30` | 待机上限（cm/s） |
| `LocomotionWalkSpeed` | `300` | 行走上限 |
| `LocomotionRunSpeed` | `700` | 奔跑上限，超过即冲刺 |
| `LocomotionBlendMs` | `250` | 过渡时长（毫秒，0 = 瞬切；窗口滑条可临时覆盖） |
| `LocomotionDebug` | `false` | 每 2 秒把武器 actor / hidden / 挂点 / `WeaponType` 打到 `UE4SS.log` |
| `LocomotionProbeStage` | `0` | 武器类型探测（诊断），0 = 关闭，1~5 逐步写更多属性清单 |
| `LocomotionProbeValueProps` | `{...}` | 探测时允许读值的属性名白名单 |
| `LocomotionWeaponTypeOf` | `{}` | 个别武器强制指定类型（仅兜底时用） |
| `AutoGround` | `true` | **自动贴地**总开关 |
| `AutoGroundMode` | `"dll"` | 自动贴地的做法：`dll` = 在姿态里抬升（默认）；`lua` = 脚本移动玩家网格（旧做法） |
| `AutoGroundExtraCm` | `0` | 在算出来的抬升量上再加多少厘米（+ 抬、− 压），按模型微调 |
| `AutoGroundMaxCm` | `1000` | 抬升上限（正负都算）；默认很大 = 不限制 |
| `AutoGroundLegIK` | `false` | 抬升后把另一条腿用两骨 IK 弯回地面（左右不对称、台阶上另一只脚不悬空）。**默认关**（IK 会重新弯大腿/小腿，可能改掉你调好的腿型）；面板「贴地」页勾上即可 |
| `AutoGroundIKOffsetX` / `Y` / `Z` | `0` | IK 目标落脚点偏移（厘米，分量空间；+Z 抬高落点 = 腿弯得少）。腿被 IK 拧变形时先调这个 |
| `AutoGroundIKMinCm` | `0` | 脚离目标小于这个距离就不做 IK；0 = 不设下限 |
| `AutoGroundIKMaxBendDeg` | `360` | 单条腿允许的额外旋转上限（度）；360 = 不限制 |
| `AutoGroundFollowPose` | `true` | 按实时骨骼位置跟随地形（台阶/斜坡）；`false` = 只用站立参考姿态 |
| `AutoGroundIntervalMs` | `16` | 实时抬升多久更新一次（毫秒） |
| `AutoGroundSmoothing` | `0` | 0~0.95，平滑抬升（减少抖动，略有延迟） |

原版的其它配置（`PresetFolderName`、`RestoreLastSession`、`StartupPreset`、`PollIntervalMs` 等）保持不变。

---

## 控制台命令

```
ubs loco               查看当前调整对象、移动状态、叠层开关
ubs loco reload        重新读取 _locomotion_*.json
ubs primary on|off     只改主网格体（修「比例被放大 2 倍」），立刻生效不用重启
ubs save <名字>        保存预设（含全部状态层数据）
ubs load <名字>        加载预设（含全部状态层数据）
```

### 关于「只改主网格体」

游戏里一个角色通常有好几具共享同一骨架的网格（主网格体、头、头发、围巾、发饰……）。
如果某具附属网格**不是跟着主网格体一起驱动**、而是有自己的一份 pose（例如 soul ver.R 为了做布料物理，
把需要物理的部分放到了围巾网格上），那么再给它套一次玩家的缩放就会叠成两倍——表现就是
「身体比例看起来比别的地方大了一倍」。

打开 `OnlyMainMesh`（默认开）后只改主网格体的 pose，比例就一致了。如果某个网格因此不再跟着滑条动，
把它关掉（`OnlyMainMesh = false` 或控制台 `ubs primary off`）。

---

## 文件说明

```
UUEPBS/
  enabled.txt
  native/
    UUEPBS.dll            ← 改版编译产物（原版 2.7.1 源码 + Locomotion 层 + 中文界面）
  Scripts/
    main.lua              ← 改版：调整对象/移动状态判定 + loco 上报 + 诊断探测
    config.lua            ← 改版：Locomotion* / Language 配置
    uuepbs_json.lua       ← 原版
    BoneDictionary.json   ← 原版
    GameProfiles/         ← 原版示例
source/                   ← 完整可编译源码（含改动）
Extras\Animations\blink.json ← 眨眼模板（复制到 UUEPBS Presets\Animations\ 即可用）
source-changes.diff       ← 相对原版 2.7.1 源码的差异
source-changes-stat.txt   ← 上面那个 diff 的统计
README-original.md        ← 原版 README（署名与免责声明）
```

---

## 从源码构建

需要 **CMake ≥ 3.22**、**Visual Studio 2022**（MSVC，x64）和 **Dear ImGui v1.92.1**：

```bat
cmake -B build -G "Visual Studio 17 2022" -A x64 -DIMGUI_DIR=<imgui-1.92.1 目录>
cmake --build build --config Release
```

产物：`build/Release/UUEPBS.dll`，复制到 `UUEPBS/native/UUEPBS.dll` 即可。
（也可以直接用 CMake 的 `-DUUEPBS_GAME_WIN64=<...>/Binaries/Win64` 让构建后自动复制。）

---

## 已知限制

- 状态层只作用于**玩家角色**，不给 NPC 用。
- 状态层和动画都只作用于**玩家角色**，不给 NPC 用。
- 动画里的「延迟节点」是每条轨道各自抽随机值，所以彼此独立、不会同步。
- 调整对象依赖游戏动画蓝图里的 `WeaponType` 变量；游戏大版本更新后如果这个变量改名/改语义，
  判定会退回到挂点/配置兜底，需要在 `main.lua` 的 `UUEPBS_LOCO.update` 里适配。
- 游戏更新后，原版的姿态钩子（`FinalizeBoneTransform`）可能需要重新定位；原版自带扫描器会自动重试，失败时看 `native\UUEPBS.log`。
- 只适合**单机/离线**。原版 README 的警告同样适用：不要用于有反作弊/联机要素的游戏。
- 切换时的过渡是在 DLL 里逐帧插值完成的；若觉得仍有轻微跳变，可以加大 `Blend (ms)`。
- 贴地只改**视觉**（骨骼姿态），胶囊体 / 碰撞不变；「额外抬升」把角色抬离地面后，脚可能悬空，靠腿部 IK 兜回来。
  腿部 IK 默认关，因为重新弯大腿 / 小腿可能改掉你调好的腿型；被拧变形时先调 `AutoGroundIKOffsetZ`（抬高落点 = 少弯）。

---

## 卸载

删除 `Mods\UUEPBS` 文件夹即可；或把 `native\UUEPBS.dll` 换回原版。

---

## 署名与许可

- 原版 **UUEPBS** © **XTGMods**（Nexus Mods）。本改版是个人修改，请勿以官方版本名义发布；建议转载时注明「基于 UUEPBS 2.7.1 的改版」并附上本 README、`CHANGES.md` 与 `source-changes.diff`。
- 本仓库新增与修改的代码以 **MIT** 发布（见 `LICENSE`）；来源、授权范围与转载要求的完整说明见 [`NOTICE.md`](NOTICE.md)。
- 内置 **Dear ImGui**（MIT），版权与许可全文见 `LICENSE-Dear-ImGui.txt`，需随分发保留。
- 本改版不包含 UE4SS 代码，运行依赖游戏已安装的 UE4SS。
- 使用风险自负：修改骨骼姿态可能影响布娃娃/物理表现，联机游戏请勿使用。

### 特别感谢

- **ranaragua**（soul ver.R 的作者）—— 「身体比例被放大 2 倍」这个问题是他主动在评论区帮忙定位的：
  游戏里一个角色有多具共享同一骨架的网格，他的布料物理做法让围巾网格也有了自己的 pose，
  于是缩放被套了两次。按他给出的思路（只改主网格体的 pose）改成了这一版的 `OnlyMainMesh`。
  定位过程与做法都是他无私分享的，在此致谢。
