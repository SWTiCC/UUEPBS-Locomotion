# N 网更新文案（v1.4.2，2026-12-05）

简短版，直接粘到 Nexus 的 Changelog 栏即可。详细说明与回复模板见 `中英对照-v1.4.2.md`。

---

## 中文

```
v1.4.2（2026-12-05）
- 新增：自动贴地。腿拉长后脚不再插进地面、缩短后不再悬空。DLL 在每帧的最终姿态里按脚沉了多少抬升整副姿态，可选用两骨 IK 把另一条腿弯回地面；左右腿不对称、台阶/斜坡都跟得上，过场替身也生效。只改视觉，碰撞胶囊不变。
- 新增：贴地页（F6 → 贴地）。贴地 / 腿部 IK 两个开关 + 一个「额外抬升（厘米）」滑条，默认开启、不设抬升上限；改动立即生效并保存，下次启动继续用，可一键清除覆盖。
- 修正：贴地的设置文件 `_ground.json` 不再出现在预设列表里。
- 修正：贴地页与形变面板的部分中文文案没生效（会显示英文），现在都正常显示中文；贴地页提示改成如实的「改动立即生效并保存」。
- 保留：捏脸面板（集合调整 / 细节 / 镜像 / 独立预设）、1.4.1 的过场头部穿模修正。
```

## English

```
v1.4.2 (2026-12-05)
- Added: Auto Ground. Longer legs no longer sink the feet into the floor and shorter ones no longer make them float. Inside the final pose the DLL lifts the whole pose by how far the feet sank, and can bend the other leg back onto the ground with a two-bone IK; asymmetric legs, stairs and slopes all work, cutscene stand-ins included. Visual only - the collision capsule is unchanged.
- Added: Auto Ground tab (F6 -> Auto Ground). On/off + leg IK switches and a single "Extra lift (cm)" slider; on by default with no lift cap; changes apply immediately and are saved for the next launch, with a one-click reset.
- Fixed: the Auto Ground settings file `_ground.json` no longer shows up in the preset list.
- Fixed: a few Chinese strings in the Auto Ground tab and the morph panel fell back to English; they now display in Chinese, and the Auto Ground footer note says that changes apply immediately and are saved.
- Kept from 1.4.1: the face sculpting tab (collection / detail / mirror / presets) and the cutscene head-clipping fix.
```

---

## 文件（主文件仍用 mm 包）

| 文件 | 大小 | 用途 |
|---|---|---|
| `UUEPBS-2.7.1-Locomotion v1.4.2 mm.zip` | 1.00 MB | **主文件**（只有 `UUEPBS/`，mod 管理器用） |
| `UUEPBS-2.7.1-Locomotion v1.4.2 nw.zip` | 1.02 MB | 可选：含 README / CHANGES / CREDITS |
| `UUEPBS-2.7.1-Locomotion v1.4.2.zip` | 1.54 MB | 可选：完整源码 + diff + Extras |

版本号写 **v1.4.2**。
