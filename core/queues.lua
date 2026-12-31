-- core/queues.lua
-- RNG normalisation for War matches.
--
-- Ante zeroing: create_card and SMODS.poll_seal always pull from the ante=0
-- slot so shop/pack results stay in sync regardless of round divergence.
-- key_append is pinned as well (sho for shop jokers, pack for pack draws, the
-- consumable's type for Tarots/Planets/Spectrals) so the same card type can't
-- be pulled from two different queues depending on who asked for it.
--
-- Deterministic selection: reset_idol_card and reset_mail_rank use
-- count-weighted, stably-sorted picks so the same deck always produces the
-- same result regardless of RNG cursor position.

WAR.QUEUES = {}

function WAR.QUEUES.active()
    return WAR.GAME and WAR.GAME.active == true
end

-- poll_edition builds its key as 'edi'..key_append..ante. Our create_card
-- wrapper zeroes ante to 0 so joker pool selection is sync'd, but that
-- collapses every shop visit into the same 'edisho0' pseudoseed queue —
-- a stateful cursor that drifts when players advance asynchronously.
--
-- Edition queues should use the REAL ante: at ante N both players start
-- 'edishoN' from cursor position 1, so they always match without drift.
-- We stash the real ante in WAR.QUEUES._real_ante before zeroing and fix the
-- key up here (trailing '0' -> real ante).

local _orig_poll_edition = poll_edition
function poll_edition(_key, _mod, _no_neg, _guaranteed, _options)
    if not WAR.QUEUES.active() then
        return _orig_poll_edition(_key, _mod, _no_neg, _guaranteed, _options)
    end
    if WAR.LOBBY and WAR.LOBBY.config and WAR.LOBBY.config.fixed_queues == false then
        return _orig_poll_edition(_key, _mod, _no_neg, _guaranteed, _options)
    end
    -- Only keys built inside our wrappers carry _real_ante; calls from
    -- outside (joker effects, consumables) are left alone.
    if WAR.QUEUES._real_ante ~= nil and type(_key) == 'string' then
        _key = string.sub(_key, 1, -2) .. tostring(WAR.QUEUES._real_ante)
    end
    return _orig_poll_edition(_key, _mod, _no_neg, _guaranteed, _options)
end

-- The Standard Pack's booster create_card method makes four ante-keyed calls
-- (stdset, standard_edition, stdseal, stdsealtype) before the global create_card
-- is ever invoked, so our create_card wrapper is too late. We wrap the booster
-- method itself instead, patching each Standard Pack object once at run start.

function WAR.QUEUES.patch_standard_pack()
    if not (G.P_CENTER_POOLS and G.P_CENTER_POOLS.Booster) then return end
    for _, v in ipairs(G.P_CENTER_POOLS.Booster) do
        if v.kind == 'Standard' and type(v.create_card) == 'function'
                and not v._war_queues_patched then
            local orig = v.create_card
            v.create_card = function(self, card, i)
                if not WAR.QUEUES.active() then return orig(self, card, i) end
                if WAR.LOBBY and WAR.LOBBY.config
                        and WAR.LOBBY.config.fixed_queues == false then
                    return orig(self, card, i)
                end
                local a = G.GAME.round_resets.ante
                WAR.QUEUES._real_ante = a
                G.GAME.round_resets.ante = 0
                local result = orig(self, card, i)
                G.GAME.round_resets.ante = a
                WAR.QUEUES._real_ante = nil
                return result
            end
            v._war_queues_patched = true
        end
    end
end

-- The type-selection roll (Joker vs Tarot vs Planet etc.) happens here before
-- create_card is ever called, so zeroing ante inside create_card is too late.
-- Zeroing it here covers both the type roll and the subsequent create_card call.

local _orig_create_card_for_shop = create_card_for_shop
function create_card_for_shop(area)
    if not WAR.QUEUES.active() then return _orig_create_card_for_shop(area) end
    if WAR.LOBBY and WAR.LOBBY.config and WAR.LOBBY.config.fixed_queues == false then
        return _orig_create_card_for_shop(area)
    end
    local a = G.GAME.round_resets.ante
    WAR.QUEUES._real_ante = a
    G.GAME.round_resets.ante = 0
    WAR.QUEUES._in_shop = true
    local c = _orig_create_card_for_shop(area)
    WAR.QUEUES._in_shop = nil
    G.GAME.round_resets.ante = a
    WAR.QUEUES._real_ante = nil
    return c
end

-- Booster pack type selection uses pseudoseed(key..ante); wrap it so both
-- players always draw from the ante=0 slot of each pack queue.

local _orig_get_pack = get_pack
function get_pack(_key, _type)
    if not WAR.QUEUES.active() then return _orig_get_pack(_key, _type) end
    if WAR.LOBBY and WAR.LOBBY.config and WAR.LOBBY.config.fixed_queues == false then
        return _orig_get_pack(_key, _type)
    end
    local a = G.GAME.round_resets.ante
    WAR.QUEUES._real_ante = a
    G.GAME.round_resets.ante = 0
    local c = _orig_get_pack(_key, _type)
    G.GAME.round_resets.ante = a
    WAR.QUEUES._real_ante = nil
    return c
end

-- create_card

local _orig_create_card = create_card
function create_card(_type, area, legendary, _rarity, skip_materialize, soulable, forced_key, key_append)
    if not WAR.QUEUES.active() then
        return _orig_create_card(_type, area, legendary, _rarity, skip_materialize, soulable, forced_key, key_append)
    end
    if WAR.LOBBY and WAR.LOBBY.config and WAR.LOBBY.config.fixed_queues == false then
        return _orig_create_card(_type, area, legendary, _rarity, skip_materialize, soulable, forced_key, key_append)
    end

    local a = G.GAME.round_resets.ante
    WAR.QUEUES._real_ante = a
    G.GAME.round_resets.ante = 0

    -- Edition key strategy: shop slots use key_append="sho", pack jokers use
    -- "pack", everything else nil, so shop and pack editions keep separate
    -- queues. The real ante the edition key needs comes from poll_edition.
    if _type == "Tarot" or _type == "Planet" or _type == "Spectral" then
        key_append = (area == G.pack_cards) and (_type .. "_pack") or _type
    elseif not (_type == "Base" or _type == "Enhanced") then
        if key_append == "jud" and G.GAME.modifiers and G.GAME.modifiers.enable_eternals_in_shop then
            _rarity = pseudorandom("war_order_jud_rarity")
        end
        if WAR.QUEUES._in_shop then
            key_append = "sho"
        elseif area == G.pack_cards then
            key_append = "pack"
        else
            key_append = nil
        end
    end

    local c = _orig_create_card(_type, area, legendary, _rarity, skip_materialize, soulable, forced_key, key_append)
    G.GAME.round_resets.ante = a
    WAR.QUEUES._real_ante = nil
    return c
end

-- SMODS.poll_seal

local _orig_poll_seal = SMODS.poll_seal
function SMODS.poll_seal(args)
    if not WAR.QUEUES.active() then
        return _orig_poll_seal(args)
    end
    if WAR.LOBBY and WAR.LOBBY.config and WAR.LOBBY.config.fixed_queues == false then
        return _orig_poll_seal(args)
    end
    local a = G.GAME.round_resets.ante
    G.GAME.round_resets.ante = 0
    local ret = _orig_poll_seal(args)
    G.GAME.round_resets.ante = a
    return ret
end

-- Vanilla picks the idol via raw RNG over the deck, so cursor drift between
-- players means different idols from the same deck. This version weights by
-- card count and sorts deterministically before the RNG draw so the threshold
-- distribution is identical for both clients given the same deck state.

local _orig_reset_idol_card = reset_idol_card
function reset_idol_card()
    if not WAR.QUEUES.active() then
        return _orig_reset_idol_card()
    end
    if WAR.LOBBY and WAR.LOBBY.config and WAR.LOBBY.config.fixed_queues == false then
        return _orig_reset_idol_card()
    end

    -- Failsafe defaults; vanilla also sets these before its own logic.
    G.GAME.current_round.idol_card.rank = "Ace"
    G.GAME.current_round.idol_card.suit = "Spades"

    -- Build a count map keyed on "value_suit". Stone cards can't be idols.
    local count_map = {}
    local valid = {}
    for _, v in ipairs(G.playing_cards) do
        if v.ability.effect ~= "Stone Card" then
            local key = v.base.value .. "_" .. v.base.suit
            if not count_map[key] then
                count_map[key] = { count = 0, card = v }
                valid[#valid + 1] = count_map[key]
            end
            count_map[key].count = count_map[key].count + 1
        end
    end
    if #valid == 0 then return end

    -- Stable sort: count desc, then SMODS suit index asc, then rank index asc.
    local rank_idx = {}
    for i, r in ipairs(SMODS.Rank.obj_buffer) do rank_idx[r] = i end
    local suit_idx = {}
    for i, s in ipairs(SMODS.Suit.obj_buffer) do suit_idx[s] = i end

    table.sort(valid, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        local sa, sb = suit_idx[a.card.base.suit] or 0, suit_idx[b.card.base.suit] or 0
        if sa ~= sb then return sa < sb end
        return (rank_idx[a.card.base.value] or 0) < (rank_idx[b.card.base.value] or 0)
    end)

    local total = 0
    for _, e in ipairs(valid) do total = total + e.count end
    if total <= 0 then return end

    local roll = pseudorandom("idol" .. G.GAME.round_resets.ante)
    local threshold = 0
    for _, e in ipairs(valid) do
        threshold = threshold + (e.count / total)
        if roll < threshold then
            G.GAME.current_round.idol_card.rank = e.card.base.value
            G.GAME.current_round.idol_card.suit = e.card.base.suit
            G.GAME.current_round.idol_card.id   = e.card.base.id
            WAR.log(string.format("[WAR ORDER] idol: %s of %s (count %d/%d roll %.4f)",
                e.card.base.value, e.card.base.suit, e.count, total, roll))
            break
        end
    end
end

-- Same problem as idol: raw RNG over ranks diverges with cursor drift.
-- Replaced with count-weighted selection over a deterministically sorted
-- rank list so both clients always pick from the same distribution.

local _orig_reset_mail_rank = reset_mail_rank
function reset_mail_rank()
    if not WAR.QUEUES.active() then
        return _orig_reset_mail_rank()
    end
    if WAR.LOBBY and WAR.LOBBY.config and WAR.LOBBY.config.fixed_queues == false then
        return _orig_reset_mail_rank()
    end

    G.GAME.current_round.mail_card.rank = "Ace"

    local count_map = {}
    local valid = {}
    local rank_idx = {}
    for i, r in ipairs(SMODS.Rank.obj_buffer) do rank_idx[r] = i end

    for _, v in ipairs(G.playing_cards) do
        if v.ability.effect ~= "Stone Card" then
            local val = v.base.value
            if not count_map[val] then
                count_map[val] = { count = 0, card = v }
                valid[#valid + 1] = count_map[val]
            end
            count_map[val].count = count_map[val].count + 1
        end
    end
    if #valid == 0 then return end

    -- Stable sort: count desc, then rank index asc.
    table.sort(valid, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return (rank_idx[a.card.base.value] or 0) < (rank_idx[b.card.base.value] or 0)
    end)

    local total = 0
    for _, e in ipairs(valid) do total = total + e.count end
    if total <= 0 then return end

    local roll = pseudorandom("mail" .. G.GAME.round_resets.ante)
    local threshold = 0
    for _, e in ipairs(valid) do
        threshold = threshold + (e.count / total)
        if roll < threshold then
            G.GAME.current_round.mail_card.rank = e.card.base.value
            G.GAME.current_round.mail_card.id   = e.card.base.id
            WAR.log(string.format("[WAR ORDER] mail: %s (count %d/%d roll %.4f)",
                e.card.base.value, e.count, total, roll))
            break
        end
    end
end

WAR.log("[WAR] core/queues.lua loaded")
