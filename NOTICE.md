# 版权与来源说明 / Notice

## 这是什么 / What this is

本仓库是 **XTGMods** 的 **UUEPBS 2.7.1**（Universal Unreal Engine Player Body Sliders）的**非官方改版**，
不是原作者发布的版本，也没有得到原作者背书。

This repository is an **unofficial fork** of **UUEPBS 2.7.1** by **XTGMods**.
It is not an official release and is not endorsed by the original author.

- 原版 / Upstream: <https://www.nexusmods.com/phantombladezero/mods/622>
- 原版源码与发布页: <https://github.com/XTGMods/UUEPBS/releases>
- 原版 README 保留在 [`README-original.md`](README-original.md)

## 许可范围 / License scope

- 本改版新增与修改的代码：**MIT**，见 [`LICENSE`](LICENSE)。
- 原版 UUEPBS 的代码与资源：版权归 **XTGMods** 所有，本仓库不改变其授权状态。
- 第三方 **Dear ImGui**：MIT，见 [`LICENSE-Dear-ImGui.txt`](LICENSE-Dear-ImGui.txt)；
  分发的 DLL 静态链接了它，必须随包保留该许可文本。

## 转载与分发 / Redistribution

转载或分流时请：

1. 注明「基于 XTGMods 的 UUEPBS 2.7.1 的改版」，不要冒充官方版本；
2. 保留 `README-original.md`、`LICENSE`、`LICENSE-Dear-ImGui.txt`、`CREDITS.txt`；
3. 附上 `CHANGES.md` 与 `source-changes.diff`，方便原作者和用户核对改动。

## 致谢 / Credits

- **XTGMods** —— 原版 UUEPBS 2.7.1。
- **ranaragua**（soul ver.R 作者）—— 指出「身体比例被放大 2 倍」的根因（多具共享同一骨架的网格各自被套一次缩放），
  并分享了「只改主网格体 pose」的做法，本版的 `OnlyMainMesh` 据此实现。
- **Dear ImGui** © Omar Cornut。

## 免责声明 / Disclaimer

仅用于单机 / 离线游戏；请勿用于带反作弊或联机要素的游戏。
修改骨骼姿态可能影响物理与布娃娃表现，使用风险自负。
