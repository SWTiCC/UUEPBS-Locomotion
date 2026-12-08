#include "sculpt.hpp"

#include <algorithm>
#include <cctype>
#include <cstring>

namespace uuepbs
{
    namespace
    {
        constexpr double kMinScale = 0.02;
        constexpr double kMaxScale = 20.0;
        constexpr double kNeutralEps = 1.0e-6;

        // ---- 自动贴地：腿骨识别 ------------------------------------------------
        bool word_in(const std::string& folded, std::initializer_list<const char*> words)
        {
            for (const char* w : words)
            {
                if (folded.find(w) != std::string::npos)
                {
                    return true;
                }
            }
            return false;
        }

        // 整词匹配：ik / weapon / skirt / twist 这类不能算脚（"kick" 不是 ik，"rootpart" 不是 root）
        bool bone_ignored(const std::string& folded)
        {
            static constexpr const char* kWords[] = {"ik",   "attach", "weapon", "socket", "prop", "camera",
                                                     "root", "twist",  "skirt",  "cloth",  "ribbon", "cape"};
            for (const char* w : kWords)
            {
                const size_t len = std::strlen(w);
                for (size_t pos = folded.find(w); pos != std::string::npos; pos = folded.find(w, pos + 1))
                {
                    const bool before_ok = pos == 0 || !std::isalnum(static_cast<unsigned char>(folded[pos - 1]));
                    const bool after_ok = pos + len >= folded.size() || !std::isalnum(static_cast<unsigned char>(folded[pos + len]));
                    if (before_ok && after_ok)
                    {
                        return true;
                    }
                }
            }
            return false;
        }

        bool is_thigh(const std::string& f) { return word_in(f, {"thigh", "upleg", "upperleg", "datui"}); }
        bool is_calf(const std::string& f) { return word_in(f, {"calf", "lowerleg", "shin", "knee", "xiaotui"}); }
        bool is_foot(const std::string& f) { return word_in(f, {"foot", "ankle", "ball", "toe", "heel"}); }

        // thigh -> calf -> foot 的直系链才算一条腿；最多 4 条。
        // 四元数：把单位向量 a 转到 b 的最小旋转。
        void quat_from_to(const double a[3], const double b[3], double out[4])
        {
            const double d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
            if (d > 0.999999)
            {
                out[0] = out[1] = out[2] = 0.0;
                out[3] = 1.0;
                return;
            }
            if (d < -0.999999)
            {
                // 反向：绕任意垂直轴转 180°
                double axis[3] = {1.0, 0.0, 0.0};
                if (std::fabs(a[0]) > 0.9)
                {
                    axis[0] = 0.0;
                    axis[1] = 1.0;
                }
                double c[3];
                // axis = normalize(a × axis)
                c[0] = a[1] * axis[2] - a[2] * axis[1];
                c[1] = a[2] * axis[0] - a[0] * axis[2];
                c[2] = a[0] * axis[1] - a[1] * axis[0];
                const double len = std::sqrt(c[0] * c[0] + c[1] * c[1] + c[2] * c[2]);
                if (len > 1e-9)
                {
                    for (int i = 0; i < 3; ++i)
                    {
                        c[i] /= len;
                    }
                }
                out[0] = c[0];
                out[1] = c[1];
                out[2] = c[2];
                out[3] = 0.0;
                return;
            }
            const double c[3] = {a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]};
            out[0] = c[0];
            out[1] = c[1];
            out[2] = c[2];
            out[3] = 1.0 + d;
            const double len = std::sqrt(out[0] * out[0] + out[1] * out[1] + out[2] * out[2] + out[3] * out[3]);
            if (len > 1e-12)
            {
                for (int i = 0; i < 4; ++i)
                {
                    out[i] /= len;
                }
            }
        }

