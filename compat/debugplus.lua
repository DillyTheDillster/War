-- compat/debugplus.lua
-- DebugPlus console commands. Nothing here runs during a normal match; this is
-- just a way to poke around
--
--   war wrap    - gift-wrap the card under the mouse
--   war unwrap  - put it back
--
-- The force flag behind it (rulesets/xmas.lua) makes the card wrap outside a
-- shop/pack and outside the Christmas ruleset, so a card in hand or in the
-- collection can be checked.

local ok, dpAPI = pcall(require, "debugplus-api")
if not ok or type(dpAPI) ~= "table" or type(dpAPI.isVersionCompatible) ~= "function"
   or not dpAPI.isVersionCompatible(1) then
    return
end

local dp = dpAPI.registerID("War")
if type(dp) ~= "table" or type(dp.addCommand) ~= "function" then return end

local function hovered_card(d)
    local target = d and d.hovered
        or (G.CONTROLLER and G.CONTROLLER.hovering and G.CONTROLLER.hovering.target)
    if type(target) ~= "table" then return nil end
    -- A card is the only hoverable with a centre and an ability table; buttons
    -- and other UI elements have neither.
    if not (target.config and target.config.center and target.ability) then return nil end
    return target
end

local function card_key(card)
    return (card.config and card.config.center and card.config.center.key) or "?"
end

-- Accepts "1"/"yes"/"on"/"true" → true, "0"/"no"/"off"/"false" → false, else nil.
local function parse_bool(s)
    if not s then return nil end
    s = tostring(s):lower()
    if s == "1" or s == "yes" or s == "on" or s == "true"  then return true  end
    if s == "0" or s == "no"  or s == "off" or s == "false" then return false end
    return nil
end

local function war_command(args, rawArgs, d)
    local sub  = tostring((args and args[1]) or ""):lower()
    local xmas = WAR.RULESETS and WAR.RULESETS['xmas']

    -- war lobby [gamemode] [ruleset1[,ruleset2,...]]
    -- Creates a lobby with the given gamemode and one or more rulesets.
    -- Defaults: gamemode=vanilla, ruleset=standard.
    -- Example: war lobby vanilla xmas,packaged
    if sub == "lobby" then
        local gm_key = tostring(args[2] or "vanilla"):lower()
        local rs_raw = tostring(args[3] or "standard"):lower()

        if not (WAR.GAMEMODES and WAR.GAMEMODES[gm_key]) then
            local valid = {}
            for k in pairs(WAR.GAMEMODES or {}) do valid[#valid+1] = k end
            table.sort(valid)
            return ("unknown gamemode '%s'  (valid: %s)"):format(gm_key, table.concat(valid, ", ")), "ERROR"
        end

        -- rs_raw is comma-separated; split and validate each key.
        local rs_keys = {}
        for part in rs_raw:gmatch("[^,]+") do
            local k = part:match("^%s*(.-)%s*$")
            if k ~= "" and k ~= "vanilla" then
                if not (WAR.RULESETS and WAR.RULESETS[k]) then
                    local valid = {}
                    for rk in pairs(WAR.RULESETS or {}) do valid[#valid+1] = rk end
                    table.sort(valid)
                    return ("unknown ruleset '%s'  (valid: %s)"):format(k, table.concat(valid, ", ")), "ERROR"
                end
                rs_keys[#rs_keys+1] = k
            end
        end
        if #rs_keys == 0 then rs_keys = { "standard" } end

        WAR.LOBBY.config.gamemode = gm_key
        WAR.LOBBY.config.ruleset  = #rs_keys == 1 and rs_keys[1] or rs_keys

        local ok, err = WAR.LOBBY.create()
        if not ok then
            return ("lobby create failed: %s"):format(tostring(err)), "ERROR"
        end

        local rs_display = type(WAR.LOBBY.config.ruleset) == "table"
            and table.concat(WAR.LOBBY.config.ruleset, "+")
            or  tostring(WAR.LOBBY.config.ruleset)
        return ("creating lobby: gamemode=%s  ruleset=%s"):format(gm_key, rs_display)
    end

    if sub == "packs" then
        local cache = G.GAME and G.GAME._packaged_cache
        if not cache then
            return "packaged cache not built yet — enter the first shop", "ERROR"
        end
        local sets = {}
        for set, _ in pairs(cache) do table.insert(sets, set) end
        table.sort(sets)
        if #sets == 0 then
            return "packaged cache is empty (no matching pack types found)", "ERROR"
        end
        local lines = { ("Packaged cache (%d sets):"):format(#sets) }
        for _, set in ipairs(sets) do
            local packs = cache[set]
            table.insert(lines, ("  %s (%d):  %s"):format(set, #packs, table.concat(packs, ", ")))
        end
        return table.concat(lines, "\n")
    end

    if not xmas or type(xmas.wrap_card) ~= "function" then
        return "xmas ruleset is not loaded", "ERROR"
    end
    if sub ~= "wrap" and sub ~= "unwrap" then
        return "usage: war lobby [gamemode] [ruleset[,ruleset...]] | war wrap [extra] | war unwrap | war packs", "ERROR"
    end
    local card = hovered_card(d)
    if not card then
        return "no card under the mouse - hover one first", "ERROR"
    end
    if sub == "wrap" then
        local extra = parse_bool(args[2])
        xmas.wrap_card(card)
        card._war_xmas_extra_info = (extra == true) or nil
        local soul = card._war_xmas_soul       and " (soul sprite)" or ""
        local info = card._war_xmas_extra_info and " (extra info)"  or ""
        return ("wrapped %s%s%s"):format(card_key(card), soul, info)
    end
    xmas.unwrap_card(card)
    return ("unwrapped %s"):format(card_key(card))
end

dp.addCommand({
    name      = "war",
    shortDesc = "War debug: create lobby, wrap/unwrap the hovered card, dump pack cache",
    desc      = "war lobby [gamemode] [ruleset[,ruleset...]]\n" ..
                "                    create a lobby with that pair; rulesets are\n" ..
                "                    comma-separated for a blend (e.g. xmas,packaged)\n" ..
                "                    defaults: vanilla / standard\n" ..
                "war wrap [extra]  - gift-wrap the card under the mouse\n" ..
                "                    pass 'extra' (or 1/yes/on/true) to also\n" ..
                "                    show the obscured-name Extra Info hint\n" ..
                "war unwrap        - restore that card\n" ..
                "war packs         - dump the Packaged ruleset's set->packs cache\n" ..
                "Works outside a match and outside the Christmas ruleset.",
    exec      = war_command,
})

-- Kept reachable so the headless suite (and a console `lua:` poke) can drive
-- the same path without going through the input box.
WAR.COMPAT.war_command = war_command

WAR.log("[WAR] compat/debugplus loaded")
