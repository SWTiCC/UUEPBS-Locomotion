#include "face_names.hpp"

#include <cctype>
#include <cstdlib>
#include <vector>

namespace uuepbs
{
    namespace
    {
        struct Region
        {
            const char* key;
            const char* en;
            const char* zh;
        };

        // 固定顺序：从头顶往下，符合捏脸时的直觉
        const Region kRegions[] = {
            {"head", "Head", "颅顶与面部根"},
            {"forehead", "Forehead", "额头"},
            {"hair", "Hairline", "发际"},
            {"sideburn", "Temple / Sideburns", "太阳穴与鬓角"},
            {"ear", "Ears", "耳朵"},
            {"eye", "Eyes", "眼睛"},
            {"nose", "Nose", "鼻子"},
            {"mouth", "Mouth", "嘴与口腔"},
            {"cheek", "Cheeks", "面颊"},
            {"jaw", "Jaw", "下颌"},
            {"chin", "Chin", "下巴"},
            {"neck", "Neck", "脖子"},
        };
        constexpr int kRegionCount = static_cast<int>(sizeof(kRegions) / sizeof(kRegions[0]));

        struct Token
        {
            const char* token;
            const char* region;
            const char* en;
            const char* zh;
        };

        // 91 个部位词（从 Hun 骨架实际用到的名字里统计出来的）
        const Token kTokens[] = {
            {"FacialRoot", "head", "Facial Root", "面部根"},
            {"Skull", "head", "Skull", "颅顶"},

            {"ForeheadSkin", "forehead", "Forehead Skin", "额头（皮）"},
            {"Forehead", "forehead", "Forehead", "额头"},
            {"ForeheadIn", "forehead", "Inner Forehead", "额头内"},
            {"ForeheadInA", "forehead", "Inner Forehead A", "额头内A"},
            {"ForeheadInB", "forehead", "Inner Forehead B", "额头内B"},
            {"ForeheadInSkin", "forehead", "Inner Forehead Skin", "额头内（皮）"},
            {"ForeheadMid", "forehead", "Mid Forehead", "额中"},
            {"ForeheadMidSkin", "forehead", "Mid Forehead Skin", "额中（皮）"},
            {"ForeheadOut", "forehead", "Outer Forehead", "额头外"},
            {"ForeheadOutA", "forehead", "Outer Forehead A", "额头外A"},
            {"ForeheadOutB", "forehead", "Outer Forehead B", "额头外B"},
            {"ForeheadOutSkin", "forehead", "Outer Forehead Skin", "额头外（皮）"},

            {"Hair", "hair", "Hairline", "发际"},
            {"HairA", "hair", "Hairline A", "发际A"},
            {"HairB", "hair", "Hairline B", "发际B"},
            {"HairC", "hair", "Hairline C", "发际C"},

            {"Sideburn", "sideburn", "Sideburn", "鬓角"},
            {"Temple", "sideburn", "Temple", "太阳穴"},

            {"Ear", "ear", "Ear", "耳朵"},

            {"Eye", "eye", "Eye", "眼睛"},
            {"EyeParallel", "eye", "Eye Parallel", "眼平行"},
            {"EyeCornerInner", "eye", "Inner Eye Corner", "内眼角"},
            {"EyeCornerOuter", "eye", "Outer Eye Corner", "外眼角"},
            {"EyeCornerO", "eye", "Eye Corner O", "眼角O"},
            {"EyelidUpperA", "eye", "Upper Eyelid A", "上眼睑A"},
            {"EyelidUpperB", "eye", "Upper Eyelid B", "上眼睑B"},
            {"EyelidUpperFurrow", "eye", "Eyelid Crease", "双眼皮褶"},
            {"EyelidLowerA", "eye", "Lower Eyelid A", "下眼睑A"},
            {"EyelidLowerB", "eye", "Lower Eyelid B", "下眼睑B"},
            {"EyelashesUpperA", "eye", "Upper Lashes A", "上睫毛A"},
            {"EyelashesCornerOuter", "eye", "Outer Lash Corner", "外睫毛角"},
            {"EyesackU", "eye", "Eye Bag U", "眼袋U"},
            {"EyesackL", "eye", "Eye Bag L", "眼袋L"},
            {"EyesackUpper", "eye", "Upper Eye Bag", "上眼袋"},
            {"EyesackLower", "eye", "Lower Eye Bag", "下眼袋"},
            {"Pupil", "eye", "Pupil", "瞳孔"},

            {"Nose", "nose", "Nose", "鼻子"},
            {"NoseBridge", "nose", "Nose Bridge", "鼻梁"},
            {"NoseUpper", "nose", "Upper Nose", "鼻上部"},
            {"NoseLower", "nose", "Lower Nose", "鼻下部"},
            {"NoseTip", "nose", "Nose Tip", "鼻尖"},
            {"NoseL", "nose", "Nose L", "鼻(L)"},
            {"Nostril", "nose", "Nostril", "鼻翼"},
            {"NostrilThickness", "nose", "Nostril Thickness", "鼻翼厚度"},
            {"NasolabialF", "nose", "Nasolabial F", "法令纹前"},
            {"NasolabialB", "nose", "Nasolabial B", "法令纹后"},
            {"NasolabialBulge", "nose", "Nasolabial Bulge", "法令纹鼓包"},
            {"NasolabialFurrow", "nose", "Nasolabial Furrow", "法令纹沟"},

            {"LipUpper", "mouth", "Upper Lip", "上唇"},
            {"LipUpperOuter", "mouth", "Upper Lip Outer", "上唇外"},
            {"LipUpperSkin", "mouth", "Upper Lip Skin", "上唇（皮）"},
            {"LipUpperOuterSkin", "mouth", "Upper Lip Outer Skin", "上唇外（皮）"},
            {"LipLower", "mouth", "Lower Lip", "下唇"},
            {"LipLowerOuter", "mouth", "Lower Lip Outer", "下唇外"},
            {"LipLowerSkin", "mouth", "Lower Lip Skin", "下唇（皮）"},
            {"LipLowerOuterSkin", "mouth", "Lower Lip Outer Skin", "下唇外（皮）"},
            {"LipCorner", "mouth", "Lip Corner", "嘴角"},
            {"LowerLipRotation", "mouth", "Lower Lip Rotation", "下唇旋转"},
            {"MouthUpper", "mouth", "Upper Mouth", "口腔上"},
            {"MouthLower", "mouth", "Lower Mouth", "口腔下"},
            {"MouthInteriorUpper", "mouth", "Upper Mouth Interior", "口腔内上"},
            {"MouthInteriorLower", "mouth", "Lower Mouth Interior", "口腔内下"},
            {"TeethUpper", "mouth", "Upper Teeth", "上牙"},
            {"TeethLower", "mouth", "Lower Teeth", "下牙"},
            {"Tongue", "mouth", "Tongue", "舌头"},
            {"TongueUpper", "mouth", "Upper Tongue", "舌上"},
            {"TongueLower", "mouth", "Lower Tongue", "舌下"},
            {"TongueSide", "mouth", "Tongue Side", "舌侧"},

            {"CheekInner", "cheek", "Inner Cheek", "面颊内"},
            {"CheekOuter", "cheek", "Outer Cheek", "面颊外"},
            {"CheekLower", "cheek", "Lower Cheek", "面颊下"},
            {"CheekL", "cheek", "Cheek L", "面颊L"},

            {"Jaw", "jaw", "Jaw", "下颌"},
            {"Jawline", "jaw", "Jawline", "下颌线"},
            {"JawBulge", "jaw", "Jaw Bulge", "下颌鼓包"},
            {"JawRecess", "jaw", "Jaw Recess", "下颌凹"},
            {"Masseter", "jaw", "Masseter", "咬肌"},

            {"Chin", "chin", "Chin", "下巴"},
            {"ChinS", "chin", "Chin S", "下巴S"},
            {"ChinSide", "chin", "Chin Side", "下巴侧"},
            {"UnderChin", "chin", "Under Chin", "下巴下"},

            {"Neck1Root", "neck", "Neck Root 1", "脖根1"},
            {"Neck2Root", "neck", "Neck Root 2", "脖根2"},
            {"NeckA", "neck", "Neck A", "脖子A"},
            {"NeckB", "neck", "Neck B", "脖子B"},
            {"NeckBackA", "neck", "Nape A", "后颈A"},
            {"NeckBackB", "neck", "Nape B", "后颈B"},
            {"AdamsA", "neck", "Adam's Apple A", "喉结A"},
            {"AdamsApple", "neck", "Adam's Apple", "喉结"},
        };
        constexpr int kTokenCount = static_cast<int>(sizeof(kTokens) / sizeof(kTokens[0]));

