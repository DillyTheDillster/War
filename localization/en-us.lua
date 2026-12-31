-- War mod localisation — English (en-us)
-- All user-visible strings live here; UI files call localize('war_key').
-- SMODS merges this into G.localization at load time.

return {
    -- SMODS object descriptions
    descriptions = {
        Joker = {
            j_war_missing = {
                name = "Missing Card",
                text = {
                    "There was an issue",
                    "loading one of your",
                    "opponent's cards"
                }
            }
        },
        Mod = {
            War = {
                name = "War",
                text = {
                    "The best Balatro PvP",
                },
            },
        },
        -- Player icons (see WAR.ICONS in core/avatar.lua).
        -- No individual names — all display as "Your Rival" and are replaced
        -- in-run with the actual rival username.
        WAR_Icon = {
            -- Free
            war_icon_jimbo            = { name = "Jimbo", },
            war_icon_blueprint        = { name = "Blueprint" },
            war_icon_brainstorm       = { name = "Brainstorm" },
            war_icon_verity           = { name = "Verity" },
            war_icon_sock_and_buskin  = { name = "Sock and Buskin" },
            war_icon_photograph       = { name = "Photograph" },
            war_icon_drool            = { name = "Drool" },
            war_icon_stencil          = { name = "Stencil" },
            war_icon_spades           = { name = "Spades" },
            war_icon_hearts           = { name = "Hearts" },
            war_icon_clubs            = { name = "Clubs" },
            war_icon_diamonds         = { name = "Diamonds" },
            war_icon_spades_hc        = { name = "Spades (High Contrast)" },
            war_icon_hearts_hc        = { name = "Hearts (High Contrast)" },
            war_icon_clubs_hc         = { name = "Clubs (High Contrast)" },
            war_icon_diamonds_hc      = { name = "Diamonds (High Contrast)" },
            war_icon_ralsei           = { name = "Ralsei" },
            war_icon_eight_ball       = { name = "8-Ball" },
            war_icon_even_steven      = { name = "Even Steven" },
            war_icon_odd_todd         = { name = "Odd Todd" },
            war_icon_missing          = { name = "Missing" },
            war_icon_azure            = { name = "Azure" },
            war_icon_flowery          = { name = "Flowery" },
            war_icon_pig              = { name = "Pig" },
            war_icon_persona          = { name = "Persona" },
            war_icon_raised_fist      = { name = "Raised Fist" },
            war_icon_popcorn          = { name = "Popcorn" },
            war_icon_gift_card        = { name = "Gift Card" },
            war_icon_stamp            = { name = "Stamp" },
            war_icon_superposition    = { name = "Superposition" },
            war_icon_fibonacci        = { name = "Fibonacci" },
            war_icon_scholar          = { name = "Scholar" },
            war_icon_ride_the_bus     = { name = "Ride the Bus" },
            war_icon_pareidolia       = { name = "Pareidolia" },
            war_icon_brutalists_heart = { name = "Brutalists Heart" },
            war_icon_chud             = { name = "Chud" },
            war_icon_sob              = { name = "Sob" },
            war_icon_tasque_manager   = { name = "Tasque Manager" },
            war_icon_mizzle           = { name = "Mizzle" },
            war_icon_ironclad         = { name = "Ironclad" },
            war_icon_rodeo_abandoned_by_god = { name = "Rodeo Abandoned by God" },
            war_icon_three_cheers_one = { name = "Three Cheers (One)" },
            war_icon_three_cheers_two = { name = "Three Cheers (Two)" },
            war_icon_printer          = { name = "Printer" },

            -- Achievement
            war_icon_jolly            = { name = "Jolly", text = { "Win a game playing only hands that contain a pair" } }, -- in vanilla this is Pair, Two Pair, Three of a Kind, Full House, Four of a Kind, Five of a Kind, Flush House, Flush Five and sometimes Flush
            war_icon_oops             = { name = "Oops", text = { "Have 25 probability rolls land in one game" } },
            war_icon_droll            = { name = "Droll", text = { "Win a game playing only hands that contain a flush" } }, -- in vanilla this is Flush, Straight Flush, Flush House and Flush Five
            war_icon_meta             = { name = "Meta", text = { "Play 100 matches" } },
            war_icon_brilliant        = { name = "Brilliant", text = { "Win 10 games" } },
            war_icon_blunder          = { name = "Blunder", text = { "Lose 10 games" } },
            war_icon_the_soul         = { name = "The Soul", text = { "Use The Soul in a game" } },
            war_icon_oneshot          = { name = "OneShot", text = { "Use The Sun 100 times" } }, -- the tarot, should work across matches like all the other count ones
            war_icon_egg              = { name = "Egg", text = { "Sell an Egg worth $15 or more" } },
            war_icon_bloodstone       = { name = "Bloodstone", text = { "Score 100 heart cards" } },
            war_icon_pizza            = { name = "Pizza", text = { "Score 250 red or gold seal cards" } }, -- scored, so retriggers don't double count
            war_icon_riff_raff        = { name = "Riff Raff", text = { "Win a game using only Common jokers" } },
            war_icon_garygpt          = { name = "GaryGPT", text = { "Destroy the Splash Joker in a match" } }, -- not selling, specifically something like dagger/madness
            war_icon_missing_joker    = { name = "Missing Joker", text = { "Win a game without filling your joker slots" } }, -- ie always playing with #OfJokerSlots>#OfOwnedJokers
            war_icon_cola             = { name = "Cola", text = { "Have 5 tags at once in a game" } },
            war_icon_osage            = { name = "Osage", text = { "Score 1,000 Stone cards" } }, -- just 10x the stone card icon unlock
            war_icon_stone            = { name = "Stone", text = { "Score 100 Stone cards" } },
            war_icon_gold             = { name = "Gold", text = { "Trigger the effect of Gold cards 100 times" } }, -- them paying out 100 times
            war_icon_steel            = { name = "Steel", text = { "Trigger the effect of Steel cards 100 times" } }, -- them triggering while held in hand 100 times
            war_icon_wild             = { name = "Wild", text = { "Score 100 Wild cards" } },
            war_icon_mult             = { name = "Mult", text = { "Score 100 Mult cards" } },
            war_icon_lucky            = { name = "Lucky", text = { "Trigger the effect of Lucky cards 100 times" } }, -- the mult or money triggers
            war_icon_white_stake      = { name = "White Stake", text = { "Play 10 matches on the White Stake" } },
            war_icon_red_stake        = { name = "Red Stake", text = { "Play 10 matches on the Red Stake" } },
            war_icon_green_stake      = { name = "Green Stake", text = { "Play 10 matches on the Green Stake" } },
            war_icon_blue_stake       = { name = "Blue Stake", text = { "Play 10 matches on the Blue Stake" } },
            war_icon_black_stake      = { name = "Black Stake", text = { "Play 10 matches on the Black Stake" } },
            war_icon_purple_stake     = { name = "Purple Stake", text = { "Play 10 matches on the Purple Stake" } },
            war_icon_orange_stake     = { name = "Orange Stake", text = { "Play 10 matches on the Orange Stake" } },
            war_icon_gold_stake       = { name = "Gold Stake", text = { "Play 10 matches on the Gold Stake" } },
            war_icon_jimbo_stake      = { name = "Jimbo Stake", text = { "Play 10 matches on every vanilla Stake" } },
            war_icon_red_deck         = { name = "Red Deck", text = { "Play 10 matches on the Red Deck" } },
            war_icon_blue_deck        = { name = "Blue Deck", text = { "Play 10 matches on the Blue Deck" } },
            war_icon_yellow_deck      = { name = "Yellow Deck", text = { "Play 10 matches on the Yellow Deck" } },
            war_icon_green_deck       = { name = "Green Deck", text = { "Play 10 matches on the Green Deck" } },
            war_icon_black_deck       = { name = "Black Deck", text = { "Play 10 matches on the Black Deck" } },
            war_icon_ghost_deck       = { name = "Ghost Deck", text = { "Play 10 matches on the Ghost Deck" } },
            war_icon_painted_deck     = { name = "Painted Deck", text = { "Play 10 matches on the Painted Deck" } },
            war_icon_plasma_deck      = { name = "Plasma Deck", text = { "Play 10 matches on the Plasma Deck" } },
            war_icon_red_seal         = { name = "Red Seal", text = { "Trigger the Red Seal 100 times" } }, -- having it retrigger a card 100 times
            war_icon_blue_seal        = { name = "Blue Seal", text = { "Trigger the Blue Seal 100 times" } }, -- getting a planet from it 100 times
            war_icon_gold_seal        = { name = "Gold Seal", text = { "Trigger the Gold Seal 100 times" } }, -- getting the money from it 100 times
            war_icon_ultrakill_v1     = { name = "Ultrakill V1", text = { "Score 250 gold seal cards" } },
            war_icon_purple_seal      = { name = "Purple Seal", text = { "Trigger the Purple Seal 100 times" } }, -- getting the tarot from one 100 times
            war_icon_eyes             = { name = "Eyes", text = { ">looks inside" } }, -- have both photograph and hanging chad at the same time waow
            war_icon_hack             = { name = "Hack", text = { "Retrigger a card ranks 2-5 20 times in a single match" } },
            war_icon_hit_the_road     = { name = "Hit the Road", text = { "Discard 50 Jacks in a single match" } },
            war_icon_supernova        = { name = "Supernova", text = { "Play a single hand type 25 times in one match" } }, -- so 25 pairs, 25 flushes whatever
            war_icon_anaglyph_deck    = { name = "Anaglyph Deck", text = { "Play 10 matches on the Anaglyph deck" } },
            war_icon_black_hole       = { name = "Black Hole", text = { "Use the Black Hole in a game" } },
            war_icon_canio            = { name = "Canio", text = { "Win a game with Canio" } },
            war_icon_chicot           = { name = "Chicot", text = { "Win a game with Chicot" } },
            war_icon_perkeo           = { name = "Perkeo", text = { "Win a game with Perkeo" } },
            war_icon_tribuolet        = { name = "Triboulet", text = { "Win a game with Triboulet" } },
            war_icon_yorick           = { name = "Yorick", text = { "Win a game with Yorick" } },
            war_icon_windows_7        = { name = "Windows 7", text = { "Play a 4OAK of 7s with 4 unique suits" } },

            -- Special
            war_icon_bean             = { name = "Bean" },
            war_icon_zaino            = { name = "Zaino" },
            war_icon_thunderedge      = { name = "ThunderEdge" },
            war_icon_doc              = { name = "Doc" },
            war_icon_murphy           = { name = "Murphy" },
            war_icon_soulware         = { name = "Soulware" },
            war_icon_sheila           = { name = "Sheila" },
            war_icon_astra            = { name = "Astra" },
            war_icon_lizie            = { name = "lizie" },
            war_icon_inky             = { name = "Inky" },
            war_icon_revo             = { name = "Revo" },
            war_icon_argel            = { name = "Argel" },
            war_icon_baggute          = { name = "Baggute" },
            war_icon_amolyte          = { name = "Amolyte" },
            war_icon_gabby            = { name = "Gabby" },
            war_icon_willow           = { name = "Willow" },
            war_icon_george_the_rat   = { name = "GeorgeTheRat" },
            war_icon_fir              = { name = "Fir" },
            war_icon_belenos_bear     = { name = "Belenos Bear" },
            war_icon_vagabond         = { name = "Vagabond" },
            war_icon_the_unseen_explosion = { name = "TheUnseenExplosion" },
            war_icon_roffle           = { name = "Roffle" },
        },
        Blind = {},
    },

    misc = {
        dictionary = {
            -- Main menu / navigation
            war_github          = "War Github Page", -- unused currently
            war_kofi            = "War Kofi Page", -- unused currently
            war_discord         = "Join Discord",
            war_single_player   = "Single Player",
            war_practice        = "Practice Mode",
            war_online          = "Online",

            -- Private lobby screens
            war_join_lobby            = "Join Lobby",
            war_create_lobby          = "Create Lobby",
            war_lobby_code_prompt     = "Lobby Code",
            war_paste_code            = "Join From Clipboard",
            war_clipboard_empty       = "No lobby code on the clipboard",
            war_join                  = "Join",

            -- Gamemode / ruleset selection
            war_gamemodes             = "Gamemodes",
            war_rulesets              = "Rulesets",
            war_next                  = "Next",
            war_practice_select       = "SELECT RUN",

            -- Gamemode: Vanilla
            war_gm_vanilla_name   = "Vanilla",
            war_gm_vanilla_desc   = {
                "Standard PvP Balatro.",
                "Boss blinds become PvP rounds",
                "starting from Ante 3.",
                "Score fewer chips to lose a life.",
            },

            -- Gamemode: Attrition
            war_gm_attrition_name = "Attrition",
            war_gm_attrition_desc = {
                "HP replaces lives.",
                "Fail a blind: lose HP based on",
                "how far you missed the target.",
                "PvP: the loser takes HP damage",
                "based on the score gap.",
            },

            -- Gamemode: Peace
            war_gm_peace_name   = "Peace",
            war_gm_peace_desc   = {
                "Team up with other players to",
                "defeat Blinds using a shared deck",
                "(Blinds scale per player)",
            },
            war_opt_peace_scale      = "Scale blind chips (×players)",
            war_opt_peace_sync_deck  = "Sync deck changes",
            war_waiting_shop         = "Waiting for opponent...",
            war_waiting_skip         = "Waiting for opponent to agree...",
            war_peace_failed         = "Both players ran out of hands.",
            war_peace_tip_hands      = "Hands",
            war_peace_tip_discards   = "Discards",
            war_peace_tip_money      = "Money",
            war_peace_st_choosing    = "Choosing a blind",
            war_peace_st_ready_blind = "Ready:",
            war_peace_slot_small     = "Small Blind",
            war_peace_slot_big       = "Big Blind",
            war_peace_slot_boss      = "Boss Blind",
            war_peace_st_blind       = "Playing a hand",
            war_peace_st_shop        = "In the shop",
            war_peace_st_ready_shop  = "Ready to leave the shop",
            war_peace_st_skip        = "Waiting to skip",
            war_peace_st_menu        = "Out of the run",
            war_peace_st_waiting     = "Waiting...",
            war_peace_sync_blind     = "Following your partner's blind.",
            war_peace_skip_cancelled = "Your partner is playing this blind — so are you.",

            -- Ruleset: Standard
            war_rs_standard_name   = "Standard",
            war_rs_standard_desc   = {"Default ruleset.", "No extra restrictions."},

            -- Ruleset: Mini World
            war_rs_weeworld_name   = "Wee World",
            war_rs_weeworld_desc   = {
                "Removes majority of all",
                "Jokers, Consumables, Booster Packs and Tags"
            },

            -- Ruleset: On The Clock
            war_rs_on_the_clock_name = "On The Clock",
            war_rs_on_the_clock_desc = {
                "A persistent timer ticks throughout the match.",
                "Enter or skip a blind to earn more time.",
                "If it runs out, you lose a life and it resets.",
                "Timer pauses during PvP blinds.",
            },

            -- Ruleset: Rushdown
            war_rs_rushdown_name   = "Rushdown",
            war_rs_rushdown_desc   = {
                "All Small and Big Blinds",
                "must be skipped.",
            },

            -- Ruleset: Packaged
            war_rs_packaged_name   = "Packaged",
            war_rs_packaged_desc   = {
                "Shop items become packs of their matching type.",
                "Vouchers are unaffected.",
            },

            -- Ruleset: Jimbo's Christmas
            war_rs_xmas_name   = "Jimbo's Christmas",
            war_rs_xmas_desc   = {
                "Every card has been wrapped up by Jimbo Claus!",
                "All cards are now gift wrapped only to show their price.",
                "Jokers may also show rarity in colour"
            },
                war_rs_xmas_cardName = "Wrapped Present", -- hidden cards
                war_rs_xmas_cardDesc = {
                    "This {C:attention}card{} has been {C:attention}wrapped{}!",
                    "{C:attention}Purchase{} this {C:attention}card{} to", "see what it really is"
                },

            -- Lobby bar buttons
            war_ready                 = "READY",
            war_unready               = "UNREADY",
            war_lobby_settings        = "LOBBY SETTINGS",
            war_deck_stake            = "DECK & STAKE",
            war_players               = "PLAYERS",
            war_code                  = "CODE",
            war_leave                 = "LEAVE",

            -- Lobby status line
            war_status_waiting        = "Waiting for opponent",
            war_status_connected      = "Opponent connected",
            war_version_mismatch      = "Build mismatch - one of you is out of date",
            war_end_board_waiting     = "board loading...",
            war_end_board_empty       = "no jokers",
            war_status_you_ready      = "Waiting for opponent...",
            war_status_opp_ready      = "Opponent is ready!",
            war_status_starting       = "Starting!",
            war_stake                 = "Stake ",

            -- Code popup
            war_code_label            = "Lobby Code",
            war_reveal                = "Click to Reveal",
            war_copy                  = "Copy to Clipboard",

            -- Options popup
            war_host_only             = "Only the host can change settings",
            war_score_new_record      = "New record!",
            war_score_tied            = "Tied your best!",
            war_score_best            = "Best:",
            war_tab_icons_free        = "Default",
            war_tab_icons_achievement = "Achievements",
            war_tab_icons_special     = "Special",
            war_tab_settings          = "Settings",
            war_tab_gameplay          = "Gameplay",
            war_tab_ruleset           = "Ruleset",
            war_tab_bans              = "Bans",
            war_opt_lives             = "Starting Lives",
            war_opt_starting_hp       = "Starting HP",
            war_btn_reset_hp          = "Reset",
            war_opt_timer             = "Timer",
            war_disable_timer         = "Disable Timer",
            war_opt_boss_effects      = "PvP Boss Effects",
            war_opt_pvp_ante          = "PvP Start Ante",
            war_opt_death_round       = "Death on Round Loss",
            war_opt_hide_score        = "Turn Order in PvP",
            war_opt_comeback_gold     = "Comeback Bonus",
            war_opt_showman           = "Showman Effect",
            war_opt_xmas_extra_info   = "Extra Info",
            war_opt_same_deck         = "Same Deck / Stake",
            war_opt_same_seed         = "Same Seed",
            war_opt_fixed_queues      = "Fixed Queues",
            war_cfg_timer_auto        = "Timer Auto Start on Ready Up",

            -- In-run cash-out
            war_comeback_bonus        = "Comeback",

            -- Ruleset bans
            war_bans_title            = "What this ruleset bans",
            war_view_bans             = "VIEW BANS",
            war_options               = "OPTIONS",
            war_practice_options      = "Ruleset Options",
            war_bans_jokers           = "Banned Jokers",
            war_bans_consumables      = "Banned Consumables",
            war_bans_vouchers         = "Banned Vouchers",
            war_bans_enhancements     = "Banned Enhancements",
            war_bans_tags             = "Banned Tags",
            war_bans_blinds           = "Banned Blinds",
            war_bans_none             = "Nothing is banned",

            -- Players popup
            war_players_title         = "Players in Lobby",
            war_role_host             = "Host",
            war_role_guest            = "Guest",
            war_waiting_ellipsis      = "Waiting...",

            -- Connection status indicator
            war_cs_in_lobby           = "In Lobby",
            war_cs_connected          = "Connected",
            war_cs_offline            = "Offline",
            war_cs_label              = "[War] V%s (%s)",

            -- Lobby side panels
            war_panel_players         = "Players",
            war_panel_spectators      = "Spectators",
            war_panel_deck            = "Deck",
            war_panel_stake           = "Stake",
            war_panel_seed            = "Seed",
            war_panel_seed_random     = "Random Seed",
            war_panel_lives_label     = "Lives",
            war_panel_hp_label        = "HP",
            war_panel_timer_off       = "Timer: Off",
            war_panel_timer_label     = "Timer",
            war_timer_off             = "Off",
            war_blind_hurry           = "Opponent is waiting — select the blind!",
            war_timeout_you           = "Timed out! You lost a life.",
            war_timeout_enemy         = "Opponent timed out! They lost a life.",
            war_blind_ready_up        = "Ready Up",
            war_blind_readied         = "Readied!",
            war_panel_challenge       = "Challenge",
            war_select_cap            = "SELECT",
            war_tab_stake             = "Stake",
            war_tab_deck_choice       = "Choose Deck",
            war_end_ante              = "Ante",
            war_end_new_record        = "New Record!",
            war_end_view_mine         = "View My Board",
            war_end_view_opp          = "View Their Board",
            war_end_opponent          = "Opponent",

            -- In-run HUD
            war_hud_lives             = "Lives",
            war_hud_hp                = "HP",
            war_round_timer           = "Timer",
            war_round_paused          = "Paused",
            war_hud_enemy_score       = "Enemy Score",
            war_hud_enemy_hands       = "Enemy Hands ",
            war_life_lost             = "life lost!",
            war_rival_life_lost       = "Rival lost a life",
            war_wait_enemy            = "Waiting for opponent...",

            -- PvP round popup
            war_pvp_waiting           = "Waiting for opponent...",
            war_round_won             = "Round Won!",
            war_round_lost            = "Round Lost!",
            war_you_scored_more       = "Your opponent scored fewer chips.",
            war_you_scored_less       = "Your opponent scored more chips.",
            war_lives_you             = "Your lives: ",
            war_lives_opp             = "Opponent: ",
            war_continue              = "Continue",

            -- End-game popup
            war_defeated_opp          = "You defeated your opponent!",
            war_better_luck           = "Better luck next time.",
            war_back_to_menu          = "Back to Menu",
            war_ok                    = "OK",
            war_skips                 = "Skips Taken",
            war_spent                 = "Money Spent",
            war_jokers                = "Jokers",
            war_consumables           = "Consumables",
            war_vouchers              = "Vouchers",
            war_highest_pvp           = "Best PVP Score",
            war_poker                 = "Poker",
            war_hands                 = "Hands",

            -- Error / info messages
            war_could_not_join        = "Could not join: ",
            war_could_not_create      = "Could not create: ",
            war_disconnected          = "Disconnected from lobby.",
            war_relay_lost            = "Lost connection to relay.",
            war_server_error          = "Server error.",
            war_game_stopped          = "Game stopped.",
            war_promoted_to_host      = "The host left. You are now the host.",
            war_opp_disconnected      = "Opponent disconnected.",
            war_opp_left              = "Opponent left the game.",
            war_opp_forfeit           = "Opponent forfeited - you win the match.",
            war_forfeit               = "Forfeit",
            war_forfeit_confirm       = "Are You Sure?",
            war_peer_disconnected     = "Opponent Disconnected",
            war_reconnecting          = "Reconnecting...",
            war_reconnect_pause       = "Pause Timer",
            war_reconnect_resume      = "Resume Timer",
            war_opp_reconnected       = "Opponent reconnected.",
            war_reconnect_timeout     = "Opponent failed to reconnect - you win the match.",
            war_reconnected           = "Reconnected!",
            war_reconnect_failed      = "Could not reconnect to match.",

            -- Server error codes (see WAR.ERROR_KEYS)
            war_err_missing_fields    = "Missing username or password.",
            war_err_bad_username      = "Invalid username.",
            war_err_username_taken    = "That username is taken.",
            war_err_bad_credentials   = "Wrong username or password.",
            war_err_invalid_token     = "Session expired. Log in again.",
            war_err_no_user           = "Not logged in.",
            war_err_no_lobby          = "Lobby not found.",
            war_err_lobby_full        = "Lobby is full.",
            war_err_mod_data_too_large = "Mod data payload too large (4 KB limit).",

            -- Decksmith compat (compat/decksmith.lua)
            war_compat_ds_missing     = "Your opponent's deck was built with Decksmith. Install Decksmith to play this match.",
            war_compat_ds_protocol    = "Your opponent's Decksmith deck was made by a different version of War.",
            war_compat_ds_invalid     = "Your opponent's Decksmith deck could not be read.",
            war_compat_ds_no_data     = "This match runs a Decksmith deck, but its deck data did not arrive. One of you is on an older build.",

            -- Revo's Vault compat (compat/revosvault.lua)
            war_compat_printer_missing  = "Your opponent's deck is a Revo's Vault printer deck. Install Revo's Vault to play this match.",
            war_compat_printer_no_data  = "This match runs a Revo's Vault printer deck, but the printer did not arrive. One of you is on an older build.",
            war_compat_printer_protocol = "Your opponent's printer pick was made by a different version of War.",

            -- Deck selector
            -- Replaces vanilla "PLAY" button text while WAR._deck_selecting is active.
            war_select                = "SELECT",

            -- Account screens
            war_account_label         = "Account: ",
            war_signed_in_as          = "Signed in as",
            war_not_logged_in         = "Not logged in!",
            war_guest_display_name    = "Guest Player",
            war_manage_account        = "Manage Account",
            war_current_account       = "Current: ",
            war_log_in                = "Log In",
            war_register              = "Register",
            war_log_out               = "Log Out",
            war_close                 = "Close",
            war_create_account        = "Create Account",
            war_username_prompt       = "Username",
            war_password_prompt       = "Password",
            war_confirm_pass_prompt   = "Confirm Password",
            war_logout_confirm        = "Log out of account?",
            war_yes_log_out           = "Yes",
            war_no_stay               = "No",
            war_none                  = "None",
            war_wins                  = "Wins",
            war_losses                = "Losses",
            war_win_percent           = "Win %",
            war_click_to              = "Click to",
            war_customize             = "Customize",
            war_page                  = "Page", -- dont ask
            war_current_icon          = "Current Icon:",

            -- Mod config screens
            war_icon                  = "Icon",
        }
    }
}
