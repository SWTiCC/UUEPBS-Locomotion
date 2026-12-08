-- UUEPBS (Universal Unreal Engine Player Body Sliders) - Lua half
--
-- Finds the character to edit, reads the bone hierarchy (and morph target names) of its
-- skeletal meshes and hands everything to native\UUEPBS.dll through two small text files
-- (the DLL edits the final pose every frame and owns the slider window and presets).
-- Morph target weights come back from the DLL and are applied here with SetMorphTarget.
-- The DLL is a plain Windows DLL mapped with package.loadlib, not a UE4SS C++ mod,
-- so it does not have to match the UE4SS version.
--
-- Performance notes: everything here runs on the game thread, so the script avoids
-- whole-object-array searches (FindAllOf). Each character's meshes are read from that
-- character alone, one character per tick, and only when it is new or changed. Between
-- those it only checks that the objects it already holds are still valid, and it only
-- rewrites the bridge file when something actually changed.

local VERSION = "2.7.1"
local TAG = "[UUEPBS] "
local Config = require("config")

-- 顶层 helper 挂到全局表上：`local function` 每个都占一个 local，而 Lua 单 chunk 只有 200 个。
UUEPBS_FN = UUEPBS_FN or {}

local function say(fmt, ...)
    print(TAG .. string.format(fmt, ...) .. "\n")
end

-- Tabs and line breaks cannot appear inside a bridge field.
local function clean(text)
    return (tostring(text or ""):gsub("[\t\r\n]", " "))
end

local function chatter(fmt, ...)
    if Config.Verbose then
        say(fmt, ...)
    end
end

---------------------------------------------------------------------------
-- Paths
---------------------------------------------------------------------------
function UUEPBS_FN.script_path()
    local info = debug and debug.getinfo and debug.getinfo(1, "S")
    local source = info and info.source or ""
    if source:sub(1, 1) == "@" then
        return (source:sub(2):gsub("/", "\\"))
    end
    return nil
end

local function parent_dir(path)
    return path and path:match("^(.*)\\[^\\]+\\?$") or nil
end

