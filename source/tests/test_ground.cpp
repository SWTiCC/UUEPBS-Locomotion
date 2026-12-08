// 自动贴地（DLL 版）离线验证：合成一副骨架，把小腿"拉长"看脚有没有沉下去、抬升后有没有回到原位。
#include "../src/core/sculpt.hpp"

#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

using namespace uuepbs;

static int failures = 0;

static void check(bool ok, const char* what, double got, double want, double tol)
{
    const bool pass = ok && std::fabs(got - want) <= tol;
    if (!pass)
    {
        ++failures;
    }
    std::printf("%s %-46s got %9.4f  want %9.4f (tol %.4f)\n", pass ? "[ok]  " : "[FAIL]", what, got, want, tol);
}

static Xform at(double x, double y, double z)
{
    Xform t = xf::identity();
    t.pos[0] = x;
    t.pos[1] = y;
    t.pos[2] = z;
    return t;
}

int main()
{
    const std::vector<std::string> names = {"root", "pelvis", "spine", "thigh_l", "calf_l", "foot_l", "ball_l",
                                            "thigh_r", "calf_r", "foot_r", "ball_r", "head"};
    const std::vector<int32_t> parents = {-1, 0, 1, 1, 3, 4, 5, 1, 7, 8, 9, 2};

    std::vector<Xform> pose;
    pose.push_back(at(0, 0, 0));     // root
    pose.push_back(at(0, 0, 90));    // pelvis
    pose.push_back(at(0, 0, 150));   // spine
    pose.push_back(at(10, 0, 90));   // thigh_l
    pose.push_back(at(10, 0, 50));   // calf_l
    pose.push_back(at(10, 0, 10));   // foot_l
    pose.push_back(at(10, 15, 5));   // ball_l
    pose.push_back(at(-10, 0, 90));  // thigh_r
    pose.push_back(at(-10, 0, 50));  // calf_r
    pose.push_back(at(-10, 0, 10));  // foot_r
    pose.push_back(at(-10, 15, 5));  // ball_r
    pose.push_back(at(0, 0, 160));   // head

    EditBook book;
    for (const char* bone : {"calf_l", "calf_r"})
    {
        BoneEdit e;
        e.axis[2] = 1.25; // 沿小腿的 Z 拉长 25%：脚往下沉 10 cm
        book.emplace(fold_case(bone), EditEntry{bone, e});
    }

    // 1) 关闭贴地：脚沉下去
    {
        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        check(sc.ground_legs() == 2, "legs found", sc.ground_legs(), 2, 0);
        sc.bind(book, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        check(true, "ground off: foot_l z sinks", p[5].pos[2], 0.0, 0.01);
        check(true, "ground off: pelvis stays", p[1].pos[2], 90.0, 0.01);
    }

    // 2) 打开贴地：整副姿态抬回 10 cm
    {
        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        GroundOptions g;
        g.on = true;
        sc.set_ground(g);
        sc.bind(book, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        // 脚掌（ball）是接地点：两条腿都拉长 25% 后脚掌沉了 11.25 cm，身体抬 11.25 cm 让脚掌回到原位
        // （腿是直的，IK 不需要弯；脚踝停在 11.25 = 原 10 + 脚掌偏移多出来的 1.25）。
        check(true, "ground+ik: ball_l back to 5", p[6].pos[2], 5.0, 0.01);
        check(true, "ground+ik: ball_r back to 5", p[10].pos[2], 5.0, 0.01);
        check(true, "ground+ik: foot_l = 11.25", p[5].pos[2], 11.25, 0.01);
        check(true, "ground+ik: foot_r = 11.25", p[9].pos[2], 11.25, 0.01);
        check(true, "ground+ik: pelvis lifted", p[1].pos[2], 101.25, 0.01);
        check(std::fabs(sc.ground_lift() - 11.25) < 0.01, "reported lift", sc.ground_lift(), 11.25, 0.01);
    }

    // 3) 补偿量与上限
    {
        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        GroundOptions g;
        g.on = true;
        g.leg_ik = false;  // 只测抬升本身（不含 IK）
        g.extra_cm = -4.0; // 少抬 4 cm
        g.max_cm = 6.0;    // 但最多 6 cm
        sc.set_ground(g);
        sc.bind(book, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        check(true, "extra -4 + max 6 => lift 6", sc.ground_lift(), 6.0, 0.01);
        check(true, "foot_l ends at 6", p[5].pos[2], 6.0, 0.01);
    }

    // 4) 关闭贴地后撤销：再来一帧应该回到没有抬升
    {
        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        GroundOptions g;
        g.on = true;
        sc.set_ground(g);
        sc.bind(book, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        GroundOptions off;
        off.on = false;
        sc.set_ground(off);
        sc.bind(book, 2);
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        check(true, "ground off again: foot sinks", p[5].pos[2], 0.0, 0.01);
        check(true, "ground off again: pelvis back", p[1].pos[2], 90.0, 0.01);
    }

    // 5) 只拉长左腿：抬升后右腿会悬空，两骨 IK 应该把它弯回地面
    {
        EditBook one;
        BoneEdit e;
        e.axis[2] = 1.25;
        one.emplace(fold_case("calf_l"), EditEntry{"calf_l", e});

        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        GroundOptions g;
        g.on = true;
        g.leg_ik = true;
        sc.set_ground(g);
        sc.bind(one, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        // 只拉长左腿：右腿（长度 80）顶住抬升上限，所以身体不抬；左腿（长度 90）用 IK 弯下来贴地。
        check(true, "asymmetric: left ball back to 5", p[6].pos[2], 5.0, 0.02);
        check(true, "asymmetric: right ball back to 5", p[10].pos[2], 5.0, 0.02);
        check(true, "asymmetric: left ankle at 11.25", p[5].pos[2], 11.25, 0.05);
        check(true, "asymmetric: right ankle at 10", p[9].pos[2], 10.0, 0.05);
        check(std::fabs(sc.ground_lift()) < 0.01, "asymmetric: lift 0", sc.ground_lift(), 0.0, 0.01);
        const double l1 = std::sqrt(std::pow(p[4].pos[0] - p[3].pos[0], 2) + std::pow(p[4].pos[1] - p[3].pos[1], 2) +
                                    std::pow(p[4].pos[2] - p[3].pos[2], 2));
        const double l2 = std::sqrt(std::pow(p[5].pos[0] - p[4].pos[0], 2) + std::pow(p[5].pos[1] - p[4].pos[1], 2) +
                                    std::pow(p[5].pos[2] - p[4].pos[2], 2));
        check(true, "IK keeps thigh length (40)", l1, 40.0, 0.01);
        check(true, "IK keeps calf length (50)", l2, 50.0, 0.01);
    }

    // 6) IK 目标偏移：+Z 抬高落点，脚踝应该停在 目标 + 偏移
    {
        EditBook one;
        BoneEdit e;
        e.axis[2] = 1.25;
        one.emplace(fold_case("calf_l"), EditEntry{"calf_l", e});

        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        GroundOptions g;
        g.on = true;
        g.leg_ik = true;
        g.ik_offset[2] = 5.0;
        sc.set_ground(g);
        sc.bind(one, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        check(true, "ik offset +5: left ankle 11.25+5", p[5].pos[2], 16.25, 0.15);
        check(true, "ik offset +5: right ankle 10+5", p[9].pos[2], 15.0, 0.15);
    }

    // 7) 最小误差：脚离目标很近时不做 IK（保留腿型）
    {
        EditBook small;
        BoneEdit e;
        e.axis[2] = 1.002; // 几乎不动
        small.emplace(fold_case("calf_l"), EditEntry{"calf_l", e});

        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        GroundOptions g;
        g.on = true;
        g.leg_ik = true;
        g.ik_min_cm = 5.0; // 误差远小于 5 cm
        sc.set_ground(g);
        sc.bind(small, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        const double l1 = std::sqrt(std::pow(p[4].pos[0] - p[3].pos[0], 2) + std::pow(p[4].pos[1] - p[3].pos[1], 2) +
                                    std::pow(p[4].pos[2] - p[3].pos[2], 2));
        check(true, "ik min: left leg untouched (l1=40)", l1, 40.0, 0.01);
    }

    // 8) 弯曲上限：需要弯很多时跳过，保留编辑后的腿型
    {
        EditBook one;
        BoneEdit e;
        e.axis[2] = 1.25;
        one.emplace(fold_case("calf_l"), EditEntry{"calf_l", e});

        RigSculptor sc;
        std::string why;
        sc.set_skeleton(names, parents, &why);
        GroundOptions g;
        g.on = true;
        g.leg_ik = true;
        g.ik_max_bend_deg = 1.0; // 任何真实修正都超过 1°
        sc.set_ground(g);
        sc.bind(one, 1);
        std::vector<Xform> p = pose;
        sc.apply(p.data(), static_cast<int32_t>(p.size()));
        check(true, "ik bend cap: left ankle stays edited", p[5].pos[2], 0.0, 0.05);
    }

    std::printf(failures == 0 ? "\nALL PASS\n" : "\n%d FAILURE(S)\n", failures);
    return failures == 0 ? 0 : 1;
}