-- ui/popups.lua
-- In-game overlays: waiting barrier, endPvP result, win/lose screens.

function WAR.UI.show_waiting(msg)
    G.SETTINGS.paused = true
    G.FUNCS.overlay_menu({
        definition = create_UIBox_generic_options({
            no_esc   = true,
            contents = {
                { n=G.UIT.R, config={ align="cm", padding=0.15 }, nodes={
                    { n=G.UIT.O, config={ object=DynaText({
                        string  = { msg or localize('war_pvp_waiting') },
                        colours = { G.C.UI.TEXT_LIGHT },
                        scale   = 0.55,
                        pop_in  = 0,
                        silent  = true,
                    }) }},
                }},
            },
        }),
    })
end

function WAR.UI.hide_waiting()
    if G.OVERLAY_MENU and G.SETTINGS.paused then
        G.FUNCS.exit_overlay_menu()
    end
end

-- Brief overlay shown after each PvP blind resolves.
-- Dismisses automatically after 2 seconds (player can also press any key).

function WAR.UI.show_end_pvp(won)
    local colour = won and G.C.GREEN or G.C.RED
    local label  = won and localize('war_round_won') or localize('war_round_lost')
    local result = won
        and localize('war_you_scored_more')
        or  localize('war_you_scored_less')

    G.SETTINGS.paused = true
    G.FUNCS.overlay_menu({
        definition = create_UIBox_generic_options({
            no_esc  = false,
            colour  = won and G.C.BLACK or nil,
            outline_colour = won and G.C.EDITION or nil,
            contents = {
                { n=G.UIT.R, config={ align="cm", padding=0.1 }, nodes={
                    { n=G.UIT.O, config={ object=DynaText({
                        string  = { label },
                        colours = { colour },
                        scale   = 1.2,
                        pop_in  = 0.2,
                        shadow  = true,
                        rotate  = won or nil,
                        float   = true,
                    }) }},
                }},
                { n=G.UIT.R, config={ align="cm", padding=0.06 }, nodes={
                    { n=G.UIT.T, config={
                        text   = result,
                        scale  = 0.38,
                        colour = G.C.UI.TEXT_LIGHT,
                    }},
                }},
                { n=G.UIT.R, config={ align="cm", padding=0.08 }, nodes={
                    { n=G.UIT.T, config={
                        text   = localize('war_lives_you') .. tostring(WAR.GAME.my_lives)
                               .. "   " .. localize('war_lives_opp') .. tostring(WAR.GAME.enemy_lives),
                        scale  = 0.38,
                        colour = G.C.UI.TEXT_LIGHT,
                    }},
                }},
                { n=G.UIT.R, config={ align="cm", minh=0.3 }, nodes={} },
                UIBox_button({
                    label  = { localize('war_continue') },
                    button = "war_dismiss_end_pvp",
                    colour = colour,
                    minw   = 3.8, minh=0.7, scale=0.38,
                }),
            },
        }),
    })

    -- Auto-dismiss after 3 seconds
    G.E_MANAGER:add_event(Event({
        trigger   = "after",
        delay     = 3,
        timer     = "REAL",
        blockable = false,
        func = function()
            if G.OVERLAY_MENU then G.FUNCS.exit_overlay_menu() end
            return true
        end,
    }))
end

function G.FUNCS.war_dismiss_end_pvp(e)
    G.FUNCS.exit_overlay_menu()
end

-- Non-blocking: the lives counter changes, but a bare number change is easy
-- to miss mid-round. Uses the same two sounds vanilla plays when a run ends,
-- unless the caller supplies its own cue (silent).
function WAR.UI.tell(text, colour, silent)
    if not G.play then return end
    attention_text({
        scale  = 0.75,
        text   = tostring(text),
        maxw   = 12,
        hold   = 1.2,
        align  = "cm",
        offset = { x = 0, y = -2 },
        colour = colour or G.C.RED,
        major  = G.play,
    })
    if silent then return end
    play_sound("negative", 0.5, 0.7)
    play_sound("whoosh2", 0.9, 0.7)
