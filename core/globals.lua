-- core/globals.lua

WAR.log = WAR.log or function() end

WAR.RULESETS = {}

-- Ban lists are plain data on layers, gamemodes and rulesets. A gamemode or
-- ruleset composes layers and may add its own on top; resolution unions the
-- arrays left to right and lets later scalars win (BMP's layer model, sized to
-- what War actually has).
WAR.BAN_CATEGORIES = {
    { field = "banned_jokers",       set = "Joker",      label = "war_bans_jokers" },
    { field = "banned_consumables",  set = "Consumable", label = "war_bans_consumables" },
    { field = "banned_vouchers",     set = "Voucher",    label = "war_bans_vouchers" },
    { field = "banned_enhancements", set = "Enhanced",   label = "war_bans_enhancements" },
    { field = "banned_tags",         set = "Tag",        label = "war_bans_tags" },
    { field = "banned_blinds",       set = "Blind",      label = "war_bans_blinds" },
}

WAR.LAYERS    = {}
WAR.MODIFIERS = {}   -- runtime-only layer names, applied after the ruleset

function WAR.Layer(name, def)
    def = def or {}
    def.key = def.key or name
    WAR.LAYERS[name] = def
    return def
end

local LAYER_ARRAYS  = { "banned_jokers", "banned_consumables", "banned_vouchers",
                        "banned_enhancements", "banned_tags", "banned_blinds" }
local LAYER_SCALARS = { "multiplayer_content", "standard", "on_apply_bans" }

