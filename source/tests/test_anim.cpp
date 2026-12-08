// 离线测试：时间轴求值 + 动画 JSON 读写（不依赖游戏）。
#include "core/anim.hpp"
#include "core/presets.hpp"

#include <cmath>
#include <cstdio>
#include <fstream>
#include <string>

using namespace uuepbs;

static int failures = 0;

static void expect_near(const char* what, double got, double want, double epsilon = 1e-6)
{
    if (std::fabs(got - want) > epsilon)
    {
        std::printf("FAIL %s: got %.6f want %.6f\n", what, got, want);
        ++failures;
    }
    else
    {
        std::printf("ok   %s: %.4f\n", what, got);
    }
}

int main(int argc, char** argv)
{
    // ---- 1) 一条眨眼轨道：延迟 1s → 闭眼 0.2s（线性到 -10 度）→ 睁眼 0.2s ----
    AnimTrack track;
    track.bones = {"upperlid_l", "upperlid_r"};
    AnimNode wait;
    wait.kind = AnimNodeKind::Delay;
    wait.random = false;
    wait.wait = 1.0;
    AnimNode close;
    close.kind = AnimNodeKind::Move;
    close.duration = 0.2;
    close.ease = Ease::Linear;
    close.target.turn[0] = -10.0;
    AnimNode open;
    open.kind = AnimNodeKind::Move;
    open.duration = 0.2;
    open.ease = Ease::Linear;
    open.target.turn[0] = 0.0;
    track.nodes = {wait, close, open};

    TrackRuntime runtime;
    BoneEdit value = anim_track_advance(track, runtime, 0.5);
    expect_near("等待中（0.5s）", value.turn[0], 0.0);
    value = anim_track_advance(track, runtime, 0.6); // 1.1s：闭眼走了 0.1/0.2
    expect_near("闭眼中（1.1s）", value.turn[0], -5.0);
    value = anim_track_advance(track, runtime, 0.2); // 1.3s：睁眼走了 0.1/0.2
    expect_near("睁眼中（1.3s）", value.turn[0], -5.0);
    value = anim_track_advance(track, runtime, 0.2); // 1.5s：睁眼完成
    expect_near("睁眼完成（1.5s）", value.turn[0], 0.0);
    value = anim_track_advance(track, runtime, 0.5); // 2.0s：回到循环开头的延迟
    expect_near("循环回延迟（2.0s）", value.turn[0], 0.0);

    // 一次性（不循环）时应该停在最后一个目标值上
    track.loop = false;
    TrackRuntime once;
    value = anim_track_advance(track, once, 5.0);
    expect_near("不循环跑完", value.turn[0], 0.0);
    expect_near("不循环标记 finished", once.finished ? 1.0 : 0.0, 1.0);

    // ---- 2) 随机延迟在不同循环里应该抽到不同值（大概率） ----
    AnimTrack random_track;
    random_track.bones = {"lid"};
    AnimNode rwait;
    rwait.kind = AnimNodeKind::Delay;
    rwait.random = true;
    rwait.wait_min = 1.0;
    rwait.wait_max = 5.0;
    AnimNode rmove;
    rmove.kind = AnimNodeKind::Move;
    rmove.duration = 0.1;
    rmove.target.turn[0] = -8.0;
    random_track.nodes = {rwait, rmove};
    TrackRuntime rr;
    double first = 0.0;
    bool varied = false;
    for (int i = 0; i < 6; ++i)
    {
        TrackRuntime fresh;
        anim_track_advance(random_track, fresh, 0.05);
        const double wait = fresh.wait;
        if (i == 0)
        {
            first = wait;
        }
        else if (std::fabs(wait - first) > 1e-6)
        {
            varied = true;
        }
    }
    expect_near("随机延迟产生不同值", varied ? 1.0 : 0.0, 1.0);

    // ---- 3) 缓动曲线端点 ----
    expect_near("linear(1)", ease_curve(Ease::Linear, 1.0), 1.0);
    expect_near("smooth(0.5)", ease_curve(Ease::Smooth, 0.5), 0.5);
    expect_near("ease_in(0.5)", ease_curve(Ease::In, 0.5), 0.25);
    expect_near("ease_out(0.5)", ease_curve(Ease::Out, 0.5), 0.75);
    expect_near("clamp 负数", ease_curve(Ease::Linear, -3.0), 0.0);

    // ---- 4) JSON 往返 ----
    Animation animation;
    animation.name = "blink";
    animation.enabled = true;
    AnimTrack t1;
    t1.bones = {"upperlid_l", "upperlid_r"};
    t1.spread = Spread::Solo;
    t1.loop = true;
    t1.enabled = true;
    t1.nodes = {wait, close, open};
    AnimTrack t2;
    t2.bones = {"brow_l"};
    t2.loop = false;
    AnimNode delay2;
    delay2.kind = AnimNodeKind::Delay;
    delay2.random = true;
    delay2.wait_min = 2.0;
    delay2.wait_max = 5.0;
    t2.nodes = {delay2};
    animation.tracks = {t1, t2};

    const std::string text = anim_to_json(animation);
    Animation parsed;
    std::string message;
    if (!anim_from_json(text, parsed, message))
    {
        std::printf("FAIL JSON 解析: %s\n", message.c_str());
        ++failures;
    }
    else
    {
        expect_near("JSON 轨道数", static_cast<double>(parsed.tracks.size()), 2.0);
        expect_near("JSON 骨骼数", static_cast<double>(parsed.tracks[0].bones.size()), 2.0);
        expect_near("JSON 节点数", static_cast<double>(parsed.tracks[0].nodes.size()), 3.0);
        expect_near("JSON spread", static_cast<double>(parsed.tracks[0].spread), static_cast<double>(Spread::Solo));
        expect_near("JSON 缓动", static_cast<double>(parsed.tracks[0].nodes[1].ease), static_cast<double>(Ease::Linear));
        expect_near("JSON 角度", parsed.tracks[0].nodes[1].target.turn[0], -10.0);
        expect_near("JSON 随机等待下限", parsed.tracks[1].nodes[0].wait_min, 2.0);
        expect_near("JSON 随机标记", parsed.tracks[1].nodes[0].random ? 1.0 : 0.0, 1.0);
        expect_near("JSON loop=false", parsed.tracks[1].loop ? 1.0 : 0.0, 0.0);
    }

    // 再写一遍，文本应该稳定（round trip 幂等）
    const std::string again = anim_to_json(parsed);
    if (again != text)
    {
        std::printf("FAIL JSON 不稳定（二次序列化不同）\n");
        ++failures;
    }
    else
    {
        std::printf("ok   JSON 往返稳定\n");
    }

    // ---- 5) 直接读一个真实的动画文件（命令行传路径）----
    if (argc > 1)
    {
        std::ifstream in(argv[1], std::ios::binary);
        if (!in)
        {
            std::printf("FAIL 打不开 %s\n", argv[1]);
            ++failures;
        }
        else
        {
            std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
            Animation loaded;
            std::string message;
            if (!anim_from_json(text, loaded, message))
            {
                std::printf("FAIL 解析 %s: %s\n", argv[1], message.c_str());
                ++failures;
            }
            else
            {
                std::printf("ok   解析文件 %s: 动画「%s」，%zu 条轨道\n", argv[1], loaded.name.c_str(), loaded.tracks.size());
                for (size_t i = 0; i < loaded.tracks.size(); ++i)
                {
                    std::printf("      轨道 %zu: %zu 根骨骼, %zu 个节点, loop=%d\n", i + 1, loaded.tracks[i].bones.size(),
                                loaded.tracks[i].nodes.size(), loaded.tracks[i].loop ? 1 : 0);
                }
            }
        }
    }

    std::printf(failures == 0 ? "\n全部通过\n" : "\n失败 %d 项\n", failures);
    return failures == 0 ? 0 : 1;
}