end

-- Out of hands on a rival round: the relay decides who won, so tell the player
-- why they can't play instead of leaving them staring at a dead board.
function WAR.UI.wait_for_enemy()
    if not G.play then return end
    attention_text({
        scale  = 0.8,
        text   = localize('war_wait_enemy'),
        hold   = 5,
        align  = "cm",
        offset = { x = 0, y = -1.5 },
        major  = G.play,
    })
end

local function _fmt_score(n)
    if type(n) ~= "number" then n = tonumber(n) or 0 end
    if n == 0 then return "0" end
    -- Past a trillion the suffix reads as a wall of digits ("180000000000000.00B"),
    -- so let vanilla's formatter switch it to exponent notation instead.
    if n >= 1e12 then return WAR.SCORE.format(n) end
    if n >= 1e9  then return string.format("%.2fB", n / 1e9) end
    if n >= 1e6  then return string.format("%.2fM", n / 1e6) end
    if n >= 1e3  then return string.format("%.1fK", n / 1e3) end
    return string.format("%d", math.floor(n))
end

local function _card_node(key, scale, area)
    local ok, card = pcall(SMODS.create_card, { key = key, bypass_discovery_center = true, scale = { w = scale, h = scale }, blockable = false, skip_materialize = true, area = area, no_edition = true })
    if not ok or not card then
        -- Card construction failed (e.g. modded atlas issue):
        return SMODS.create_card({ key = "j_war_missing", bypass_discovery_center = true, scale = { w = scale, h = scale }, blockable = false, skip_materialize = true, area = area, no_edition = true })
    end
    return card
end

local function _card_row(keys, scale, area_width_scale)
    local area = CardArea(0, 0, G.CARD_W * area_width_scale * scale, G.CARD_H * scale, { card_limit = math.huge, type = "title_2", highlight_limit = 0, collection = true })
    for _, key in ipairs(keys) do
        local c = _card_node(key, scale, area)
        area:emplace(c)
    end
    return { n=G.UIT.R, config={ align="cm" }, nodes={
        { n=G.UIT.O, config = { object = area } }
    }}
end

local function _area_display(keys, scale, width_scale, label_key)
    return {
        n = G.UIT.C,
        config = { padding = 0.05 },
        nodes = {
            {
                n = G.UIT.C,
                config = { padding = 0.1, colour = darken(G.C.BLACK, 0.1), r = 0.1 },
                nodes = {
                    {
                        n = G.UIT.R,
                        config = { align = "cm" },
                        nodes = {
                            {
                                n = G.UIT.T,
                                config = {
                                    text = localize(label_key),
                                    colour = G.C.UI.TEXT_LIGHT,
                                    scale = 0.3,
                                }
                            },
                        }
                    },
                    _card_row(keys, scale, width_scale)
                }
            }
        }
    }
end