function UUEPBS_FN.split_path(path)
    local parts = {}
    for part in path:gmatch("[^\\]+") do
        parts[#parts + 1] = part
    end
    return parts
end

local scriptFile = UUEPBS_FN.script_path()
if not scriptFile then
    say("cannot work out where this script lives; nothing to do")
    return
end
local scriptDir = parent_dir(scriptFile)
local modDir = parent_dir(scriptDir)
local modsDir = parent_dir(modDir) or modDir
local nativeDir = modDir .. "\\native"
local dllPath = nativeDir .. "\\UUEPBS.dll"
local inFile = nativeDir .. "\\bridge_in.txt"
local outFile = nativeDir .. "\\bridge_out.txt"
-- The mod was called XTGBodySlider before 2.1; its game profiles are picked up once.
local LEGACY_MOD_FOLDER = "XTGBodySlider"

-- <Game>\<Project>\Binaries\Win64\ue4ss\Mods\UUEPBS\Scripts\main.lua
local projectName, win64Dir = "", nil
do
    local parts = UUEPBS_FN.split_path(scriptDir)
    for i = #parts - 1, 1, -1 do
        if parts[i]:lower() == "binaries" then
            projectName = parts[i - 1] or ""
            win64Dir = table.concat(parts, "\\", 1, math.min(i + 1, #parts))
            break
        end
    end
    if not win64Dir then
        win64Dir = scriptDir
        for _ = 1, 4 do
            win64Dir = parent_dir(win64Dir) or win64Dir
        end
    end
end

local presetFolder = (Config.PresetFolder or "") ~= "" and Config.PresetFolder
    or (win64Dir .. "\\" .. ((Config.PresetFolderName or "") ~= "" and Config.PresetFolderName or "UUEPBS Presets"))
local skinFolder = (Config.SkinFolder or "") ~= "" and Config.SkinFolder
    or (win64Dir .. "\\" .. ((Config.SkinFolderName or "") ~= "" and Config.SkinFolderName or "UUEPBS Skins"))

function UUEPBS_FN.read_text(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local text = f:read("a")
    f:close()
    return text
end

function UUEPBS_FN.file_exists(path)
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

-- Game profile: Scripts\GameProfiles\<project folder>.json
-- Created automatically the first time the mod runs in a game (from an XTGBodySlider install's
-- profile if there is one, else a built-in profile for games we already know, else Config.Default),
-- then read on every start. Edit it freely.
local json = require("uuepbs_json")
local profileDir = scriptDir .. "\\GameProfiles"
local profileKey = projectName ~= "" and projectName or "UnknownGame"
local profileFileName = profileKey:gsub('[<>:"/\\|?*]', "_") .. ".json"
local profileFile = profileDir .. "\\" .. profileFileName
local legacyProfileFile = modsDir .. "\\" .. LEGACY_MOD_FOLDER .. "\\Scripts\\GameProfiles\\" .. profileFileName
local PROFILE_ORDER = { "Project", "Game", "Target", "TargetClassPath", "PrimaryComponent", "IncludeComponents", "ExcludeComponents",
    "SameSkeletonOnly", "WorldMeshSearch", "BodyGroups", "MorphGroups", "ExcludeMorphs", "Hook", "_help" }
local PROFILE_HELP = "Target: actor class to edit (empty = the pawn you control). TargetClassPath: optional full path of that class. "
    .. "PrimaryComponent: mesh whose bones are listed (empty = the Character's Mesh). Include/ExcludeComponents: mesh names. "
    .. "SameSkeletonOnly: also edit other meshes on the actor that share the primary mesh's skeleton. "
    .. "BodyGroups: remap Simplified Panel sliders to this game's bones, e.g. {\"Thighs\": [\"Hip_L\", \"Hip_R\"], \"Waist\": [\"Spine1_M\"]} "
    .. "(real bone names from the Detailed Panel, * wildcards allowed; [] hides a slider; new names add sliders). "
    .. "MorphGroups: Simplified Panel sliders for morph targets, e.g. {\"Breasts\": [\"BreastSize*\"]} (names from Detailed Panel > Morphs). "
    .. "ExcludeMorphs: morph names to hide, e.g. [\"*_corrective*\"]. "
    .. "WorldMeshSearch: true = find meshes by searching every skeletal mesh in the world (slower; only for games where "
    .. "the log says the direct mesh lookup misses meshes)."

-- Games that ship with a ready-made profile (used only when their file does not exist yet).
local BuiltInProfiles = {
    Roku3 = {
        Game = "GON - God Of Nothing",
        Target = "BP_Rokuv3_C",
        TargetClassPath = "/Game/ROKUv3/BP_Rokuv3.BP_Rokuv3_C",
        PrimaryComponent = "CharacterMesh0",
    },
}

local Profile = { name = profileKey }
local profileStatus = ""
local pendingProfileText = nil -- a new profile file still to be written
local needProfileFolder = false

local function apply_profile_data(data)
    for k, v in pairs(data) do
        if type(k) == "string" and k:sub(1, 1) ~= "_" then
            Profile[k] = v
        end
    end
end

do
    for k, v in pairs(Config.Default or {}) do
        Profile[k] = v
    end
    local text = UUEPBS_FN.read_text(profileFile)
    local legacyText = not text and UUEPBS_FN.read_text(legacyProfileFile) or nil
    if text then
        local data, err = json.decode(text)
        if type(data) == "table" then
            apply_profile_data(data)
            profileStatus = "loaded"
        else
            profileStatus = "error: " .. tostring(err)
        end
    elseif legacyText and type(json.decode(legacyText)) == "table" then
        -- Carried over verbatim (comments, Hook pins and all) from the XTGBodySlider install.
        apply_profile_data(json.decode(legacyText))
        pendingProfileText = legacyText
        profileStatus = "migrated"
    else
        -- First run in this game: built-in profile, else an old config.lua "Profiles" entry, else defaults.
        local seed = BuiltInProfiles[projectName] or (Config.Profiles or {})[projectName] or {}
        for k, v in pairs(seed) do
            Profile[k] = v
        end
        local out = { Project = profileKey, _help = PROFILE_HELP }
        for _, k in ipairs(PROFILE_ORDER) do
            if k ~= "Project" and k ~= "_help" and Profile[k] ~= nil then
                out[k] = Profile[k]
            end
        end
        if out.Game == nil then
            out.Game = ""
        end
        out.BodyGroups = json.empty_object
        out.MorphGroups = json.empty_object
        out.ExcludeMorphs = {}
        pendingProfileText = json.encode_profile(out, PROFILE_ORDER)
        profileStatus = "new"
    end
    Profile.name = profileKey
end

local stateDirty = true -- bridge_in.txt needs rewriting

-- Writes a newly created profile. The GameProfiles folder ships with the mod; if it was
-- deleted, the DLL is asked to recreate it (Lua cannot make folders) and this retries.
local function flush_profile()
    if not pendingProfileText then
        return
    end
    local f = io.open(profileFile, "wb")
    if f then
        f:write(pendingProfileText)
        f:close()
        pendingProfileText = nil
        if needProfileFolder then
            needProfileFolder = false
            stateDirty = true
        end
        say("%s game profile %s", profileStatus == "migrated" and "copied the XTGBodySlider" or "created", profileFile)
    elseif not needProfileFolder then
        needProfileFolder = true
        stateDirty = true
    end
end

flush_profile()

---------------------------------------------------------------------------
-- Load the DLL
---------------------------------------------------------------------------
if not UUEPBS_FN.file_exists(dllPath) then
    say("%s is missing - build it (see README) and put it in the native folder", dllPath)
    return
end
if type(package) ~= "table" or type(package.loadlib) ~= "function" then
    say("this UE4SS build has no package.loadlib; the DLL cannot be loaded")
    return
end

-- Leftovers from the last run must not be mistaken for fresh data.
os.remove(outFile)
os.remove(inFile)

do
    local ok, err = package.loadlib(dllPath, "*")
    if not ok then
        say("could not load %s: %s", dllPath, tostring(err))
        return
    end
end

local engineVersion = ""
pcall(function()
    engineVersion = string.format("%d.%d", UnrealVersion:GetMajor(), UnrealVersion:GetMinor())
end)

say("v%s loaded (game folder '%s', UE %s)", VERSION, projectName, engineVersion ~= "" and engineVersion or "?")
if profileStatus:sub(1, 6) == "error:" then
    say("GameProfiles\\%s could not be read (%s); using defaults and leaving the file as it is", profileFileName, profileStatus:sub(8))
elseif profileStatus == "loaded" or profileStatus == "migrated" then
    say("game profile: GameProfiles\\%s%s", profileFileName, (Profile.Target or "") ~= "" and (" (target " .. Profile.Target .. ")") or " (target: the pawn you control)")
end
do
    -- An enabled XTGBodySlider would hook the same function and edit the pose twice.
    local legacyOn = UUEPBS_FN.file_exists(modsDir .. "\\" .. LEGACY_MOD_FOLDER .. "\\enabled.txt")
    local modsList = UUEPBS_FN.read_text(modsDir .. "\\mods.txt") or ""
    for line in modsList:gmatch("[^\r\n]+") do
        local name, flag = line:match("^%s*([^:;%s]+)%s*:%s*(%d)")
        if name == LEGACY_MOD_FOLDER and flag == "1" then
            legacyOn = true
        end
    end
    if legacyOn and UUEPBS_FN.file_exists(modsDir .. "\\" .. LEGACY_MOD_FOLDER .. "\\Scripts\\main.lua") then
        say("XTGBodySlider (the old name of this mod) is still enabled - disable or delete Mods\\%s, both would edit the same pose", LEGACY_MOD_FOLDER)
    end
end

---------------------------------------------------------------------------
-- Object helpers
---------------------------------------------------------------------------
local function alive(obj)
    local ok, valid = pcall(function()
        return obj ~= nil and obj:IsValid()
    end)
    return ok and valid == true
end

local function address_num(obj)
    local ok, a = pcall(function()
        return obj:GetAddress()
    end)
    return ok and a or nil
end

local function address_of(obj)
    return string.format("%X", obj:GetAddress())
end

local function same_object(a, b)
    if a == nil or b == nil then
        return a == b
    end
    local x, y = address_num(a), address_num(b)
    return x ~= nil and x == y
end

local function name_of(obj)
    local ok, name = pcall(function()
        return obj:GetFName():ToString()
    end)
    return ok and name or "?"
end

local function is_default_object(obj)
    local ok, full = pcall(function()
        return obj:GetFullName()
    end)
    return not ok or full:find("Default__", 1, true) ~= nil
end

function UUEPBS_FN.set_of(list)
    local s = {}
    for _, v in ipairs(list or {}) do
        s[string.lower(v)] = true
    end
    return s
end

-- TArray elements come over as RemoteUnrealParam (get() returns the object); plain objects pass through.
function UUEPBS_FN.unwrap(elem)
    local v = elem
    pcall(function()
        if elem ~= nil and elem.get then
            v = elem:get()
        end
    end)
    return v
end

-- Calls fn(object) for every element of a TArray (UE4SS: ForEach) or of a plain Lua list.
local function each_of(list, fn)
    local ok, method = pcall(function()
        return list.ForEach
    end)
    if ok and method then
        list:ForEach(function(_, elem)
            fn(UUEPBS_FN.unwrap(elem))
        end)
    elseif type(list) == "table" then
        for _, elem in ipairs(list) do
            fn(UUEPBS_FN.unwrap(elem))
        end
    end
end

-- Engine classes by path, looked up once. nil when the class is not there: StaticFindObject hands
-- back an invalid object then, which must never reach K2_GetComponentsByClass.
local classCache = {}
function UUEPBS_FN.engine_class(path)
    local c = classCache[path]
    if c == nil then
        local ok, found = pcall(StaticFindObject, path)
        if ok and alive(found) then
            c = found
            classCache[path] = c
        end
    end
    return c
end

local includeSet = UUEPBS_FN.set_of(Profile.IncludeComponents)
local excludeSet = UUEPBS_FN.set_of(Profile.ExcludeComponents)

-- "Skeleton /Game/A/B.B" -> "/Game/A/B.B"
function UUEPBS_FN.object_path(obj)
    local full = obj:GetFullName()
    return full:match("^%S+%s+(.+)$") or full
end

local function mesh_asset(comp)
    local mesh
    pcall(function()
        mesh = comp:GetSkinnedAsset() -- UE 5.1+
    end)
    if not alive(mesh) then
        pcall(function()
            mesh = comp.SkeletalMeshAsset -- UE 5.1+ property
        end)
    end
    if not alive(mesh) then
        pcall(function()
            mesh = comp.SkeletalMesh -- UE4 / UE 5.0
        end)
    end
    return alive(mesh) and mesh or nil
end

-- Address of the component's mesh asset from its properties (a plain read, no engine call).
local function mesh_prop(comp)
    local mesh
    pcall(function()
        mesh = comp.SkeletalMeshAsset -- UE 5.1+
    end)
    if mesh == nil then
        pcall(function()
            mesh = comp.SkeletalMesh -- UE4 / UE 5.0
        end)
    end
    return mesh ~= nil and address_num(mesh) or nil
end

local function mesh_path(comp)
    local mesh = mesh_asset(comp)
    local ok, path = pcall(function()
        return mesh and UUEPBS_FN.object_path(mesh) or nil
    end)
    return ok and path or nil
end

function UUEPBS_FN.skeleton_path(comp)
    local mesh = mesh_asset(comp)
    local ok, path = pcall(function()
        local skeleton = mesh and mesh.Skeleton
        return alive(skeleton) and UUEPBS_FN.object_path(skeleton) or nil
    end)
    return ok and path or nil
end

-- The local PlayerController is looked up once and then reused: FindAllOf walks the whole
-- object array, which is far too slow to do every few seconds on the game thread.
local cachedController = nil

function UUEPBS_FN.player_controller()
    if cachedController and alive(cachedController) then
        return cachedController
    end
    cachedController = nil
    local fallback
    pcall(function()
        for _, pc in ipairs(FindAllOf("PlayerController") or {}) do
            if alive(pc) and not is_default_object(pc) then
                if alive(pc.Pawn) then
                    cachedController = pc
                    return
                end
                fallback = fallback or pc
            end
        end
    end)
    cachedController = cachedController or fallback
    return cachedController
end

local function player_pawn()
    local pc = UUEPBS_FN.player_controller()
    if not pc then
        return nil
    end
    local pawn
    pcall(function()
        pawn = pc.Pawn
    end)
    return alive(pawn) and pawn or nil
end

---------------------------------------------------------------------------
-- Bone hierarchy (cached per mesh asset)
---------------------------------------------------------------------------
local hierarchyCache = {}

function UUEPBS_FN.number_or_nil(v)
    return type(v) == "number" and v or nil
end

-- Parent-relative reference pose, used by the DLL to measure left/right mirroring.
function UUEPBS_FN.read_reference(comp, count)
    local numbers = {}
    local ok = pcall(function()
        for i = 0, count - 1 do
            local t = comp:GetRefPoseTransform(i)
            local r, p, s = t.Rotation, t.Translation, t.Scale3D
            local values = { r.X, r.Y, r.Z, r.W, p.X, p.Y, p.Z, s.X, s.Y, s.Z }
            for k = 1, 10 do
                local v = UUEPBS_FN.number_or_nil(values[k])
                if not v then
                    error("not a number")
                end
                numbers[#numbers + 1] = string.format("%.7g", v)
            end
        end
    end)
    if ok and #numbers == count * 10 then
        return table.concat(numbers, " ")
    end
    return nil
end

-- Skeletons on disk (native\skeleton_cache.txt): reading a 400-bone skeleton takes over a thousand
-- engine calls (names, parents, reference pose) - 15-30 ms the first time a mesh is seen, every session.
-- What was read is kept per mesh asset and reused in later sessions after a two-bone spot check (a game
-- update that changes a skeleton under the same path and bone count is read again). New entries are
-- appended; a later entry for the same mesh wins. Entries: "skel <key>", "names ...", "parents ...",
-- "ref <numbers>" / "ref -" (not available) / "ref ?" (not read yet).
local SKELETON_FILE = nativeDir .. "\\skeleton_cache.txt"
local SKELETON_HEADER = "UUEPBS skeletons 1"
local SKELETON_MAX_BYTES = 16 * 1024 * 1024
local diskSkeletons = nil -- key -> { names, parents, reference (string | false = not available | nil = not read) }
local skeletonFileOk = true

function UUEPBS_FN.load_disk_skeletons()
    diskSkeletons = {}
    local text = UUEPBS_FN.read_text(SKELETON_FILE)
    if not text then
        return
    end
    if #text > SKELETON_MAX_BYTES or text:sub(1, #SKELETON_HEADER) ~= SKELETON_HEADER then
        os.remove(SKELETON_FILE) -- too big, or an older format: start over
        return
    end
    local entry, count = nil, 0
    for line in text:gmatch("[^\n]+") do
        local kind, rest = line:match("^(%a+)\t(.*)$")
        if kind == "skel" then
            entry = { names = nil, parents = nil, reference = nil }
            diskSkeletons[rest] = entry
            count = count + 1
        elseif entry and kind == "names" then
            entry.names = rest
        elseif entry and kind == "parents" then
            entry.parents = rest
        elseif entry and kind == "ref" then
            if rest == "-" then
                entry.reference = false
            elseif rest ~= "?" then
                entry.reference = rest
            end
        end
    end
    chatter("%d skeleton(s) known from earlier sessions", count)
end

function UUEPBS_FN.save_disk_skeleton(key, h)
    if not skeletonFileOk or key:sub(1, 1) == "?" then
        return
    end
    local ref = h.reference or (h.referenceTried and "-" or "?")
    local body = "skel\t" .. key .. "\nnames\t" .. h.names .. "\nparents\t" .. h.parents .. "\nref\t" .. ref .. "\n"
    if body:find("\r", 1, true) or select(2, body:gsub("\n", "")) ~= 4 then
        return -- a name with a line break would break the file
    end
    local fresh = not UUEPBS_FN.file_exists(SKELETON_FILE)
    local f = io.open(SKELETON_FILE, "ab")
    if not f then
        skeletonFileOk = false
        return
    end
    if fresh then
        f:write(SKELETON_HEADER, "\n")
    end
    f:write(body)
    f:close()
end

-- A skeleton from disk is used only if the mesh's first and last bone still have the same names.
function UUEPBS_FN.disk_skeleton(comp, key, count)
    if not diskSkeletons then
        UUEPBS_FN.load_disk_skeletons()
    end
    local d = diskSkeletons[key]
    if not d or not d.names or not d.parents then
        return nil
    end
    local first, last = d.names:match("^([^\t]*)"), d.names:match("([^\t]*)$")
    local ok, same = pcall(function()
        return comp:GetBoneName(0):ToString() == first and comp:GetBoneName(count - 1):ToString() == last
    end)
    if not (ok and same) then
        diskSkeletons[key] = nil
        chatter("skeleton of %s changed since it was saved; reading it again", key)
        return nil
    end
    return {
        count = count,
        names = d.names,
        parents = d.parents,
        reference = d.reference or nil,
        referenceTried = d.reference ~= nil,
    }
end

local function read_hierarchy(comp, wantReference)
    local count = comp:GetNumBones()
    if not count or count <= 0 then
        return nil
    end
    local key = (mesh_path(comp) or "?") .. "#" .. count
    local cached = hierarchyCache[key]
    if cached and (cached.reference ~= nil or not wantReference or cached.referenceTried) then
        return cached
    end

    local changed = false
    if not cached then
        cached = key:sub(1, 1) ~= "?" and UUEPBS_FN.disk_skeleton(comp, key, count) or nil
    end
    if not cached then
        local names, fnames, index = {}, {}, {}
        for i = 0, count - 1 do
            local fname = comp:GetBoneName(i)
            local name = fname:ToString()
            names[i + 1] = name
            fnames[i + 1] = fname
            index[string.lower(name)] = i
        end
        local parents = {}
        for i = 1, count do
            local parent = comp:GetParentBone(fnames[i]):ToString()
            local p = index[string.lower(parent)]
            parents[i] = p ~= nil and p or -1
        end
        cached = {
            count = count,
            names = table.concat(names, "\t"),
            parents = table.concat(parents, "\t"),
        }
        changed = true
    end
    hierarchyCache[key] = cached
    if wantReference and not cached.referenceTried then
        cached.referenceTried = true
        cached.reference = UUEPBS_FN.read_reference(comp, count)
        changed = true
        chatter("reference pose %s", cached.reference and "read" or "not available (mirroring will be measured in game)")
    end
    if changed then
        UUEPBS_FN.save_disk_skeleton(key, cached)
    end
    return cached
end

---------------------------------------------------------------------------
-- Morph targets (cached per mesh asset)
---------------------------------------------------------------------------
local MAX_MORPHS = 1024
local morphNameCache = {}

-- Names of the mesh asset's morph targets, tab separated, or nil when it has none.
local function read_morph_names(comp)
    local mesh = mesh_asset(comp)
    if not mesh then
        return nil
    end
    local key = mesh_path(comp) or tostring(address_num(mesh))
    local cached = morphNameCache[key]
    if cached ~= nil then
        return cached or nil
    end
    local names, seenName = {}, {}
    pcall(function()
        local list = mesh.MorphTargets
        if list == nil then
            return
        end
        local function add(elem)
            local m = elem
            if type(elem) ~= "nil" then
                pcall(function()
                    if elem.get then
                        m = elem:get() -- UE4SS hands TArray elements over as RemoteUnrealParam
                    end
                end)
            end
            if #names < MAX_MORPHS and alive(m) then
                local n = clean(name_of(m))
                if n ~= "" and n ~= "?" and n ~= "None" and not seenName[string.lower(n)] then
                    seenName[string.lower(n)] = true
                    names[#names + 1] = n
                end
            end
        end
        if list.ForEach then
            list:ForEach(function(_, elem)
                add(elem)
            end)
        else
            for i = 1, math.min(#list, MAX_MORPHS) do
                add(list[i])
            end
        end
    end)
    local text = #names > 0 and table.concat(names, "\t") or false
    morphNameCache[key] = text
    if text then
        chatter("%d morph target(s) on %s", #names, key)
    end
    return text or nil
end

function UUEPBS_FN.morph_set(text)
    if not text then
        return nil
    end
    local set = {}
    for name in text:gmatch("[^\t]+") do
        set[string.lower(name)] = name
    end
    return set
end

---------------------------------------------------------------------------
-- Target selection
---------------------------------------------------------------------------
-- The window edits one character at a time (the target). Every other character that has
-- been picked and edited before keeps its sliders: the DLL lists those ("keep") and they
-- are scanned too. Characters that were never edited are not touched at all.
-- Actor keys: "player" for the default character (the pawn you control, or the profile's
-- Target), so its sliders follow respawns and level changes; otherwise the actor's address.
local PLAYER_KEY = "player"
local MAX_KEPT = math.max(0, tonumber(Config.MaxEditedCharacters) or 16)
local MAX_MESHES = math.max(8, math.min(64, tonumber(Config.MaxTrackedMeshes) or 64)) -- the DLL tracks at most 64

local pickedId = nil -- address chosen in the window's picker (nil = automatic)
local target = nil -- current actor
local targetInfo = { id = "", label = "", key = PLAYER_KEY }
local rigs = {} -- list of { comp, address, label, primary, hierarchy, actorKey, ownerLabel, morphs, morphSet }
local candidates = {}
local candidatesText = ""
local knownActors = {} -- actor key -> { actor, full, label } for characters that have been the target
local keptOrder, keptSet = {}, {} -- characters with edits, from the DLL ("keep" lines)
local keptInRange = {} -- actor key -> near the player at the last scan (kept NPCs)
local goneKeys = {} -- kept characters that no longer exist (reported until the DLL drops them)

-- 这个网格是否在 config.AlwaysEditMeshes 的「必须一起改」名单里（组件名或网格资源名包含匹配）。
-- 用途：OnlyMainMesh 跳过附属网格时，脸部骨骼所在的头部网格必须保留，否则捏脸看不出效果。
-- 这个网格是否在 config.ExtraEditMeshes 的「额外参与修改」名单里。
-- 返回 nil（不在名单里）、"all"（一起改所有骨骼）或 "face"（只改 FACIAL_ 面部骨骼）。
-- 只看**组件名**（包含匹配），刻意不调 GetSkeletalMeshAsset：
-- 那个调用要读网格资源，在关卡加载 / 换装 mod 替换网格的瞬间容易碰到失效对象，
-- 而 UE4SS 里这种访问是原生崩溃（pcall 拦不住）。
function UUEPBS_FN.mesh_wanted(comp, label_lower)
    local list = Config.ExtraEditMeshes
    if type(list) ~= "table" then
        list = Config.AlwaysEditMeshes -- 旧配置兼容：纯字符串列表 = 全部骨骼都改
    end
    if type(list) ~= "table" then
        return nil
    end
    if label_lower == nil then
        label_lower = string.lower(name_of(comp))
    end
    for _, entry in ipairs(list) do
        local needle, face_only = nil, false
        if type(entry) == "table" then
            needle = string.lower(tostring(entry.name or ""))
            face_only = entry.face_only == true
        else
            -- 旧配置兼容：v1.4 的 AlwaysEditMeshes 当年就是为头部加的，按 face_only 处理，
            -- 否则升级后旧 config 会继续让身体缩放套到头上（过场头部穿模照旧）。
            needle = string.lower(tostring(entry or ""))
            face_only = needle:find("head", 1, true) ~= nil
        end
        if needle ~= "" and label_lower:find(needle, 1, true) then
            return face_only and "face" or "all"
        end
    end
    return nil
end

function UUEPBS_FN.actor_label(actor, pawn)
    local label = name_of(actor)
    if pawn and same_object(actor, pawn) then
        label = label .. " (player)"
    end
    return label
end

local function full_name(obj)
    local ok, full = pcall(function()
        return obj:GetFullName()
    end)
    return ok and full or nil
end

local profileTarget = nil -- last actor of the profile's Target class

function UUEPBS_FN.find_profile_target()
    for _, a in ipairs(FindAllOf(Profile.Target) or {}) do
        if alive(a) and not is_default_object(a) then
            profileTarget = a
            return a
        end
    end
    profileTarget = nil
    return nil
end

function UUEPBS_FN.default_target()
    if Profile.Target and Profile.Target ~= "" then
        -- Keep the one we found while it lives; only search again when it is gone.
        if profileTarget and alive(profileTarget) then
            return profileTarget
        end
        return UUEPBS_FN.find_profile_target()
    end
    return player_pawn()
end

-- The default character without any object search (nil when it is not known right now).
function UUEPBS_FN.cheap_default()
    if Profile.Target and Profile.Target ~= "" then
        return (profileTarget and alive(profileTarget)) and profileTarget or nil
    end
    return player_pawn()
end

local function key_of(actor, default)
    if default and same_object(actor, default) then
        return PLAYER_KEY
    end
    return address_of(actor)
end

-- Filled in further down (they need helpers defined later).
local late = {}
-- Characters seen through the new-object notification: the picker lists these while the window
-- stays open instead of walking the whole object array every few seconds (that walk takes long
-- enough in big games to be felt). The full search runs when the window opens and on Refresh.
local liveCharacters = {} -- { obj, full }
local liveCharactersSeen = false
-- The live list may have missed characters loaded with a level, so the first listing after a start or a
-- reload walks the object array; later ones (opening the window or the list) only re-sort what is known.
local liveStale = true
local USE_LIVE_LIST = #(Config.CandidateClasses or {}) == 1 and (Config.CandidateClasses or {})[1] == "Character"

local function note_character(obj)
    if #liveCharacters >= 4096 then
        local keep = {}
        for _, e in ipairs(liveCharacters) do
            if alive(e.obj) then
                keep[#keep + 1] = e
            end
        end
        liveCharacters = keep
    end
    if #liveCharacters < 4096 then
        liveCharacters[#liveCharacters + 1] = { obj = obj }
    end
end

-- Lists characters for the picker: the player first, then the nearest ones. `full` walks the object
-- array; otherwise the characters noticed since the last full walk are used.
local function refresh_candidates(full)
    local pool, seen = {}, {}
    local pawn = player_pawn()
    local function add(actor)
        if not alive(actor) or is_default_object(actor) then
            return
        end
        local id = address_of(actor)
        if id and not seen[id] then
            seen[id] = true
            pool[#pool + 1] = actor
        end
    end
    if pawn then
        add(pawn)
    end
    if Profile.Target and Profile.Target ~= "" then
        if full or not USE_LIVE_LIST then
            for _, a in ipairs(FindAllOf(Profile.Target) or {}) do
                add(a)
            end
        elseif profileTarget then
            add(profileTarget)
        end
    end
    if full or not USE_LIVE_LIST or not liveCharactersSeen then
        local fresh = {}
        for _, class in ipairs(Config.CandidateClasses or {}) do
            for _, a in ipairs(FindAllOf(class) or {}) do
                add(a)
                fresh[#fresh + 1] = { obj = a }
            end
        end
        if USE_LIVE_LIST then
            liveCharacters, liveCharactersSeen = fresh, true
        end
    else
        local keep = {}
        for _, e in ipairs(liveCharacters) do
            if alive(e.obj) then
                keep[#keep + 1] = e
                add(e.obj)
            end
        end
        liveCharacters = keep
    end
    -- characters with sliders, even if the lists above missed them
    for key in pairs(keptSet) do
        local k = knownActors[key]
        if k and alive(k.actor) and full_name(k.actor) == k.full then
            add(k.actor)
        end
    end
    if full and USE_LIVE_LIST then
        liveStale = false
    end
    -- nearest first (the list is capped)
    local origin = pawn and alive(pawn) and late.location and late.location(pawn) or nil
    local entries = {}
    for _, a in ipairs(pool) do
        local d = math.huge
        if pawn and same_object(a, pawn) then
            d = -1
        elseif origin then
            local p = late.location(a)
            if p then
                d = (p[1] - origin[1]) ^ 2 + (p[2] - origin[2]) ^ 2 + (p[3] - origin[3]) ^ 2
            end
        end
        entries[#entries + 1] = { actor = a, d = d, n = #entries }
    end
    table.sort(entries, function(x, y)
        if x.d ~= y.d then
            return x.d < y.d
        end
        return x.n < y.n
    end)
    -- Capped at MaxCandidates, but characters with sliders (kept) are always listed, wherever they are.
    local list, plain = {}, 0
    local cap = Config.MaxCandidates or 40
    local default = UUEPBS_FN.cheap_default()
    for _, e in ipairs(entries) do
        local key = key_of(e.actor, default)
        local edited = keptSet[key] ~= nil
        if not edited then
            plain = plain + 1
        end
        if edited or plain <= cap then
            local label = UUEPBS_FN.actor_label(e.actor, pawn)
        -- show who a character is recognised as when that differs from its object name
            if late.identity and not (default and same_object(e.actor, default)) then
                local ok, ident = pcall(late.identity, e.actor)
                if ok and ident and ident ~= name_of(e.actor) and not ident:find("@", 1, true) then
                    label = label .. "  = " .. ident
                end
            end
            -- distance from the player, whole metres (only in the list; the label stays a name)
            local dist = (e.d >= 0 and e.d < math.huge) and string.format("   %d m", math.floor(math.sqrt(e.d) / 100 + 0.5)) or ""
            list[#list + 1] = { id = address_of(e.actor), label = label, actor = e.actor, key = key, dist = dist }
        end
    end
    candidates = list
    local parts = {}
    for _, c in ipairs(list) do
        parts[#parts + 1] = c.id .. "\t" .. c.label .. c.dist .. "\t" .. c.key
    end
    local text = table.concat(parts, "\n")
    if text ~= candidatesText then
        candidatesText = text
        stateDirty = true
    end
end

local function resolve_target()
    if pickedId then
        for _, c in ipairs(candidates) do
            if c.id == pickedId and alive(c.actor) then
                return c.actor
            end
        end
        refresh_candidates(true)
        for _, c in ipairs(candidates) do
            if c.id == pickedId and alive(c.actor) then
                return c.actor
            end
        end
        say("picked character is gone, back to automatic")
        pickedId = nil
    end
    return UUEPBS_FN.default_target()
end

-- The actor behind a kept character's key, or nil (and reported gone) when it no longer exists.
local function resolve_kept(key, default, pawn)
    if key == PLAYER_KEY then
        return default, default and UUEPBS_FN.actor_label(default, pawn) or nil
    end
    local k = knownActors[key]
    if not k then
        -- Not seen as the target by this script (e.g. the mod was reloaded): find it by address.
        for _, c in ipairs(candidates) do
            if c.id == key and alive(c.actor) then
                k = { actor = c.actor, full = full_name(c.actor), label = c.label }
                knownActors[key] = k
                break
            end
        end
    end
    -- Same address but another object (the memory was reused) counts as gone too.
    if k and alive(k.actor) and full_name(k.actor) == k.full then
        return k.actor, k.label
    end
    knownActors[key] = nil
    if not goneKeys[key] then
        goneKeys[key] = true
        stateDirty = true
        say("%s is gone; its sliders are dropped", k and k.label or key)
    end
    return nil
end

---------------------------------------------------------------------------
-- Remembered NPCs
---------------------------------------------------------------------------
-- An NPC's identity survives reloads (its address does not): the actor's name without the
-- instance number ("Anca_243" -> "Anca"), or for actors spawned without a name, class@face mesh.
-- The DLL saves each edited NPC's sliders under its identity and lists them ("remember"); new
-- characters are checked against that list and reported ("npc") so their sliders come back.
local REMEMBER = Config.RememberCharacters ~= false
local RANGE = tonumber(Config.CharacterRange) or 5000 -- cm; 0 = any distance
local remembered = {} -- identity -> true (from the DLL)
local rememberedText = ""
local sighted = {} -- actor key -> { actor, full, identity, label } remembered NPCs that are loaded
-- Character Switch Watcher state (see that section further down)
local Switch = {
    who = nil, comp = nil, full = nil, mesh = nil, -- who is played, and the mesh that says so
    party = {}, -- face mesh -> true: party members (played this session, or with a saved player@ file)
    links = {}, -- actor key -> { actor, full, who, label }: NPCs that are a party member (followers)
    faces = {}, -- actor full name -> face mesh (only found faces are cached: a character may be dressed later)
    queue = {}, queued = {}, -- characters to look at, a few per tick
}
Switch.MAX_LINKS = 4 -- NPCs sharing one party member's sliders at most
Switch.CHECKS_PER_TICK = 8
local newCharacters = {} -- { obj, due } from NotifyOnNewObject, checked once they are set up
local identityCache = {} -- actor full name -> identity (full names are unique among live objects; addresses get reused)
local MAX_SAME = math.max(1, tonumber(Config.MaxSameIdentity) or 2)
local sameWarned = {}

-- Character names in Unreal:
--   * placed in a map: the name saved with the level, a short number (Gatekeeper_church2_277,
--     Anca_243). Stable across loads, and different numbers are different people.
--   * spawned at run time: the engine makes up a number counting down from 2147483647
--     (Gatekeeper_church2_2147465868). The rest of the name is only the template it was spawned
--     from, often shared by a whole squad.
-- A spawned character usually still points at the placed record it was spawned for (Dawnwalker:
-- the "Stub" component -> DogwoodAIStub "Gatekeeper_church2_277"). find_link() looks for such a
-- reference: an object property on the actor or one of its components whose value is a placed
-- object with the same name. Where it is found is remembered per class, so it is searched once.
local function split_number(name)
    return tostring(name or ""):match("^(.-)_(%d+)$")
end

local function is_runtime_number(num)
    return num ~= nil and #num >= 7
end

-- Strips a run-time instance number (7+ digits). Short numbers are kept.
local function stem(name)
    local base, num = split_number(name)
    if is_runtime_number(num) then
        return base
    end
    return tostring(name or "")
end

local function safe_id(text)
    local id = tostring(text):gsub('[<>:"/\\|?*%c]', "_")
    return id:sub(1, 80)
end

local LINK_SEARCH = Config.IdentityLinkSearch ~= false
local linkByClass = {} -- actor class -> { holder = component name or "", prop = name } | number of failed searches
local objectPropsByClass = {} -- class full name -> game-declared object property names
local linkFailLimit = 3

local function components_of(actor)
    local out = {}
    local cls = UUEPBS_FN.engine_class("/Script/Engine.ActorComponent")
    if cls then
        pcall(function()
            each_of(actor:K2_GetComponentsByClass(cls), function(c)
                out[#out + 1] = c
            end)
        end)
    end
    return out
end

-- Object properties declared by the game (engine base classes are skipped: they never hold such a link).
local function object_props(obj)
    local cls
    pcall(function()
        cls = obj:GetClass()
    end)
    local key = cls and full_name(cls)
    if not key then
        return {}
    end
    local cached = objectPropsByClass[key]
    if cached then
        return cached
    end
    local names = {}
    pcall(function()
        local s, depth = cls, 0
        while s and depth < 16 do
            local path = full_name(s) or ""
            if path == "" or path:find(" /Script/Engine.", 1, true) or path:find(" /Script/CoreUObject.", 1, true) then
                break
            end
            s:ForEachProperty(function(prop)
                local kind = ""
                pcall(function()
                    kind = prop:GetClass():GetFName():ToString()
                end)
                if kind == "ObjectProperty" then
                    names[#names + 1] = prop:GetFName():ToString()
                end
            end)
            local ok, super = pcall(function()
                return s:GetSuperStruct()
            end)
            s = ok and super and (super.IsValid == nil or super:IsValid()) and super or nil
            depth = depth + 1
        end
    end)
    objectPropsByClass[key] = names
    return names
end

-- The placed object `value` names the same character as base ("Gatekeeper_church2").
local function placed_twin(value, base)
    if value == nil or not alive(value) then
        return nil
    end
    local n = name_of(value)
    local b, num = split_number(n)
    if b and not is_runtime_number(num) and b:lower() == base:lower() then
        return n
    end
    return nil
end

local function read_prop(holder, prop)
    local ok, v = pcall(function()
        return holder[prop]
    end)
    return ok and v or nil
end

-- Returns the placed name a spawned character belongs to, and whether its class is known to have one.
local function find_link(actor, cls, base)
    local known = linkByClass[cls]
    if type(known) == "table" then
        local holder = actor
        if known.holder ~= "" then
            holder = nil
            for _, c in ipairs(components_of(actor)) do
                if name_of(c) == known.holder then
                    holder = c
                    break
                end
            end
        end
        return holder and placed_twin(read_prop(holder, known.prop), base) or nil, true
    end
    if not LINK_SEARCH or (known or 0) >= linkFailLimit then
        return nil, false
    end
    local holders = { { "", actor } }
    for _, c in ipairs(components_of(actor)) do
        holders[#holders + 1] = { name_of(c), c }
    end
    for _, h in ipairs(holders) do
        for _, prop in ipairs(object_props(h[2])) do
            local twin = placed_twin(read_prop(h[2], prop), base)
            if twin then
                linkByClass[cls] = { holder = h[1], prop = prop }
                say("spawned %s characters are recognised through %s%s (%s is %s)", cls, h[1] ~= "" and (h[1] .. ".") or "", prop,
                    name_of(actor), twin)
                return twin, true
            end
        end
    end
    linkByClass[cls] = (known or 0) + 1
    return nil, false
end

local function class_name(actor)
    local cls = "?"
    pcall(function()
        cls = name_of(actor:GetClass())
    end)
    return cls
end

local function identity_of(actor)
    local full = full_name(actor)
    local cached = full and identityCache[full]
    if cached ~= nil then
        return cached or nil
    end
    local cls = class_name(actor)
    local raw = name_of(actor)
    -- "BP_NonPlayerCharacter_C" or "BP_NonPlayerCharacter_C_12": the engine's default name, not a person's
    local generic = raw == cls or (raw:sub(1, #cls + 1) == cls .. "_" and raw:sub(#cls + 2):match("^%d+$") ~= nil)
    local id
    local strong = true -- only identities that cannot change later are cached
    if not generic and raw ~= "" and raw ~= "?" then
        local base, num = split_number(raw)
        if is_runtime_number(num) then
            -- spawned: the placed record it belongs to, else the template name ("Esme")
            local twin, classHasLink = find_link(actor, cls, base)
            if twin then
                id = safe_id(twin)
            else
                id = safe_id(base)
                strong = not classHasLink -- its link may just not be set yet
            end
        else
            id = safe_id(raw) -- placed: "Anca_243", "Gatekeeper_church2_277"
        end
    else
        -- spawned without a name: its class plus the face/head mesh it wears (else its main mesh)
        local mesh
        local skel = UUEPBS_FN.engine_class("/Script/Engine.SkeletalMeshComponent")
        pcall(function()
            each_of(skel and actor:K2_GetComponentsByClass(skel) or {}, function(c)
                local n = name_of(c):lower()
                if not mesh and (n:find("face", 1, true) or n:find("head", 1, true)) then
                    local m = mesh_asset(c)
                    mesh = m and name_of(m) or nil
                end
            end)
        end)
        if not mesh then
            -- no face mesh (yet): fall back to the main mesh, but look again next time
            strong = false
            pcall(function()
                local m = alive(actor.Mesh) and mesh_asset(actor.Mesh)
                mesh = m and name_of(m) or nil
            end)
        end
        id = mesh and safe_id(stem(cls) .. "@" .. mesh) or nil
    end
    if full and id and strong then
        identityCache[full] = id
    end
    return id
end

-- The stored wrapper still points at the object it was taken from (not a destroyed one, and
-- not a new object that got the same address). Checked before calling anything on it.
local function still(obj, full)
    return full ~= nil and alive(obj) and full_name(obj) == full
end

local function location_of(actor)
    local ok, v = pcall(function()
        local l = actor:K2_GetActorLocation()
        return { l.X, l.Y, l.Z }
    end)
    return ok and type(v) == "table" and type(v[1]) == "number" and v or nil
end

late.identity, late.location = identity_of, location_of

-- NPCs are only sculpted while they are this close to the player (CharacterRange in config.lua).
-- An NPC already in range only counts as out of it 10% further away, so one standing right at the
-- edge (or walking around on it) doesn't flip in and out, causing a rescan each time.
local function in_range(actor, origin, full, wasNear)
    if RANGE <= 0 or not origin then
        return true
    end
    if full and not still(actor, full) then
        return false
    end
    local p = location_of(actor)
    if not p then
        return true
    end
    local dx, dy, dz = p[1] - origin[1], p[2] - origin[2], p[3] - origin[3]
    local r = wasNear and RANGE * 1.1 or RANGE
    return dx * dx + dy * dy + dz * dz <= r * r
end

local function player_origin()
    local p = UUEPBS_FN.cheap_default()
    return p and alive(p) and location_of(p) or nil
end

-- Is this a remembered character? Then report it (once per appearance).
local function check_character(actor)
    if not alive(actor) or is_default_object(actor) then
        return
    end
    local default = UUEPBS_FN.cheap_default()
    if default and same_object(actor, default) then
        return -- the player has its own session file
    end
    if Switch.links[address_of(actor)] then
        return -- a party member's follower (Character Switch Watcher): shares the party member's sliders
    end
    local id = identity_of(actor)
    if not id or not remembered[id] then
        return
    end
    local key = address_of(actor)
    if sighted[key] then
        return
    end
    -- Several loaded characters with the same identity: only the first few get the sliders.
    local same = 0
    for _, e in pairs(sighted) do
        if e.identity == id then
            same = same + 1
        end
    end
    if same >= MAX_SAME then
        if not sameWarned[id] then
            sameWarned[id] = true
            say("more than %d loaded characters are recognised as %s; the others are left alone (MaxSameIdentity in config.lua)", MAX_SAME, id)
        end
        return
    end
    local label = UUEPBS_FN.actor_label(actor, nil)
    sighted[key] = { actor = actor, full = full_name(actor), identity = id, label = label }
    knownActors[key] = knownActors[key] or { actor = actor, full = sighted[key].full, label = label }
    stateDirty = true
    chatter("remembered character %s found (%s)", label, id)
end

local function check_new_characters(now)
    if not REMEMBER or next(remembered) == nil then
        newCharacters = {}
        return
    end
    local keep = {}
    for _, n in ipairs(newCharacters) do
        if now >= n.due then
            pcall(check_character, n.obj)
        else
            keep[#keep + 1] = n
        end
    end
    newCharacters = keep
    for key, e in pairs(sighted) do
        if not alive(e.actor) or full_name(e.actor) ~= e.full then
            sighted[key] = nil
            stateDirty = true
        end
    end
end

-- Characters already loaded (script start, or the remembered list changed): the picker's list.
local function sweep_characters()
    if not REMEMBER or next(remembered) == nil then
        return
    end
    if USE_LIVE_LIST and liveCharactersSeen then
        for _, e in ipairs(liveCharacters) do
            pcall(check_character, e.obj)
        end
    else
        for _, c in ipairs(candidates) do
            pcall(check_character, c.actor)
        end
    end
end

---------------------------------------------------------------------------
-- Character Switch Watcher (CharacterSwitchWatcher in config.lua, off by default)
---------------------------------------------------------------------------
-- Party games often keep one player pawn and swap its meshes when you switch characters (Clair
-- Obscur: Expedition 33 - Lune, Maelle and Gustave all play as BP_jRPG_Character_World_C). The player's
-- sliders would then follow the pawn to whoever is played next. With the watcher on, the played
-- character is recognised by its face mesh (else its head mesh, else its main mesh) and reported to the
-- DLL ("switch"), which gives every character its own sliders (saved as _characters\player@<face>.json).

local function switch_on()
    return Config.CharacterSwitchWatcher == true
end

-- The mesh that says who a character is: a face mesh first, then a head mesh (component or asset name;
-- after a switch the component may have a made-up name like SkeletalMeshComponent_2147474444 while its
-- asset is still Maelle_v2_FaceMesh). "face" first, so a Headgear piece doesn't win. Returns comp, asset name.
function Switch.face_mesh_in(comps)
    for _, word in ipairs({ "face", "head" }) do
        for _, c in ipairs(comps) do
            local m = mesh_asset(c)
            if m then
                local an = name_of(m)
                if name_of(c):lower():find(word, 1, true) or an:lower():find(word, 1, true) then
                    return c, an
                end
            end
        end
    end
    return nil
end

-- Is this NPC a party member (the follower version of someone you play)? Then it shares their sliders.
function Switch.check(actor)
    if not alive(actor) or is_default_object(actor) then
        return
    end
    local default = UUEPBS_FN.cheap_default()
    if default and same_object(actor, default) then
        return
    end
    local full = full_name(actor)
    local key = full and address_of(actor)
    if not key or Switch.links[key] then
        return
    end
    local who = Switch.faces[full]
    if not who then
        local comps = {}
        local skel = UUEPBS_FN.engine_class("/Script/Engine.SkeletalMeshComponent")
        if skel then
            pcall(function()
                each_of(actor:K2_GetComponentsByClass(skel), function(c)
                    if alive(c) then
                        comps[#comps + 1] = c
                    end
                end)
            end)
        end
        local _, an = Switch.face_mesh_in(comps)
        who = an and safe_id(an) or nil
        if who then
            Switch.faces[full] = who
        end
    end
    if not who or not Switch.party[who] then
        return
    end
    local same = 0
    for _, l in pairs(Switch.links) do
        if l.who == who then
            same = same + 1
        end
    end
    if same >= Switch.MAX_LINKS then
        return
    end
    local label = UUEPBS_FN.actor_label(actor, nil)
    Switch.links[key] = { actor = actor, full = full, who = who, label = label }
    sighted[key] = nil -- not a remembered NPC of its own: it shares the party member's sliders
    knownActors[key] = knownActors[key] or { actor = actor, full = full, label = label }
    stateDirty = true
    say("Character Switch Watcher: %s is %s (shares that party member's sliders)", label, who)
end

function Switch.enqueue(obj, due)
    local key = address_num(obj)
    if key and not Switch.queued[key] then
        Switch.queued[key] = true
        Switch.queue[#Switch.queue + 1] = { obj = obj, due = due or 0 }
    end
end

-- A party member became known (played, or a saved file): look through the characters already loaded.
function Switch.add(who)
    if Switch.party[who] then
        return
    end
    Switch.party[who] = true
    for _, e in ipairs(liveCharacters) do
        Switch.enqueue(e.obj)
    end
    for _, c in ipairs(candidates) do
        Switch.enqueue(c.actor)
    end
end

-- Each tick: a few characters looked at, and followers that went away dropped.
function Switch.tick(now)
    if not switch_on() then
        return
    end
    for key, l in pairs(Switch.links) do
        if not still(l.actor, l.full) then
            Switch.links[key] = nil
            stateDirty = true
        end
    end
    if next(Switch.party) == nil then
        return
    end
    local done, keep = 0, {}
    for _, q in ipairs(Switch.queue) do
        if done < Switch.CHECKS_PER_TICK and now >= q.due then
            done = done + 1
            Switch.queued[address_num(q.obj) or 0] = nil
            pcall(Switch.check, q.obj)
        else
            keep[#keep + 1] = q
        end
    end
    Switch.queue = keep
end

-- "Lune_FaceMesh" -> "Lune" for the window (the identity itself keeps the full mesh name)
local function switch_display(who)
    local d = who:gsub("_?[Ff]ace_?[Mm]esh$", ""):gsub("_?[Ff]ace$", ""):gsub("_?[Hh]ead$", "")
    return d ~= "" and d or who
end

---------------------------------------------------------------------------
-- Scanning
---------------------------------------------------------------------------
-- Every character is looked at on its own ("collected"), at most one per tick: an NPC walking into
-- range costs a small lookup on that NPC, not a rescan of everyone. (Up to 2.5 every change was a
-- full rescan that walked every skeletal mesh in the world - about 1,000 in a Dawnwalker town -
-- and rebuilt every character, felt as a hitch each time an edited NPC came or went.)
--
-- A character's meshes come from the actor itself (K2_GetComponentsByClass lists every mesh it owns,
-- also those created by another of its components, e.g. Dawnwalker's Appearance slots) plus the
-- meshes of actors attached to it (outfits some games and mods spawn as their own actor). The old
-- world search (every skeletal mesh, matched by owner and attachment) is the fallback: for a
-- character the direct lookup finds no mesh on, when the profile asks for it ("WorldMeshSearch"),
-- or for the rest of the session when a one-time check finds a mesh the direct lookup missed.
local scanCount = 0 -- sent to the DLL, so a re-collect always reaches it (re-tracks stale meshes)
local rigsText = ""
local rigsChanged = false -- the sculpted meshes changed: morph weights need applying again
local make_plan, watch_characters, settle_due, process_queue, scan_status, note_switch
do
    -- Games often finish assembling a character after it appears (outfit actors attached later,
    -- placeholder meshes swapped for the real ones), so a new character is checked again a few times
    -- while it settles. A check costs a few property reads; the character is only collected again
    -- when one of its meshes changed or it has more or fewer of them.
    local SETTLE_MS = { 1000, 3000, 7000, 15000, 30000 }
    local CHECK_STEP = 3 -- settle step (7 s) at which the direct lookup is compared once with the world search
    local worldSearch = Profile.WorldMeshSearch == true -- every collect uses the world search
    local lookupChecked = worldSearch
    -- Once the direct lookup has found meshes on some character, it works in this game: a character it
    -- then finds no meshes on simply has none right now (still being dressed, or being torn down - Dawnwalker
    -- unloads an NPC's meshes a few seconds before the NPC goes), and a world search would find nothing
    -- usable either, for ~50 ms.
    local directProven = false

    local chars = {} -- actor key -> collected character { actor, addr, full, label, rigs, how, count, ms }
    local plan, planByKey, plannedAddr = {}, {}, {} -- characters wanted (target first, then kept NPCs nearest first)
    local keptActors = {} -- actor key -> actor, kept characters in the plan
    local queue, queued = {}, {} -- actor keys waiting to be collected
    local settles = {} -- actor key -> { due = { times }, step } for characters still settling
    local seenActor = {} -- actor key -> "address|full name" it was last collected for (a new one settles)
    local lastReport = {} -- actor key -> scan report last logged
    local slowSaid = {} -- actor key -> ms of the last slow scan shown
    local leftOutText = ""
    local keptOverflow = 0
    local fullPass = nil -- { t0, ms, chars, meshes } while a full rescan is being worked through
    local stats = { collects = 0, ms = 0, label = "", meshes = 0, how = "", world = 0, worldMs = 0 }

    local function rebuild_rigs_text()
        local lines = {}
        for _, r in ipairs(rigs) do
            lines[#lines + 1] = "rig\t" .. r.address .. "\t" .. clean(r.label) .. "\t" .. (r.primary and "1" or "0") .. "\t" ..
                clean(r.ownerLabel) .. "\t" .. r.actorKey .. "\t" .. (r.faceOnly and "face" or "all")
            lines[#lines + 1] = "bones\t" .. r.hierarchy.names
            lines[#lines + 1] = "parents\t" .. r.hierarchy.parents
            if r.primary and r.hierarchy.reference then
                lines[#lines + 1] = "ref\t" .. r.hierarchy.reference
            end
            if r.morphs then
                lines[#lines + 1] = "morphs\t" .. r.morphs
            end
        end
        rigsText = table.concat(lines, "\n")
    end

    -- The world search: finds the skeletal meshes of every listed character in one pass over the
    -- object array: meshes they own, plus meshes of other actors attached to them.
    local function collect_meshes(entries)
        local byOwner = {}
        for _, e in ipairs(entries) do
            e.addr = address_num(e.actor)
            e.comps, e.attachedFrom = {}, {}
            if e.addr then
                byOwner[e.addr] = e
            end
        end
        local function owner_of_chain(start)
            local ok, found = pcall(function()
                local parent = start
                for _ = 1, 8 do
                    if not alive(parent) then
                        return nil
                    end
                    local e = byOwner[address_num(parent:GetOuter())]
                    if e then
                        return e
                    end
                    parent = parent:GetAttachParent()
                end
                return nil
            end)
            return ok and found or nil
        end
        local attachedActors = {} -- outer address -> entry or false (the walk is done once per actor)
        local function attached_entry(outer, comp)
            local key = address_num(outer)
            local known = attachedActors[key]
            if known == nil then
                local root
                pcall(function()
                    root = outer.RootComponent
                end)
                if alive(root) then
                    local ok, parent = pcall(function()
                        return root:GetAttachParent()
                    end)
                    known = ok and owner_of_chain(parent) or false
                else
                    local ok, parent = pcall(function()
                        return comp:GetAttachParent()
                    end)
                    return ok and owner_of_chain(parent) or nil
                end
                attachedActors[key] = known
            end
            return known or nil
        end
        local t0 = os.clock()
        for _, comp in ipairs(FindAllOf("SkeletalMeshComponent") or {}) do
            local ok, outer = pcall(function()
                return comp:GetOuter()
            end)
            if ok and outer ~= nil then
                local outerAddr = address_num(outer)
                local e = outerAddr and byOwner[outerAddr]
                if e then
                    if alive(comp) then
                        e.comps[#e.comps + 1] = comp
                    end
                elseif outerAddr then
                    local a = attached_entry(outer, comp)
                    if a and alive(comp) and not is_default_object(comp) then
                        a.comps[#a.comps + 1] = comp
                        a.attachedFrom[comp] = name_of(outer)
                    end
                end
            end
        end
        stats.world = stats.world + 1
        stats.worldMs = (os.clock() - t0) * 1000.0
    end

    -- Actors attached to this one (outfit / costume actors). GetAttachedActors fills its out array:
    -- UE4 has (OutActors, bResetArray), UE5 adds bRecursivelyIncludeAttachedActors; the form that
    -- works is remembered, and if neither does the call is not tried again.
    local attachForm = nil -- 2, 3 or false
    local function attached_actors(actor)
        if attachForm == false then
            return {}
        end
        local out = {}
        local function take(list)
            pcall(each_of, list, function(a)
                out[#out + 1] = a
            end)
        end
        local function try(form)
            local arr = {}
            local ok, ret = pcall(function()
                if form == 2 then
                    return actor:GetAttachedActors(arr, true)
                end
                return actor:GetAttachedActors(arr, true, false)
            end)
            if ok then
                take(arr)
                if #out == 0 and ret ~= nil then
                    take(ret)
                end
            end
            return ok
        end
        if attachForm then
            try(attachForm)
        elseif try(2) then
            attachForm = 2
        elseif try(3) then
            attachForm = 3
        else
            attachForm = false
            chatter("GetAttachedActors is not usable here; attached outfit actors are only found by the world search")
        end
        return out
    end

    -- The direct lookup: the actor's own skeletal meshes plus those of the actors attached to it.
    -- Returns nil when the actor cannot be asked (the world search is used instead).
    local function direct_meshes(e)
        local skel = UUEPBS_FN.engine_class("/Script/Engine.SkeletalMeshComponent")
        if not skel then
            return nil
        end
        local comps, from, seenAddr = {}, {}, {}
        local function add(c, owner)
            local a = alive(c) and address_num(c)
            if a and not seenAddr[a] then
                seenAddr[a] = true
                comps[#comps + 1] = c
                if owner then
                    from[c] = owner
                end
            end
        end
        local ok = pcall(function()
            each_of(e.actor:K2_GetComponentsByClass(skel), function(c)
                add(c)
            end)
        end)
        if not ok then
            return nil
        end
        local self = address_num(e.actor)
        for _, a in ipairs(attached_actors(e.actor)) do
            local addr = alive(a) and address_num(a)
            -- another character being sculpted (a rider, a carried NPC) keeps its own meshes
            if addr and addr ~= self and not plannedAddr[addr] then
                local owner = name_of(a)
                pcall(function()
                    each_of(a:K2_GetComponentsByClass(skel), function(c)
                        add(c, owner)
                    end)
                end)
            end
        end
        return comps, from
    end

    local function has_bones(comps)
        for _, comp in ipairs(comps) do
            local ok, n = pcall(function()
                return comp:GetNumBones()
            end)
            if ok and type(n) == "number" and n > 0 then
                return true
            end
        end
        return false
    end

    -- Picks the character's main mesh and the meshes to edit; adds them to `out`.
    local function build_rigs(e, report, out)
        local actor, comps = e.actor, e.comps
        local tag = e.kept and " [kept]" or ""
        local primary
        local wanted = (Profile.PrimaryComponent or ""):lower()
        local meshAddress
        pcall(function()
            local m = actor.Mesh
            if alive(m) then
                meshAddress = address_num(m)
            end
        end)
        local best = -1
        for _, comp in ipairs(comps) do
            local label = name_of(comp):lower()
            local bones = 0
            pcall(function()
                bones = comp:GetNumBones() or 0
            end)
            if wanted ~= "" and label == wanted then
                primary = comp
                break
            end
            if wanted == "" and meshAddress and address_num(comp) == meshAddress and bones > 0 then
                primary = comp
                break
            end
            if bones > best then
                best, primary = bones, comp
            end
        end
        if not primary then
            report[#report + 1] = string.format("%s%s has no skeletal mesh", e.label, tag)
            return 0
        end
        local primarySkeleton = UUEPBS_FN.skeleton_path(primary)
        local driven = 0
        for _, comp in ipairs(comps) do
            local label = name_of(comp)
            local key = label:lower()
            local isPrimary = comp == primary
            local compSkeleton = UUEPBS_FN.skeleton_path(comp)
            local use = isPrimary or includeSet[key]
            if not use and not excludeSet[key] then
                use = not Profile.SameSkeletonOnly or (primarySkeleton ~= nil and compSkeleton == primarySkeleton)
            end
            if excludeSet[key] and not isPrimary then
                use = false
            end
            -- OnlyMainMesh：只改主网格体的 pose，其它共享同一骨架的网格（头、发、围巾、饰品）跳过。
            -- 这些网格各自也有一份 pose，再单独套一次玩家的比例会叠加（实测身体像是被缩放 2 倍）。
            if Config.OnlyMainMesh and not isPrimary then
                use = false
            end
            -- 例外：config.ExtraEditMeshes 里点名的网格无论如何都要一起改。
            -- 头部（meshhead）配的是 face_only = 只吃 FACIAL_ 面部骨骼：
            -- 脸型骨骼在头部网格自己的 pose 上（所以必须参与），但身体那套缩放/旋转不能再套一遍，
            -- 否则头部和身体对不上——过场里动作幅度大，表现就是头部穿模。
            local wanted_kind = UUEPBS_FN.mesh_wanted(comp, key)
            if wanted_kind ~= nil then
                use = true
            end
            local why
            if use then
                if wanted_kind == "face" then
                    why = "included (face only)"
                elseif wanted_kind == "all" then
                    why = "included"
                else
                    why = "edited"
                end
            elseif Config.OnlyMainMesh and not isPrimary then
                -- OnlyMainMesh 打开时，非主网格体是被主动跳过的，不是"骨架不一样"
                why = "skipped (OnlyMainMesh)"
            elseif excludeSet[key] then
                why = "excluded in profile"
            else
                why = "other skeleton"
            end
            local morphCount = 0
            if use then
                local ok, h = pcall(read_hierarchy, comp, isPrimary)
                if ok and h then
                    local okm, morphs = pcall(read_morph_names, comp)
                    morphs = okm and morphs or nil
                    out[#out + 1] = { comp = comp, address = address_of(comp), label = label, primary = isPrimary, hierarchy = h,
                        morphs = morphs, morphSet = UUEPBS_FN.morph_set(morphs), actorKey = e.key, ownerLabel = e.label,
                        faceOnly = (wanted_kind == "face"), full = full_name(comp), meshAddr = mesh_prop(comp) }
                    driven = driven + 1
                    if morphs then
                        morphCount = select(2, morphs:gsub("\t", "")) + 1
                    end
                elseif ok then
                    why = "skipped (no mesh assigned / 0 bones)"
                else
                    why = "could not read bones: " .. tostring(h)
                end
            end
            -- One line per mesh so a log shows exactly what was (not) picked up.
            local bones, visible, asset = 0, "?", "?"
            pcall(function() bones = comp:GetNumBones() or 0 end)
            pcall(function() visible = comp:IsVisible() and "visible" or "hidden" end)
            pcall(function() asset = (mesh_path(comp) or "no mesh"):match("([^/.]+)$") or "?" end)
            report[#report + 1] = string.format("  mesh %s%s: %s, %d bones%s, %s, skeleton %s -> %s%s", label,
                e.attachedFrom[comp] and (" (attached from " .. e.attachedFrom[comp] .. ")") or "", asset, bones,
                morphCount > 0 and (", " .. morphCount .. " morphs") or "", visible,
                (compSkeleton or "?"):match("([^/.]+)$") or "?", why, isPrimary and " (primary)" or "")
        end
        report[#report + 1] = string.format("%s%s: %d mesh(es) driven", e.label, tag, driven)
        return driven
    end

    -- The meshes sent to the DLL, from every collected character in plan order (target first, then
    -- kept NPCs nearest first). The DLL tracks at most MAX_MESHES meshes: a kept character either fits
    -- whole or is left out (half a character would look broken), farthest first.
    local function assemble()
        rigs = {}
        local leftOut = {}
        for _, e in ipairs(plan) do
            local ch = chars[e.key]
            if ch then
                if e.kept and #rigs + #ch.rigs > MAX_MESHES then
                    leftOut[#leftOut + 1] = e.label
                else
                    table.move(ch.rigs, 1, #ch.rigs, #rigs + 1, rigs)
                end
            end
        end
        local text = table.concat(leftOut, ", ")
        if text ~= leftOutText then
            leftOutText = text
            if text ~= "" then
                say("mesh limit (%d) reached; left alone for now: %s", MAX_MESHES, text)
            end
        end
        rebuild_rigs_text()
        stateDirty = true
        rigsChanged = true
    end

    local function queue_key(key)
        if queued[key] or not planByKey[key] then
            return
        end
        queued[key] = true
        if key == targetInfo.key then
            table.insert(queue, 1, key) -- the character being edited goes first
        else
            queue[#queue + 1] = key
        end
    end

    -- The per-mesh lines are written for the character being edited; for other characters only the
    -- summary line (printing to the UE4SS console costs ~0.4 ms a line - a dozen lines per NPC arriving
    -- cost as much as reading the NPC). Verbose shows everything. UUEPBS.log lists every tracked mesh anyway.
    local function log_report(key, report, brief)
        local text = table.concat(report, "\n")
        if text ~= lastReport[key] or Config.Verbose then
            lastReport[key] = text
            local first = (brief and not Config.Verbose) and #report or 1
            for i = first, #report do
                say("%s", report[i])
            end
        end
    end

    -- Character Switch Watcher: the mesh that says who the player character is. A face mesh first, then a
    -- head mesh (component or asset name; after a switch the component may have a made-up name like
    -- SkeletalMeshComponent_2147474444 while its asset is still Maelle_v2_FaceMesh), else the main mesh.
    local function switch_mesh(e, built)
        local fc, fa = Switch.face_mesh_in(e.comps)
        if fc then
            return fc, fa
        end
        for _, r in ipairs(built) do
            if r.primary then
                local m = mesh_asset(r.comp)
                return r.comp, m and name_of(m) or nil
            end
        end
        return nil
    end

    function note_switch(e, built)
        local c, who = switch_mesh(e, built)
        if not c or not who or who == "" or who == "?" or who == "None" then
            return -- nothing to tell by (yet): keep the last one
        end
        who = safe_id(who)
        Switch.comp, Switch.full, Switch.mesh = c, full_name(c), mesh_prop(c)
        if who ~= Switch.who then
            Switch.who = who
            Switch.add(who)
            say("Character Switch Watcher: playing as %s", who)
            if targetInfo.key == PLAYER_KEY and target then
                targetInfo.label = UUEPBS_FN.actor_label(target, player_pawn()) .. " - " .. switch_display(who)
            end
            stateDirty = true
        end
    end

    -- Builds a collected character from e.comps / e.attachedFrom (filled by either lookup).
    local function finish_collect(e, how, t0)
        local built, report = {}, {}
        build_rigs(e, report, built)
        if #built == 0 and #e.comps > 0 and chars[e.key] and #chars[e.key].rigs > 0 and not has_bones(e.comps) then
            -- its meshes were unloaded (Dawnwalker does that a few seconds before an NPC goes)
            report = { string.format("%s: meshes unloaded, let go", e.label) }
        end
        scanCount = scanCount + 1
        local ms = (os.clock() - t0) * 1000.0
        chars[e.key] = { actor = e.actor, addr = e.addr, full = e.full, label = e.label, rigs = built, how = how, count = #e.comps, ms = ms }
        -- A character seen for the first time (or a new actor under the same key, e.g. after a reload)
        -- is checked again a few times while the game finishes it.
        local who = tostring(e.addr) .. "|" .. tostring(e.full)
        if seenActor[e.key] ~= who then
            if e.key == PLAYER_KEY and seenActor[e.key] ~= nil then
                liveStale = true -- a reload: the next listing walks the object array once
            end
            seenActor[e.key] = who
            local now = os.clock() * 1000.0
            local due = {}
            for i, d in ipairs(SETTLE_MS) do
                due[i] = now + d
            end
            settles[e.key] = { due = due, step = 0 }
        end
        if e.key == PLAYER_KEY and switch_on() then
            note_switch(e, built)
        end
        log_report(e.key == PLAYER_KEY and "" or e.key, report, e.key ~= targetInfo.key)
        stats.collects = stats.collects + 1
        stats.ms, stats.label, stats.meshes, stats.how = ms, e.label, #e.comps, how
        -- Slow scans are shown (once per character, again only if one gets much slower); the rest with Verbose.
        if ms > 5 and ms > 2 * (slowSaid[e.key] or 0) then
            slowSaid[e.key] = ms
            say("scan of %s: %d mesh(es) in %.1f ms (%s)", e.label, #e.comps, ms, how)
        else
            chatter("scan of %s: %d mesh(es) in %.1f ms (%s)", e.label, #e.comps, ms, how)
        end
        if fullPass then
            fullPass.ms, fullPass.chars, fullPass.meshes = fullPass.ms + ms, fullPass.chars + 1, fullPass.meshes + #e.comps
        end
    end

    -- Collects the next waiting character (with the world search on: every waiting one, in one pass).
    function process_queue()
        if #queue == 0 then
            return false
        end
        local batch, replan = {}, false
        repeat
            local key = table.remove(queue, 1)
            queued[key] = nil
            local e = planByKey[key]
            if e and still(e.actor, e.full) then
                batch[#batch + 1] = e
            elseif e then
                replan = true -- gone since it was planned
            end
        until #queue == 0 or (#batch > 0 and not worldSearch)
        if #batch == 0 then
            return replan
        end
        local t0 = os.clock()
        local viaWorld = {}
        for _, e in ipairs(batch) do
            e.addr = address_num(e.actor)
            local comps, from
            if not worldSearch then
                comps, from = direct_meshes(e)
            end
            local withBones = comps and has_bones(comps)
            if comps and (withBones or directProven) then
                directProven = directProven or withBones
                e.comps, e.attachedFrom = comps, from
                finish_collect(e, "direct", t0)
            else
                e.directMiss = not worldSearch and (comps == nil and "the lookup failed" or "it lists no mesh") or nil
                viaWorld[#viaWorld + 1] = e
            end
        end
        if #viaWorld > 0 then
            collect_meshes(viaWorld)
            for _, e in ipairs(viaWorld) do
                -- The direct lookup came up empty on a character the world search finds meshes on (not
                -- just one that isn't dressed yet): it doesn't work in this game, so stop paying for both.
                if e.directMiss and not worldSearch and has_bones(e.comps) then
                    worldSearch, lookupChecked = true, true
                    say("the direct mesh lookup found no meshes on %s (%s) but the world search does; using the world search from now on. "
                        .. "Set \"WorldMeshSearch\": true in GameProfiles\\%s to skip the direct lookup.", e.label, e.directMiss, profileFileName)
                end
                finish_collect(e, "world search", t0)
            end
        end
        assemble()
        if #queue == 0 and fullPass then
            local f = fullPass
            fullPass = nil
            local text = string.format("full rescan: %d character(s), %d mesh(es), %.1f ms of work", f.chars, f.meshes, f.ms)
            if f.ms > 5 then
                say("%s", text)
            else
                chatter("%s", text)
            end
        end
        return replan
    end

    -- Works out who is sculpted: the target, then kept characters (NPCs only while near the player),
    -- nearest first. No object-array search here. Characters no longer wanted are dropped at once;
    -- new ones are queued. `full` (Refresh, ubs rescan, reloads) collects everyone again.
    function make_plan(full)
        local actor = resolve_target()
        target = actor
        local pawn = player_pawn()
        local default = UUEPBS_FN.cheap_default()
        if not default and not pickedId then
            default = actor -- the automatic target is the default character
        end
        local entries = {}
        if actor then
            local key = (pickedId == nil or (default and same_object(actor, default))) and PLAYER_KEY or address_of(actor)
            local label = UUEPBS_FN.actor_label(actor, pawn)
            if key == PLAYER_KEY and switch_on() and Switch.who then
                label = label .. " - " .. switch_display(Switch.who)
            end
            targetInfo = { id = pickedId or "auto", label = label, key = key,
                identity = (key ~= PLAYER_KEY and REMEMBER) and (identity_of(actor) or "") or "" }
            if key ~= PLAYER_KEY then
                knownActors[key] = { actor = actor, full = full_name(actor), label = targetInfo.label }
            end
            entries[1] = { actor = actor, key = key, label = targetInfo.label }
        else
            targetInfo = { id = pickedId or "auto", label = "", key = pickedId or PLAYER_KEY }
        end
        local origin = player_origin()
        local keptInRangeBefore = keptInRange
        keptInRange = {}
        local keptList = {}
        for _, key in ipairs(keptOrder) do
            if key ~= targetInfo.key and not goneKeys[key] then
                local a, label = resolve_kept(key, default, pawn)
                if a and not (actor and same_object(a, actor)) then
                    local near = key == PLAYER_KEY or in_range(a, origin, nil, keptInRangeBefore[key])
                    keptInRange[key] = near
                    if near then
                        local d = 0
                        if key ~= PLAYER_KEY and origin then
                            local p = location_of(a)
                            d = p and ((p[1] - origin[1]) ^ 2 + (p[2] - origin[2]) ^ 2 + (p[3] - origin[3]) ^ 2) or math.huge
                        end
                        keptList[#keptList + 1] = { actor = a, key = key, label = label or key, kept = true, dist = key == PLAYER_KEY and -1 or d }
                    end
                end
            end
        end
        table.sort(keptList, function(x, y)
            if x.dist ~= y.dist then
                return x.dist < y.dist
            end
            return x.key < y.key
        end)
        keptActors = {}
        local overflow = math.max(0, #keptList - MAX_KEPT)
        if overflow ~= keptOverflow then
            keptOverflow = overflow
            if overflow > 0 then
                say("more than %d edited characters nearby; the farthest are left alone (MaxEditedCharacters in config.lua)", MAX_KEPT)
            end
        end
        for i, e in ipairs(keptList) do
            if i > MAX_KEPT then
                break
            end
            entries[#entries + 1] = e
            keptActors[e.key] = e.actor
        end
        plan, planByKey, plannedAddr = entries, {}, {}
        for _, e in ipairs(entries) do
            e.addr, e.full = address_num(e.actor), full_name(e.actor)
            planByKey[e.key] = e
            if e.addr then
                plannedAddr[e.addr] = true
            end
        end
        local dropped = false
        for key, ch in pairs(chars) do
            local e = planByKey[key]
            if not e or ch.addr ~= e.addr or ch.full ~= e.full then
                chars[key] = nil
                dropped = true
                chatter("%s: meshes let go", ch.label)
            end
        end
        local waiting = queued
        queue, queued = {}, {}
        for _, e in ipairs(entries) do
            if full or waiting[e.key] or not chars[e.key] then
                queued[e.key] = true
                queue[#queue + 1] = e.key
            end
        end
        if full then
            scanCount = scanCount + 1 -- reaches the DLL even if nothing changed (re-tracks stale meshes)
            fullPass = #queue > 0 and { ms = 0, chars = 0, meshes = 0 } or nil
        end
        if dropped or (#entries == 0 and #rigs > 0) then
            assemble()
        end
        if #entries == 0 then
            chatter("no character found")
        end
        stateDirty = true
    end

    -- Cheap check of one collected character at a settle step: did a mesh change, or did it gain or
    -- lose one? Characters found by the world search are collected again instead.
    local function settle_changed(key)
        local ch, e = chars[key], planByKey[key]
        if not ch or not e then
            return false
        end
        if ch.how ~= "direct" then
            return true
        end
        for _, r in ipairs(ch.rigs) do
            if not still(r.comp, r.full) or r.meshAddr ~= mesh_prop(r.comp) then
                return true
            end
        end
        local comps = direct_meshes(e)
        return comps == nil or #comps ~= ch.count
    end

    -- Once per session: does the direct lookup find every mesh the world search finds? If not (a game
    -- that hangs outfit meshes on the character in a way the direct lookup cannot see), the world
    -- search is used from then on.
    local function check_lookup(key)
        -- Only a character the direct lookup found meshes on can be compared (not e.g. a main menu
        -- pawn without any); otherwise the check waits for the next new player character.
        local ch, e = chars[key], planByKey[key]
        if not ch or not e or ch.how ~= "direct" or #ch.rigs == 0 then
            return
        end
        local direct = direct_meshes(e)
        if not direct then
            return
        end
        lookupChecked = true
        local have = {}
        for _, c in ipairs(direct) do
            have[address_num(c)] = true
        end
        local probe = { actor = e.actor, key = e.key, label = e.label }
        collect_meshes({ probe })
        local missing = {}
        for _, c in ipairs(probe.comps) do
            if not have[address_num(c)] then
                missing[#missing + 1] = name_of(c) .. (probe.attachedFrom[c] and (" (attached from " .. probe.attachedFrom[c] .. ")") or "")
            end
        end
        if #missing > 0 then
            worldSearch = true
            say("the direct mesh lookup missed %d mesh(es) of %s that the world search finds (%s); using the world search from now on. "
                .. "Set \"WorldMeshSearch\": true in GameProfiles\\%s to skip this check.", #missing, e.label, table.concat(missing, ", "), profileFileName)
            for _, p in ipairs(plan) do
                queue_key(p.key)
            end
        else
            say("mesh lookup check: all %d mesh(es) of %s are found without the world search", #direct, e.label)
        end
    end

    -- For "ubs status": how meshes are found and what the last character scan cost.
    function scan_status()
        return string.format("mesh lookup: %s; main mesh only: %s; %d character scan(s), last: %s, %d mesh(es) in %.1f ms (%s); %d world search(es)%s%s",
            worldSearch and "world search" or (lookupChecked and "direct (checked)" or "direct"),
            Config.OnlyMainMesh and "on" or "off", stats.collects,
            stats.label ~= "" and stats.label or "-", stats.meshes, stats.ms, stats.how ~= "" and stats.how or "-", stats.world,
            stats.world > 0 and string.format(", last %.1f ms", stats.worldMs) or "", #queue > 0 and string.format("; %d waiting", #queue) or "")
    end

    -- Settle steps that are due: each character still settling is checked, and collected again if it changed.
    function settle_due(t)
        for key, s in pairs(settles) do
            local due = s.due[s.step + 1]
            if due and t >= due then
                s.step = s.step + 1
                if chars[key] and settle_changed(key) then
                    queue_key(key)
                end
                if key == targetInfo.key then
                    if s.step == CHECK_STEP and not lookupChecked then
                        check_lookup(key)
                    end
                    -- Backstop for characters the new-object notification missed (e.g. loaded with the
                    -- level): after a reload, re-list loaded characters twice and look for remembered ones.
                    if REMEMBER and next(remembered) ~= nil and (s.step == 2 or s.step == 4) then
                        refresh_candidates(true)
                        sweep_characters()
                    end
                end
                if s.step >= #SETTLE_MS then
                    settles[key] = nil
                end
            end
        end
    end

    -- Cheap checks between plans (validity checks and property reads, no object-array searches).
    -- A character whose mesh went away or got another asset is queued for collecting again; returns
    -- true when the plan itself needs redoing (target or kept characters changed, moved in or out of range).
    local profileMisses = 0
    function watch_characters()
        for key, ch in pairs(chars) do
            if not still(ch.actor, ch.full) then
                return true
            end
            for _, r in ipairs(ch.rigs) do
                -- gone, or the game put another mesh asset on it (e.g. a placeholder replaced by the real outfit)
                if not still(r.comp, r.full) or r.meshAddr ~= mesh_prop(r.comp) then
                    queue_key(key)
                    break
                end
            end
        end
        if target and not alive(target) then
            return true
        end
        -- Character Switch Watcher: the mesh that says who is played went away or got another asset
        if switch_on() and Switch.comp and chars[PLAYER_KEY] and (not still(Switch.comp, Switch.full) or mesh_prop(Switch.comp) ~= Switch.mesh) then
            Switch.comp = nil
            queue_key(PLAYER_KEY)
        end
        -- A kept NPC walked into or out of range.
        if RANGE > 0 and next(keptInRange) ~= nil then
            local origin = player_origin()
            for key, near in pairs(keptInRange) do
                local k = knownActors[key]
                if key ~= PLAYER_KEY and k then
                    if not still(k.actor, k.full) then
                        return true
                    end
                    if in_range(k.actor, origin, k.full, near) ~= near then
                        return true
                    end
                end
            end
        end
        for key, a in pairs(keptActors) do
            if not alive(a) then
                return true
            end
            if key == PLAYER_KEY then
                local d = UUEPBS_FN.cheap_default()
                if d and not same_object(d, a) then
                    return true -- the player's pawn changed while someone else is being edited
                end
            end
        end
        if pickedId then
            return target == nil
        end
        if Profile.Target and Profile.Target ~= "" then
            if target and same_object(target, profileTarget) then
                return false
            end
            if profileTarget and alive(profileTarget) then
                return true -- e.g. just switched back to automatic
            end
            -- No character yet (menus, loading): search, but back off while nothing turns up.
            profileMisses = profileMisses + 1
            if profileMisses % math.min(8, 2 ^ math.min(3, profileMisses // 4)) ~= 0 then
                return false
            end
            local found = UUEPBS_FN.find_profile_target() ~= nil
            if found then
                profileMisses = 0
            end
            return found
        end
        local pawn = player_pawn()
        if (pawn == nil) ~= (target == nil) then
            return true
        end
        return pawn ~= nil and not same_object(pawn, target)
    end
end

---------------------------------------------------------------------------
-- Applying morph weights
---------------------------------------------------------------------------
-- morphWanted: what the DLL asks for, per character (actor key -> folded name -> { name, weight }).
-- A morph in there overrides the game's value; one that leaves it gets the value it had before
-- we touched it.
local morphWanted = {}
local morphDirty = false -- morphWanted or the tracked meshes changed since the last apply
local morphApplied = {} -- "<component address>|<folded name>" -> { comp, name, weight, original }
local morphFights = {} -- folded name -> times something else overwrote our value
local animatedMorphs = {} -- folded name -> display name (reported to the DLL)
local animatedText = ""

local function get_morph(comp, name)
    local ok, v = pcall(function()
        return comp:GetMorphTarget(FName(name))
    end)
    return ok and type(v) == "number" and v or nil
end

-- removeZero: a 0 weight drops the override so the game's animation drives the morph again.
local function set_morph(comp, name, weight, removeZero)
    return pcall(function()
        comp:SetMorphTarget(FName(name), weight, removeZero and true or false)
    end)
end

local function apply_morphs()
    morphDirty = false
    local seenSlot = {}
    for _, r in ipairs(rigs) do
        local wanted = morphWanted[r.actorKey]
        if r.morphSet and wanted and alive(r.comp) then
            for key, want in pairs(wanted) do
                local name = r.morphSet[key]
                if name then
                    local slot = r.address .. "|" .. key
                    seenSlot[slot] = true
                    local a = morphApplied[slot]
                    if not a then
                        a = { comp = r.comp, name = name, original = get_morph(r.comp, name) or 0 }
                        morphApplied[slot] = a
                    end
                    a.comp, a.full = r.comp, r.full -- the wrapper from the latest scan
                    if a.weight ~= want.weight and set_morph(r.comp, name, want.weight, false) then
                        a.weight = want.weight
                    end
                end
            end
        end
    end
    -- Morphs that are no longer wanted (or whose mesh went away): give them back to the game.
    for slot, a in pairs(morphApplied) do
        if not seenSlot[slot] then
            if still(a.comp, a.full) then
                set_morph(a.comp, a.name, a.original, a.original == 0)
            end
            morphApplied[slot] = nil
        end
    end
end

-- Something else (animation curves, the game's own code) may keep writing a morph we set.
-- Put ours back and, after a few times, tell the DLL so the window can mark the morph.
local function watch_morphs()
    local changed = false
    for _, a in pairs(morphApplied) do
        if a.weight ~= nil and still(a.comp, a.full) then
            local v = get_morph(a.comp, a.name)
            if v ~= nil and math.abs(v - a.weight) > 1e-3 then
                set_morph(a.comp, a.name, a.weight, false)
                local key = string.lower(a.name)
                morphFights[key] = (morphFights[key] or 0) + 1
                if morphFights[key] == 3 and not animatedMorphs[key] then
                    animatedMorphs[key] = a.name
                    changed = true
                    say("morph %s keeps being set by the game; the slider is re-applied but may flicker or not stick", a.name)
                end
            end
        end
    end
    if changed then
        local names = {}
        for _, n in pairs(animatedMorphs) do
            names[#names + 1] = clean(n)
        end
        table.sort(names)
        animatedText = table.concat(names, "\t")
        stateDirty = true
    end
end

---------------------------------------------------------------------------
-- Locomotion state layer (unarmed idle / walk / run / sprint)
---------------------------------------------------------------------------
-- The four offset tables themselves live in the DLL (edited in the window's Locomotion tab
-- and saved as _locomotion_<state>.json next to the presets). This only reports which state
-- the player is in and whether the weapon is on the back ("sheathed"): the layer is applied
-- only then, which is what the mod calls the unarmed locomotion look.
-- 用模块专用的全局表而不是一堆 local：这个脚本已经很接近 Lua 单 chunk 的
-- 200 个局部变量上限，再加十几个裸 local 会让整个脚本加载失败（面板就打不开）。
UUEPBS_LOCO = {
    on = Config.LocomotionEnabled ~= false,
    pollMs = math.max(50, tonumber(Config.LocomotionPollMs) or 150),
    idleSpeed = tonumber(Config.LocomotionIdleSpeed) or 30,
    walkSpeed = tonumber(Config.LocomotionWalkSpeed) or 300,
    runSpeed = tonumber(Config.LocomotionRunSpeed) or 700,
    settleMs = 120, -- a new state has to hold this long before it is reported
    state = -1,     -- -1 unknown, 0 idle, 1 walk, 2 run, 3 sprint
    context = "unarmed", -- "unarmed" (weapon on the back) or a weapon key while drawn
    types = {},      -- weapon keys discovered so far (sent to the DLL as "ltype" lines)
    candidate = nil,
    candidateSince = 0,
    attachForm = 0, -- 0 unknown, 2 or 3: which GetAttachedActors overload this game accepts
    weaponTypes = {}, -- weapon key -> EWeaponType value, learned from the sheathed socket names
    style = nil,      -- current animation set (EWeaponType), learned from the draw/attack montage
    styleLoadout = "", -- the weapon set the current style belongs to
    typeOverrides = Config.LocomotionWeaponTypeOf or {}, -- config.lua: weapon key -> EWeaponType value
    enumDumped = false,
    layerOn = false, -- what the DLL applies: a valid context and no montage playing
    debug = Config.LocomotionDebug == true,
    lastDebugAt = 0,
    cinematic = false, -- 玩家控制器当前是否处于过场（cinematic）模式
    cinematicProbed = false,
    animDumpDone = false, -- 一次性：把动画资源时长清单打进日志（config.lua 的 AnimLengthsDump）
    cinematicLogged = false,
    cinematicRigs = nil,  -- 过场替身角色（BP_Seq_Hun*）的网格，过场期间以 player 身份注册给 DLL
    cinematicRigsKey = "",
    cinematicRigsAt = nil,
    cineSeqsText = "",
    cinePrimaryText = "", -- 过场替身挑中的主网格体（诊断日志只在变化时打一次）
    busySince = nil,     -- 当前 montage 从什么时候开始播（判断是不是过场演出）
    busyMontage = nil,
    busyLongLogged = false,
    names = { [-1] = "unknown", [0] = "idle", [1] = "walk", [2] = "run", [3] = "sprint" },
    -- 武器类型探测（诊断）：换一次武器组合就往 weapon_probe.txt 抄一段游戏属性（见 probe）。
    probeFile = modDir .. "\\weapon_probe.txt",
    probeStage = math.max(0, tonumber(Config.LocomotionProbeStage) or 5), -- 0 = 关闭探测
    probeWaiting = nil, -- 正在等结算的武器组合签名
    probeDueAt = nil,   -- 结算完成后开始抄属性的时间点（os.clock 秒）
    probeDone = {},     -- 已经抄过的组合签名
    probeRuns = 0,
    probeMaxRuns = 6,
}

function UUEPBS_LOCO.speedOf(pawn)
    local speed = 0
    pcall(function()
        local movement = pawn.CharacterMovement
        if movement then
            local v = movement.Velocity
            local x, y, z = v.X or 0, v.Y or 0, v.Z or 0
            speed = math.sqrt(x * x + y * y + z * z)
        end
    end)
    return speed
end

-- "BP_Weapon_Hun_YuuBlade_L_C_2147474790" -> "BP_Weapon_Hun_YuuBlade" (one context per weapon).
function UUEPBS_LOCO.weaponKey(name)
    local key = name or ""
    key = key:gsub("_%d+$", "") -- runtime instance number
    key = key:gsub("_C$", "")
    key = key:gsub("_[LR]$", "")
    key = key:gsub("_%d+$", "")
    return key
end

-- EWeaponType value encoded in the sheathed socket name:
--   Pt_DoubleBlade_*_Back_Socket -> 2 (DoubleBlade)
--   Pt_LongBlade_Back_Socket     -> 1 (Blade: 长刀/单手长刀都属于刀)
--   ...GreatBlade/Heavy...       -> 3 (GreatBlade: 巨刃)
-- Hand sockets (weapon_r_Socket / weapon_r_child) do not carry the type.
function UUEPBS_LOCO.typeOfSocket(socket)
    if socket == nil or socket == "" then
        return nil
    end
    local s = socket:lower()
    if s:find("doubleblade", 1, true) or s:find("double", 1, true) or s:find("dual", 1, true) then
        return 2
    end
    if s:find("great", 1, true) or s:find("heavy", 1, true) or s:find("giant", 1, true) or s:find("big", 1, true)
        or s:find("long", 1, true) then
        return 3
    end
    if s:find("blade", 1, true) or s:find("sword", 1, true) or s:find("knife", 1, true) or s:find("saber", 1, true)
        or s:find("katana", 1, true) or s:find("dao", 1, true) then
        return 1
    end
    return nil
end

function UUEPBS_LOCO.addType(key)
    if key == nil or key == "" then
        return
    end
    for _, known in ipairs(UUEPBS_LOCO.types) do
        if known == key then
            return
        end
    end
    UUEPBS_LOCO.types[#UUEPBS_LOCO.types + 1] = key
end

-- 直接按名字找 EWeaponType 这个 UEnum 并打印条目数值；再兜底遍历所有 UEnum 里带 weapon 的。
function UUEPBS_LOCO.dump_enums()
    local function dump(enum, label)
        if enum == nil then
            return
        end
        local full = "?"
        pcall(function()
            full = enum:GetFullName()
        end)
        say("weapon enum: %s -> %s", label, full)
        pcall(function()
            enum:ForEachName(function(entry, number)
                local text = entry
                pcall(function()
                    text = entry:ToString()
                end)
                say("weapon enum:   %s = %s", tostring(text), tostring(number))
            end)
        end)
    end

    for _, name in ipairs({ "EWeaponType", "WeaponType", "EWeaponTypeEnum" }) do
        local obj = nil
        pcall(function()
            obj = FindObject(nil, name, nil, 0)
        end)
        if obj == nil then
            pcall(function()
                obj = StaticFindObject("/Script/ProjectPBZ." .. name)
            end)
        end
        dump(obj, name)
    end

    pcall(function()
        local enum_class = StaticFindObject("/Script/CoreUObject.Enum")
        if enum_class == nil then
            say("weapon enum: Enum class not found")
            return
        end
        local banned = 0
        pcall(function()
            banned = EObjectFlags.RF_ClassDefaultObject + EObjectFlags.RF_ArchetypeObject
        end)
        local list = nil
        pcall(function()
            list = FindObjects(0, enum_class, nil, nil, banned, false)
        end)
        if list == nil then
            say("weapon enum: FindObjects(Enum) returned nil")
            return
        end
        local total, matched = 0, 0
        pcall(function()
            list:ForEach(function(_, obj)
                total = total + 1
                local full = "?"
                pcall(function()
                    full = obj:GetFullName()
                end)
                if full:lower():find("weapon", 1, true) then
                    matched = matched + 1
                    dump(obj, "scan")
                end
            end)
        end)
        say("weapon enum: scanned %d enum(s), %d weapon-like", total, matched)
    end)
end

-- 一次性诊断：从当前在手/挂在身上的武器 actor 上读类型相关属性，并尝试游戏的 GetWeaponType()。
function UUEPBS_LOCO.dump_weapon_props(pawn)
    local arr = {}
    local okcall, ret = pcall(function()
        return pawn:GetAttachedActors(arr, true, false)
    end)
    local seen = {}
    local function take(t)
        if t == nil then
            return
        end
        local function add(v)
            local a = v
            pcall(function()
                if v ~= nil and v.get then
                    a = v:get()
                end
            end)
            if alive(a) then
                seen[#seen + 1] = a
            end
        end
        local for_each = nil
        pcall(function()
            for_each = t.ForEach
        end)
        if for_each ~= nil then
            t:ForEach(function(_, v)
                add(v)
            end)
        elseif type(t) == "table" then
            for _, v in ipairs(t) do
                add(v)
            end
        end
    end
    if okcall then
        take(arr)
        take(ret)
    end
    say("weapon prop: okcall=%s attached=%d", tostring(okcall), #seen)

    local candidates = {
        "WeaponType", "WeaponTypeNew", "Type", "WeaponId", "WeaponID", "Id", "WeaponData", "DataAsset", "WeaponDataAsset",
        "WeaponRowName", "RowName", "SlotKind", "WeaponSlotKind", "Level", "WeaponLevel", "WeaponName", "IsMainWeapon",
    }
    for _, actor in ipairs(seen) do
        local name = name_of(actor)
        if name:find("Weapon", 1, true) then
            local hidden = nil
            pcall(function()
                hidden = actor.bHidden
            end)
            say("weapon prop: %s hidden=%s", name, tostring(hidden))
            local ok_type, type_value = pcall(function()
                return actor:GetWeaponType()
            end)
            if ok_type and type_value ~= nil then
                local text = tostring(type_value)
                local kind = type(type_value)
                if kind == "userdata" or kind == "table" then
                    pcall(function()
                        text = type_value:GetFullName()
                    end)
                end
                say("weapon prop: %s:GetWeaponType() = %s (%s)", name, tostring(text), kind)
            end
            for _, prop in ipairs(candidates) do
                local value = nil
                pcall(function()
                    value = actor[prop]
                end)
                local kind = type(value)
                if kind == "number" or kind == "string" or kind == "boolean" then
                    say("weapon prop:   %s.%s = %s", name, prop, tostring(value))
                elseif kind == "userdata" or kind == "table" then
                    local text = nil
                    pcall(function()
                        text = value:GetFullName()
                    end)
                    if text ~= nil then
                        say("weapon prop:   %s.%s = %s", name, prop, text)
                    end
                end
            end
        end
    end

    local function call(obj, fn)
        local ok, value = pcall(function()
            return obj[fn](obj)
        end)
        if ok and value ~= nil then
            local kind = type(value)
            if kind == "number" or kind == "string" or kind == "boolean" then
                say("weapon prop: %s() = %s", fn, tostring(value))
            end
        end
    end
    call(pawn, "GetWeaponType")
    pcall(function()
        local mesh = pawn.Mesh
        local anim = mesh and mesh.AnimScriptInstance
        if anim then
            call(anim, "GetWeaponType")
        end
    end)
    for _, prop in ipairs({ "WeaponManager", "WeaponComponent", "CurrentWeapon", "MainWeapon", "ShaqiWeapon", "CurrentWeaponType", "WeaponTab" }) do
        local value = nil
        pcall(function()
            value = pawn[prop]
        end)
        local kind = type(value)
        if kind == "number" or kind == "string" or kind == "boolean" then
            say("weapon prop: pawn.%s = %s", prop, tostring(value))
        elseif kind == "userdata" or kind == "table" then
            local text = nil
            pcall(function()
                text = value:GetFullName()
            end)
            if text ~= nil then
                say("weapon prop: pawn.%s = %s", prop, text)
                for _, inner in ipairs({ "WeaponType", "WeaponTypeNew", "Type", "WeaponId", "SlotKind" }) do
                    local iv = nil
                    pcall(function()
                        iv = value[inner]
                    end)
                    local it = type(iv)
                    if it == "number" or it == "string" or it == "boolean" then
                        say("weapon prop:   pawn.%s.%s = %s", prop, inner, tostring(iv))
                    end
                end
            end
        end
    end
end

-- 一次性诊断：把 AnimBP 上所有像“武器类型”的数值属性打印出来，并直接读 WeaponType 枚举的
-- 定义（包括还没解锁的值）。结果在 UE4SS.log 的 "weapon enum:" 行里。
function UUEPBS_LOCO.dump_types(pawn)
    local anim = nil
    pcall(function()
        local mesh = pawn.Mesh
        anim = mesh and mesh.AnimScriptInstance
    end)
    if not alive(anim) then
        say("weapon enum: no anim instance yet")
        return
    end
    for _, name in ipairs({ "WeaponType", "WeaponTypeNew", "CurrentWeaponType", "WeaponId", "WeaponState", "CurrentWeaponState", "Stance" }) do
        local value = nil
        pcall(function()
            value = anim[name]
        end)
        if type(value) == "number" then
            say("weapon enum: %s = %s (number)", name, tostring(value))
        end
    end
    local prop = nil
    pcall(function()
        prop = anim:Reflection():GetProperty("WeaponType")
    end)
    if prop == nil then
        say("weapon enum: Reflection():GetProperty('WeaponType') returned nothing")
        return
    end
    local prop_class = "?"
    pcall(function()
        prop_class = prop:GetClass():GetFName():ToString()
    end)
    say("weapon enum: property class=%s", prop_class)
    local enum = nil
    pcall(function()
        enum = prop:GetEnum()
    end)
    if enum == nil then
        say("weapon enum: property has no enum object")
        return
    end
    local enum_name = "?"
    pcall(function()
        enum_name = enum:GetFullName()
    end)
    say("weapon enum: enum=%s", enum_name)
    pcall(function()
        enum:ForEachName(function(entry, number)
            local text = entry
            pcall(function()
                text = entry:ToString()
            end)
            say("weapon enum:   %s = %s", tostring(text), tostring(number))
        end)
    end)

    -- 反射拿不到时的兜底：把全局 UEnum 里名字带 weapon/combat/stance 的都列出来。
    pcall(function()
        for _, obj in ipairs(FindAllOf("Enum") or {}) do
            local full = "?"
            pcall(function()
                full = obj:GetFullName()
            end)
            local lower = full:lower()
            if lower:find("weapon", 1, true) or lower:find("combat", 1, true) or lower:find("stance", 1, true) then
                say("weapon enum: found %s", full)
                pcall(function()
                    obj:ForEachName(function(entry, number)
                        local text = entry
                        pcall(function()
                            text = entry:ToString()
                        end)
                        say("weapon enum:   %s = %s", tostring(text), tostring(number))
                    end)
                end)
            end
        end
    end)
end

-- Scans the weapons attached to the pawn. Returns:
--   active = weapons currently shown (bHidden == false)
--   onBack = of those, how many sit on a "...Back..." socket (sheathed)
--   drawn  = normalized key of a drawn weapon (nil when every active weapon is on the back)
--   seen   = how many actors with "Weapon" in their name were attached at all
function UUEPBS_LOCO.scan(pawn)
    local result = { active = 0, onBack = 0, drawn = nil, seen = 0, ok = false, active_keys = {}, drawn_keys = {} }
    pcall(function()
        local seen = {}
        -- UE4SS 的 out-array 有时是普通 Lua 表，有时是 TArray（只有 ForEach），两种都要吃。
        local function take(t)
            if t == nil then
                return
            end
            local function add(v)
                local a = v
                pcall(function()
                    if v ~= nil and v.get then
                        a = v:get()
                    end
                end)
                if alive(a) then
                    seen[#seen + 1] = a
                end
            end
            local for_each = nil
            pcall(function()
                for_each = t.ForEach
            end)
            if for_each ~= nil then
                t:ForEach(function(_, v)
                    add(v)
                end)
            elseif type(t) == "table" then
                for _, v in ipairs(t) do
                    add(v)
                end
            end
        end

        -- UE5 是 (OutActors, bResetArray, bRecursivelyIncludeAttachedActors)，UE4 只有前两个。
        local function try_attached(form)
            local arr = {}
            local ok, ret = pcall(function()
                if form == 3 then
                    return pawn:GetAttachedActors(arr, true, false)
                end
                return pawn:GetAttachedActors(arr, true)
            end)
            if not ok then
                return false
            end
            take(arr)
            take(ret)
            return true
        end
        local attached_ok = false
        if UUEPBS_LOCO.attachForm == 2 or UUEPBS_LOCO.attachForm == 3 then
            attached_ok = try_attached(UUEPBS_LOCO.attachForm)
        elseif try_attached(3) then
            UUEPBS_LOCO.attachForm = 3
            attached_ok = true
        elseif try_attached(2) then
            UUEPBS_LOCO.attachForm = 2
            attached_ok = true
        else
            UUEPBS_LOCO.attachForm = 0
        end

        -- Fallback identity when the weapon actors cannot be read: numeric hints on the
        -- character / anim instance (PBZ: CurrentWeapon on the pawn, WeaponType on the AnimBP).
        pcall(function()
            local value = pawn.CurrentWeapon
            if type(value) == "number" then
                result.current_weapon = value
            end
        end)
        pcall(function()
            local mesh = pawn.Mesh
            local anim = mesh and mesh.AnimScriptInstance
            if anim then
                local value = anim.WeaponType
                if type(value) == "number" then
                    result.weapon_type = value
                end
            end
        end)

        local debug_now = false
        if UUEPBS_LOCO.debug then
            local now = os.clock() * 1000.0
            if now - UUEPBS_LOCO.lastDebugAt >= 2000 then
                UUEPBS_LOCO.lastDebugAt = now
                debug_now = true
            end
        end

        if debug_now then
            say("locomotion diag: attachForm=%d attached=%d CurrentWeapon=%s WeaponType=%s", UUEPBS_LOCO.attachForm, #seen,
                tostring(result.current_weapon), tostring(result.weapon_type))
            for _, actor in ipairs(seen) do
                local name = name_of(actor)
                local hidden = nil
                pcall(function()
                    hidden = actor.bHidden
                end)
                local socket = ""
                pcall(function()
                    socket = actor.RootComponent:GetAttachSocketName():ToString()
                end)
                say("locomotion diag:  attached %s hidden=%s socket=%s", name, tostring(hidden), socket)
            end
        end

        for _, actor in ipairs(seen) do
            local name = name_of(actor)
            if name:find("Weapon", 1, true) then
                result.seen = result.seen + 1
                local hidden = nil
                pcall(function()
                    hidden = actor.bHidden
                end)
                local socket = ""
                pcall(function()
                    socket = actor.RootComponent:GetAttachSocketName():ToString()
                end)
                if debug_now then
                    say("locomotion diag: %s hidden=%s socket=%s", name, tostring(hidden), socket)
                end
                local key = UUEPBS_LOCO.weaponKey(name)
                -- The game puts the weapon type in the sheathed socket name
                -- (Pt_DoubleBlade_*_Back_Socket, Pt_LongBlade_Back_Socket, ...); remember it per
                -- weapon so it is still known once the weapon is drawn (generic hand socket).
                local socket_type = UUEPBS_LOCO.typeOfSocket(socket)
                if key ~= "" and UUEPBS_LOCO.typeOverrides[key] ~= nil then
                    socket_type = UUEPBS_LOCO.typeOverrides[key]
                end
                if key ~= "" and socket_type ~= nil then
                    UUEPBS_LOCO.weaponTypes[key] = socket_type
                end
                if hidden == false then
                    result.active = result.active + 1
                    if key ~= "" then
                        result.active_keys[#result.active_keys + 1] = key
                    end
                    if socket:find("Back", 1, true) then
                        result.onBack = result.onBack + 1
                    else
                        -- 真正拿在手上的武器（排除挂在身上的煞气武器）
                        if key ~= "" and not key:lower():find("shaqi", 1, true) then
                            result.drawn_keys[#result.drawn_keys + 1] = key
                        end
                        local drawn_type = socket_type
                        if drawn_type == nil and key ~= "" then
                            drawn_type = UUEPBS_LOCO.weaponTypes[key]
                        end
                        if key ~= "" and result.drawn == nil then
                            result.drawn = key
                        end
                        if drawn_type ~= nil and result.drawn_type == nil then
                            result.drawn_type = drawn_type
                        end
                    end
                end
            end
        end
        if debug_now then
            say("locomotion diag: %d weapon actor(s), %d active, %d on back, drawn=%s drawn_type=%s", result.seen, result.active,
                result.onBack, tostring(result.drawn), tostring(result.drawn_type))
        end
        result.actors = seen -- 给诊断探测用（probe 要逐个读武器 actor 的属性）
        result.ok = true
    end)
    return result
end

-- ===========================================================================
-- 武器类型探测（诊断用；LocomotionDebug 打开时自动跑）
--
-- 目标：不猜。游戏里有 EWeaponType 枚举（None=0 Blade=1 DoubleBlade=2 GreatBlade=3），
-- 就一定有某个类声明了这个类型的属性。之前判错就是因为没找到那个属性，只能拿挂点名字、
-- 武器名、蒙太奇路径当间接证据。
--
-- 崩溃经验（两次，都出在这个探测里）：
--   1) 读「对象引用 / 结构体」属性的值，对着野指针调 GetFullName() → 直接崩。
--   2) 读任意标量属性的值（连字节都读）→ 碰到某些特殊 BP 类（煞气武器）还是崩。
-- 结论：只列属性清单（反射元数据）是安全的；读值只用「名字白名单 + 类型白名单」，见
-- config.lua 的 LocomotionProbeValueProps。
--
-- 关键教训（第三版报告看出来的）：UE4SS 的 ForEachProperty 只返回「本类自己声明」的属性。
-- 武器的 BP 类只有碰撞盒，真正的字段全在原生基类上（/Script/PBZCombatAsset.WeaponActorBase），
-- 所以必须**沿继承链逐层枚举**，否则永远看不到真正的武器类型字段。
--
-- 分阶段执行，每阶段结束立刻落盘和打日志：
--   1 = 名单（武器 actor / 挂点 / 隐藏 / 旧办法读数）
--   2 = 每把武器的整条继承链属性（跳过煞气武器）
--   3 = 动画蓝图的整条继承链属性
--   4 = 角色的整条继承链属性
--   5 = 角色组件的整条继承链属性（限制数量）
--
-- 输出：Mods\UUEPBS\weapon_probe.txt
-- ===========================================================================

-- 只在这些类型上读值（对象 / 结构体 / 数组 / 字符串一律不读）。
UUEPBS_LOCO.safeValueKinds = {
    ByteProperty = true, EnumProperty = true, IntProperty = true, Int8Property = true, Int16Property = true,
    Int32Property = true, Int64Property = true, UInt16Property = true, UInt32Property = true, UInt64Property = true,
    BoolProperty = true, FloatProperty = true, DoubleProperty = true,
}

UUEPBS_LOCO.probeValueProps = Config.LocomotionProbeValueProps or {}

-- 引擎基类的属性跟武器类型无关，整层跳过（Actor / Object 那几百个）。
UUEPBS_LOCO.engineOwners = {
    "/Script/Engine.", "/Script/CoreUObject.", "/Script/UMG.", "/Script/Slate", "/Script/InputCore.",
    "/Script/PhysicsCore.", "/Script/Chaos", "/Script/NavigationSystem.", "/Script/AIModule.",
    "/Script/ClothingSystemRuntimeInterface.", "/Script/AnimGraphRuntime.",
}

function UUEPBS_LOCO.isEngineClass(class_name)
    for _, module in ipairs(UUEPBS_LOCO.engineOwners) do
        if class_name:find(module, 1, true) then
            return true
        end
    end
    return false
end

-- 读一个属性的当前值：只在「类型安全 + 名字在白名单」时才读。
function UUEPBS_LOCO.safeValueText(obj, name, kind)
    if UUEPBS_LOCO.safeValueKinds[kind] == nil then
        return nil
    end
    local wanted = false
    for _, candidate in ipairs(UUEPBS_LOCO.probeValueProps) do
        if candidate == name then
            wanted = true
            break
        end
    end
    if not wanted then
        return nil
    end
    local ok, value = pcall(function()
        return obj[name]
    end)
    if not ok then
        return "(读取失败)"
    end
    if value == nil then
        return "nil"
    end
    local value_kind = type(value)
    if value_kind == "number" or value_kind == "boolean" or value_kind == "string" then
        return tostring(value)
    end
    return "(" .. value_kind .. ")"
end

-- 沿继承链逐层列出每一层「自己声明」的属性：名字 / 类型 / 原生枚举 / 白名单属性的当前值。
function UUEPBS_LOCO.probeMetaChain(out, obj, label, maxLines)
    if not alive(obj) then
        out[#out + 1] = "[跳过] " .. label .. "（对象无效）"
        return
    end
    local struct = nil
    pcall(function()
        struct = obj:GetClass()
    end)
    out[#out + 1] = "[属性清单] " .. label
    local shown = 0
    local depth = 0
    while struct ~= nil and depth < 24 and shown < maxLines do
        local class_name, valid = "?", false
        pcall(function()
            class_name = struct:GetFullName()
            valid = struct:IsValid()
        end)
        if not valid then
            break
        end
        if UUEPBS_LOCO.isEngineClass(class_name) then
            out[#out + 1] = string.format("    [层级 %d] %s（引擎基类，跳过）", depth + 1, class_name)
        else
            out[#out + 1] = string.format("    [层级 %d] %s", depth + 1, class_name)
            local count = 0
            pcall(function()
                struct:ForEachProperty(function(prop)
                    if shown >= maxLines then
                        return
                    end
                    local name, kind = "?", "?"
                    pcall(function()
                        name = prop:GetFName():ToString()
                    end)
                    pcall(function()
                        kind = prop:GetClass():GetFName():ToString()
                    end)
                    local enum_text = ""
                    if kind == "EnumProperty" then
                        pcall(function()
                            local enum = prop:GetEnum()
                            if enum ~= nil then
                                enum_text = "  enum=" .. enum:GetFullName()
                            end
                        end)
                    end
                    local line = string.format("        %-44s %s%s", name, kind, enum_text)
                    local value = UUEPBS_LOCO.safeValueText(obj, name, kind)
                    if value ~= nil then
                        line = line .. "  = " .. value
                    end
                    out[#out + 1] = line
                    shown = shown + 1
                    count = count + 1
                end)
            end)
            out[#out + 1] = string.format("        （本层 %d 个属性）", count)
        end
        local ok, super = pcall(function()
            return struct:GetSuperStruct()
        end)
        if ok and super ~= nil then
            struct = super
        else
            struct = nil
        end
        depth = depth + 1
    end
    out[#out + 1] = string.format("    （整条链共列出 %d 个属性）", shown)
end

-- 追加写盘（每阶段都写，崩了也能看到前面阶段的内容）。
function UUEPBS_LOCO.probeWrite(lines)
    if #lines == 0 then
        return true
    end
    local handle = io.open(UUEPBS_LOCO.probeFile, "ab")
    if handle == nil then
        say("weapon probe: 写不进 %s", UUEPBS_LOCO.probeFile)
        return false
    end
    handle:write(table.concat(lines, "\n"), "\n")
    handle:close()
    return true
end

-- 抄一份当前状态的报告，分阶段写盘。
function UUEPBS_LOCO.probe(pawn, scan, signature, reason)
    local stage_limit = UUEPBS_LOCO.probeStage
    if stage_limit <= 0 then
        return
    end
    local stamp = "?"
    pcall(function()
        stamp = os.date("%Y-%m-%d %H:%M:%S")
    end)
    local out = {}
    out[#out + 1] = string.rep("=", 110)
    out[#out + 1] = string.format("== 武器类型探测   %s   触发=%s   阶段上限=%d", stamp, tostring(reason or "自动"), stage_limit)
    out[#out + 1] = string.format("== 武器组合：%s", tostring(signature))
    out[#out + 1] = "== EWeaponType 参考：None=0  Blade=1(刀)  DoubleBlade=2(双刀)  GreatBlade=3(巨刃)"
    out[#out + 1] = string.format("== 扫描结果：active=%s onBack=%s 手持=[%s] 判出类型=%s", tostring(scan.active),
        tostring(scan.onBack), table.concat(scan.drawn_keys or {}, ", "), tostring(scan.drawn_type))
    out[#out + 1] = string.format("== 旧办法的读数：AnimBP.WeaponType=%s  pawn.CurrentWeapon=%s", tostring(scan.weapon_type),
        tostring(scan.current_weapon))

    -- 阶段 1：武器 actor 名单
    local weapons = {}
    for _, actor in ipairs(scan.actors or {}) do
        local name = name_of(actor)
        if name:find("Weapon", 1, true) then
            local hidden, socket = nil, ""
            pcall(function()
                hidden = actor.bHidden
            end)
            pcall(function()
                socket = actor.RootComponent:GetAttachSocketName():ToString()
            end)
            weapons[#weapons + 1] = actor
            out[#out + 1] = string.format("[武器 actor] %s   隐藏=%s  挂点=%s", name, tostring(hidden), socket)
        end
    end
    if #weapons == 0 then
        out[#out + 1] = "[武器 actor] （没有武器 actor 可读）"
    end
    UUEPBS_LOCO.probeWrite(out)

    -- 阶段 2：每把武器的整条继承链（煞气武器跳过：不是玩家手里的武器，而且读崩过）
    if stage_limit >= 2 then
        for _, actor in ipairs(weapons) do
            local name = name_of(actor)
            if not name:lower():find("shaqi", 1, true) then
                local lines = {}
                say("weapon probe: 阶段 2 读武器属性 %s", name)
                UUEPBS_LOCO.probeMetaChain(lines, actor, "武器 " .. name, 400)
                lines[#lines + 1] = ""
                UUEPBS_LOCO.probeWrite(lines)
            end
        end
    end

    local anim = nil
    pcall(function()
        local mesh = pawn.Mesh
        anim = mesh and mesh.AnimScriptInstance
    end)

    -- 阶段 3：动画蓝图整条链
    if stage_limit >= 3 and alive(anim) then
        local lines = {}
        say("weapon probe: 阶段 3 读动画蓝图属性")
        UUEPBS_LOCO.probeMetaChain(lines, anim, "动画蓝图", 900)
        lines[#lines + 1] = ""
        UUEPBS_LOCO.probeWrite(lines)
    end

    -- 阶段 4：角色本体整条链
    if stage_limit >= 4 then
        local lines = {}
        say("weapon probe: 阶段 4 读角色属性")
        UUEPBS_LOCO.probeMetaChain(lines, pawn, "角色", 900)
        lines[#lines + 1] = ""
        UUEPBS_LOCO.probeWrite(lines)
    end

    -- 阶段 5：角色组件的整条链（武器管理器之类多半在这儿）
    if stage_limit >= 5 then
        pcall(function()
            local components = components_of(pawn) or {}
            for index, component in ipairs(components) do
                if index > 12 then
                    break
                end
                local lines = {}
                say("weapon probe: 阶段 5 读角色组件 %s", name_of(component))
                UUEPBS_LOCO.probeMetaChain(lines, component, "角色组件 " .. name_of(component), 120)
                lines[#lines + 1] = ""
                UUEPBS_LOCO.probeWrite(lines)
            end
        end)
    end

    say("weapon probe: 采集完成（阶段上限 %d）-> %s", stage_limit, UUEPBS_LOCO.probeFile)
end

-- 换武器后等 1.5 秒（拔刀 / 收刀动画走完）再抄属性；同一种组合只抄一次。
function UUEPBS_LOCO.probePoll(pawn, scan)
    if UUEPBS_LOCO.probeStage <= 0 then
        return
    end
    local drawn = {}
    for _, key in ipairs(scan.drawn_keys or {}) do
        drawn[#drawn + 1] = key
    end
    table.sort(drawn)
    local signature = string.format("手持=[%s] 背后=%s/%s", table.concat(drawn, ","), tostring(scan.onBack),
        tostring(scan.active))
    local now = os.clock()
    if signature ~= UUEPBS_LOCO.probeWaiting then
        UUEPBS_LOCO.probeWaiting = signature
        UUEPBS_LOCO.probeDueAt = now + 1.5
        return
    end
    if UUEPBS_LOCO.probeDueAt == nil or now < UUEPBS_LOCO.probeDueAt then
        return
    end
    UUEPBS_LOCO.probeDueAt = nil
    if UUEPBS_LOCO.probeDone[signature] then
        return
    end
    if UUEPBS_LOCO.probeRuns >= UUEPBS_LOCO.probeMaxRuns then
        return
    end
    UUEPBS_LOCO.probeDone[signature] = true
    UUEPBS_LOCO.probeRuns = UUEPBS_LOCO.probeRuns + 1
    say("weapon probe: 开始采集第 %d 组（%s）", UUEPBS_LOCO.probeRuns, signature)
    UUEPBS_LOCO.probe(pawn, scan, signature, "自动")
end

-- 取骨骼网格资源路径（UE5 用 GetSkeletalMeshAsset；旧属性兜底）。
function UUEPBS_LOCO.cutscene_mesh_path(comp)
    local path = nil
    pcall(function()
        local mesh = comp:GetSkeletalMeshAsset()
        if mesh ~= nil then
            path = UUEPBS_FN.object_path(mesh) or mesh:GetName()
        end
    end)
    if path == nil then
        pcall(function()
            local mesh = comp.SkeletalMesh
            local item = mesh
            pcall(function()
                if mesh ~= nil and mesh.get then
                    item = mesh:get()
                end
            end)
            if item ~= nil then
                path = UUEPBS_FN.object_path(item) or item:GetName()
            end
        end)
    end
    return path
end

function UUEPBS_LOCO.cutscene_mesh_set(actor)
    local set = {}
    pcall(function()
        for _, comp in ipairs(components_of(actor) or {}) do
            local cls = ""
            pcall(function()
                cls = string.lower(comp:GetClass():GetFullName())
            end)
            if cls:find("skeletalmeshcomponent", 1, true) then
                local path = UUEPBS_LOCO.cutscene_mesh_path(comp)
                if path ~= nil and path ~= "" then
                    set[string.lower(path)] = true
                end
            end
        end
    end)
    return set
end

function UUEPBS_LOCO.cutscene_actor_location(actor)
    local x, y, z = 0, 0, 0
    pcall(function()
        local location = actor:K2_GetActorLocation()
        x, y, z = location.X or 0, location.Y or 0, location.Z or 0
    end)
    return x, y, z
end

-- 过场替身：过场演出里的玩家不是本体那个 pawn，而是游戏单独生成的替身角色。
-- 这里把名字命中的替身（默认 BP_Seq_Hun*）全部以「player」身份注册给 DLL，
-- 过场结束后再移除（DLL 会自动 untrack）。远处的 CDO / 别的场景按距离过滤掉。
function UUEPBS_LOCO.collect_cinematic_rigs(pawn)
    local out = {}
    local seen = {}
    local player_label = name_of(pawn)

    local function add_actor(actor)
        pcall(function()
            local comps = components_of(actor) or {}
            -- 挑主网格体（过场替身专用，比 build_rigs 多一条 body 兜底）：
            --   1) profile 的 PrimaryComponent（按组件名）
            --   2) actor.Mesh（按地址）
            --   3) 网格资源名里带 "body" 的那具  ← 替身常见情况
            --   4) 骨骼最多
            -- 为什么要第 3 条：BP_Seq_Hun 的身体组件是 BP 自己建的（SkeletalMeshComponent_…），
            -- 名字对不上 profile、也不等于 actor.Mesh；而 meshhead / meshScarf / meshBrowLashCard
            -- 和身体一样都是 1181 根骨骼，同分时只能看组件顺序——挑到它们等于白改（它们由主网格
            -- 的 leader-pose 驱动，改 pose 会被覆盖），表现就是过场里脸型和体型都回到原版。
            local wanted = (Profile.PrimaryComponent or ""):lower()
            local meshAddress = nil
            pcall(function()
                local m = actor.Mesh
                if alive(m) then
                    meshAddress = address_num(m)
                end
            end)
            local by_name, by_address, by_body = nil, nil, nil
            local by_bones, best_bones = nil, 0
            for _, comp in ipairs(comps) do
                local cls = ""
                pcall(function()
                    cls = string.lower(comp:GetClass():GetFullName())
                end)
                if cls:find("skeletalmeshcomponent", 1, true) then
                    local bones = 0
                    pcall(function()
                        bones = comp:GetNumBones() or 0
                    end)
                    if bones > 0 then
                        local label = name_of(comp):lower()
                        if by_name == nil and wanted ~= "" and label == wanted then
                            by_name = comp
                        end
                        if by_address == nil and meshAddress ~= nil and address_num(comp) == meshAddress then
                            by_address = comp
                        end
                        if by_body == nil then
                            local asset = ""
                            pcall(function()
                                local mesh = comp:GetSkeletalMeshAsset()
                                if mesh ~= nil then
                                    asset = string.lower(name_of(mesh))
                                end
                            end)
                            if asset:find("body", 1, true) then
                                by_body = comp
                            end
                        end
                        if bones > best_bones then
                            by_bones, best_bones = comp, bones
                        end
                    end
                end
            end
            local primary = by_name or by_address or by_body or by_bones
            if primary == nil then
                return
            end
            if UUEPBS_LOCO.debug then
                local text = string.format("%s -> %s", name_of(actor), name_of(primary))
                if text ~= UUEPBS_LOCO.cinePrimaryText then
                    UUEPBS_LOCO.cinePrimaryText = text
                    say("locomotion diag: cutscene primary %s", text)
                end
            end
            for _, comp in ipairs(comps) do
                local cls = ""
                pcall(function()
                    cls = string.lower(comp:GetClass():GetFullName())
                end)
                if cls:find("skeletalmeshcomponent", 1, true) then
                    local bones = 0
                    pcall(function()
                        bones = comp:GetNumBones() or 0
                    end)
                    local address = address_of(comp)
                    -- OnlyMainMesh：过场替身也只注册主网格体。替身身上其它共享同一骨架的网格
                    -- （头、发、围巾、饰品）各自都有一份 pose，再单独套一次玩家的比例会叠加，
                    -- 看起来就是身体比例被放大成 2 倍。
                    -- 替身网格的例外名单：face_only 的只吃 FACIAL_ 面部骨骼（和本体一致）
                    local wanted_kind = UUEPBS_FN.mesh_wanted(comp, name_of(comp):lower())
                    local skip = Config.OnlyMainMesh and comp ~= primary and wanted_kind == nil
                    if not skip and bones > 0 and address ~= nil and not seen[address] then
                        local hierarchy = nil
                        local ok, h = pcall(read_hierarchy, comp, false)
                        if ok then
                            hierarchy = h
                        end
                        if hierarchy ~= nil then
                            seen[address] = true
                            out[#out + 1] = {
                                comp = comp,
                                address = address,
                                label = name_of(comp),
                                primary = (comp == primary),
                                hierarchy = hierarchy,
                                morphs = nil,
                                actorKey = "player",
                                ownerLabel = player_label,
                                faceOnly = (wanted_kind == "face"),
                                full = full_name(comp),
                                meshAddr = mesh_prop(comp),
                            }
                        end
                    end
                end
            end
        end)
    end

    pcall(function()
        local pawn_x, pawn_y, pawn_z = UUEPBS_LOCO.cutscene_actor_location(pawn)
        -- 相机位置只用来在诊断日志里标一下距离，不参与「给谁加」的判断。
        local cam_x, cam_y, cam_z = nil, nil, nil
        pcall(function()
            local controller = pawn:GetController()
            local camera = controller and controller:GetViewTarget()
            if alive(camera) then
                cam_x, cam_y, cam_z = UUEPBS_LOCO.cutscene_actor_location(camera)
            end
        end)
        local function distance(ax, ay, az, bx, by, bz)
            local dx, dy, dz = ax - bx, ay - by, az - bz
            return math.sqrt(dx * dx + dy * dy + dz * dz)
        end

        -- 只认「BP_Seq_Hun」这一种替身（名字后面带数字实例号，所以用包含匹配）。
        -- 别的 Seq_* 是别的角色（NPC / 敌人），绝不能给它们加叠层——之前就是这么把 NPC 也改了的。
        -- 名字叫 Hun 的替身可能同时存在好几个（同一套模型的不同实例），实测它们外观完全一样，
        -- 分不出也不用分：全部按玩家处理，不在距离 / 外观上再做取舍。
        local cutscene_prefix = tostring(Config.LocomotionCutsceneActor or "BP_Seq_Hun")
        local candidates = {}
        for _, actor in ipairs(FindAllOf("Character") or {}) do
            if actor ~= pawn and alive(actor) then
                local aname = name_of(actor)
                if aname:find(cutscene_prefix, 1, true) then
                    local x, y, z = UUEPBS_LOCO.cutscene_actor_location(actor)
                    local to_pawn = distance(x, y, z, pawn_x, pawn_y, pawn_z)
                    local to_camera = cam_x and distance(x, y, z, cam_x, cam_y, cam_z) or 999999
                    local nearest = math.min(to_pawn, to_camera)
                    if nearest < 10000 then -- 更远的基本是 CDO / 别的场景
                        candidates[#candidates + 1] = {
                            actor = actor,
                            name = aname,
                            to_pawn = to_pawn,
                            to_camera = to_camera,
                        }
                    end
                end
            end
        end
        -- 这里不做"挑一个"：命中的替身全部注册（它们本来就是同一个玩家）。
        for _, candidate in ipairs(candidates) do
            add_actor(candidate.actor)
        end
        if UUEPBS_LOCO.debug then
            local parts = {}
            for _, candidate in ipairs(candidates) do
                parts[#parts + 1] = string.format("%s dp%.0f dc%.0f", candidate.name, candidate.to_pawn,
                    candidate.to_camera)
            end
            local text = (#candidates > 0) and table.concat(parts, ", ") or "(none)"
            if text ~= UUEPBS_LOCO.cineSeqsText then
                UUEPBS_LOCO.cineSeqsText = text
                say("locomotion diag: cutscene %s actors: %d [%s]", cutscene_prefix, #candidates, text)
            end
        end
    end)
    return out
end

-- Samples the player and updates context / state / layerOn.
-- The weapon scan always runs, so drawing a weapon is noticed even in the middle of an attack.
-- The layer itself is off while any montage plays.
function UUEPBS_LOCO.update()
    local pawn = player_pawn()
    if not alive(pawn) then
        return
    end

    -- 诊断：config.lua 打开 AnimLengthsDump 时，每次（重）加载后跑一次动画时长清单。
    if Config.AnimLengthsDump == true and not UUEPBS_LOCO.animDumpDone then
        UUEPBS_LOCO.animDumpDone = true
        pcall(UUEPBS_LOCO.dump_anim_lengths)
    end

    -- 过场动画（演出）检测：过场里游戏通常在放演出动画（往往是长 montage），原来的规则会把叠层关掉。
    -- 这里让叠层继续生效：武器类型沿用进入过场前解析出的那一档（过场里武器可能被隐藏/卸下，
    -- 不能重新判），状态固定用「待机」。
    --
    -- 判定顺序（UE4SS 读 bool 位域属性时可能返回包装对象，要逐层拆）：
    --   1) controller:GetPropertyValue("bCinematicMode")
    --   2) controller.bCinematicMode
    --   3) 包装对象的 .get()
    --   4) 兜底：视角目标变成了相机类 actor
    local cinematic, cinematic_source, cinematic_raw = nil, "?", nil
    pcall(function()
        local controller = pawn:GetController()
        if not alive(controller) then
            return
        end
        local ok, value = pcall(function()
            return controller:GetPropertyValue("bCinematicMode")
        end)
        if ok and value ~= nil then
            cinematic_raw, cinematic_source = value, "GetPropertyValue"
        else
            local ok2, value2 = pcall(function()
                return controller.bCinematicMode
            end)
            if ok2 and value2 ~= nil then
                cinematic_raw, cinematic_source = value2, "property"
            end
        end
        if cinematic_raw ~= nil then
            local raw = cinematic_raw
            if type(raw) ~= "boolean" and raw.get then
                local ok3, unwrapped = pcall(function()
                    return raw:get()
                end)
                if ok3 and unwrapped ~= nil then
                    raw = unwrapped
                    cinematic_source = cinematic_source .. "+get"
                end
            end
            if type(raw) == "boolean" then
                cinematic = raw
            end
        end
        if cinematic == nil then
            local ok4, target = pcall(function()
                return controller:GetViewTarget()
            end)
            if ok4 and alive(target) then
                if target == pawn then
                    -- 视角回到玩家自己身上：不在过场里（明确给 false，好让状态复位）
                    cinematic, cinematic_source = false, "viewtarget"
                else
                    local class_name = ""
                    pcall(function()
                        class_name = string.lower(target:GetClass():GetFullName())
                    end)
                    if class_name:find("camera", 1, true) then
                        cinematic, cinematic_source = true, "viewtarget"
                    end
                end
            end
        end
    end)
    if UUEPBS_LOCO.debug and not UUEPBS_LOCO.cinematicProbed then
        -- 只打一次：确认这个游戏的 PlayerController 上 bCinematicMode 到底是什么。
        UUEPBS_LOCO.cinematicProbed = true
        say("locomotion diag: cinematic probe source=%s value=%s type=%s rawtype=%s", tostring(cinematic_source),
            tostring(cinematic), type(cinematic), type(cinematic_raw))
    end
    if cinematic ~= nil and cinematic ~= UUEPBS_LOCO.cinematic then
        UUEPBS_LOCO.cinematic = cinematic
        if UUEPBS_LOCO.debug then
            say("locomotion diag: cinematic=%s (%s)", tostring(cinematic), tostring(cinematic_source))
        end
    end

    -- 过场替身：把它们以 player 身份注册 / 注销（替身可能比过场晚一点出现，所以每秒重查一次）。
    if cinematic == true then
        local clock_now = os.clock()
        if UUEPBS_LOCO.cinematicRigsAt == nil or clock_now - UUEPBS_LOCO.cinematicRigsAt >= 1.0 then
            UUEPBS_LOCO.cinematicRigsAt = clock_now
            local rigs = UUEPBS_LOCO.collect_cinematic_rigs(pawn)
            local key = ""
            for _, rig in ipairs(rigs) do
                key = key .. tostring(rig.address) .. "|"
            end
            if key ~= UUEPBS_LOCO.cinematicRigsKey then
                UUEPBS_LOCO.cinematicRigsKey = key
                UUEPBS_LOCO.cinematicRigs = (#rigs > 0) and rigs or nil
                stateDirty = true
                if UUEPBS_LOCO.debug then
                    say("locomotion diag: cutscene rigs %d", #rigs)
                end
            end
        end
    elseif UUEPBS_LOCO.cinematicRigs ~= nil then
        UUEPBS_LOCO.cinematicRigs = nil
        UUEPBS_LOCO.cinematicRigsKey = ""
        UUEPBS_LOCO.cinematicRigsAt = nil
        stateDirty = true
        if UUEPBS_LOCO.debug then
            say("locomotion diag: cutscene rigs removed")
        end
    end
    if cinematic == true and Config.LocomotionCinematic ~= false then
        UUEPBS_LOCO.state = 0
        UUEPBS_LOCO.candidate = nil
        UUEPBS_LOCO.layerOn = true
        -- 过场专用档：DLL 用「过场 · 待机」这一份数据，和武器档彻底分开，
        -- 这样剧情演出可以单独调，不用跟任何一个武器档共用数值。
        -- LocomotionCutsceneContext = "keep" 时退回旧行为（沿用进过场前那一档）。
        local cutscene_context = tostring(Config.LocomotionCutsceneContext or "cutscene")
        if cutscene_context ~= "keep" then
            UUEPBS_LOCO.context = cutscene_context
        end
        if UUEPBS_LOCO.debug and UUEPBS_LOCO.cinematicLogged ~= true then
            UUEPBS_LOCO.cinematicLogged = true
            say("locomotion diag: cutscene -> context %s / idle", tostring(UUEPBS_LOCO.context))
        end
        -- 采集类诊断全部停用（2026-11-09 实测：进过场后做批量反射调用会把游戏搞崩）。
        -- 过场里只做一件事：把名字命中的替身注册给 DLL。
        return
    end
    UUEPBS_LOCO.cinematicLogged = false

    local scan = UUEPBS_LOCO.scan(pawn)

    -- 诊断：换武器组合后 1.5 秒，把游戏自己的属性抄一份（每种组合只抄一次）。
    if UUEPBS_LOCO.debug and scan.ok then
        pcall(UUEPBS_LOCO.probePoll, pawn, scan)
    end

    -- 武器组合变了：之前的动作模组结论作废，等下一次拔刀/攻击蒙太奇重新确认。
    local loadout_keys = {}
    for _, key in ipairs(scan.drawn_keys) do
        loadout_keys[#loadout_keys + 1] = key
    end
    table.sort(loadout_keys)
    local loadout = table.concat(loadout_keys, "|")
    if loadout ~= UUEPBS_LOCO.styleLoadout then
        UUEPBS_LOCO.styleLoadout = loadout
        UUEPBS_LOCO.style = nil
    end

    -- 一次性诊断：等武器 actor 真正挂到角色身上之后再跑（角色刚生成时还没有武器）。
    if UUEPBS_LOCO.debug and not UUEPBS_LOCO.enumDumped and scan.seen > 0 then
        UUEPBS_LOCO.enumDumped = true
        pcall(UUEPBS_LOCO.dump_types, pawn)
        pcall(UUEPBS_LOCO.dump_enums)
        pcall(UUEPBS_LOCO.dump_weapon_props, pawn)
    end
    if scan.ok then
        -- 首选来源：动画蓝图自己的 WeaponType 变量。
        -- 实测（全收背上 / 幽刃双持 / 破军 / 天渺+乱樱剑 四组对照）：拿武器时它恒等于
        -- EWeaponType - 1（0 = 刀，1 = 双刀，2 = 巨刃），3 = 手里没武器。
        -- 它直接决定游戏播哪套动作模组，所以「同一套动作共用一档调整」正好按它分；
        -- 而且不管武器叫什么名字、收刀挂点什么名字，都不影响它——不用再靠名字猜。
        local style_type = nil
        if scan.weapon_type ~= nil and scan.weapon_type >= 0 and scan.weapon_type <= 2 then
            style_type = scan.weapon_type + 1
        end
        if scan.active > 0 and scan.onBack == scan.active then
            UUEPBS_LOCO.context = "unarmed"
            UUEPBS_LOCO.layerOn = true
        elseif scan.active > 0 then
            local weapon_type = style_type
            if weapon_type == nil then
                -- 兜底：刚拔刀的几帧动画蓝图还没更新（值还是 3），此时用每把武器自己的类型。
                -- 每把武器自己的类型来自收刀挂点 / config.lua 的 LocomotionWeaponTypeOf。
                for _, key in ipairs(scan.drawn_keys) do
                    local t = UUEPBS_LOCO.weaponTypes[key]
                    if t == 3 then
                        weapon_type = 3
                    elseif t == 2 and weapon_type ~= 3 then
                        weapon_type = 2
                    elseif t == 1 and weapon_type == nil then
                        weapon_type = 1
                    end
                end
            end
            if weapon_type == nil then
                local latched = UUEPBS_LOCO.style
                if latched ~= nil and latched ~= 0 then
                    weapon_type = latched
                end
            end
            if weapon_type ~= nil then
                local type_key = string.format("weapon_%d", weapon_type)
                UUEPBS_LOCO.context = type_key
                UUEPBS_LOCO.addType(type_key)
                UUEPBS_LOCO.layerOn = true
            elseif scan.drawn ~= nil then
                -- 类型未知：先按具体武器分开（下拉显示武器名），确认后在 config.lua 里指定类型。
                UUEPBS_LOCO.context = scan.drawn
                UUEPBS_LOCO.addType(scan.drawn)
                UUEPBS_LOCO.layerOn = true
            else
                UUEPBS_LOCO.layerOn = false
            end
        else
            -- 没有武器 actor 可读：退回 IsArmed()，只决定开关。
            local okarmed, armed = pcall(function()
                return pawn:IsArmed()
            end)
            if okarmed and armed == false then
                UUEPBS_LOCO.context = "unarmed"
                UUEPBS_LOCO.layerOn = true
            else
                UUEPBS_LOCO.layerOn = false
            end
        end
    end

    -- While a montage plays (dash, dodge, attack) the speed jumps to 1500+ for a moment;
    -- keep the last state instead of flickering into "sprint" during the action, and do not
    -- add the locomotion layer at all while the action plays.
    local busy = false
    local montage_name = nil
    pcall(function()
        local mesh = pawn.Mesh
        local anim = mesh and mesh.AnimScriptInstance
        if anim then
            local montage = anim:GetCurrentActiveMontage()
            if alive(montage) then
                busy = true
                pcall(function()
                    montage_name = montage:GetName()
                end)
            end
        end
    end)
    -- 动作蒙太奇按武器类型播放：用它来认「当前动作模组」。只在武器组合变化后重新学习，
    -- 不记死在某把武器上（双持单剑会播双刀动作，但单拿同一把剑应该回到刀）。
    if busy and montage_name ~= nil then
        local s = string.lower(montage_name)
        local style = nil
        if s:find("double", 1, true) or s:find("dual", 1, true) then
            style = 2
        elseif s:find("great", 1, true) or s:find("heavy", 1, true) or s:find("giant", 1, true) or s:find("long", 1, true) then
            style = 3
        elseif s:find("blade", 1, true) or s:find("sword", 1, true) or s:find("knife", 1, true) then
            style = 1
        elseif s:find("unarm", 1, true) then
            style = 0
        end
        if style ~= nil and (style ~= 0 or #scan.drawn_keys == 0) then
            UUEPBS_LOCO.style = style
            if UUEPBS_LOCO.debug then
                say("locomotion diag: style %d from montage %s", style, montage_name)
            end
        end
    end
    if busy then
        -- 普通攻击 / 闪避 / 冲刺技的 montage 都很短；连续播很久的 montage 基本就是过场演出。
        -- 超过 3 秒就当作过场：保持叠层（沿用当前武器类型、用待机状态），而不是关掉。
        local clock_now = os.clock()
        if UUEPBS_LOCO.busySince == nil then
            UUEPBS_LOCO.busySince = clock_now
            UUEPBS_LOCO.busyMontage = montage_name
            if UUEPBS_LOCO.debug then
                say("locomotion diag: montage start %s", tostring(montage_name))
            end
        end
        local busy_for = clock_now - UUEPBS_LOCO.busySince
        if Config.LocomotionCinematic ~= false and busy_for >= 3.0 then
            UUEPBS_LOCO.state = 0
            UUEPBS_LOCO.candidate = nil
            UUEPBS_LOCO.layerOn = true
            if UUEPBS_LOCO.debug and UUEPBS_LOCO.busyLongLogged ~= true then
                UUEPBS_LOCO.busyLongLogged = true
                say("locomotion diag: long montage %.1fs -> keeping layer / idle (%s)", busy_for, tostring(montage_name))
            end
            return
        end
        UUEPBS_LOCO.layerOn = false
        return
    end
    if UUEPBS_LOCO.busySince ~= nil then
        if UUEPBS_LOCO.debug then
            say("locomotion diag: montage end after %.1fs", os.clock() - UUEPBS_LOCO.busySince)
        end
        UUEPBS_LOCO.busySince = nil
        UUEPBS_LOCO.busyMontage = nil
        UUEPBS_LOCO.busyLongLogged = false
    end

    local now = os.clock() * 1000.0
    local speed = UUEPBS_LOCO.speedOf(pawn)

    local candidate
    if speed >= UUEPBS_LOCO.runSpeed then
        candidate = 3
    elseif speed >= UUEPBS_LOCO.walkSpeed then
        candidate = 2
    elseif speed >= UUEPBS_LOCO.idleSpeed then
        candidate = 1
    else
        candidate = 0
    end

    if candidate ~= UUEPBS_LOCO.state then
        if UUEPBS_LOCO.candidate ~= candidate then
            UUEPBS_LOCO.candidate, UUEPBS_LOCO.candidateSince = candidate, now
        elseif now - UUEPBS_LOCO.candidateSince >= UUEPBS_LOCO.settleMs then
            UUEPBS_LOCO.state = candidate
            UUEPBS_LOCO.candidate = nil
        end
    else
        UUEPBS_LOCO.candidate = nil
    end
end


---------------------------------------------------------------------------
-- Bridge files
---------------------------------------------------------------------------
local session = string.format("%d-%d", os.time(), math.random(100000, 999999))
local seq = 0
local lastWritten = nil
local pendingCommands = {} -- { id, verb, arg }
local nextCommandId = 1
local awaitingReply = {}

local function build_state()
    -- 面板「贴地」页改过的值（_ground.json）优先
    if UUEPBS_FN.sync_ground_override then
        pcall(UUEPBS_FN.sync_ground_override)
    end
    local lines = {}
    local function add(s)
        if s ~= "" then
            lines[#lines + 1] = s
        end
    end
    add(table.concat({
        "setup",
        "version=" .. VERSION,
        "presets=" .. clean(presetFolder),
        "skins=" .. clean(skinFolder),
        "skin=" .. clean(Config.Skin or ""),
        "restore=" .. (Config.RestoreLastSession and "1" or "0"),
        -- 自动贴地（DLL 版）：dll 模式交给 DLL 在姿态里抬升；lua 模式由脚本移动网格
        "ground=" .. ((Config.AutoGround ~= false and string.lower(tostring(Config.AutoGroundMode or "dll")) ~= "lua") and "1" or "0"),
        "ground_extra=" .. tostring(tonumber(Config.AutoGroundExtraCm) or 0),
        "ground_max=" .. tostring(tonumber(Config.AutoGroundMaxCm) or 1000),
        "ground_ik=" .. (Config.AutoGroundLegIK == true and "1" or "0"),
        "ground_ik_off_x=" .. tostring(tonumber(Config.AutoGroundIKOffsetX) or 0),
        "ground_ik_off_y=" .. tostring(tonumber(Config.AutoGroundIKOffsetY) or 0),
        "ground_ik_off_z=" .. tostring(tonumber(Config.AutoGroundIKOffsetZ) or 0),
        "ground_ik_min=" .. tostring(tonumber(Config.AutoGroundIKMinCm) or 0),
        "ground_ik_bend=" .. tostring(tonumber(Config.AutoGroundIKMaxBendDeg) or 360),
        "startup=" .. clean(Config.StartupPreset or ""),
        "topmost=" .. (Config.KeepWindowOnTop and "1" or "0"),
        "scale=" .. tostring(Config.WindowScale or 1),
        "font=" .. tostring(Config.FontSize or 19),
        "renderer=" .. clean(Config.Renderer or "cpu"),
        "fps=" .. tostring(Config.WindowFps or 30),
        "key=" .. clean(Config.MenuKey or "F6"),
        "refresh_key=" .. clean(Config.RefreshKey == nil and "F7" or Config.RefreshKey),
        "blend=" .. tostring(Config.LocomotionBlendMs or 250),
        "language=" .. clean(Config.Language or "auto"),
        "game=" .. clean(projectName),
        "profile=" .. clean(Profile.name),
        "mkdir=" .. (needProfileFolder and clean(profileDir) or ""),
        "profile_file=" .. clean(profileFile),
        "engine=" .. clean(engineVersion),
    }, "\t"))
    add("scan\t" .. scanCount)
    -- Locomotion layer: which unarmed state the player is in (the DLL adds that state's offsets).
    -- 第 5 个字段：当前是否在过场（cinematic）里，状态页显示用。
    add("loco\t" .. clean(UUEPBS_LOCO.context) .. "\t" .. UUEPBS_LOCO.state .. "\t" .. (UUEPBS_LOCO.layerOn and "1" or "0") ..
        "\t" .. (UUEPBS_LOCO.cinematic and "1" or "0"))
    -- 三个武器类型始终出现在下拉里，不用等拿到武器才出现（EWeaponType: 1=刀 2=双刀 3=巨刃）；
    -- cutscene 也固定出现，让用户随时能调「过场 · 待机」这一档。
    for _, fixed in ipairs({ "weapon_1", "weapon_2", "weapon_3", "cutscene" }) do
        add("ltype\t" .. fixed)
    end
    for _, key in ipairs(UUEPBS_LOCO.types) do
        add("ltype\t" .. clean(key))
    end
    add("target\t" .. clean(targetInfo.id) .. "\t" .. clean(targetInfo.label) .. "\t" .. clean(targetInfo.key) .. "\t" .. clean(targetInfo.identity or ""))
    for key, e in pairs(sighted) do
        add("npc\t" .. clean(key) .. "\t" .. clean(e.identity) .. "\t" .. clean(e.label))
    end
    if switch_on() and Switch.who then
        add("switch\t" .. clean(Switch.who))
    end
    if switch_on() then
        for key, l in pairs(Switch.links) do
            add("party\t" .. clean(key) .. "\t" .. clean(l.who) .. "\t" .. clean(l.label))
        end
    end
    for _, c in ipairs(candidates) do
        add("cand\t" .. c.id .. "\t" .. clean(c.label .. (c.dist or "")) .. "\t" .. clean(c.key or c.id))
    end
    for key in pairs(goneKeys) do
        add("gone\t" .. clean(key))
    end
    add(rigsText)
    -- 过场期间额外注册的替身网格（actor key 也是 player，DLL 会按玩家身份应用滑条和 Locomotion 层）。
    if UUEPBS_LOCO.cinematicRigs then
        local extra = {}
        for _, r in ipairs(UUEPBS_LOCO.cinematicRigs) do
            extra[#extra + 1] = "rig\t" .. r.address .. "\t" .. clean(r.label) .. "\t" .. (r.primary and "1" or "0") ..
                "\t" .. clean(r.ownerLabel) .. "\t" .. r.actorKey .. "\t" .. (r.faceOnly and "face" or "all")
            extra[#extra + 1] = "bones\t" .. r.hierarchy.names
            extra[#extra + 1] = "parents\t" .. r.hierarchy.parents
        end
        add(table.concat(extra, "\n"))
    end
    if animatedText ~= "" then
        add("manim\t" .. animatedText)
    end
    for _, c in ipairs(pendingCommands) do
        add("cmd\t" .. c.id .. "\t" .. clean(c.verb) .. "\t" .. clean(c.arg))
    end
    return table.concat(lines, "\n")
end

-- Rewrites bridge_in.txt only when something changed since the last write.
local function write_state()
    if not stateDirty then
        return
    end
    local body = build_state()
    if body == lastWritten then
        stateDirty = false
        return
    end
    local f = io.open(inFile, "wb")
    if not f then
        return -- the DLL has it open; stay dirty and try again next tick
    end
    seq = seq + 1
    f:write(string.format("UBS1 %s %d\n", session, seq), body, string.format("\n#end %d\n", seq))
    f:close()
    lastWritten = body
    stateDirty = false
end

-- Cheap fast tick: sample the locomotion state and tell the DLL when it changed. The
-- offsets themselves are added by the DLL every frame, so a few hundred ms of latency
-- only delays the (cross-faded) switch, not the visual result.
function UUEPBS_LOCO.tick()
    if not UUEPBS_LOCO.on then
        return
    end
    local beforeState, beforeLayer, beforeContext = UUEPBS_LOCO.state, UUEPBS_LOCO.layerOn, UUEPBS_LOCO.context
    local beforeCinematic = UUEPBS_LOCO.cinematic
    local ok, err = pcall(UUEPBS_LOCO.update)
    if not ok then
        chatter("locomotion sampling failed: %s", tostring(err))
        return
    end
    if UUEPBS_LOCO.state ~= beforeState or UUEPBS_LOCO.layerOn ~= beforeLayer or UUEPBS_LOCO.context ~= beforeContext or
        UUEPBS_LOCO.cinematic ~= beforeCinematic then
        stateDirty = true
        write_state()
        say("locomotion: %s / %s, layer %s", UUEPBS_LOCO.names[UUEPBS_LOCO.state] or "unknown", UUEPBS_LOCO.context,
            UUEPBS_LOCO.layerOn and "on" or "off")
    elseif stateDirty then
        -- 过场替身的注册 / 注销改的就是桥接内容，这里保证它也会被写出去。
        write_state()
    end
end

local seen = { rescan = 0, pick = 0, refresh = 0, relist = 0, session = nil }
local hookState, hookText = "waiting", ""
local windowOpen = false
local lastDllText = nil
local pendingScan, pendingCandidates = false, false -- noticed by the fast morph loop, handled by tick()
local pendingRelist = false -- re-sort the character list from what is known (opening the window or the list)
local pendingFull = false -- the DLL asked for a rescan (Refresh, F7, a stale mesh): collect everyone again
local rememberedChanged = false

-- Reads bridge_out.txt. Rescan / character list requests are left in pendingScan (pendingFull)
-- and pendingCandidates; new morph weights set morphDirty.
local function read_dll_state()
    local f = io.open(outFile, "rb")
    if not f then
        return
    end
    local text = f:read("a")
    f:close()
    if not text or text == lastDllText or not text:find("\n#end\n", 1, true) then
        return
    end
    lastDllText = text
    local wantScan, wantCandidates = false, false
    local wanted, sawMorphs = {}, false
    local keep, keepList = {}, {}
    local rememberList = {}
    local dllSession = text:match("^UBS1 (%S+)")
    if dllSession ~= seen.session then
        -- New DLL session: take its counters as the baseline.
        seen.session = dllSession
        seen.rescan, seen.pick, seen.refresh, seen.relist = -1, -1, -1, -1
    end
    local mine = false -- ack/replies are only ours once the DLL has seen this script's session
    local open = false
    for line in text:gmatch("[^\n]+") do
        local kind, a, b = line:match("^(%w+)\t?([^\t]*)\t?(.*)$")
        if kind == "for" then
            mine = a == session
        elseif kind == "ack" and mine then
            local ack = tonumber(a) or 0
            local keep = {}
            for _, c in ipairs(pendingCommands) do
                if c.id > ack then
                    keep[#keep + 1] = c
                end
            end
            if #keep ~= #pendingCommands then
                pendingCommands = keep
                stateDirty = true
            end
        elseif kind == "rescan" then
            local n = tonumber(a) or 0
            if seen.rescan >= 0 and n ~= seen.rescan then
                wantScan = true
                pendingFull = true
            end
            seen.rescan = n
        elseif kind == "pick" then
            local n = tonumber(a) or 0
            if seen.pick >= 0 and n ~= seen.pick then
                pickedId = (b ~= "" and b ~= "auto") and b or nil
                wantScan, wantCandidates = true, true
            end
            seen.pick = n
        elseif kind == "refresh" then
            local n = tonumber(a) or 0
            if seen.refresh >= 0 and n ~= seen.refresh then
                wantCandidates = true
            end
            seen.refresh = n
        elseif kind == "relist" then
            local n = tonumber(a) or 0
            if seen.relist >= 0 and n ~= seen.relist then
                pendingRelist = true
            end
            seen.relist = n
        elseif kind == "ui" then
            open = a == "1"
        elseif kind == "hook" then
            if a ~= hookState or b ~= hookText then
                if a == "failed" then
                    say("pose hook: %s (see native\\UUEPBS.log)", b)
                elseif a == "live" and hookState ~= "live" then
                    say("%s", b)
                end
                hookState, hookText = a, b
            end
        elseif kind == "morph" then
            sawMorphs = true
        elseif kind == "mw" then
            local weight, key = b:match("^([^\t]*)\t?(.*)$")
            local w = tonumber(weight)
            if key == nil or key == "" then
                key = targetInfo.key
            end
            if a ~= "" and w then
                wanted[key] = wanted[key] or {}
                wanted[key][string.lower(a)] = { name = a, weight = w }
            end
        elseif kind == "remember" then
            -- (player@... are the Character Switch Watcher's party members, not NPCs to look out for)
            if a:sub(1, 7) == "player@" then
                if switch_on() and #a > 7 then
                    Switch.add(a:sub(8))
                end
            elseif a ~= "" then
                rememberList[#rememberList + 1] = a
            end
        elseif kind == "keep" then
            if a ~= "" and not keep[a] then
                keep[a] = b
                keepList[#keepList + 1] = a
            end
        elseif kind == "reply" and mine then
            local id = tonumber(a)
            if id and awaitingReply[id] then
                awaitingReply[id] = nil
                for part in (b .. "\\n"):gmatch("(.-)\\n") do
                    if part ~= "" then
                        print(TAG .. part .. "\n")
                    end
                end
            end
        end
    end
    if open and not windowOpen then
        -- the picker is about to be looked at: sorted by the current distances
        if liveStale or not USE_LIVE_LIST then
            wantCandidates = true
        else
            pendingRelist = true
        end
    end
    windowOpen = open
    if sawMorphs then
        morphWanted = wanted
        morphDirty = true
    end
    -- Characters with edits: a change in the list means meshes to pick up or let go.
    local rtext = table.concat(rememberList, "\n")
    if rtext ~= rememberedText then
        rememberedText = rtext
        remembered = {}
        for _, id in ipairs(rememberList) do
            remembered[id] = true
        end
        rememberedChanged = true
    end
    if table.concat(keepList, "\n") ~= table.concat(keptOrder, "\n") then
        keptOrder, keptSet = keepList, keep
        wantScan = true
    end
    for key in pairs(goneKeys) do
        if not keep[key] then
            goneKeys[key] = nil -- the DLL dropped it
            stateDirty = true
        end
    end
    pendingScan = pendingScan or wantScan
    pendingCandidates = pendingCandidates or wantCandidates
end

local function send_command(verb, arg, echo)
    local id = nextCommandId
    nextCommandId = nextCommandId + 1
    pendingCommands[#pendingCommands + 1] = { id = id, verb = verb, arg = arg or "" }
    if echo then
        awaitingReply[id] = true
    end
    stateDirty = true
    write_state()
    return id
end

---------------------------------------------------------------------------
-- Scheduling (everything that touches UObjects runs on the game thread)
---------------------------------------------------------------------------
local POLL_MS = math.max(100, tonumber(Config.PollIntervalMs) or 400)
local WATCH_MS = math.max(POLL_MS, tonumber(Config.WatchIntervalMs) or 3000)
local PICKER_MS = 5000 -- character list refresh while the window is open

local function now_ms()
    return os.clock() * 1000.0
end

local scanDue = 0 -- when the plan is next worked out (see make_plan)
local scanFull = false -- ... and everyone collected again
local candidatesDue = 0 -- once at start; afterwards only on request or while the window is open
local candidatesFull = true -- the next listing walks the object array (start, window opened, Refresh, reloads)
local watchDue = 0

local function schedule_scan(delayMs, full)
    local due = now_ms() + (delayMs or 0)
    if scanDue == nil or due < scanDue then
        scanDue = due
    end
    scanFull = scanFull or full == true
end

-- ---------------------------------------------------------------------------
-- 自动贴地（Auto Ground，来自 UUEPBS-ground 的 uuepbs_ground.lua）
--
-- 腿一拉长，脚就插进地面；缩短就悬空——因为 DLL 改的是最终姿态，而骨盆还被动画放在原地。
-- 这里按滑条（_last_session.json）和实时骨骼位置算出脚沉下去多少，把玩家网格整体抬高回去。
-- 只作用于玩家；胶囊体不变，纯视觉修正；台阶/斜坡上按沉得最多的那只脚落地，另一只可能略悬空。
-- 只有 AutoGroundMode = "lua" 时才跑；dll 模式由 DLL 在姿态里做（默认）。
-- 挂在 UUEPBS_FN 上不占 local（主 chunk 的 local 上限是 200）。
UUEPBS_FN.ground = require("uuepbs_ground").new({
    json = json,
    read_text = UUEPBS_FN.read_text,
    say = say,
    alive = alive,
    still = still,
    address_of = function(obj)
        local ok, a = pcall(address_of, obj)
        return ok and a or nil
    end,
    fname = function(name)
        -- GetSocketLocation 要 FName；万一这个 UE4SS 没暴露 FName 构造器，退回字符串，
        -- 读不到位置时模块会自动降级成"参考姿态"模式（日志里会提示一次）。
        if FName ~= nil then
            return FName(name)
        end
        return name
    end,
    sessionFile = presetFolder .. "\\_last_session.json",
    playerKey = PLAYER_KEY,
    enabled = Config.AutoGround ~= false and string.lower(tostring(Config.AutoGroundMode or "dll")) == "lua",
    extraCm = Config.AutoGroundExtraCm,
    maxCm = Config.AutoGroundMaxCm,
    followPose = Config.AutoGroundFollowPose ~= false,
    smoothing = Config.AutoGroundSmoothing,
})

-- 面板「贴地」页保存的 <预设目录>\_ground.json：优先于 config.lua（面板改完下次启动仍生效）。
UUEPBS_FN.groundOverrideText = nil
function UUEPBS_FN.sync_ground_override()
    local text = UUEPBS_FN.read_text(presetFolder .. "\\_ground.json")
    if text == UUEPBS_FN.groundOverrideText then
        return
    end
    UUEPBS_FN.groundOverrideText = text
    if not text then
        return
    end
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= "table" then
        return
    end
    if data.on ~= nil then
        Config.AutoGround = data.on == true
    end
    if data.leg_ik ~= nil then
        Config.AutoGroundLegIK = data.leg_ik == true
    end
    if tonumber(data.extra_cm) then
        Config.AutoGroundExtraCm = tonumber(data.extra_cm)
    end

    if type(data.offset) == "table" then
        Config.AutoGroundIKOffsetX = tonumber(data.offset[1]) or Config.AutoGroundIKOffsetX
        Config.AutoGroundIKOffsetY = tonumber(data.offset[2]) or Config.AutoGroundIKOffsetY
        Config.AutoGroundIKOffsetZ = tonumber(data.offset[3]) or Config.AutoGroundIKOffsetZ
    end


end

local function tick()
    local ok, err = pcall(function()
        if pendingProfileText then
            flush_profile()
        end
        read_dll_state()
        local wantScan, wantCandidates = pendingScan, pendingCandidates
        pendingScan, pendingCandidates = false, false
        if rememberedChanged then
            rememberedChanged = false
            sweep_characters()
        end
        Switch.tick(now_ms())
        check_new_characters(now_ms())
        if wantCandidates then
            candidatesDue, candidatesFull = 0, true
        elseif pendingRelist then
            candidatesDue = 0
        end
        pendingRelist = false
        if wantScan then
            schedule_scan(0, pendingFull)
            pendingFull = false
        end
        local t = now_ms()
        if candidatesDue and t >= candidatesDue then
            refresh_candidates(candidatesFull)
            candidatesFull = false
            candidatesDue = windowOpen and (t + PICKER_MS) or nil
        elseif candidatesDue == nil and windowOpen then
            candidatesDue = t + PICKER_MS
        end
        if scanDue and t >= scanDue then
            scanDue = nil
            local full = scanFull
            scanFull = false
            make_plan(full)
            watchDue = t + WATCH_MS
        elseif t >= watchDue then
            watchDue = t + WATCH_MS
            if watch_characters() then
                schedule_scan(300)
            end
        end
        settle_due(t)
        -- One character per tick (the one being edited first), so a crowd arriving at once is
        -- spread over several ticks instead of landing in one frame.
        if process_queue() then
            schedule_scan(0)
        end
        if rigsChanged then
            rigsChanged = false
            morphDirty = true -- new or re-found meshes get the morph weights too
        end
        if morphDirty then
            apply_morphs()
        elseif next(morphApplied) ~= nil then
            watch_morphs()
        end
        if UUEPBS_FN.ground then
            local okg, errg = pcall(UUEPBS_FN.ground.tick, rigs)
            if not okg then
                say("auto ground error: %s", tostring(errg))
            end
        end
        write_state()
    end)
    if not ok then
        say("tick error: %s", tostring(err))
    end
end

-- While the window is open, morph slider drags are picked up every MorphPollMs instead of
-- waiting for the next PollIntervalMs tick. It only reads one small file, and does nothing
-- at all while the window is closed.
local MORPH_MS = tonumber(Config.MorphPollMs) or 100
local function morph_tick()
    if not windowOpen then
        return
    end
    local ok, err = pcall(function()
        read_dll_state()
        if morphDirty then
            apply_morphs()
        end
    end)
    if not ok then
        say("morph tick error: %s", tostring(err))
    end
end

local function every(ms, fn)
    if type(LoopInGameThreadWithDelay) == "function" then
        LoopInGameThreadWithDelay(ms, fn)
    else
        LoopAsync(ms, function()
            ExecuteInGameThread(fn)
            return false
        end)
    end
end

every(POLL_MS, tick)
-- 自动贴地：按实时骨骼位置跟随地形（台阶、斜坡、屈膝），每 AutoGroundIntervalMs 更新一次。
-- 每次只读几根骨骼 + 移动一次网格组件，关掉（AutoGround = false）时完全不跑。
-- 常驻注册（关掉时 fast() 第一行就返回，几乎不花时间），这样 ubs ground on 之后立刻就能跟随。
if string.lower(tostring(Config.AutoGroundMode or "dll")) == "lua" then
    every(math.max(1, tonumber(Config.AutoGroundIntervalMs) or 16), function()
        local okg, errg = pcall(UUEPBS_FN.ground.fast)
        if not okg then
            say("auto ground error: %s", tostring(errg))
        end
    end)
end
if UUEPBS_LOCO.on then
    every(UUEPBS_LOCO.pollMs, UUEPBS_LOCO.tick)
end
if MORPH_MS > 0 and MORPH_MS < POLL_MS then
    every(math.max(33, MORPH_MS), morph_tick)
end

local function world_changed()
    cachedController = nil
    liveStale = true
    schedule_scan(1000, true)
    candidatesDue, candidatesFull = 0, true
end

if Profile.TargetClassPath and Profile.TargetClassPath ~= "" then
    pcall(function()
        NotifyOnNewObject(Profile.TargetClassPath, function()
            schedule_scan(1500)
            if windowOpen then
                candidatesDue = 0
            end
            return false
        end)
    end)
end

pcall(function()
    RegisterHook("/Script/Engine.PlayerController:ClientRestart", world_changed)
end)

-- New characters (reloads, new areas): checked against the remembered NPCs a moment later,
-- once the game has named and dressed them. Only queued while there is anything remembered.
-- Every new character is also added to the picker's list (see note_character).
pcall(function()
    NotifyOnNewObject("/Script/Engine.Character", function(obj)
        note_character(obj)
        if switch_on() and next(Switch.party) ~= nil then
            Switch.enqueue(obj, now_ms() + 2000) -- looked at once it is dressed
        end
        if REMEMBER and next(remembered) ~= nil and #newCharacters < 512 then
            newCharacters[#newCharacters + 1] = { obj = obj, due = now_ms() + 2000 }
        end
        return false
    end)
end)

---------------------------------------------------------------------------
-- Console: uuepbs <command>  (ubs for short)
---------------------------------------------------------------------------
local function rest_of(params, first)
    local parts = {}
    for i = first, #params do
        parts[#parts + 1] = params[i]
    end
    return table.concat(parts, " ")
end

-- 诊断：把内存里已加载的动画资源及时长打到 UE4SS.log（行首是 "anim-"）。
-- 只用 FindAllOf + 读一个浮点属性 SequenceLength（数字属性），不碰对象指针、不逐网格反射，
-- 比之前那些采集安全得多。触发方式二选一：
--   1) config.lua 里 AnimLengthsDump = true —— 进游戏/热重载后自动跑一次；
--   2) 控制台 ubs animlist（需要 UE4SS 控制台，默认是关的）。
function UUEPBS_LOCO.dump_anim_lengths()
    local function read_length(obj)
        local value = nil
        pcall(function()
            local v = obj.SequenceLength
            if type(v) == "number" then
                value = v
            end
        end)
        if value == nil then
            pcall(function()
                local v = obj:GetPlayLength()
                if type(v) == "number" then
                    value = v
                end
            end)
        end
        return value
    end

    local function dump_assets(class_name, limit, filters)
        local found = {}
        local scanned = 0
        pcall(function()
            for _, obj in ipairs(FindAllOf(class_name) or {}) do
                scanned = scanned + 1
                if scanned > 4000 then
                    break
                end
                if alive(obj) then
                    local length = read_length(obj)
                    if length ~= nil and length > 0 then
                        found[#found + 1] = { name = name_of(obj), length = length }
                    end
                end
            end
        end)
        say("anim- %s: %d loaded, %d with length", class_name, scanned, #found)
        -- 按名字排序，再按关键字筛（这样同一类动作会排在一起，方便对表）
        table.sort(found, function(a, b)
            return string.lower(a.name) < string.lower(b.name)
        end)
        for _, filter in ipairs(filters) do
            local shown, matched = 0, 0
            for _, item in ipairs(found) do
                if string.lower(item.name):find(filter, 1, true) then
                    matched = matched + 1
                    if shown < limit then
                        shown = shown + 1
                        say("anim-   %-52s %.3f s", item.name, item.length)
                    end
                end
            end
            say("anim- [%s] %d match(es), %d shown", filter, matched, shown)
        end
    end

    dump_assets("AnimSequence", 260, { "_loop" })
    dump_assets("AnimMontage", 20, { "_loop" })

    local pawn = player_pawn()
    if not alive(pawn) then
        return
    end
    pcall(function()
        local mesh = pawn.Mesh
        local anim = mesh and mesh.AnimScriptInstance
        if anim == nil then
            say("anim- anim instance: none")
            return
        end
        local montage = nil
        pcall(function()
            montage = anim:GetCurrentActiveMontage()
        end)
        if alive(montage) then
            say("anim- current montage: %s  %s s", name_of(montage), tostring(read_length(montage) or "?"))
        else
            say("anim- current montage: none (state machine / blend space)")
        end
        -- 动画蓝图上的属性名（只列名字 + 类型，不读值）：找有没有状态/时间/相位这类可用的变量
        local props = {}
        pcall(function()
            anim:GetClass():ForEachProperty(function(prop)
                local pname, kind = "?", "?"
                pcall(function()
                    pname = prop:GetFName():ToString()
                end)
                pcall(function()
                    kind = prop:GetClass():GetFName():ToString()
                end)
                if kind == "FloatProperty" or kind == "DoubleProperty" or kind == "IntProperty" or
                    kind == "BoolProperty" or kind == "ByteProperty" or kind == "EnumProperty" or
                    kind == "NameProperty" or kind == "StructProperty" then
                    props[#props + 1] = pname .. "(" .. kind .. ")"
                end
            end)
        end)
        table.sort(props)
        say("anim- instance properties (%d): %s", #props, table.concat(props, ", "))
        -- 动画实例上名字带 montage / state / anim 的函数，方便判断下一步还能读什么
        local names = {}
        pcall(function()
            anim:GetClass():ForEachFunction(function(func)
                local fname = "?"
                pcall(function()
                    fname = func:GetFName():ToString()
                end)
                local lower = string.lower(fname)
                if lower:find("montage", 1, true) or lower:find("state", 1, true) or lower:find("anim", 1, true) then
                    names[#names + 1] = fname
                end
            end)
        end)
        table.sort(names)
        say("anim- functions (%d): %s", #names, table.concat(names, ", "))
    end)
end

local usage = "uuepbs (or ubs) ui | status | rescan | list | load <name> | save <name> | on | off | reset [all] | diag | skin [name] | morph <name> [weight] | loco [reload] | primary on|off | animlist"

local function console(_, params, out)
    local verb = string.lower(params[1] or "")
    local function reply(text)
        if out and out.Log then
            out:Log(text)
        end
        print(TAG .. text .. "\n")
    end
    if verb == "" or verb == "ui" then
        send_command("ui", "", false)
    elseif verb == "rescan" then
        cachedController = nil
        candidatesDue, candidatesFull = 0, true
        schedule_scan(0, true)
        reply("rescanning")
    elseif verb == "status" then
        reply(string.format("script v%s, game '%s', profile '%s', character '%s', %d other edited character(s), %d mesh(es), hook %s", VERSION,
            projectName, Profile.name, targetInfo.label, math.max(0, #keptOrder - (keptSet[targetInfo.key] and 1 or 0)), #rigs, hookState))
        reply(scan_status())
        send_command("status", "", true)
    elseif verb == "load" or verb == "save" or verb == "skin" or verb == "morph" or verb == "reset" or verb == "loco" then
        if verb == "loco" and (params[2] == nil or params[2] == "") then
            reply(string.format("locomotion: %s / %s, layer %s", UUEPBS_LOCO.names[UUEPBS_LOCO.state] or "unknown",
                UUEPBS_LOCO.context, UUEPBS_LOCO.layerOn and "on" or "off"))
        end
        send_command(verb, rest_of(params, 2), true)
    elseif verb == "primary" then
        -- 运行时切换「只改主网格体」，不用改 config.lua、不用重启。
        local mode = string.lower(params[2] or "")
        if mode == "on" or mode == "off" then
            Config.OnlyMainMesh = (mode == "on")
            -- 过场替身每秒才重查一次；清掉缓存让它立刻按新规则重算。
            UUEPBS_LOCO.cinematicRigsKey = ""
            UUEPBS_LOCO.cinematicRigsAt = nil
            schedule_scan(0, true)
            reply(string.format("OnlyMainMesh: %s", mode))
        else
            reply(string.format("OnlyMainMesh is %s (usage: ubs primary on|off)", Config.OnlyMainMesh and "on" or "off"))
        end
    elseif verb == "ground" then
        -- 自动贴地：ubs ground（状态）/ ubs ground on|off / ubs ground <cm>
        local arg = string.lower(params[2] or "")
        if arg == "on" or arg == "off" then
            Config.AutoGround = (arg == "on")
            UUEPBS_FN.ground.set_enabled(Config.AutoGround)
            reply(string.format("auto ground: %s (%s mode)", arg, string.lower(tostring(Config.AutoGroundMode or "dll"))))
        elseif tonumber(arg) then
            Config.AutoGroundExtraCm = tonumber(arg)
            UUEPBS_FN.ground.set_extra(Config.AutoGroundExtraCm)
            reply(string.format("auto ground: extra %.1f cm", Config.AutoGroundExtraCm))
        else
            reply(UUEPBS_FN.ground.status())
        end
    elseif verb == "animlist" then
        -- 内容见顶层 UUEPBS_LOCO.dump_anim_lengths（这里只是手动触发一次）
        pcall(UUEPBS_LOCO.dump_anim_lengths)
        reply("animation lengths: see UE4SS.log (lines starting with anim-)")
    elseif verb == "list" or verb == "on" or verb == "off" or verb == "diag" then
        send_command(verb, "", true)
    else
        reply(usage)
    end
    return true
end

RegisterConsoleCommandHandler("uuepbs", console)
RegisterConsoleCommandHandler("ubs", console)

write_state()
say("ready - press %s in game to open the sliders", tostring(Config.MenuKey or "F6"))
say("auto ground: %s (extra %.1f cm, max %.0f cm, follow pose %s)", Config.AutoGround ~= false and "on" or "off",
    tonumber(Config.AutoGroundExtraCm) or 0, tonumber(Config.AutoGroundMaxCm) or 1000,
    Config.AutoGroundFollowPose ~= false and "on" or "off")
