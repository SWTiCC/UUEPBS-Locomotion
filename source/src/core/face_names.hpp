// UUEPBS - 面部骨骼的命名与分组（捏脸面板用）
//
// 游戏的捏脸骨骼统一带 FACIAL_ 前缀，格式是：
//   FACIAL_<L|R|C>_[12IPV_]<部位><编号>
// 例如 FACIAL_L_12IPV_EyelidUpperA2 = 左上眼睑A 第2层。
//
// 这里只做两件事：把名字拆成「左右 + 部位 + 编号 + 是否 12IPV 内层」，
// 再给出中文/英文显示名和分组键。真正的姿态编辑仍然走原来的 EditBook，
// 所以捏脸面板改的就是「详细面板」里同一份数据。
#pragma once

#include <string>
#include <string_view>

namespace uuepbs
{
    struct FaceBoneInfo
    {
        std::string region{};   // 分组键（head / forehead / hair / ...）
        std::string region_en{}; // 分组英文名
        std::string region_zh{}; // 分组中文名
        std::string token{};    // 部位原词（英文，如 EyelidUpperA）
        std::string label_en{}; // 显示用英文名
        std::string label_zh{}; // 显示用中文名
        // 同一组（去掉末尾编号）的名字与键：比如 FACIAL_L_HairA1..6 共用「左发际A」
        std::string group_key{};
        std::string group_en{};
        std::string group_zh{};
        char side{0};           // 'L' / 'R' / 'C'，0 = 名字里没有
        bool inner{false};      // 带 12IPV_ 中间层
        int index{0};           // 末尾编号，0 = 没有
    };

    // 解析面部骨骼名；不是 FACIAL_ 开头的返回 false。
    bool face_bone_info(std::string_view bone, FaceBoneInfo& out);

    // 分组顺序（给面板按固定顺序列出用）
    int face_region_count();
    std::string face_region_key(int index);
    std::string face_region_en(int index);
    std::string face_region_zh(int index);
} // namespace uuepbs