local function _build_stat(stat, amount, minw, args)
    local label = ""
    local num_minw = 1.5
    local num_display = {}
    local minh = 0.4
    if stat == "most_played_hand" then
        label = localize('ph_score_poker_hand')
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {amount.most_played_hand_amt < 1 and amount.most_played_hand or localize(amount.most_played_hand,'poker_hands')}, colours = {G.C.WHITE}, shadow = true, float = true, scale = 0.45, maxw = 2.5})}},
            {n=G.UIT.T, config={text = " ("..amount.most_played_hand_amt..")", scale = 0.35, colour = G.C.JOKER_GREY}}
        }
        minh = 0.6
        num_minw = 3.3
    elseif stat == "skips" then
        label = localize("war_skips")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.FILTER},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "rerolls" then
        label = localize("ph_score_times_rerolled")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.GREEN},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "purchases" then
        label = localize("ph_score_cards_purchased")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.GOLD},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "played" then
        label = localize("ph_score_cards_played")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.BLUE},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "discarded" then
        label = localize("ph_score_cards_discarded")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.RED},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "spent" then
        label = localize("war_spent")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {"$"..number_format(amount)}, colours = {G.C.GOLD},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "score" then
        label = localize("war_highest_pvp")
        local chip_sprite = Sprite(0,0,0.35,0.35,G.ASSET_ATLAS["ui_"..(G.SETTINGS.colourblind_option and 2 or 1)], {x=0, y=0})
        chip_sprite.states.drag.can = false
        num_display = {
            {n=G.UIT.C, config={align = "cm"}, nodes={
                {n=G.UIT.O, config={w=0.35,h=0.35 , object = chip_sprite}}
            }},
            {n=G.UIT.C, config={align = "cm"}, nodes={
                {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.RED},shadow = true, float = true, scale = score_number_scale(0.8, amount)})}},
            }},
        }
        if args and args.is_record then
            num_display[#num_display+1] = {n=G.UIT.T, config={text = localize("war_score_new_record"), scale = 0.4, colour = G.C.JOKER_GREY}}
        end
        num_minw = 3.3
        minh = 0.6
    elseif stat == "seed" then
        label = localize("k_seed")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {amount}, colours = {G.GAME.seeded and G.C.RED or G.C.UI.TEXT_LIGHT },shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "ante" then
        label = localize("k_ante")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.FILTER},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "round" then
        label = localize("k_round")
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {G.C.FILTER},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    elseif stat == "lives" then
        label = localize('war_panel_lives_label')
        num_display = {
            {n=G.UIT.O, config={object = DynaText({string = {number_format(amount)}, colours = {amount > 0 and G.C.GREEN or G.C.RED},shadow = true, float = true, scale = score_number_scale(0.6, amount)})}}
        }
    end
    local label_minw = minw - num_minw - 0.15
    return {
        n = G.UIT.R,
        config = { align = "cm", padding = 0.05, r = 0.1, colour = darken(G.C.JOKER_GREY, 0.1), emboss = 0.05, minw = minw },
        nodes = {
            {
                n = G.UIT.C,
                config = { align = "cm", minw = label_minw },
                nodes = {
                    {
                        n = G.UIT.T,
                        config = {
                            text = label,
                            scale = 0.4,
                            colour = G.C.UI.TEXT_LIGHT,
                            shadow = true
                        }
                    }
                }
            },
            {
                n = G.UIT.C,
                config = { padding = 0.05, emboss = 0.05, r = 0.1, minh = minh, colour = G.C.BLACK, align = "cm", minw = num_minw },
                nodes = num_display
            }
        }
    }
end

-- SMODS.current_mod.extra_tabs = function()
-- 	return {
-- 		{
-- 			label = "Test",
-- 			tab_definition_function = function()
-- 				return WAR.test_ui_def()
-- 			end,
-- 		},
-- 	}
-- end

-- WAR.test_ui_def = function()
-- 	return {
-- 		n = G.UIT.ROOT,
-- 		config = { colour = G.C.CLEAR, align = "cm" },
-- 		nodes = {
-- 			_build_stat("spent", 100, 5)
-- 		},
-- 	}
-- end

