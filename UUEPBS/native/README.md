# native/ — 这里放编好的 UUEPBS.dll

仓库不带二进制文件，所以这个目录在仓库里是空的（只有这份说明）。
把编好的 `UUEPBS.dll` 放到这里，游戏才能加载：

```
UUEPBS/
    enabled.txt
    native/UUEPBS.dll      ← 由 source/ 编译得到，或取发布包里的构建
    Scripts/main.lua
    Scripts/config.lua
```

自己编译：

```bat
cmake -B build -G "Visual Studio 17 2022" -A x64 -DIMGUI_DIR=<imgui-1.92.1 目录>
cmake --build build --config Release
```

产物在 `build/Release/UUEPBS.dll`，复制到这里并改名为 `UUEPBS.dll` 即可。
详细说明见仓库根目录的 `README.md`「从源码构建」一节。