        void sub3(const double a[3], const double b[3], double out[3]) { for (int i = 0; i < 3; ++i) out[i] = a[i] - b[i]; }
        double dot3(const double a[3], const double b[3]) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }
        double len3(const double a[3]) { return std::sqrt(dot3(a, a)); }
        void norm3(double a[3])
        {
            const double l = len3(a);
            if (l > 1e-12)
            {
                for (int i = 0; i < 3; ++i)
                {
                    a[i] /= l;
                }
            }
        }

        void find_legs(const std::vector<std::string>& names, const std::vector<int32_t>& parents, std::vector<GroundLeg>& out)
        {
            out.clear();
            const int32_t n = static_cast<int32_t>(names.size());
            std::vector<std::string> folded(names.size());
            for (int32_t i = 0; i < n; ++i)
            {
                folded[static_cast<size_t>(i)] = fold_case(names[static_cast<size_t>(i)]);
            }
            std::vector<int32_t> used_calf;
            for (int32_t i = 0; i < n && out.size() < 4; ++i)
            {
                const std::string& foot_name = folded[static_cast<size_t>(i)];
                if (!is_foot(foot_name) || bone_ignored(foot_name))
                {
                    continue;
                }
                const int32_t calf = parents[static_cast<size_t>(i)];
                if (calf < 0 || !is_calf(folded[static_cast<size_t>(calf)]) || bone_ignored(folded[static_cast<size_t>(calf)]))
                {
                    continue;
                }
                const int32_t thigh = parents[static_cast<size_t>(calf)];
                if (thigh < 0 || !is_thigh(folded[static_cast<size_t>(thigh)]) || bone_ignored(folded[static_cast<size_t>(thigh)]))
                {
                    continue;
                }
                if (std::find(used_calf.begin(), used_calf.end(), calf) != used_calf.end())
                {
                    continue; // 同一段小腿只认第一只脚
                }
                used_calf.push_back(calf);
                GroundLeg leg;
                leg.thigh = thigh;
                leg.calf = calf;
                leg.foot = i;
                leg.contact.push_back(i);
                for (int32_t j = 0; j < n; ++j)
                {
                    if (j == i)
                    {
                        continue;
                    }
                    bool under = false;
                    for (int32_t c = parents[static_cast<size_t>(j)]; c >= 0; c = parents[static_cast<size_t>(c)])
                    {
                        if (c == i)
                        {
                            under = true;
                            break;
                        }
                    }
                    const std::string& name = folded[static_cast<size_t>(j)];
                    if (under && (is_foot(name) || word_in(name, {"ball", "toe", "heel"})))
                    {
                        leg.contact.push_back(j);
                    }
                }
                out.push_back(std::move(leg));
            }
        }
    } // namespace

    const char* spread_label(Spread s)
    {
        switch (s)
        {
        case Spread::Chain:
            return "Scale children too";
        case Spread::Keep:
            return "Keep children size";
        case Spread::Solo:
            return "This bone only";
        }
        return "?";
    }

    const char* spread_token(Spread s)
    {
        switch (s)
        {
        case Spread::Chain:
            return "chain";
        case Spread::Keep:
            return "keep";
        case Spread::Solo:
            return "solo";
        }
        return "chain";
    }

    bool spread_from_token(std::string_view token, Spread& out)
    {
        const std::string t = fold_case(token);
        if (t == "chain" || t == "full" || t == "hierarchy")
        {
            out = Spread::Chain;
            return true;
        }
        if (t == "keep" || t == "preserve")
        {
            out = Spread::Keep;
            return true;
        }
        if (t == "solo" || t == "isolated" || t == "bone")
        {
            out = Spread::Solo;
            return true;
        }
        return false;
    }

    bool BoneEdit::has_scale() const
    {
        return std::fabs(axis[0] - 1.0) >= kNeutralEps || std::fabs(axis[1] - 1.0) >= kNeutralEps || std::fabs(axis[2] - 1.0) >= kNeutralEps;
    }

    bool BoneEdit::has_turn() const
    {
        return std::fabs(turn[0]) >= kNeutralEps || std::fabs(turn[1]) >= kNeutralEps || std::fabs(turn[2]) >= kNeutralEps;
    }

    bool BoneEdit::has_shift() const
    {
        return std::fabs(shift[0]) >= kNeutralEps || std::fabs(shift[1]) >= kNeutralEps || std::fabs(shift[2]) >= kNeutralEps;
    }

    void BoneEdit::clamp()
    {
        for (int a = 0; a < 3; ++a)
        {
            if (!std::isfinite(axis[a]))
            {
                axis[a] = 1.0;
            }
            axis[a] = std::min(kMaxScale, std::max(kMinScale, axis[a]));
            if (!std::isfinite(turn[a]))
            {
                turn[a] = 0.0;
            }
            turn[a] = std::min(kMaxTurn, std::max(-kMaxTurn, turn[a]));
            if (!std::isfinite(shift[a]))
            {
                shift[a] = 0.0;
            }
            shift[a] = std::min(kMaxShift, std::max(-kMaxShift, shift[a]));
        }
        if (static_cast<uint8_t>(spread) > static_cast<uint8_t>(Spread::Solo))
        {
            spread = Spread::Chain;
        }
    }

    void turn_quaternion(const BoneEdit& edit, double out[4])
    {
        constexpr double kHalfRad = 3.14159265358979323846 / 360.0;
        const double hx = edit.turn[0] * kHalfRad;
        const double hy = edit.turn[1] * kHalfRad;
        const double hz = edit.turn[2] * kHalfRad;
        const double qx[4] = {std::sin(hx), 0.0, 0.0, std::cos(hx)};
        const double qy[4] = {0.0, std::sin(hy), 0.0, std::cos(hy)};
        const double qz[4] = {0.0, 0.0, std::sin(hz), std::cos(hz)};
        double yx[4];
        xf::qmul(qy, qx, yx);  // X first, then Y
        xf::qmul(qz, yx, out); // then Z
    }

    std::string fold_case(std::string_view text)
    {
        std::string out(text);
        for (char& c : out)
        {
            c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        }
        return out;
    }

    bool RigSculptor::set_skeleton(std::vector<std::string> names, std::vector<int32_t> parents, std::string* why)
    {
        if (names.empty() || names.size() != parents.size())
        {
            if (why)
            {
                *why = "bone name and parent lists do not line up";
            }
            return false;
        }
        for (size_t i = 0; i < parents.size(); ++i)
        {
            // The engine keeps bones sorted so that a parent always precedes its children.
            if (parents[i] >= static_cast<int32_t>(i) || parents[i] < -1)
            {
                if (why)
                {
                    *why = "bone '" + names[i] + "' has an out-of-order parent index";
                }
                return false;
            }
        }

        m_names = std::move(names);
        m_parents = std::move(parents);
        m_folded.clear();
        m_lookup.clear();
        m_folded.reserve(m_names.size());
        for (size_t i = 0; i < m_names.size(); ++i)
        {
            m_folded.push_back(fold_case(m_names[i]));
            m_lookup.emplace(m_folded.back(), static_cast<int32_t>(i));
        }

        const size_t n = m_names.size();
        m_edit_slot.assign(n, -1);
        m_in_plan.assign(n, 0);
        m_source.assign(n, xf::identity());
        m_for_children.assign(n, xf::identity());
        m_fresh.assign(n, xf::identity());
        m_plan.clear();
        m_inputs.clear();
        m_touched.clear();
        m_scales.clear();
        m_revision = ~0ull;
        forget_buffers();
        find_legs(m_names, m_parents, m_legs);
        m_last_lift = 0.0;
        m_ground_active = false;
        return true;
    }

    void RigSculptor::set_ground(GroundOptions options)
    {
        options.max_cm = std::fabs(options.max_cm);
        if (options.max_cm <= 0.0)
        {
            options.max_cm = 40.0;
        }
        if (options.extra_cm != m_ground.extra_cm || options.on != m_ground.on)
        {
            m_revision = ~0ull; // 重新规划一次（全量重建的开关可能变了）
        }
        m_ground = options;
    }

    int32_t RigSculptor::find(std::string_view bone) const
    {
        const auto it = m_lookup.find(fold_case(bone));
        return it == m_lookup.end() ? -1 : it->second;
    }

    void RigSculptor::bind(const EditBook& book, uint64_t revision)
    {
        const size_t n = m_names.size();
        m_revision = revision;
        m_scales.clear();
        m_turns.clear();
        m_plan.clear();
        m_inputs.clear();
        std::fill(m_edit_slot.begin(), m_edit_slot.end(), -1);
        std::fill(m_in_plan.begin(), m_in_plan.end(), static_cast<uint8_t>(0));
        if (n == 0)
        {
            return;
        }

        for (const auto& [key, entry] : book)
        {
            if (entry.edit.is_neutral())
            {
                continue;
            }
            const auto it = m_lookup.find(key);
            if (it == m_lookup.end())
            {
                continue;
            }
            BoneEdit s = entry.edit;
            s.clamp();
            m_edit_slot[it->second] = static_cast<int32_t>(m_scales.size());
            m_scales.push_back(s);
            std::array<double, 4> q{};
            turn_quaternion(s, q.data());
            m_turns.push_back(q);
        }
        m_ground_active = false;
        if (m_scales.empty())
        {
            m_last_lift = 0.0;
            return;
        }

        // A bone must be rebuilt when it is edited or when something above it moved it.
        std::vector<uint8_t> pushes_children(n, 0);
        for (size_t i = 0; i < n; ++i)
        {
            const int32_t p = m_parents[i];
            const bool moved_by_ancestor = p >= 0 && pushes_children[p];
            const int32_t slot = m_edit_slot[i];
            const bool edited = slot >= 0;
            if (!edited && !moved_by_ancestor)
            {
                continue;
            }
            m_in_plan[i] = 1;
            m_plan.push_back(static_cast<int32_t>(i));
            pushes_children[i] = moved_by_ancestor || (edited && m_scales[slot].spread != Spread::Solo);
        }

        std::vector<uint8_t> needed(n, 0);
        for (const int32_t i : m_plan)
        {
            needed[i] = 1;
            if (m_parents[i] >= 0)
            {
                needed[m_parents[i]] = 1;
            }
        }
        for (size_t i = 0; i < n; ++i)
        {
            if (needed[i])
            {
                m_inputs.push_back(static_cast<int32_t>(i));
            }
        }

        // 自动贴地：只有编辑碰到腿链（或它的祖先）时才需要动，而且必须把整副姿态按新的根重建——
        // 分量空间里的平移要逐骨加上去，子骨不会自己跟着走。
        if (m_ground.on && !m_legs.empty())
        {
            std::vector<uint8_t> relevant(n, 0);
            for (const GroundLeg& leg : m_legs)
            {
                for (const int32_t bone : {leg.foot, leg.calf, leg.thigh})
                {
                    for (int32_t i = bone; i >= 0; i = m_parents[static_cast<size_t>(i)])
                    {
                        relevant[static_cast<size_t>(i)] = 1;
                    }
                }
            }
            for (size_t i = 0; i < n && !m_ground_active; ++i)
            {
                if (relevant[i] && m_edit_slot[i] >= 0)
                {
                    m_ground_active = true;
                }
            }
            if (m_ground_active)
            {
                std::fill(m_in_plan.begin(), m_in_plan.end(), static_cast<uint8_t>(1));
                m_plan.clear();
                m_plan.reserve(n);
                for (int32_t i = 0; i < static_cast<int32_t>(n); ++i)
                {
                    m_plan.push_back(i);
                }
                m_inputs = m_plan;
            }
        }
    }

    bool RigSculptor::has_work(const void* key) const
    {
        if (!m_plan.empty())
        {
            return true;
        }
        for (const Memo& m : m_memos)
        {
            if (m.buffer == key && !m.marked_list.empty())
            {
                return true;
            }
        }
        return false;
    }

    void RigSculptor::gather_inputs(const void* key, std::vector<int32_t>& out) const
    {
        out = m_inputs;
        for (const Memo& m : m_memos)
        {
            if (m.buffer == key && m.marked.size() == m_names.size())
            {
                out.insert(out.end(), m.marked_list.begin(), m.marked_list.end());
            }
        }
    }

    void RigSculptor::forget_buffers()
    {
        for (Memo& m : m_memos)
        {
            m.buffer = nullptr;
            m.last_use = 0;
            m.source.clear();
            m.result.clear();
            m.marked.clear();
            m.marked_list.clear();
        }
    }

    RigSculptor::Memo& RigSculptor::memo_for(const void* buffer)
    {
        const size_t n = m_names.size();
        ++m_clock;
        Memo* oldest = &m_memos[0];
        for (Memo& m : m_memos)
        {
            if (m.buffer == buffer && m.marked.size() == n)
            {
                m.last_use = m_clock;
                return m;
            }
            if (m.last_use < oldest->last_use)
            {
                oldest = &m;
            }
        }
        Memo& m = *oldest;
        m.buffer = buffer;
        m.last_use = m_clock;
        m.source.assign(n, xf::identity());
        m.result.assign(n, xf::identity());
        m.marked.assign(n, 0);
        m.marked_list.clear();
        return m;
    }

    int32_t RigSculptor::apply(Xform* pose, int32_t count, const void* key)
    {
        const int32_t n = bone_count();
        if (!pose || count != n || n == 0)
        {
            return 0;
        }
        if (!key)
        {
            key = pose;
        }
        m_touched.clear();
        if (!has_work(key))
        {
            return 0; // nothing planned and nothing of ours left in this buffer
        }

        Memo& memo = memo_for(key);
        int32_t written = 0;

        // 1) Put back bones we edited earlier but no longer plan to touch, as long as
        //    the engine has not refreshed them since (i.e. they still hold our output).
        for (const int32_t i : memo.marked_list)
        {
            if (!m_in_plan[i])
            {
                if (xf::same_bits(pose[i], memo.result[i]))
                {
                    pose[i] = memo.source[i];
                    m_touched.push_back(i);
                    ++written;
                }
                memo.marked[i] = 0;
            }
        }

        // 2) Recover the untouched pose for everything we are about to rebuild.
        for (const int32_t i : m_plan)
        {
            const bool ours = memo.marked[i] && xf::same_bits(pose[i], memo.result[i]);
            m_source[i] = ours ? memo.source[i] : pose[i];
        }

        // 3) Rebuild top-down (parents always precede children).
        const Xform unit = xf::identity();
        for (const int32_t i : m_plan)
        {
            const int32_t p = m_parents[i];
            const Xform& parent_before = p < 0 ? unit : (m_in_plan[p] ? m_source[p] : pose[p]);
            const Xform& parent_after = p < 0 ? unit : (m_in_plan[p] ? m_for_children[p] : pose[p]);

            Xform local = p < 0 ? m_source[i] : xf::relative(m_source[i], parent_before);

            if (p >= 0 && m_edit_slot[p] >= 0)
            {
                const BoneEdit& ps = m_scales[m_edit_slot[p]];
                if (ps.spread == Spread::Keep)
                {
                    for (int a = 0; a < 3; ++a)
                    {
                        local.scl[a] /= ps.axis[a];
                    }
                }
            }

            const int32_t slot = m_edit_slot[i];
            if (slot >= 0)
            {
                const BoneEdit& s = m_scales[slot];
                Xform edited = local;
                // Move along the bone's own axes (expressed in the parent's space).
                if (s.has_shift())
                {
                    double offset[3];
                    xf::qrotate(local.rot, s.shift, offset);
                    for (int a = 0; a < 3; ++a)
                    {
                        edited.pos[a] += offset[a] / (std::fabs(parent_after.scl[a]) > xf::kTiny ? parent_after.scl[a] : 1.0);
                    }
                }
                // Rotate about the bone's own axes: the extra turn happens before the bone's rest rotation.
                if (s.has_turn())
                {
                    xf::qmul(local.rot, m_turns[slot].data(), edited.rot);
                }
                for (int a = 0; a < 3; ++a)
                {
                    edited.scl[a] *= s.axis[a];
                }
                m_fresh[i] = xf::compose(edited, parent_after);
                m_for_children[i] = s.spread == Spread::Solo ? xf::compose(local, parent_after) : m_fresh[i];
            }
            else
            {
                m_fresh[i] = xf::compose(local, parent_after);
                m_for_children[i] = m_fresh[i];
            }
            m_fresh[i].pos[3] = 0.0;
            m_fresh[i].scl[3] = 0.0;
            if (m_quantize)
            {
                for (int a = 0; a < 4; ++a)
                {
                    m_fresh[i].rot[a] = static_cast<double>(static_cast<float>(m_fresh[i].rot[a]));
                    m_fresh[i].pos[a] = static_cast<double>(static_cast<float>(m_fresh[i].pos[a]));
                    m_fresh[i].scl[a] = static_cast<double>(static_cast<float>(m_fresh[i].scl[a]));
                }
            }
        }

        // 3b) 自动贴地（DLL 版）：
        //   1. 每条腿找出沉得最深的接地点（脚 / 脚掌 / 脚尖），记下脚踝该回到的位置；
        //   2. 算出每条腿允许的抬升区间（脚踝到胯不能超过腿长），取交集；
        //   3. 抬升取"沉得最多"的量，但被区间夹住；
        //   4. 抬升后每条腿用两骨 IK 弯回自己的目标脚踝。
        double lift = 0.0;
        struct GroundSolve
        {
            int32_t thigh{};
            int32_t calf{};
            int32_t foot{};
            double ankle[3]{};
            double l1{};
            double l2{};
        };
        std::vector<GroundSolve> solves;
        if (m_ground.on && m_ground_active && !m_legs.empty())
        {
            double deepest = -1.0e9;
            double lower = -1.0e9;
            double upper = 1.0e9;
            for (const GroundLeg& leg : m_legs)
            {
                const int32_t t = leg.thigh;
                const int32_t c = leg.calf;
                const int32_t f = leg.foot;
                if (t < 0 || c < 0 || f < 0 || t >= n || c >= n || f >= n)
                {
                    continue;
                }
                int32_t deepestBone = -1;
                double deepestSink = -1.0e9;
                for (const int32_t contactBone : leg.contact)
                {
                    if (contactBone < 0 || contactBone >= n)
                    {
                        continue;
                    }
                    const double sink = m_source[contactBone].pos[2] - m_fresh[contactBone].pos[2];
                    if (sink > deepestSink)
                    {
                        deepestSink = sink;
                        deepestBone = contactBone;
                    }
                }
                if (deepestBone < 0)
                {
                    continue;
                }
                double v1[3], v2[3];
                sub3(m_fresh[c].pos, m_fresh[t].pos, v1);
                sub3(m_fresh[f].pos, m_fresh[c].pos, v2);
                const double l1 = len3(v1);
                const double l2 = len3(v2);
                if (!std::isfinite(l1) || !std::isfinite(l2) || l1 < 1e-4 || l2 < 1e-4)
                {
                    continue;
                }
                GroundSolve solve;
                solve.thigh = t;
                solve.calf = c;
                solve.foot = f;
                solve.l1 = l1;
                solve.l2 = l2;
                // 目标脚踝 = 原始接地点 + 脚到接地点的偏移（编辑后的脚形，抬升前）
                for (int a = 0; a < 3; ++a)
                {
                    solve.ankle[a] = m_source[deepestBone].pos[a] + (m_fresh[f].pos[a] - m_fresh[deepestBone].pos[a]);
                }
                deepest = std::max(deepest, deepestSink);
                // 允许的抬升区间：|target - (hip + lift)| <= l1 + l2
                const double reach = l1 + l2;
                double w[3];
                sub3(solve.ankle, m_fresh[t].pos, w);
                const double planar2 = w[0] * w[0] + w[1] * w[1];
                const double r2 = reach * reach - planar2;
                if (r2 > 0.0)
                {
                    const double r = std::sqrt(r2);
                    lower = std::max(lower, w[2] - r);
                    upper = std::min(upper, w[2] + r);
                }
                solves.push_back(solve);
            }
            if (!solves.empty() && deepest > -1.0e8)
            {
                lift = deepest + m_ground.extra_cm;
                if (m_ground.leg_ik && lower <= upper)
                {
                    lift = std::min(upper, std::max(lower, lift));
                }
                const double cap = m_ground.max_cm;
                lift = std::min(cap, std::max(-cap, lift));
                if (std::fabs(lift) < 0.05)
                {
                    lift = 0.0;
                }
            }
        }
        m_last_lift = lift;
        if (lift != 0.0)
        {
            // 分量空间里给每根骨加同一个 Z 偏移 = 纯平移
            for (const int32_t i : m_plan)
            {
                m_fresh[i].pos[2] += lift;
            }
        }

        // 3c) 两骨 IK：把每条腿弯回自己的目标脚踝（脚及其子骨按原来的局部姿态重新组合）。
        if (m_ground.leg_ik && !solves.empty())
        {
            std::vector<Xform> previous(static_cast<size_t>(n));
            std::vector<int32_t> subtree;
            std::vector<Xform> locals;
            for (const GroundSolve& solve : solves)
            {
                const int32_t t = solve.thigh;
                const int32_t c = solve.calf;
                const int32_t f = solve.foot;
                double P[3] = {m_fresh[t].pos[0], m_fresh[t].pos[1], m_fresh[t].pos[2]};
                double K[3] = {m_fresh[c].pos[0], m_fresh[c].pos[1], m_fresh[c].pos[2]};
                double A[3] = {m_fresh[f].pos[0], m_fresh[f].pos[1], m_fresh[f].pos[2]};
                double target[3] = {solve.ankle[0] + m_ground.ik_offset[0], solve.ankle[1] + m_ground.ik_offset[1],
                                    solve.ankle[2] + m_ground.ik_offset[2]};
                {   // 已经够接近目标就不动：保留玩家自己调好的腿型
                    const double ex = target[0] - A[0];
                    const double ey = target[1] - A[1];
                    const double ez = target[2] - A[2];
                    if (std::sqrt(ex * ex + ey * ey + ez * ez) < m_ground.ik_min_cm)
                    {
                        continue;
                    }
                }
                const double l1 = solve.l1;
                const double l2 = solve.l2;
                double to[3];
                sub3(target, P, to);
                double d = len3(to);
                if (d < 1e-6)
                {
                    continue;
                }
                const double minReach = std::fabs(l1 - l2) + 1e-4;
                const double maxReach = l1 + l2 - 1e-4;
                if (d > maxReach || d < minReach)
                {
                    const double wanted = std::min(maxReach, std::max(minReach, d));
                    const double scale = wanted / d;
                    for (int a = 0; a < 3; ++a)
                    {
                        to[a] *= scale;
                    }
                    d = wanted;
                }
                const double u[3] = {to[0] / d, to[1] / d, to[2] / d};
                const double along = (l1 * l1 - l2 * l2 + d * d) / (2.0 * d);
                const double h2 = l1 * l1 - along * along;
                const double h = h2 > 0.0 ? std::sqrt(h2) : 0.0;
                double kv[3];
                sub3(K, P, kv);
                const double proj = dot3(kv, u);
                double bend[3];
                for (int a = 0; a < 3; ++a)
                {
                    bend[a] = kv[a] - u[a] * proj;
                }
                if (len3(bend) < 1e-6)
                {
                    // 腿完全伸直：膝盖朝向没有信息，取一个与 u 垂直的方向（优先水平方向）
                    const double ref[3] = {std::fabs(u[2]) < 0.9 ? 0.0 : 1.0, 1.0, std::fabs(u[2]) < 0.9 ? 1.0 : 0.0};
                    bend[0] = u[1] * ref[2] - u[2] * ref[1];
                    bend[1] = u[2] * ref[0] - u[0] * ref[2];
                    bend[2] = u[0] * ref[1] - u[1] * ref[0];
                }
                norm3(bend);
                double knew[3];
                for (int a = 0; a < 3; ++a)
                {
                    knew[a] = P[a] + u[a] * along + bend[a] * h;
                }
                double dirOld[3], dirNew[3];
                sub3(K, P, dirOld);
                norm3(dirOld);
                sub3(knew, P, dirNew);
                norm3(dirNew);
                double qT[4];
                quat_from_to(dirOld, dirNew, qT);
                double thighRot[4], calfCarried[4];
                xf::qmul(qT, m_fresh[t].rot, thighRot);
                xf::qmul(qT, m_fresh[c].rot, calfCarried);
                // 小腿：把自己相对大腿的方向，转到"膝盖 -> 目标脚踝"
                double calfDirOld[3];
                {
                    // 原来脚踝相对膝盖的方向，跟着 qT 一起转
                    double oldDir[3];
                    sub3(A, K, oldDir);
                    norm3(oldDir);
                    xf::qrotate(qT, oldDir, calfDirOld);
                }
                double calfDirNew[3];
                sub3(target, knew, calfDirNew);
                norm3(calfDirNew);
                double qC[4];
                quat_from_to(calfDirOld, calfDirNew, qC);
                {   // 修正量太大就放弃这条腿，宁可真脚悬空，也不把腿型拧变形
                    const double wT = std::min(1.0, std::fabs(qT[3]));
                    const double wC = std::min(1.0, std::fabs(qC[3]));
                    const double kRadToDeg = 57.29577951308232;
                    const double bend = (2.0 * std::acos(wT) + 2.0 * std::acos(wC)) * kRadToDeg;
                    if (bend > m_ground.ik_max_bend_deg)
                    {
                        continue;
                    }
                }
                double calfFinal[4];
                xf::qmul(qC, calfCarried, calfFinal);
                // 先把"改之前"的姿态和局部关系存下来：脚及其子骨保持自己的局部变换，
                // 只跟着小腿的新朝向走（必须在改 m_fresh 之前取）。
                subtree.clear();
                for (int32_t i = c + 1; i < n; ++i)
                {
                    for (int32_t p = m_parents[static_cast<size_t>(i)]; p >= 0; p = m_parents[static_cast<size_t>(p)])
                    {
                        if (p == c)
                        {
                            subtree.push_back(i);
                            break;
                        }
                    }
                }
                previous[static_cast<size_t>(c)] = m_fresh[c];
                for (const int32_t i : subtree)
                {
                    previous[static_cast<size_t>(i)] = m_fresh[i];
                }
                locals.clear();
                locals.reserve(subtree.size());
                for (const int32_t i : subtree)
                {
                    const int32_t p = m_parents[static_cast<size_t>(i)];
                    const Xform& base = p >= 0 ? previous[static_cast<size_t>(p)] : xf::identity();
                    locals.push_back(xf::relative(previous[static_cast<size_t>(i)], base));
                }
                for (int a = 0; a < 4; ++a)
                {
                    m_fresh[t].rot[a] = thighRot[a];
                    m_fresh[c].rot[a] = calfFinal[a];
                }
                for (int a = 0; a < 3; ++a)
                {
                    m_fresh[c].pos[a] = knew[a];
                }
                size_t slot = 0;
                for (const int32_t i : subtree)
                {
                    const int32_t p = m_parents[static_cast<size_t>(i)];
                    const Xform& base = p >= 0 ? m_fresh[p] : xf::identity();
                    m_fresh[i] = xf::compose(locals[slot++], base);
                }
                // 脚的朝向保持游戏原来的样子（脚掌要平），脚下面按原局部关系再组合一次。
                const Xform& footBefore = previous[static_cast<size_t>(f)];
                for (int a = 0; a < 4; ++a)
                {
                    m_fresh[f].rot[a] = footBefore.rot[a];
                }
                for (int32_t i = f + 1; i < n; ++i)
                {
                    bool underFoot = false;
                    for (int32_t p = m_parents[static_cast<size_t>(i)]; p >= 0; p = m_parents[static_cast<size_t>(p)])
                    {
                        if (p == f)
                        {
                            underFoot = true;
                            break;
                        }
                    }
                    if (!underFoot)
                    {
                        continue;
                    }
                    const int32_t p = m_parents[static_cast<size_t>(i)];
                    const Xform& base = p >= 0 ? m_fresh[static_cast<size_t>(p)] : xf::identity();
                    const Xform& before = previous[static_cast<size_t>(p)];
                    m_fresh[i] = xf::compose(xf::relative(previous[static_cast<size_t>(i)], before), base);
                }
            }
        }

        // 4) Commit, remembering what we started from and what we wrote.
        for (const int32_t i : m_plan)
        {
            if (!xf::finite(m_fresh[i]))
            {
                continue;
            }
            pose[i] = m_fresh[i];
            memo.source[i] = m_source[i];
            memo.result[i] = m_fresh[i];
            memo.marked[i] = 1;
            m_touched.push_back(i);
            ++written;
        }

        // Step 1 unmarked every earlier bone outside the plan, so only planned bones can be marked.
        memo.marked_list.clear();
        for (const int32_t i : m_plan)
        {
            if (memo.marked[i])
            {
                memo.marked_list.push_back(i);
            }
        }
        return written;
    }
} // namespace uuepbs