-- One player's board panel.
local function _board_panel(name, ante, lives, score, is_record, board)
    local scale = 0.7
    local rows = {
        { n=G.UIT.R, config={ align="cm", padding=0.04 }, nodes={
            { n=G.UIT.T, config={ text=name, scale=0.42, colour=G.C.UI.TEXT_LIGHT, shadow=true }},
        }},
    }

    if is_record then
        rows[#rows+1] = { n=G.UIT.R, config={ align="cm", padding=0.02 }, nodes={
            { n=G.UIT.T, config={ text=localize('war_end_new_record'), scale=0.28, colour=G.C.GOLD }},
        }}
    end

    if board then
        local main = {}
        main[#main+1] = { n=G.UIT.R, config={ align="cm", padding=0.05 }, nodes={
            {
                n = G.UIT.C,
                config = { padding = 0.15, align = "cm" },
                nodes = {
                    _build_stat("score", score or 0, G.CARD_W * 4.6 * scale)
                }
            },
            {
                n = G.UIT.C,
                config = { padding = 0.15, align = "cm" },
                nodes = {
                    _build_stat("most_played_hand", {most_played_hand = board.most_played_hand, most_played_hand_amt = board.most_played_hand_amt}, G.CARD_W * 4.6 * scale),
                }
            },
        }}
        main[#main+1] = { n=G.UIT.R, config={ align="cm", padding=0.05 }, nodes={
            _area_display(board.jokers, scale, 5, "war_jokers"),
            _area_display(board.consumables, scale, 2, "war_consumables"),
            {
                n = G.UIT.C,
                config = { padding = 0.05, align = "cm" },
                nodes = {
                    {
                        n = G.UIT.C,
                        config = { padding = 0.1 },
                        nodes = {
                            _build_stat("ante", ante, G.CARD_W * 2 * scale),
                            _build_stat("round", board.round, G.CARD_W * 2 * scale),
                            _build_stat("lives", lives, G.CARD_W * 2 * scale),
                        }
                    }
                }
            },
        }}
        main[#main+1] = { n=G.UIT.R, config={ align="cm", padding=0.05 }, nodes={
            _area_display(board.vouchers, scale, 3, "war_vouchers"),
            {
                n = G.UIT.C,
                config = { padding = 0.05, align = "cm" },
                nodes = {
                    {
                        n = G.UIT.C,
                        config = { padding = 0.1 },
                        nodes = {
                            _build_stat("played", board.played, G.CARD_W * 3 * scale),
                            _build_stat("discarded", board.discarded, G.CARD_W * 3 * scale),
                            _build_stat("purchases", board.purchases, G.CARD_W * 3 * scale),
                        }
                    }
                }
            },
            {
                n = G.UIT.C,
                config = { padding = 0.05, align = "cm" },
                nodes = {
                    {
                        n = G.UIT.C,
                        config = { padding = 0.1 },
                        nodes = {
                            _build_stat("skips", board.skips, G.CARD_W * 3 * scale),
                            _build_stat("rerolls", board.rerolls, G.CARD_W * 3 * scale),
                            _build_stat("spent", board.spent, G.CARD_W * 3 * scale),
                        }
                    }
                }
            },
        }}
        rows[#rows+1] = {
            n = G.UIT.R,
            config = { align = "cm" },
            nodes = main
        }
    else
        rows[#rows+1] = { n=G.UIT.R, config={ align="cm", padding=0.08 }, nodes={
            { n=G.UIT.T, config={ text=localize('war_end_board_waiting'), scale=0.28, colour=G.C.UI.TEXT_INACTIVE }},
        }}
    end
    return {
        n=G.UIT.R,
        config={ align="cm", minw=5.5, r=0.1, padding=0.1, colour=G.C.BLACK, emboss=0.05 },
        nodes={
            {
                n = G.UIT.C,
                config = { padding = 0.1, align = "cm" },
                nodes = rows
            },
            {
                n = G.UIT.C,
                config = { padding = 0.1, align = "cm" },
                nodes = board and {
                    {
                        n = G.UIT.R,
                        config = {
                            ref_table = board.deck or {},
                            align = "cm",
                            colour = G.C.FILTER,
                            padding = 0.05,
                            r = 0.1,
                            hover = true,
                            shadow = true,
                            button = "war_show_deck",
                            minw = 2,
                            minh = 2.5,
                        },
                        nodes = {
                            {n=G.UIT.R, config={align = "cm"}, nodes={
                                {n=G.UIT.T, config={text = localize('k_view'), scale = 0.5, colour = G.C.WHITE}}
                            }},
                            {n=G.UIT.R, config={align = "cm"}, nodes={
                                {n=G.UIT.T, config={text = localize('k_deck'), scale = 0.6, colour = G.C.WHITE}}
                            }},
                        }
                    },
                    {
                        n = G.UIT.R,
                        config = {
                            handlist = board.handlist or {},
                            hands = board.hands or {},
                            align = "cm",
                            colour = G.C.RED,
                            padding = 0.05,
                            r = 0.1,
                            hover = true,
                            shadow = true,
                            button = "war_show_poker_hands",
                            minw = 2,
                            minh = 3,
                        },
                        nodes = {
                            {n=G.UIT.R, config={align = "cm"}, nodes={
                                {n=G.UIT.T, config={text = localize('k_view'), scale = 0.5, colour = G.C.WHITE}}
                            }},
                            {n=G.UIT.R, config={align = "cm"}, nodes={
                                {n=G.UIT.T, config={text = localize('war_poker'), scale = 0.6, colour = G.C.WHITE}}
                            }},
                            {n=G.UIT.R, config={align = "cm"}, nodes={
                                {n=G.UIT.T, config={text = localize('war_hands'), scale = 0.6, colour = G.C.WHITE}}
                            }},
                        }
                    }
                } or {}
            },
        },
    }