        const Token* find_token(std::string_view token)
        {
            for (int i = 0; i < kTokenCount; ++i)
            {
                if (token == kTokens[i].token)
                {
                    return &kTokens[i];
                }
            }
            return nullptr;
        }

        const Region* find_region(std::string_view key)
        {
            for (int i = 0; i < kRegionCount; ++i)
            {
                if (key == kRegions[i].key)
                {
                    return &kRegions[i];
                }
            }
            return nullptr;
        }

        std::string side_word_en(char side)
        {
            switch (side)
            {
            case 'L':
                return "Left ";
            case 'R':
                return "Right ";
            case 'C':
                return "Center ";
            default:
                return {};
            }
        }

        std::string side_word_zh(char side)
        {
            switch (side)
            {
            case 'L':
                return "左";
            case 'R':
                return "右";
            case 'C':
                return "中";
            default:
                return {};
            }
        }
    } // namespace

    bool face_bone_info(std::string_view bone, FaceBoneInfo& out)
    {
        const std::string upper = [&bone]()
        {
            std::string text(bone);
            for (char& c : text)
            {
                c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
            }
            return text;
        }();
        if (upper.rfind("FACIAL_", 0) != 0)
        {
            return false;
        }

        std::string rest(bone.substr(7));
        out = FaceBoneInfo{};
        if (rest.size() >= 2 && (rest[0] == 'L' || rest[0] == 'R' || rest[0] == 'C') && rest[1] == '_')
        {
            out.side = rest[0];
            rest.erase(0, 2);
        }
        if (rest.rfind("12IPV_", 0) == 0)
        {
            out.inner = true;
            rest.erase(0, 6);
        }
        // 末尾数字 = 编号
        size_t digits = 0;
        while (digits < rest.size() && std::isdigit(static_cast<unsigned char>(rest[rest.size() - 1 - digits])))
        {
            ++digits;
        }
        if (digits > 0)
        {
            out.index = std::atoi(rest.c_str() + (rest.size() - digits));
            rest.erase(rest.size() - digits);
        }
        out.token = rest;

        const Token* token = find_token(rest);
        if (token != nullptr)
        {
            const Region* region = find_region(token->region);
            out.region = token->region;
            out.region_en = region != nullptr ? region->en : token->region;
            out.region_zh = region != nullptr ? region->zh : token->region;
            out.label_en = side_word_en(out.side) + token->en;
            out.label_zh = side_word_zh(out.side) + token->zh;
        }
        else
        {
            // 没收录的名字：归到「其它」，显示原名，别丢
            out.region = "other";
            out.region_en = "Other";
            out.region_zh = "其它";
            out.label_en = side_word_en(out.side) + rest;
            out.label_zh = side_word_zh(out.side) + rest;
        }
        // 集合名：不带编号、不带「内层」后缀，用来把 01/02/03 合成一组
        out.group_en = out.label_en;
        out.group_zh = out.label_zh;
        out.group_key = std::string(1, out.side) + "|" + out.token + (out.inner ? "|ipv" : "");
        if (out.inner)
        {
            out.label_en += " (layer)";
            out.label_zh += "（内层）";
        }
        if (out.index > 0)
        {
            out.label_en += " " + std::to_string(out.index);
            out.label_zh += std::to_string(out.index);
        }
        return true;
    }

    int face_region_count()
    {
        return kRegionCount;
    }

    std::string face_region_key(int index)
    {
        return index >= 0 && index < kRegionCount ? kRegions[index].key : std::string();
    }

    std::string face_region_en(int index)
    {
        return index >= 0 && index < kRegionCount ? kRegions[index].en : std::string();
    }

    std::string face_region_zh(int index)
    {
        return index >= 0 && index < kRegionCount ? kRegions[index].zh : std::string();
    }
} // namespace uuepbs
