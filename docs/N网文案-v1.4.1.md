# N 网文案更新（v1.4.1，2026-11-13）

本文件是这次发布**要改到 N 网页面上的几段文字**，按位置分好，直接复制粘贴。
完整描述见同目录 `说明-中文.md`（中文）和 `说明-英文.md`（英文）。

---

## 1. 标题（不用改）

```
UUEPBS - Locomotion Layers
```

---

## 2. 简短简介（Short description）

**英文（230 字符，限制约 255）**

```
Unofficial UUEPBS fork: per-animation-set bone offset layers (unarmed/blade/double blade/great blade x idle/walk/run/sprint), a procedural timeline for blinks, a face sculpting tab with mirroring, Chinese UI, and cutscene support.
```

**中文（97 字符）**

```
基于 UUEPBS 2.7.1 的非官方改版：按动作模组分档叠加骨骼偏移（空手/刀/双刀/巨刃 × 待机/行走/奔跑/冲刺），外加程序化时间轴（眨眼）、捏脸面板（含镜像）与过场支持，带中文界面。
```

---

## 3. 更新日志（Changelog 栏）

**中文**

```
v1.4.1（2026-11-13）
- 修正：过场里头部穿模（头部只应用面部骨骼，身体比例不再套到头上）。
- 新增：捏脸（Face）面板 —— 843 根面部骨骼按 12 个部位分组、名字中文化；集合调整（同部位 01/02/03 合并成一条）+ 细节模式；镜像到另一侧（按骨架实测，左右对称）。
- 新增：捏脸预设 —— 单独存 UUEPBS Presets\Faces\<名字>.json，加载只替换面部、不动身体，和身体预设 / Locomotion / 动画完全分开。
- 修正：只改主网格体时漏掉了头部网格，导致脸型骨骼不生效；现在头部通过 AlwaysEditMeshes 始终参与修改。
- 之前几版的内容都在：过场专用档、动画按移动状态生效、只改主网格体（身体 2 倍缩放修复）。
```

**英文**

```
v1.4.1 (2026-11-13)
- Fixed: head clipping in cutscenes (the head now takes face bones only; body proportions are no longer applied to it).
- Added: Face sculpting tab - 843 facial bones grouped into 12 regions with readable names; collection mode (numbered bones of the same part merged into one entry) + detail mode; mirror to the other side (measured from the skeleton, so left/right stay symmetric).
- Added: face presets - saved separately to UUEPBS Presets\Faces\<name>.json; loading replaces only the face, body edits stay untouched. Fully separate from body presets / locomotion / animations.
- Fixed: "main mesh only" excluded the head mesh, so facial bones did nothing; the head is now always included via AlwaysEditMeshes.
- Everything from the previous builds is still there: dedicated Cutscene context, per-animation movement-state filter, main-mesh-only (2x body scaling fix).
```

---

## 4. 长描述里要改的地方

英文页面（`说明-英文.md` 整篇，或按小节替换）：

- **What you get** 里已经加了三条：face sculpting tab、face presets、main mesh only（含头部例外）
- 新增小节：**Face sculpting (Face tab)** + **Face presets (saved separately)**
- **How the game decides…** 里补了 **Cutscene** 一条
- **Troubleshooting** 补了 *Face edits do nothing*
- **Changelog / Credits** 已是最新

中文页面（`说明-中文.md`）：结构同上，新增「捏脸（Face 页）」与「更新日志」两节。

---

## 5. 包怎么选（v1.4 起分三种）

| 包 | 内容 | 用途 |
|---|---|---|
| `... v1.4.1 mm.zip`（0.97 MB） | **只有 `UUEPBS` 文件夹** | **N 网主文件 / mod 管理器安装**（管理器只认这一个文件夹） |
| `... v1.4.1 nw.zip`（0.99 MB） | `UUEPBS` + README/CHANGES/CREDITS | 手动解压、想看说明的用户（可选文件） |
| `... v1.4.1.zip`（1.49 MB） | 上面 + 完整源码 + diff + Extras | 源码/核对用（可选文件） |

> 三个包都**不再包含任何预设**（`UUEPBS Presets` 是玩家自己的数据，装进去会覆盖他们调好的数值）。

## 6. 上传前要确认

- [ ] 主文件用 `UUEPBS-2.7.1-Locomotion v1.4.1 mm.zip`
- [ ] 可选文件挂 `... nw.zip`（含说明）和 `... zip`（含源码）
- [ ] 版本号写 `v1.4.1`
- [ ] Changelog 粘第 3 段
- [ ] Short description 粘第 2 段
- [ ] 页面截图补一张捏脸页（集合列表 + 镜像勾选 + 预设区）
- [ ] 关系仍关联原版 UUEPBS（mod 622），并保留 GitHub 源码链接
