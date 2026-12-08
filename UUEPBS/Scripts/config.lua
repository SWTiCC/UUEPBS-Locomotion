-- UUEPBS settings (Universal Unreal Engine Player Body Sliders)
return {
    -- Opens / closes the slider window while the game (or the window) has focus.
    -- F1-F24, Insert, Home, End, PageUp, PageDown, Delete, Pause, ScrollLock, Numpad0-9, a letter or digit.
    MenuKey = "F6",

    -- Rescans the character and retries the pose hook (same as the window's Refresh button).
    -- Handy in games that finish setting the character up late. "" turns it off.
    RefreshKey = "F7",

    -- 界面语言：auto = 跟随系统（中文系统显示中文），en = 英文，zh = 中文。
    -- 运行中也可以在 Status（状态）页的 Language 下拉里切换。
    Language = "auto",

    -- 只修改主网格体（Main mesh only）。
    -- 打开后角色身上**共享同一骨架的其它网格**（头部、头发、围巾、发饰、布料配件等）不再被改，
    -- 只有主网格体（profile 的 PrimaryComponent / actor.Mesh / 骨骼最多的那具）被修改。
    --
    -- 为什么需要它：这些附属网格各自也有一份 pose，如果它们不是跟随主网格体、而是被单独驱动
    -- （例如 soul ver.R 把布料物理挂到围巾网格上，围巾就有了自己的 pose），再给它们套一次
    -- 玩家的缩放，就会叠成两倍——表现是「身体比例看起来被放大了 2 倍」。
    -- 打开后只改主网格体，比例就一致了。
    --
    -- 代价：如果某个网格**不是**跟随主网格体驱动的，关掉它才能让那些网格也跟着滑条动。
    -- 运行中可以随时用控制台 `ubs primary on|off` 切换，不用重启。
    OnlyMainMesh = true,

    -- 「只改主网格体」的例外名单：这些网格无论如何都要一起改（按**组件名**包含匹配）。
    -- 每项两种写法：
    --   "meshhead"                              —— 这个网格和主网格体一样，所有骨骼都改
    --   { name = "meshhead", face_only = true } —— 只改 FACIAL_ 面部骨骼，身体那套缩放/旋转不套上去
    --
    -- 头部必须用 face_only：
    --   * 脸型骨骼 FACIAL_* 在头部网格自己的 pose 上，不参与就完全捏不动脸；
    --   * 但身体的比例/缩放再套到头部一次，头部和身体就对不上——过场里动作大，表现是头部穿模。
    -- 如果发现眉毛、睫毛卡片也要跟着脸动，加一项 { name = "browlash", face_only = true }。
    ExtraEditMeshes = {
        { name = "meshhead", face_only = true },
    },

    -- 诊断：把内存里已加载的动画资源（AnimSequence / AnimMontage）和它们的时长打一份到 UE4SS.log。
    -- 打开后每次进游戏（或热重载）会跑一次，日志里行首是 "anim-"；看完记得改回 false。
    -- 只用 FindAllOf + 读一个浮点属性，不碰对象指针，也不会逐网格反射。
    AnimLengthsDump = false,

    -- Locomotion layer: unarmed idle / walk / run / sprint bone offsets, edited in the window's
    -- Locomotion tab and added on top of the normal sliders. It only applies while the weapon is
    -- sheathed (attached to a "Back" socket) or, when drawn, for that weapon's own context.
    -- Speed thresholds are in cm/s; keep idle < walk < run.
    LocomotionEnabled = true,
    LocomotionPollMs = 150,
    LocomotionIdleSpeed = 30,
    LocomotionWalkSpeed = 300,
    LocomotionRunSpeed = 700,
    -- 状态切换时的交叉淡入淡出时长（毫秒，0 = 瞬切）。窗口 Locomotion 页的 Blend 滑条可临时调整。
    LocomotionBlendMs = 250,
    -- 过场动画（剧情 / 演出）期间是否继续套用 Locomotion 层。
    -- 过场里角色一般在站着或做演出动作，所以状态固定用「待机」。
    -- false = 和以前一样，过场里关闭叠层。
    LocomotionCinematic = true,
    -- 过场里用哪一档调参数据（对应面板「武器类型」下拉里的条目）：
    --   "cutscene" = 用专门的「过场」档（默认），剧情演出单独调，不跟武器档混；
    --   "keep"     = 沿用进入过场前那一档（旧行为）；
    --   也可以填 "unarmed" / "weapon_1" 之类，强行借用某一档。
    LocomotionCutsceneContext = "cutscene",
    -- 过场里「玩家本体的替身」叫什么名字（按包含匹配，实例名后面那串数字不用管）。
    -- 命中的替身**全部**按玩家处理（同名替身只是同一套模型的不同实例，不用再挑）。
    -- 别的 Seq_* 是 NPC / 敌人，给它们加就会把 NPC 也改了，所以只认这个名字。
    LocomotionCutsceneActor = "BP_Seq_Hun",
    -- 临时诊断：每 2 秒把身上挂的武器 actor、hidden 标记、挂点 socket 打到 UE4SS.log。
    -- 排查「收刀/拔刀」判定时再改成 true。
    -- 2026-11-09 关掉：过场里的批量采集会把游戏搞崩，诊断代码已删；
    -- 改成 true 只会多打「命中的过场替身有哪几个」这一行，不再做任何采集。
    LocomotionDebug = false,
    -- 武器类型探测（诊断）：换一次武器组合，就把游戏自己声明的属性往
    -- Mods\UUEPBS\weapon_probe.txt 抄一段。0 = 关闭；1 = 只要名单；2 = 加武器属性；
    -- 3 = 加动画蓝图属性；4 = 加角色属性；5 = 加角色组件。查完改成 0。
    LocomotionProbeStage = 0,
    -- 探测时允许读值的属性名白名单：只读「名字在这里面、类型是数字/布尔/枚举」的属性。
    -- 注意：无差别读取属性值会把游戏读崩（对象指针 / 特殊 BP 类），不要扩大这个白名单的范围。
    LocomotionProbeValueProps = {
        "WeaponType", "WeaponTypeLastFrame", "CurrentWeaponType", "WeaponTypeNew", "WeaponKind",
        "WeaponId", "WeaponID", "WeaponIndex", "WeaponSlot", "CurrentWeaponSlot", "CurrentWeapon",
        "MoveType", "ShachiType", "IsWeaponEquipped", "bSnakeDualWeapon", "bDualWeapon",
        "IsDualWeapon", "CharacterIdleType", "IsCombat", "InCombat",
    },

    -- 可选：给个别武器强制指定 EWeaponType（0=None, 1=Blade, 2=DoubleBlade, 3=GreatBlade）。
    -- 键名是武器 actor 名去掉 _C、实例号和左右后缀，例如 "BP_Weapon_Hun_TianMiao"。
    -- 正常情况下用不到：当前类型直接读动画蓝图的 WeaponType。
    -- 只有「刚拔刀那一两帧、蓝图值还没更新」时才会用到这里的值当兜底。
    LocomotionWeaponTypeOf = {
        -- 乱樱剑 / 赤者残剑都是刀；它们的收刀挂点是 TangBlade / LongBlade，光看挂点会判错，
        -- 这里顺手写死一份，作为拔刀瞬间的兜底。
        ["BP_Weapon_Hun_LuanYing"] = 1,
        ["BP_Weapon_Hun_ChiZheCanJian"] = 1,
    },

    -- Presets go to <Win64>\<PresetFolderName> (the folder that holds the game exe).
    -- Set PresetFolder to an absolute path to use somewhere else instead.
    -- Presets from an older "RBS Presets" folder next to it are copied over the first time.
    PresetFolderName = "UUEPBS Presets",
    PresetFolder = "",

    -- Re-apply the sliders you had last time (stored as "_last_session.json").
    RestoreLastSession = true,
    -- Or always start from a named preset instead (file name without .json). Empty = off.
    StartupPreset = "",

    -- How the slider window is drawn:
    --   "cpu"  (default) software rendering + plain Windows drawing. Uses no Direct3D/DXGI at all,
    --          so ReShade, DLSS/FSR frame generation, Steam/RivaTuner overlays etc. never touch it.
    --   "gpu"  Direct3D 11. Slightly smoother on very high-DPI screens, but those tools
    --          may hook this window too. Falls back to "cpu" if Direct3D cannot start.
    -- Takes effect the next time the game starts.
    Renderer = "cpu",
    -- Frame rate cap for the window while you drag sliders (it idles at ~4 fps otherwise and
    -- skips frames that would look the same). Lower = less CPU taken from the game. 15-60.
    WindowFps = 30,

    -- Window skin: the name of a folder in <Win64>\<SkinFolderName> ("" = built-in look).
    -- A skin picked in the window (Status tab) or with "ubs skin <name>" wins over this.
    -- See README.txt in that folder; an example skin is written there the first time.
    Skin = "",
    SkinFolderName = "UUEPBS Skins",
    SkinFolder = "", -- absolute path to keep skins somewhere else

    KeepWindowOnTop = true,
    WindowScale = 1.0, -- multiplies the Windows DPI scale
    FontSize = 19,     -- text size in the window (pixels before DPI scaling)

    -- Classes listed in the window's Character picker, nearest first. The world is searched when the
    -- window opens and on Refresh; while it stays open, newly spawned characters are added as they appear.
    CandidateClasses = { "Character" },
    MaxCandidates = 40,
    -- Characters you picked and edited keep their sliders while you edit someone else
    -- (characters you never edited are left alone). This caps how many are kept at once.
    MaxEditedCharacters = 16,
    -- NPCs you edit are remembered by name (or class + face mesh) and get their last sliders back
    -- by themselves whenever they are loaded near the player again (after a reload, in a new area).
    -- Files: <presets folder>\_characters\<name>.json. Release / Reset all on an NPC forgets it.
    RememberCharacters = true,
    -- Characters spawned at run time (names ending in a long number, e.g. Gatekeeper_church2_2147465868)
    -- are recognised through the placed record they point at, when the game has one (The Blood of
    -- Dawnwalker: the "Stub" component -> Gatekeeper_church2_277). The search runs once per class.
    -- false = recognise them by name only (all spawned "Gatekeeper_church2" guards would share one).
    IdentityLinkSearch = true,
    -- NPCs are only sculpted while they are this close to the player, in cm (5000 = 50 m). 0 = any distance.
    CharacterRange = 5000,
    -- Character Switch Watcher: for games where you switch between party members while the game keeps one
    -- player character and swaps its looks (Clair Obscur: Expedition 33 and many other JRPGs). Without it,
    -- the player's sliders stay on whoever you switch to. With it, each party member keeps their own
    -- sliders: the mod recognises who you're playing by their face mesh (else head, else main mesh) and
    -- swaps the sliders when that changes. Saved in <presets folder>\_characters\player@<face mesh>.json.
    -- The follower version of a party member (Expedition 33: BP_Pawn_AICompanion_Lune_C walking behind you)
    -- has the same face mesh and shares those sliders: edit Lune while playing her and her follower matches.
    -- The first character it sees keeps the sliders you already had. Leave off for other games.
    CharacterSwitchWatcher = false,
    -- At most this many loaded characters get the sliders of one remembered NPC at a time
    -- (two NPCs can only share a name or face by accident).
    MaxSameIdentity = 2,
    -- Total skeletal meshes sculpted at once, all characters together (each character has several:
    -- body, hands, outfit pieces...). Characters that would not fit whole are left alone, farthest first.
    -- 8-64; the DLL never tracks more than 64.
    MaxTrackedMeshes = 64,

    -- How often the script talks to the DLL (console commands, picker, rescans).
    PollIntervalMs = 400,
    -- How often it checks that the characters and their meshes are still the same.
    -- Only cheap validity checks run here; a character is read again only when it changed.
    WatchIntervalMs = 3000,
    -- While the window is open, morph target sliders are applied this often (ms) so dragging
    -- feels live. 0 = only every PollIntervalMs. Nothing runs at this rate while it is closed.
    MorphPollMs = 100,

    ---------------------------------------------------------------------------
    -- 自动贴地（Auto Ground）
    --
    -- 腿拉长后脚会插进地面、缩短后脚会悬空，因为 DLL 改的是最终姿态，骨盆还停在动画放的位置。
    -- 打开后：按滑条和实时骨骼位置算出脚沉了多少，把玩家网格整体抬高回去。
    --   * 只作用于玩家；胶囊体不变，纯视觉修正
    --   * 台阶 / 斜坡上按"沉得最多的那只脚"落地，另一只可能略微悬空
    --   * 读的是 _last_session.json（普通滑条）；Locomotion 层里单独改腿还没计入
    -- 控制台：ubs ground（状态）/ ubs ground on|off / ubs ground <cm>（临时补偿量）
    AutoGround = true,
    -- "dll"（默认）：在 DLL 的姿态里抬升——每帧算、所有被改的角色都管，不需要脚本动网格
    -- "lua"：旧做法，脚本移动玩家网格组件（原版 DLL 没有贴地时才需要）
    AutoGroundMode = "dll",
    -- 在算出来的抬升量上再加多少厘米（+ 抬、- 压），用来按模型微调
    AutoGroundExtraCm = 0,
    -- 抬升上限（正负都算）。默认很大 = 不限制
    AutoGroundMaxCm = 1000,
    -- 抬升后把另一条腿用两骨 IK 弯回地面（左右不对称、台阶上另一只脚不悬空）。
    -- 默认关：IK 会重新弯大腿/小腿，可能把你调好的腿型改掉；需要时在面板「贴地」页勾上，或这里改 true。
    AutoGroundLegIK = false,
    -- IK 目标落脚点的偏移（厘米，角色分量空间；+X 前、+Y 右、+Z 上）。
    -- 腿被 IK 拧变形时，用 +Z 把落点抬高可以让腿少弯一点；横向偏移可以避开别扭的膝盖朝向。
    AutoGroundIKOffsetX = 0,
    AutoGroundIKOffsetY = 0,
    AutoGroundIKOffsetZ = 0,
    -- 脚离目标小于这个距离（厘米）就不做 IK；0 = 不设下限
    AutoGroundIKMinCm = 0,
    -- 单条腿允许的额外旋转上限（度，大腿+小腿合计）；超过就跳过这条腿，宁可脚略悬空也不拧变形
    AutoGroundIKMaxBendDeg = 360,
    -- 按实时骨骼位置跟随地形（台阶、斜坡、屈膝）；false = 只用站立参考姿态（省性能）
    AutoGroundFollowPose = true,
    -- 实时抬升多久更新一次（毫秒）
    AutoGroundIntervalMs = 16,
    -- 0~0.95：平滑抬升（减少抖动，略有延迟）
    AutoGroundSmoothing = 0,

    Verbose = false,

    -- Starting values for a new game profile. The first time the mod runs in a game it writes
    -- Scripts\GameProfiles\<project folder>.json from these (the project folder is the one that
    -- contains Binaries, e.g. "Roku3" for GON). Edit that JSON to set up the game; this block is
    -- only used again for games that do not have a profile file yet.
    Default = {
        -- Actor class to edit (e.g. "BP_Hero_C"). Empty = whatever pawn the player controls.
        Target = "",
        -- Optional full class path of Target (lets the script react the moment one spawns).
        TargetClassPath = "",
        -- Component whose bones are listed. Empty = the Character's "Mesh" (CharacterMesh0),
        -- or the skeletal mesh with the most bones.
        PrimaryComponent = "",
        -- Other skeletal meshes on the same actor are edited too when they use the same skeleton
        -- as the primary one (clothing, modular body parts). Force components in or out by name:
        IncludeComponents = {},
        ExcludeComponents = {},
        SameSkeletonOnly = true,
    },
}