end

function G.FUNCS.war_show_deck(e)
    local temp = {}
    for _, card_data in ipairs(e.config.ref_table) do
        temp[#temp+1] = WAR.DECK_SYNC.reconstruct_playing_card(card_data)
    end
    local temp2 = SMODS.shallow_copy(G.playing_cards)
    G.playing_cards = temp
    local ret = G.UIDEF.view_deck(false)
    ret.n = G.UIT.R
    WAR.UI.open_popup(create_UIBox_generic_options({
        contents = {
            ret
        },
        back_func = "back_to_end_screen"
    }))
    G.playing_cards = temp2
    for _, c in ipairs(temp) do
        c:remove()
        c = nil
    end
end

function G.FUNCS.war_show_poker_hands(e)
    local temp_handlist = e.config.handlist
    local temp_hands = e.config.hands
    local temp2_handlist = SMODS.shallow_copy(G.handlist)
    local temp2_hands = SMODS.shallow_copy(G.GAME.hands)
    G.handlist = temp_handlist
    G.GAME.hands = temp_hands
    local ret = create_UIBox_current_hands()
    ret.n = G.UIT.R
    WAR.UI.open_popup(create_UIBox_generic_options({
        contents = {
            ret
        },
        back_func = "back_to_end_screen"
    }))
    G.handlist = temp2_handlist
    G.GAME.hands = temp2_hands
end

local function _end_game_screen(won)
    local bg   = won and G.C.GREEN or G.C.RED
    local bg_a = { bg[1], bg[2], bg[3], 0 }
    ease_value(bg_a, 4, won and 0.45 or 0.75, nil, nil, true)

    local title_key    = won and "ph_you_win" or "ph_game_over"
    local title_colour = won and G.C.EDITION   or G.C.RED

    local r        = WAR.GAME.score_result or {}
    local my_name  = WAR.SYNC.my_username()
    local opp_name = r.opp_name or localize('war_end_opponent')
    local view_opp = WAR.GAME._end_view ~= "mine"
    local name, ante, lives, score, is_rec, board
    if view_opp then
        name   = opp_name
        ante   = r.opp_ante
        lives  = r.opp_lives ~= nil and r.opp_lives or WAR.GAME.enemy_lives
        score  = r.opp_score
        is_rec = r.opp_new_record
        board  = WAR.GAME.enemy_stats
    else
        name   = my_name
        ante   = r.my_ante or (G.GAME and G.GAME.round_resets and G.GAME.round_resets.ante)
        lives  = r.my_lives ~= nil and r.my_lives or WAR.GAME.my_lives
        score  = r.score
        is_rec = r.new_record
        board  = WAR.GAME._my_board_snapshot or (WAR.GAME.my_board and WAR.GAME.my_board())
    end

    return create_UIBox_generic_options({
        padding    = 0,
        bg_colour  = bg_a,
        colour     = won and G.C.BLACK or nil,
        outline_colour = won and G.C.EDITION or nil,
        no_back    = true,
        no_esc     = won,
        contents = {
            { n=G.UIT.R, config={ align="cm", padding=0.1 }, nodes={
                { n=G.UIT.O, config={ object=DynaText({
                    string  = { localize(title_key) },
                    colours = { title_colour },
                    shadow  = true,
                    float   = true,
                    rotate  = won or nil,
                    spacing = won and 10 or nil,
                    scale   = 1.5,
                    pop_in  = 0.4,
                    maxw    = 6.5,
                }) }},
            }},
            { n=G.UIT.R, config={ align="cm", padding=0.1 }, nodes={
                { n=G.UIT.T, config={
                    text   = won and localize('war_defeated_opp') or localize('war_better_luck'),
                    scale  = 0.42,
                    colour = G.C.UI.TEXT_LIGHT,
                }},
            }},
            { n=G.UIT.R, config={ align="cm", minh=0.1 }, nodes={} },
            UIBox_button({
                label  = { view_opp and localize('war_end_view_mine') or localize('war_end_view_opp') },
                button = "war_end_toggle_view",
                colour = G.C.GREY,
                minw = 3.5, minh = 0.6, scale = 0.34,
                focus_args = { snap_to = true },
            }),
            { n=G.UIT.R, config={ align="cm", padding=0.1 }, nodes={
                _board_panel(name, ante, lives, score, is_rec, board),
            }},
            { n=G.UIT.R, config={ align="cm", minh=0.1 }, nodes={} },
            UIBox_button({
                label  = { localize('war_back_to_menu') },
                button = "war_end_to_menu",
                colour = won and G.C.BLUE or G.C.GREY,
                minw   = 4, minh=0.75, scale=0.38,
                focus_args = { snap_to=true },
            }),
        },
    })
end

function G.FUNCS.back_to_end_screen(e)
    G.FUNCS.overlay_menu({ definition = _end_game_screen(WAR.GAME._end_won), config = {no_esc = true} })
end

function WAR.UI.show_win_game()
    G.SETTINGS.paused = true
    WAR.GAME._end_screen = true
    WAR.GAME._end_won   = true
    WAR.GAME._end_view  = "opp"
    G.FUNCS.overlay_menu({ definition = _end_game_screen(true), config = {no_esc = true} })
    play_sound("cancel", 1.0, 0.8)
    play_sound("holo1",  0.865, 0.9)
end

function WAR.UI.show_lose_game()
    G.SETTINGS.paused = true
    WAR.GAME._end_screen = true
    WAR.GAME._end_won   = false
    WAR.GAME._end_view  = "opp"
    G.FUNCS.overlay_menu({ definition = _end_game_screen(false), config = {no_esc = true} })
    play_sound("cancel", 0.9, 0.7)
end

-- The opponent's board can land after our screen is up: repaint once when it does.
function WAR.UI.refresh_end_screen()
    if WAR.GAME._end_screen == nil or WAR.GAME._stats_refreshed then return end
    WAR.GAME._stats_refreshed = true
    G.FUNCS.overlay_menu({ definition = _end_game_screen(WAR.GAME._end_won), config = {no_esc = true} })
end

function G.FUNCS.war_end_toggle_view(e)
    WAR.GAME._end_view = WAR.GAME._end_view == "opp" and "mine" or "opp"
    G.FUNCS.overlay_menu({ definition = _end_game_screen(WAR.GAME._end_won), config = {no_esc = true} })
end

function G.FUNCS.war_end_to_menu(e)
    WAR.GAME.active             = false
    WAR.GAME._end_screen        = nil
    WAR.GAME._stats_refreshed   = nil
    WAR.GAME._my_board_snapshot = nil
    G.FUNCS.exit_overlay_menu()
    -- Clean up the relay connection so the socket and lobby code don't linger
    -- on the main menu. Without this the auto-reconnect fires with the old code
    -- and reports "lobby not found" when the connection eventually drops.
    WAR.LOBBY.leave()
    G.FUNCS.go_to_menu()
end

function WAR.UI.show_message(msg)
    G.SETTINGS.paused = true
    G.FUNCS.overlay_menu({
        definition = create_UIBox_generic_options({
            contents = {
                { n=G.UIT.R, config={ align="cm", padding=0.15 }, nodes={
                    { n=G.UIT.T, config={
                        text   = tostring(msg),
                        scale  = 0.42,
                        colour = G.C.UI.TEXT_LIGHT,
                        maxw   = 7,
                    }},
                }},
                { n=G.UIT.R, config={ align="cm", minh=0.15 }, nodes={} },
                UIBox_button({
                    label  = { localize('war_ok') },
                    button = "war_dismiss_message",
                    colour = G.C.BLUE, minw=2.5, minh=0.6, scale=0.38,
                }),
            },
        }),
    })
end

function G.FUNCS.war_dismiss_message(e)
    G.FUNCS.exit_overlay_menu()
end

-- ── Mid-game reconnect popups ─────────────────────────────────────────────────

-- Dropped player: compact top-of-screen banner saying "Reconnecting..."
-- Does not block the game — it sits in the HUD layer.

G.WAR_RECONNECTING_HUD = nil
WAR.UI._reconnecting_text = { text = localize('war_reconnecting') }

function WAR.UI.show_reconnecting()
    if G.WAR_RECONNECTING_HUD then return end
    G.WAR_RECONNECTING_HUD = UIBox({
        definition = {
            n=G.UIT.ROOT, config={ align="cm", colour=G.C.BLACK, r=0.1, padding=0.12 },
            nodes = {{
                n=G.UIT.R, config={ align="cm" }, nodes = {{
                    n=G.UIT.O, config={ object=DynaText({
                        string  = { { ref_table=WAR.UI._reconnecting_text, ref_value="text" } },
                        colours = { G.C.ORANGE },
                        scale   = 0.4,
                        pop_in  = 0,
                        silent  = true,
                    }) },
                }},
            }},
        },
        config = { type="HUD", align="tmi", bond="Glued" },
    })
end

function WAR.UI.update_reconnecting(attempt, max)
    WAR.UI._reconnecting_text.text = localize('war_reconnecting')
        .. " (" .. attempt .. "/" .. max .. ")"
end

function WAR.UI.hide_reconnecting()
    if G.WAR_RECONNECTING_HUD then
        G.WAR_RECONNECTING_HUD:remove()
        G.WAR_RECONNECTING_HUD = nil
    end
end

-- Waiting player: countdown HUD with a pause/resume button.
-- Uses ref_table so the DynaText updates live each frame without a rebuild.

G.WAR_PEER_RECONNECT_HUD = nil
WAR.UI._peer_reconnect   = nil   -- { start, secs, paused, pause_at, elapsed_paused, display }

local function _build_peer_reconnect_hud()
    local state = WAR.UI._peer_reconnect
    if not state then return end
    if G.WAR_PEER_RECONNECT_HUD then
        G.WAR_PEER_RECONNECT_HUD:remove()
        G.WAR_PEER_RECONNECT_HUD = nil
    end

    local btn_label  = state.paused and localize('war_reconnect_resume')
                                     or  localize('war_reconnect_pause')
    local btn_action = state.paused and 'war_resume_reconnect_timer'
                                     or  'war_pause_reconnect_timer'

    G.WAR_PEER_RECONNECT_HUD = UIBox({
        definition = {
            n=G.UIT.ROOT, config={ align="cm", colour=G.C.BLACK, r=0.1, padding=0.12 },
            nodes = {{
                n=G.UIT.R, config={ align="cm", padding=0.06 }, nodes = {{
                    n=G.UIT.T, config={
                        text   = localize('war_peer_disconnected'),
                        scale  = 0.35, colour=G.C.ORANGE, shadow=true,
                    },
                }},
            }, {
                n=G.UIT.R, config={ align="cm", padding=0.04 }, nodes = {{
                    n=G.UIT.T, config={
                        text   = localize('war_reconnecting') .. " ",
                        scale  = 0.3, colour=G.C.WHITE,
                    },
                }, {
                    n=G.UIT.O, config={ object=DynaText({
                        string  = { { ref_table=state.display, ref_value="text" } },
                        colours = { state.paused and G.C.ORANGE or G.C.WHITE },
                        scale   = 0.3,
                        pop_in  = 0,
                        silent  = true,
                    }) },
                }, {
                    n=G.UIT.T, config={ text="s", scale=0.3, colour=G.C.WHITE },
                }},
            }, {
                n=G.UIT.R, config={ align="cm", padding=0.06 }, nodes = {{
                    n=G.UIT.C, config={ align="cm" }, nodes = {
                        UIBox_button({
                            id     = 'war_reconnect_btn',
                            label  = { btn_label },
                            button = btn_action,
                            minw   = 3.5,
                            minh   = 0.55,
                            scale  = 0.3,
                            colour = G.C.BLUE,
                        }),
                    },
                }},
            }},
        },
        config = { type="HUD", align="tmi", bond="Glued" },
    })
end

function WAR.UI.show_peer_reconnecting(countdown)
    WAR.UI.hide_peer_reconnecting()
    countdown = math.max(1, math.floor(countdown or 60))
    WAR.UI._peer_reconnect = {
        start          = WAR.GAME.now(),
        secs           = countdown,
        paused         = false,
        pause_at       = nil,
        elapsed_paused = 0,
        display        = { text = tostring(countdown) },
    }
    _build_peer_reconnect_hud()
end

function WAR.UI.hide_peer_reconnecting()
    WAR.UI._peer_reconnect = nil
    if G.WAR_PEER_RECONNECT_HUD then
        G.WAR_PEER_RECONNECT_HUD:remove()
        G.WAR_PEER_RECONNECT_HUD = nil
    end
end

-- Called from Game:update (via game_hooks.lua) every frame.
function WAR.UI.tick_peer_reconnect()
    local s = WAR.UI._peer_reconnect
    if not s or s.paused then return end
    local elapsed   = WAR.GAME.now() - s.start - (s.elapsed_paused or 0)
    local remaining = math.max(0, math.ceil(s.secs - elapsed))
    local txt       = tostring(remaining)
    if txt ~= s.display.text then
        s.display.text = txt
        -- DynaText reads ref_table every frame; no explicit update needed.
    end
end

-- Relay confirmed our pause request.
function WAR.UI.on_reconnect_timer_paused(remaining)
    local s = WAR.UI._peer_reconnect
    if not s then return end
    s.paused   = true
    s.pause_at = WAR.GAME.now()
    if remaining then s.display.text = tostring(math.ceil(remaining)) end
    _build_peer_reconnect_hud()
end

-- Relay confirmed our resume request.
function WAR.UI.on_reconnect_timer_resumed(remaining)
    local s = WAR.UI._peer_reconnect
    if not s then return end
    if s.pause_at then
        s.elapsed_paused = (s.elapsed_paused or 0) + (WAR.GAME.now() - s.pause_at)
    end
    s.paused   = false
    s.pause_at = nil
    if remaining then
        -- Relay sent the real remaining time; use that instead.
        s.start          = WAR.GAME.now()
        s.secs           = remaining
        s.elapsed_paused = 0
        s.display.text   = tostring(math.ceil(remaining))
    end
    _build_peer_reconnect_hud()
end

function G.FUNCS.war_pause_reconnect_timer(e)
    WAR.NET.send({ action = "pauseReconnectTimer" })
end

function G.FUNCS.war_resume_reconnect_timer(e)
    WAR.NET.send({ action = "resumeReconnectTimer" })
end

WAR.log("[WAR] ui/popups loaded")