-- Options a layer puts in front of the player (Showman Effect in Wee World,
-- Extra Info in Jimbo's Christmas, ...). Declared as descriptors — key, loc
-- label, default — and merged by key so a ruleset can override a layer's entry
-- instead of adding a second checkbox for the same setting.
local function merge_options(src, dst)
    local list = dst.options
    if not list then list = {}; dst.options = list end
    for _, opt in ipairs(src.options or {}) do
        local merged = false
        for i, existing in ipairs(list) do
            if existing.key == opt.key then list[i] = opt; merged = true; break end
        end
        if not merged then list[#list + 1] = opt end
    end
end

local function merge_layer(src, dst)
    for _, f in ipairs(LAYER_ARRAYS) do
        local list = dst[f]
        if not list then list = {}; dst[f] = list end
        for _, k in ipairs(src[f] or {}) do list[#list + 1] = k end
    end
    for _, f in ipairs(LAYER_SCALARS) do
        if src[f] ~= nil then dst[f] = src[f] end
    end
    merge_options(src, dst)
end

-- Definition -> [layer, layer, ..., definition, modifier, modifier]
function WAR.layer_chain(def)
    local chain = {}
    for _, name in ipairs(def and def.layers or {}) do chain[#chain + 1] = name end
    if def then chain[#chain + 1] = def end
    for _, name in ipairs(WAR.MODIFIERS) do
        local mod = WAR.LAYERS[name]
        if mod then chain[#chain + 1] = mod end
    end
    return chain
end

function WAR.resolve(def)
    if not def then return nil end
    local out = { key = def.key, name = def.name, description = def.description }
    for _, src in ipairs(WAR.layer_chain(def)) do
        if type(src) == "string" then
            local name = src
            src = WAR.LAYERS[name]
            if not src then WAR.log("[WAR] unknown layer: " .. tostring(name)) end
        end
        if src then merge_layer(src, out) end
    end
    return out
end

function WAR.resolve_gamemode(key) return WAR.resolve(WAR.GAMEMODES and WAR.GAMEMODES[key or ""]) end
function WAR.resolve_ruleset(key) return WAR.resolve(WAR.RULESETS[key or ""]) end

-- Normalize a ruleset config value (string key, array of keys, or nil) to a
-- deduplicated array of valid, non-vanilla keys.  "vanilla" is silently
-- dropped because it is the implicit baseline, not an additive ruleset.
function WAR.ruleset_keys(rs)
    if not rs then return {} end
    local list = type(rs) == "table" and rs or { rs }
    local seen, out = {}, {}
    for _, k in ipairs(list) do
        if type(k) == "string" and k ~= "vanilla" and not seen[k] and WAR.RULESETS[k] then
            seen[k] = true
            out[#out + 1] = k
        end
    end
    return out
end

-- Resolve and blend any number of rulesets into one merged table, in the order
-- they appear.  Accepts whatever WAR.LOBBY.config.ruleset can hold: a single
-- key string, an array of keys, or nil.  Returns nil when no valid keys remain
-- after filtering.  A single valid key is equivalent to resolve_ruleset.
function WAR.blend_rulesets(rs)
    local keys = WAR.ruleset_keys(rs)
    if #keys == 0 then return nil end
    if #keys == 1 then return WAR.resolve_ruleset(keys[1]) end
    local out = {}
    for _, k in ipairs(keys) do
        local resolved = WAR.resolve_ruleset(k)
        if resolved then merge_layer(resolved, out) end
    end
    return out
end

-- True when key is among the active rulesets in rs (string or array).
-- Use this instead of `rs == "key"` so blended rulesets work correctly.
function WAR.has_ruleset(rs, key)
    for _, k in ipairs(WAR.ruleset_keys(rs)) do
        if k == key then return true end
    end
    return false
end


-- Call fn(def) for every valid ruleset in rs (string key or array of keys).
-- blended ruleset without hardcoding which keys are present.
function WAR.each_ruleset(rs, fn)
    for _, k in ipairs(WAR.ruleset_keys(rs)) do
        local def = WAR.RULESETS[k]
        if def then fn(def) end
    end
end

function WAR.has_modifier(name)
    for _, n in ipairs(WAR.MODIFIERS) do if n == name then return true end end
    return false
end

function WAR.add_modifier(name)
    if not (name and WAR.LAYERS[name]) then return false end
    if WAR.has_modifier(name) then return false end
    WAR.MODIFIERS[#WAR.MODIFIERS + 1] = name
    return true
end

function WAR.remove_modifier(name)
    for i = #WAR.MODIFIERS, 1, -1 do
        if WAR.MODIFIERS[i] == name then table.remove(WAR.MODIFIERS, i); return true end
    end
    return false
end

WAR.RULESETS["standard"] = {
    key         = "standard",
    name        = "war_rs_standard_name",
    description = { "war_rs_standard_desc_1", "war_rs_standard_desc_2" },
    layers      = {},
    -- Nothing is banned: a rival round is a real vanilla boss with the rival
    -- layered on top, so Chicot / Luchador / boss rerolls act on the boss half
    -- and stay legal. Add fields here (or to a layer) to ban things again.
}

-- Jokers / vouchers / tags that interact with the boss blind.
-- Applied as a modifier when pvp_boss_effects is turned off so the ban
-- list flows through the normal layer system (banned_keys_for + bans_panel).
WAR.Layer("no_boss_effects", {
    banned_jokers   = { "j_chicot", "j_luchador" },
    banned_vouchers = { "v_directors_cut", "v_retcon" },
    banned_tags     = { "tag_boss" },
})

-- Keep WAR.MODIFIERS in sync with the pvp_boss_effects lobby option.
-- Call this before any read of WAR.banned_keys_for or WAR.UI.bans_panel.
function WAR.sync_option_modifiers(cfg)
    cfg = cfg or (WAR.LOBBY and WAR.LOBBY.config) or {}
    if cfg.pvp_boss_effects == false then
        WAR.add_modifier("no_boss_effects")
    else
        WAR.remove_modifier("no_boss_effects")
    end
end

-- Talisman (and anything else on break_inf) stores the hand numbers as BigNum
-- cdata, which the wire turns into {__talisman=true, sign, array, val} tables.
-- The end-board hand list does math on them, so flatten both shapes to plain
-- numbers before the board is stored or sent.
function WAR.plain_number(v)
    if type(v) == "number" then return v end
    if type(v) == "cdata" or type(v) == "userdata" then
        return tonumber(v) or tonumber(tostring(v))
    end
    if type(v) == "table" and v.__talisman then
        return tonumber(v.val) or tonumber(v.array and v.array[1])
    end
end

function WAR.normalize_hands(hands)
    local out = {}
    if type(hands) ~= "table" then return out end
    for name, h in pairs(hands) do
        if type(h) == "table" and h.level ~= nil then
            local row = {}
            for k, v in pairs(h) do
                local n = WAR.plain_number(v)
                row[k] = n ~= nil and n or v
            end
            out[name] = row
        end
    end
    return out
end

-- Always-banned keys registered by external mods; additive across calls.
WAR._registered_bans = {}
function WAR.register_bans(keys)
    for _, k in ipairs(keys) do
        WAR._registered_bans[k] = true
    end
end

-- Every banned key from a gamemode + ruleset pair, as key -> true.
function WAR.banned_keys_for(gm_key, rs_key)
    local out = {}
    for _, src in ipairs({ WAR.resolve_gamemode(gm_key), WAR.blend_rulesets(rs_key) }) do
        for _, cat in ipairs(WAR.BAN_CATEGORIES) do
            for _, k in ipairs(src and src[cat.field] or {}) do
                out[k] = true
            end
        end
    end
    for k in pairs(WAR._registered_bans) do out[k] = true end
    return out
end

-- Every option declared anywhere, keyed by setting key. First declaration wins
-- (all declarations of a key carry the same default), so a lookup never depends
-- on table order. Built on each call — declarations are registered file by file
-- as the mod loads, and none of the callers sit on a per-frame path.
function WAR.option_index()
    local idx = {}
    local function add(def)
        if def and def.key and not idx[def.key] then idx[def.key] = def end
    end
    for _, layer     in pairs(WAR.LAYERS)    do for _, d in ipairs(layer.options    or {}) do add(d) end end
    for _, gamemode  in pairs(WAR.GAMEMODES) do for _, d in ipairs(gamemode.options or {}) do add(d) end end
    for _, ruleset   in pairs(WAR.RULESETS)  do for _, d in ipairs(ruleset.options  or {}) do add(d) end end
    return idx
end

function WAR.option_default(key)
    local def = WAR.option_index()[key]
    return def and def.default
end

-- Options the gamemode + ruleset pair puts in front of the player, gamemode
-- first. Empty for a pair that declares none, which is when the settings tab
-- for them is not shown at all.
function WAR.layer_options(gm_key, rs_key)
    local out, seen = {}, {}
    for _, src in ipairs({ WAR.resolve_gamemode(gm_key or ""), WAR.blend_rulesets(rs_key) }) do
        for _, opt in ipairs(src and src.options or {}) do
            if opt.key and not seen[opt.key] then
                seen[opt.key] = true
                out[#out + 1] = opt
            end
        end
    end
    return out
end

-- Set a config table's declared options to their defaults. Without `force`,
-- only unset keys are filled (opening a tab of the popup); a lobby reset passes
-- force so a value the last lobby changed goes back to the declared default.
function WAR.option_defaults(cfg, force)
    if not cfg then return cfg end
    for key, def in pairs(WAR.option_index()) do
        if force or cfg[key] == nil then cfg[key] = def.default end
    end
    return cfg
end

-- Declared options as the lobby has them, for the relay payload. Always the
-- lobby config: this is the host's shared setting, never a practice run's own.
function WAR.option_values()
    local out = {}
    local cfg = (WAR.LOBBY and WAR.LOBBY.config) or {}
    for key, def in pairs(WAR.option_index()) do
        local v = cfg[key]
        out[key] = (v ~= nil) and v or def.default
    end
    return out
end

-- The value of a declared option for the run on screen: what practice picked,
-- otherwise the lobby's (synced) value, otherwise the declared default.
function WAR.option_value(key)
    local pr  = WAR.practice_run()
    local cfg = pr and pr.options or (WAR.LOBBY and WAR.LOBBY.config)
    local v   = cfg and cfg[key]
    if v ~= nil then return v end
    return WAR.option_default(key)
end

-- ── Practice Mode ─────────────────────────────────────────────────────────
-- A solo run played under a gamemode + ruleset pair, picked on the same screens
-- a lobby host goes through. Nothing here touches the relay: the pair is
-- stashed on G.GAME when the run starts, so a restart or a Continue still knows
-- which ruleset the run is under.
WAR.PRACTICE = {
    pending = nil,   -- { gamemode, ruleset } picked; the run selector is open
    picking = false, -- the ruleset screen is open for practice
    options = {},    -- values for the options the picked pair declares
}

-- The pair the run on screen is being played under, or nil outside a practice
-- run (a match reads its own pair from the lobby config).
function WAR.practice_run()
    if WAR.GAME and WAR.GAME.active then return nil end
    return G and G.GAME and G.GAME.war_practice or nil
end

-- Gamemode/ruleset keys for whoever is driving the run right now: a practice
-- run's stashed pair, otherwise the lobby's. Both nil when no run is on screen.
function WAR.active_pair()
    local pr = WAR.practice_run()
    if pr then return pr.gamemode, pr.ruleset end
    local cfg = (WAR.LOBBY and WAR.LOBBY.config) or {}
    return cfg.gamemode, cfg.ruleset
end

-- banned_keys only culls the pools, so a tag named outright still works once
-- it is in G.GAME.tags — Diet Cola and Anaglyph Deck both hard-code Double Tag,
-- and any modded card can do the same. Every spawn goes through add_tag, which
-- lovely patches to pass the tag through here first.
function WAR.filter_tag(tag)
    local banned = G and G.GAME and G.GAME.banned_keys
    if not (banned and tag and tag.key and banned[tag.key]) then return tag end
    local free = get_next_tag_key()
    -- when the run allows no tag at all, keep the original rather than eat it
    if free and not banned[free] then return Tag(free) end
    return tag
end

-- G.CHALLENGES is a plain array, but vanilla hands out both numeric indices
-- (challenge list buttons) and id strings (run config) for the same entry.
function WAR.challenge_by_id(ref)
    if not (ref and G and G.CHALLENGES) then return nil end
    if type(ref) == "number" then return G.CHALLENGES[ref] end
    for _, c in ipairs(G.CHALLENGES) do
        if c.id == ref then return c end
    end
    if get_challenge_int_from_id then
        local i = get_challenge_int_from_id(ref)
        if i and i > 0 then return G.CHALLENGES[i] end
    end
end

WAR.LOBBY = {
    code        = nil,
    is_host     = false,
    config      = {
        lives                  = 4,
        pvp_start_ante         = 3,
        death_on_round_loss    = true,
        hide_score_until_played = false,
        comeback_gold          = true,
        timer_seconds          = 90,
        pvp_boss_effects       = true,  -- false = boss blind effects suppressed during PvP
        same_deck              = true,
        same_seed              = true,
        fixed_queues           = true,
        back                   = "Red Deck",
        stake                  = 1,
        -- sleeve = nil by default (no sleeve)
    },
    -- display refs for lobby bar DynaText
    host_name   = nil,
    guest_name  = nil,
    ready       = false,
}

WAR.GAME = {
    active          = false,
    won_with        = {},       -- legendaries in the joker slots when the win landed
    my_lives        = 0,
    my_score        = 0,
    -- enemy state (updated live from enemyInfo)
    enemy_score         = 0,
    enemy_score_display = 0,   -- animated display value; eases toward enemy_score
    _score_ease         = nil, -- {from, to, start, dur} set by on_enemy_info; nil = no ease running
    enemy_masked        = false, -- relay withheld the rival's score (noScore)
    enemy_hands     = 0,
    enemy_hands_masked = false, -- hand count hidden until the first enemyInfo
    enemy_stats          = nil,      -- { jokers, consumables, deck } from enemyStats
    enemy_deck_snapshot  = nil,      -- [{ rank, suit, enhancement, seal, edition }, ...] from deckSnapshot
    enemy_hand_levels    = nil,      -- { [hand_name] = level, ... } from handSnapshot
    enemy_skips     = 0,
    enemy_lives     = 0,
    enemy_location  = "",
    -- blind state
    is_pvp_blind     = false,   -- set by startBlind, cleared when the round resolves
    end_pvp_pending  = false,   -- set when endPvP arrives; cleared when state advances
    pvp_lost         = false,   -- set by on_end_pvp; used for comeback gold
    non_pvp_failed   = false,   -- set when failRound is sent; used for comeback gold
    _blind_chips_target = nil,  -- original chip requirement saved before Mr. Bones can modify it
    _pending_blind_e = nil,    -- stored e from intercepted select_blind
    _blind_starting  = false,  -- flag: re-entering select_blind from startBlind
    round_ended      = false,  -- duplicate end_round guard, cleared by new_round
}

-- ease_lives({ my = N, enemy = N }) — set either/both sides' lives and sync.
-- Plays the right sounds when lives drop. Pass no_sync=true from relay message
-- handlers to avoid the setLives → playerInfo → ease_lives → setLives loop.
function WAR.GAME.ease_lives(opts, no_sync)
    opts = opts or {}
    if opts.my ~= nil then
        local before = WAR.GAME.my_lives
        WAR.GAME.my_lives = tonumber(opts.my) or WAR.GAME.my_lives
        if before ~= WAR.GAME.my_lives then
            WAR.log(string.format("[WAR HUD] my lives %s -> %s", tostring(before), tostring(WAR.GAME.my_lives)))
        end
        -- A drop means a life actually went out. The value the relay opens a
        -- match with is the lobby's own number, so a first message can only read
        -- as a loss if the server already took one.
        if before and WAR.GAME.my_lives < before then
            WAR.GAME._last_round_damage = before - WAR.GAME.my_lives
            if WAR.UI and WAR.UI.tell then
                WAR.UI.tell(localize('war_life_lost'), nil, true)
            end
            -- Glass break: the cue vanilla uses when a glass card shatters, and
            -- the only sound for the event (tell is silenced above).
            play_sound("glass" .. math.random(1, 6), math.random() * 0.2 + 0.9, 0.5)
        end
    end
    if opts.enemy ~= nil then
        local before = WAR.GAME.enemy_lives
        WAR.GAME.enemy_lives = tonumber(opts.enemy) or WAR.GAME.enemy_lives
        if before ~= WAR.GAME.enemy_lives then
            WAR.log(string.format("[WAR HUD] enemy lives %s -> %s", tostring(before), tostring(WAR.GAME.enemy_lives)))
        end
        if before and WAR.GAME.enemy_lives < before then
            if WAR.UI and WAR.UI.tell then
                WAR.UI.tell(localize('war_rival_life_lost'), G.C.BLUE, true)
            end
            play_sound("war_opp_lost", 1, 0.9)
        end
    end
    if WAR.UI and WAR.UI.refresh_hud then
        WAR.UI.refresh_hud()
    end
    if not no_sync and WAR.GAME.active and WAR.NET and WAR.NET.connected() then
        local msg = { action = "setLives" }
        if opts.my    ~= nil then msg.my_lives    = WAR.GAME.my_lives    end
        if opts.enemy ~= nil then msg.enemy_lives = WAR.GAME.enemy_lives end
        WAR.NET.send(msg)
    end
end

-- Cumulative achievements the client counts during a run. game_hooks bumps
-- WAR.GAME.count(key) at the point the thing happens; the relay owns the
-- target, so a new "score N of X" achievement is one entry here plus a call
-- at the count site.
WAR.ACH_COUNTERS = {
    "oneshot", "bloodstone", "pizza", "osage", "stone",
    "wild", "mult", "gold", "steel", "lucky",
    "blue_seal", "gold_seal", "ultrakill_v1", "purple_seal", "red_seal",
}

-- Version string for the main-menu status line. `WAR.version` is SMODS' own
-- field on the mod table — the mod list prints it — so this must not be called
-- `version` or the page shows a function address instead.
function WAR.mod_version()
    if WAR._mod_version then return WAR._mod_version end
    local function str(v)
        if type(v) == "string" or type(v) == "number" then return tostring(v) end
    end
    local v = str(WAR.version)
    local meta = SMODS and SMODS.current_mod and SMODS.current_mod.metadata
    if not v and type(meta) == "table" then v = str(meta.version) end
    if not v and SMODS and SMODS.Mods and SMODS.Mods.War then
        v = str(SMODS.Mods.War.version)
    end
    if not v then
        local ok, raw = pcall(function() return SMODS.NFS.read(WAR.ROOT .. "War.json") end)
        if ok and raw then
            local ok2, lib = pcall(require, "json")
            if ok2 and lib then
                local ok3, data = pcall(lib.decode, raw)
                if ok3 and type(data) == "table" then v = str(data.version) end
            end
        end
    end
    WAR._mod_version = v or "?"
    return WAR._mod_version
end

-- Lifetime progress towards each counted achievement, as the relay reports it
-- on login and after every increment. Empty while logged out, in which case the
-- tooltips simply omit the progress bracket.
WAR.ACH_PROGRESS = {}

-- Set once the first snapshot lands: the login baseline is not an increment, so
-- only later snapshots get compared and logged.
WAR.ACH_PROGRESS_READY = false

WAR.GAME.ach = {}

function WAR.GAME.count(key, n)
    WAR.GAME.ach[key] = (WAR.GAME.ach[key] or 0) + (n or 1)
end

function WAR.GAME.reset_achievements()
    WAR.GAME.ach = {}
end

-- A rival round is a boss blind from pvp_start_ante onward. The boss is not
-- touched: it stays whatever vanilla rolled for the seed, so its art, debuffs
-- and every name-keyed effect behave as in a non-War run. The rival part is
-- layered on top (target = opponent's score, readyBlind barrier, second icon).
function WAR.is_rival_blind(center)
    if not (WAR.GAME and WAR.GAME.active) then return false end
    local cfg  = (WAR.LOBBY and WAR.LOBBY.config) or {}
    local ante = (G.GAME and G.GAME.round_resets and G.GAME.round_resets.ante) or 1
    if ante < (cfg.pvp_start_ante or 3) then return false end
    center = center
        or (G.GAME and G.GAME.blind and G.GAME.blind.config and G.GAME.blind.config.blind)
    return (center and center.boss) and true or false
end

-- True while the round on screen is being played as a rival blind.
function WAR.GAME.pvp_round()
    if not WAR.GAME.active then return false end
    return WAR.GAME.is_pvp_blind or WAR.is_rival_blind()
end

-- Rival score is hidden when the relay marks it hidden (turn order mode: the
-- relay sends noScore=true until you've played as many hands as the opponent).
-- Exception: once both sides are at 0 hands the blind is over, so the score
-- is always revealed regardless of any pending noScore flag.
function WAR.GAME.score_masked()
    if WAR.GAME.enemy_masked ~= true then return false end
    if WAR.GAME.pvp_round and WAR.GAME.pvp_round() then
        local cr = G.GAME and G.GAME.current_round
        if cr and cr.hands_left == 0
            and not WAR.GAME.enemy_hands_masked
            and (WAR.GAME.enemy_hands or 0) == 0 then
            return false
        end
    end
    return true
end

-- Versions exchanged at join so a build mismatch shows up before the run starts.
function WAR.mod_versions()
    local mod = SMODS and SMODS.Mods and SMODS.Mods["War"]
    return tostring(mod and mod.version or "unknown"),
           tostring((SMODS and SMODS.version) or "unknown")
end

-- nil when the opponent's build matches, otherwise "theirs / ours" for the bar.
function WAR.version_mismatch()
    local mine, smods = WAR.mod_versions()
    local theirs = WAR.LOBBY.peer_version
    if not theirs then return nil end
    if tostring(theirs) ~= mine then return tostring(theirs) .. " / " .. mine end
    local peer_smods = WAR.LOBBY.peer_smods
    if peer_smods and tostring(peer_smods) ~= smods then
        return tostring(peer_smods) .. " / " .. smods
    end
    return nil
end

-- Per-client preference (config/War.jkr), read at the moment we ready up: on
-- means the opponent's clock runs while they decide, off means it opens paused.
-- Missing key counts as on so existing installs keep the old behaviour.
function WAR.GAME.timer_auto_start()
    return not (WAR.config and WAR.config.timer_auto_start == false)
end

-- Wall clock for the blind countdown. G.TIMERS.REAL is reset when a run
-- starts, so a clock armed just before the new run would compute a negative
-- elapsed time and display secs + the old uptime — a four-digit countdown
-- where the round number should be. love.timer is monotonic for the process.
function WAR.GAME.now()
    if love and love.timer and love.timer.getTime then return love.timer.getTime() end
    return (G.TIMERS and G.TIMERS.REAL) or 0
end

-- Seconds left on the blind clock, clamped to what the relay actually sent so
-- a clock-source jump can never display more than the real clock.
function WAR.GAME.timer_remaining()
    local t = WAR.GAME._pvp_timer
    if not t then return 0 end
    local now = WAR.GAME.now()
    if now < t.start then t.start = now end      -- rebased if the source reset
    local left = math.ceil(t.secs - (now - t.start))
    if left > t.secs then left = t.secs end
    if left < 0 then left = 0 end
    return left
end

-- ── Frozen time ───────────────────────────────────────────────────────────
-- War holds the run in two places: the ready barrier (you have readied, the
-- opponent has not) and the "waiting for opponent" overlay after a PvP blind.
-- The overlay sets G.SETTINGS.paused, but G.TIMERS.REAL keeps advancing through
-- both, so any modded mechanic that measures elapsed time with it — a joker
-- that loses chips over time, a cooldown, a charge that builds — keeps ticking
-- while the player is doing nothing but waiting. That punishes whoever readied
-- first.
--
-- Mods should accumulate with WAR.GAME.mod_dt(dt) instead of raw dt, or compare
-- against WAR.GAME.run_time() instead of G.TIMERS.REAL (both freeze here).
-- War's own gamemode/ruleset update hooks already receive mod_dt.
function WAR.GAME.wait_frozen()
    if not WAR.GAME.active then return false end
    -- Readied up, waiting on the opponent's barrier click.
    if WAR.GAME._pending_blind_e ~= nil then return true end
    -- Sitting on a rival blind's select screen: the round has not started yet,
    -- so the run is not running. G.GAME.blind does not exist until the blind
    -- is entered, so the boss on offer has to be looked up by choice.
    if G.STATE and G.STATES and G.STATE == G.STATES.BLIND_SELECT then
        local rr  = G.GAME and G.GAME.round_resets
        local key = rr and rr.blind_choices and rr.blind_choices.Boss
        return WAR.is_rival_blind(key and G.P_BLINDS and G.P_BLINDS[key])
    end
    return false
end

-- dt as a modded mechanic should see it: 0 while the run is held.
function WAR.GAME.mod_dt(dt)
    if WAR.GAME.wait_frozen() then return 0 end
    if G.SETTINGS and G.SETTINGS.paused then return 0 end
    return dt or 0
end

-- Run time that ignores waits and pauses. Same units as G.TIMERS.REAL, but it
-- stops while the run is held, so elapsed-time comparisons stay fair.
function WAR.GAME.run_time()
    return WAR.GAME._run_time or 0
end

-- Blind clock is the relay's: it tells both clients how long is left, so the two
-- countdowns can't disagree.
function WAR.GAME.start_pvp_timer(secs, is_mine, paused)
    if not (secs and secs > 0) then WAR.GAME.stop_pvp_timer(); return end
    local prev = WAR.GAME._pvp_timer
    local orig = prev and prev._orig_round
    WAR.GAME._pvp_timer = {
        start             = WAR.GAME.now(),
        secs              = secs,
        is_mine           = is_mine or false,
        paused            = paused  or false,
        _paused_remaining = paused and secs or nil,
        _orig_round       = orig,
    }
    -- Cue only a fresh start: the relay re-sends the clock as each side readies,
    -- and a resume from pause is not a new blind. An auto-pause on the way (see
    -- G.FUNCS.select_blind) is suppressed too — that clock never runs, so
    -- announcing it would be a lie.
    if not paused and not prev and not WAR.GAME._timer_autopause then
        play_sound("other1", 1, 1)
    end
    if paused then WAR.GAME._timer_autopause = nil end
    if WAR.UI and WAR.UI.setup_timer_hud then WAR.UI.setup_timer_hud() end
end

function WAR.GAME.stop_pvp_timer()
    local t = WAR.GAME._pvp_timer
    WAR.GAME._timer_autopause = nil
    if t and t._orig_round and G.GAME then G.GAME.round = t._orig_round end
    WAR.GAME._pvp_timer = nil
    if WAR.UI and WAR.UI.reset_timer_hud then WAR.UI.reset_timer_hud() end
end

-- Legendary jokers: winning a match with one in the joker slots unlocks its icon.
WAR.GAME.LEGENDARY_JOKERS = {
    canio     = "j_canio",
    chicot    = "j_chicot",
    perkeo    = "j_perkeo",
    tribuolet = "j_triboulet",
    yorick    = "j_yorick",
}

-- Taken in the winGame handler, while G.jokers still holds the run's cards.
-- By the time check_for_unlock fires, exit_war_profile has reloaded the profile
-- and the slots are gone, so the claim predicates read this snapshot instead.
function WAR.GAME.snapshot_legendaries()
    local held = {}
    for _, card in ipairs((G.jokers and G.jokers.cards) or {}) do
        local center = card.config and card.config.center
        for icon, joker in pairs(WAR.GAME.LEGENDARY_JOKERS) do
            if center and center.key == joker then held[icon] = true end
        end
    end
    WAR.GAME.won_with = held
end

function WAR.GAME.won_with_legendary(icon)
    return (WAR.GAME.won_with and WAR.GAME.won_with[icon]) or false
end

WAR.NET = {
    server_sock = nil,
    recv_buf    = "",
}

WAR.GAMEMODES = {}

-- The relay sends stable machine codes (not prose). Map them here so the
-- client can show a translated message; unknown codes pass through unchanged.

WAR.ERROR_KEYS = {
    missing_fields  = "war_err_missing_fields",
    bad_username    = "war_err_bad_username",
    username_taken  = "war_err_username_taken",
    bad_credentials = "war_err_bad_credentials",
    invalid_token   = "war_err_invalid_token",
    no_user         = "war_err_no_user",
    no_lobby            = "war_err_no_lobby",
    full                = "war_err_lobby_full",
    mod_data_too_large  = "war_err_mod_data_too_large",
}

function WAR.error_text(code)
    if code == nil then return localize('war_server_error') end
    local key = WAR.ERROR_KEYS[tostring(code)]
    return key and localize(key) or tostring(code)
end

-- Other mods register a handler and call send() to exchange arbitrary data
-- with the opponent's copy of that mod over the relay.
--
-- Usage (in any mod that loads after War):
--   WAR.MODCOMPAT.register("MyModId", function(data) ... end)
--   WAR.MODCOMPAT.send("MyModId", { key = value, ... })
--
WAR.MODCOMPAT = {
    _handlers = {},
    _state    = {},   -- last received data per mod_id, readable via WAR.MODCOMPAT.get()
}

-- Static sprites shown in the lobby centre: the WR ambigram logo and the
-- ace card that slots into the A position to complete the WAR ambigram.
SMODS.Atlas({ key="lobby_title", path="lobby_title.png", px=379, py=253 })
SMODS.Atlas({ key="lobby_card",  path="lobby_card.png",  px=71,  py=95  })
SMODS.Atlas({ key="war_titlecard",  path="mod_title_mini.png",  px=115,  py=85  })
-- Icon picker sheets (21-frame animated, one row per icon)
SMODS.Atlas({ key="war_socials", path="mod_socials.png", px=25, py=28 })
-- force_pixel keeps these sheets out of SMODS's texture_scaling rescale: at
-- texture_scaling 2 it otherwise builds a 2x canvas through a smooth shader,
-- which is what turned every icon soft. Nearest sampling keeps the 34px art
-- as hard pixels at whatever the UI draws them at.
SMODS.Atlas({ key="war_icons_free",        path="icons_free.png",        px=34, py=34, atlas_table="ANIMATION_ATLAS", frames=21, force_pixel=false })
SMODS.Atlas({ key="war_icons_achievement", path="icons_achievement.png", px=34, py=34, atlas_table="ANIMATION_ATLAS", frames=21, force_pixel=false })
SMODS.Atlas({ key="war_icons_special",     path="icons_special.png",     px=34, py=34, atlas_table="ANIMATION_ATLAS", frames=21, force_pixel=false })
SMODS.Atlas({ key="war_icons_locked",      path="locked_icon.png",       px=34, py=34, atlas_table="ANIMATION_ATLAS", frames=21, force_pixel=false })

-- Full IEEE 754 double precision for wire transmission: any score Balatro can
-- produce (up to ~1.8e308) survives the JSON round-trip without loss of
-- relative precision (~17 significant digits). The relay stores Python floats
-- which have the same range and precision.
SMODS.Atlas({ key="war_rs_giftcards",  path="giftcards.png",  px=71,  py=95  }) -- mrrow

WAR.SCORE = {}

function WAR.SCORE.encode(n)
    if type(n) == "table" then
        -- Amulet BigNum (Lua-table form, e.g. enable_compat=true) or other mod BigNum.
        if type(n.number) == "number" then
            n = n.number
        elseif type(n.to_number) == "function" then
            n = n:to_number()
        else
            n = tonumber((tostring(n):gsub(",", ""):gsub("%s", ""))) or 0
        end
    elseif type(n) ~= "number" then
        -- FFI cdata BigNum (Amulet OmegaNum with enable_compat=false, type()=="cdata").
        local ok, v = pcall(function() return n.number end)
        if ok and type(v) == "number" then
            n = v
        else
            n = tonumber((tostring(n):gsub(",", ""):gsub("%s", ""))) or 0
        end
    end
    n = tonumber(n) or 0
    -- Guard NaN and infinity: relay uses Python float comparisons and can't handle them.
    if n ~= n then n = 0 end           -- NaN → 0
    if n >  1e300 then n =  1e300 end  -- +Inf/overflow → large finite sentinel
    if n < -1e300 then n = -1e300 end  -- -Inf → large negative sentinel
    return string.format("%.17g", n)
end

function WAR.SCORE.decode(s)
    return tonumber(s) or 0
end

-- Compute the log10 of a score value (plain number or BigNum) as a Lua number.
-- Never returns NaN or ±inf: non-positive values map to -1e300 (always loses),
-- and unrepresentably huge values map to 1e300 (always wins).
-- This is sent alongside the raw score so the relay can compare scores that
-- overflow float64 (Amulet OmegaNum scores like 10^800) correctly.
function WAR.SCORE.log10_of(raw)
    if raw == nil then return -1e300 end
    local n = tonumber(raw)
    if n then
        if n <= 0 or n ~= n then return -1e300 end
        if n >= math.huge then return 1e300 end
        return math.log10(n)
    end
    -- BigNum (table or FFI cdata): try .number first (works when score < 1e308).
    local ok, num = pcall(function() return raw.number end)
    if ok and type(num) == "number" and num == num then
        if num > 0 and num < math.huge then return math.log10(num) end
        if num <= 0 then return -1e300 end
        -- .number overflowed (score > 1e308): use OmegaNum's log10() method,
        -- which returns a BigNum whose .number IS the exponent (e.g. 800 for 10^800).
        ok, num = pcall(function()
            local lg = raw:log10()
            local ok2, v = pcall(function() return lg.number end)
            if ok2 and type(v) == "number" and v == v and v < math.huge then return v end
            local ok3, v2 = pcall(function() return lg:to_number() end)
            if ok3 and type(v2) == "number" and v2 == v2 and v2 < math.huge then return v2 end
            return nil
        end)
        if ok and type(num) == "number" and num == num then
            return math.min(num, 1e300)
        end
        return 1e300  -- tower-tier number; wins every comparison
    end
    -- Tostring fallback (may lose precision for large notation strings).
    local parsed = tonumber((tostring(raw):gsub(",", ""):gsub("%s", "")))
    if parsed and parsed > 0 then return math.log10(parsed) end
    return -1e300
end

-- Display a score using Balatro's own formatter where available.
function WAR.SCORE.format(n)
    n = type(n) == "number" and n or (tonumber(n) or 0)
    if number_format then return number_format(n) end
    if n >= 1e9 then return string.format("%.3e", n) end
    return tostring(math.floor(n))
end

-- External mod API: register a custom card modifier for deck sync.
-- save(card) → JSON-safe table or nil to skip this card.
-- load(card, data) → applies the stored data back to a reconstructed card.
-- Last registration for a given key wins; call in any mod that loads after War.
WAR.CARD_MODIFIERS = {}

function WAR.register_modifier(key, save, load)
    if type(key) ~= "string" or type(save) ~= "function" or type(load) ~= "function" then
        WAR.log("[WAR] register_modifier: bad args for key " .. tostring(key))
        return false
    end
    WAR.CARD_MODIFIERS[key] = { save = save, load = load }
    WAR.log("[WAR] register_modifier: registered " .. key)
    return true
end

WAR.log("[WAR] globals loaded")
