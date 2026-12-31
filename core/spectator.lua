-- core/spectator.lua

local S = {}
WAR.SPECTATOR = S

local ffi = require("ffi")

local panes, sdl = {}, nil
local linear_stretch
local watching, pending = false, false
local next_pull, deadline = 0, 0
local capture_until, next_ack = 0, 0
local ready_frames, ack = {}, {}
local capture_targets, pack_shader = {}, nil
local main_window, filter_events, exit_requested
local main_hidden = false
local panes_by_id = {}

local lobby, lobby_preview, return_requested, claim_requested, switching
local slot_bounds = {}
local roster_code, roster_names, own_roster_row

function S.viewer_names(code)
    if code == roster_code then return roster_names or {} end
    return {}
end

local resolutions = {3840, 3200, 2560, 1920, 1600, 1280, 960, 720, 480}
local capture_width = 960
local retry_width_at = {}
local encode = WAR.load("core/spectator_encode.lua")
local decode = WAR.load("core/spectator_decode.lua")
local encoder, input, output, pending_frame, last_draw
local frames_in_flight = 0

-- Use H.264 only when every spectator can decode it.
local stream_codec, h264_failed, h264_ready, force_key = "lz4", false, nil, false
local nv12_targets, y_shader, uv_shader = {}, nil, nil
local viewer_h264, mf_code
local watch_token, second_link = nil, false

-- Lower bitrates smear card text against the moving background.
local h264_bitrates = {
    [960] = 8e6, [1280] = 14e6, [1600] = 18e6, [1920] = 22e6,
    [2560] = 30e6, [3200] = 36e6, [3840] = 40e6,
}

local function mf_source()
    mf_code = mf_code or (SMODS.NFS or NFS).read(WAR.ROOT .. "core/spectator_mf.lua")
    return mf_code
end

-- Keep a faster client from crowding out the other player's stream.
local capture_period, next_capture = 1/70, 0
local sync_cache, worker_failed = {}, false
local shader_step
local roles = {"host", "guest"}
local pending_byte_limit = 24 * 1024 * 1024

local place_panes
local pane_serial = 0
if ffi.os == "Linux" then
    if os.getenv("HYPRLAND_INSTANCE_SIGNATURE") then
        local function shell_arg(value)
            return "'" .. value:gsub("'", "'\\''") .. "'"
        end

        place_panes = function(layout)
            local args = {
                "unset LD_PRELOAD LD_LIBRARY_PATH; python3",
                shell_arg(WAR.ROOT .. "core/spectator_hyprland.py"),
                shell_arg(layout[1].output or "")
            }
            for _, pane in ipairs(layout) do
                args[#args+1] = shell_arg(pane.title)
            end
            os.execute(table.concat(args, " ") .. " </dev/null &")
        end
    elseif os.getenv("KDE_FULL_SESSION") == "true"
        or (os.getenv("XDG_CURRENT_DESKTOP") or ""):upper():find("KDE", 1, true) then
        WAR.load("core/spectator_kwin.lua")
        place_panes = WAR.place_kwin_panes
    end
    if place_panes then ffi.cdef("int getpid(void);") end
end

-- Windows 11 can throttle timers when the panes cover the game.
-- https://learn.microsoft.com/windows/win32/api/processthreadsapi/nf-processthreadsapi-setprocessinformation
if ffi.os == "Windows" then
    pcall(function()
        ffi.cdef[[
            typedef struct { unsigned long Version, ControlMask, StateMask; } WarPowerThrottling;
            void* GetCurrentProcess(void);
            int SetProcessInformation(void*, int, void*, unsigned long);
        ]]
        local state = ffi.new("WarPowerThrottling", 1, 0x1 + 0x4, 0) -- execution speed + timer resolution
        ffi.C.SetProcessInformation(ffi.C.GetCurrentProcess(), 4, state, ffi.sizeof(state))
    end)
end

local linux_gl = ffi.os == "Linux"
if linux_gl then WAR.load("core/spectator_gl.lua") end

local function backend()
    if sdl then return end
    ffi.cdef[[
        typedef struct { unsigned int format; void *palette; unsigned char bits, bytes; } WarPixelFormat;
        typedef struct { unsigned int flags; WarPixelFormat *format; } WarSurface;
        void* SDL_CreateWindow(const char*,int,int,int,int,unsigned int);
        void SDL_DestroyWindow(void*);
        void* SDL_GetWindowSurface(void*);
        void* SDL_CreateRGBSurfaceFrom(void*,int,int,int,int,unsigned int,unsigned int,unsigned int,unsigned int);
        int SDL_UpperBlitScaled(void*,const void*,void*,const void*);
        int SDL_UpdateWindowSurface(void*);
        void SDL_FreeSurface(void*);
        void* SDL_CreateRGBSurfaceWithFormat(unsigned int,int,int,int,unsigned int);
        void* SDL_CreateRGBSurfaceWithFormatFrom(void*,int,int,int,int,unsigned int);
        int SDL_SoftStretchLinear(void*,const void*,void*,const void*);
        int SDL_UpperBlit(void*,const void*,void*,void*);
        int SDL_FillRect(void*,const void*,unsigned int);
        void SDL_GetClipRect(void*, int*);
        int SDL_GetWindowDisplayIndex(void*);
        const char* SDL_GetDisplayName(int);
        int SDL_GetDisplayBounds(int,int*);
        int SDL_GetDisplayUsableBounds(int,int*);
        void* SDL_GL_GetCurrentWindow(void);
        void* SDL_GL_GetCurrentContext(void);
        void* SDL_GL_CreateContext(void*);
        void SDL_GL_DeleteContext(void*);
        int SDL_GL_MakeCurrent(void*,void*);
        void* SDL_GL_GetProcAddress(const char*);
        void SDL_GL_GetDrawableSize(void*,int*,int*);
        int SDL_GL_SetSwapInterval(int);
        void SDL_GL_SwapWindow(void*);
        const char* SDL_GetError(void);
        void SDL_HideWindow(void*);
        void SDL_ShowWindow(void*);
        void SDL_RaiseWindow(void*);
        unsigned int SDL_GetWindowID(void*);
        void SDL_GetWindowSize(void*, int*, int*);
        void SDL_SetWindowMinimumSize(void*, int, int);
        void SDL_PumpEvents(void);
        typedef int (*WarPaneFilter)(void*, void*);
        void SDL_FilterEvents(WarPaneFilter, void*);
        void SDL_SetWindowTitle(void*,const char*);
        typedef struct { const char* name; uint32_t flags; uint32_t num_texture_formats; uint32_t texture_formats[16]; int max_texture_width, max_texture_height; } WarRendererInfo;
        void* SDL_CreateRenderer(void*,int,uint32_t);
        void SDL_DestroyRenderer(void*);
        int SDL_GetRendererInfo(void*,WarRendererInfo*);
        int SDL_GetRendererOutputSize(void*,int*,int*);
        void* SDL_CreateTexture(void*,uint32_t,int,int,int);
        void SDL_DestroyTexture(void*);
        int SDL_UpdateTexture(void*,const int*,const void*,int);
        int SDL_UpdateNVTexture(void*,const int*,const uint8_t*,int,const uint8_t*,int);
        int SDL_SetTextureScaleMode(void*,int);
        int SDL_SetRenderDrawColor(void*,uint8_t,uint8_t,uint8_t,uint8_t);
        int SDL_RenderClear(void*);
        int SDL_RenderCopy(void*,void*,const int*,const int*);
        void SDL_RenderPresent(void*);
        const char* SDL_GetHint(const char*);
        int SDL_SetHint(const char*,const char*);
        void SDL_SetYUVConversionMode(int);
    ]]
    if ffi.os == "Linux" then
        local ok, main = pcall(function() return ffi.C.SDL_GL_GetCurrentWindow() end)
        if ok and main ~= nil then sdl = ffi.C; return end
    end
    for _, name in ipairs({"SDL2", "libSDL2-2.0.so.0", "libSDL2-2.0.0.dylib"}) do
        local ok, lib = pcall(ffi.load, name)
        if ok and lib.SDL_GL_GetCurrentWindow() ~= nil then sdl = lib; break end
    end
    assert(sdl, "SDL2 unavailable")
end

-- Closing a pane should leave the room without quitting Balatro.
local function install_controls()
    if filter_events then return end
    local function filter(_, event)
        -- Offsets for SDL2 window, keyboard and mouse events.
        -- https://github.com/libsdl-org/SDL/blob/SDL2/include/SDL_events.h
        local fields = ffi.cast("const uint32_t*", event)
        local kind = fields[0]
        if kind ~= 0x200 and not (kind >= 0x300 and kind <= 0x305)
            and not (kind >= 0x400 and kind <= 0x403) then return 1 end
        local pane = panes_by_id[tonumber(fields[2])]
        if not pane then return 1 end
        local bytes = ffi.cast("const uint8_t*", event)
        if kind == 0x200 then
            local action = bytes[12]
            if action == 14 then exit_requested = true end -- SDL_WINDOWEVENT_CLOSE
            if action == 3 or action == 5 or action == 6 or action == 9 then
                pane.redraw = true -- exposed, resized, size changed or restored
            end
        elseif kind == 0x402 and bytes[16] == 1 and lobby and not lobby.playing and pane.frame_rect then
            local rect = pane.frame_rect
            -- Slot bounds are relative to the video inside the window.
            local x = (tonumber(fields[5]) * pane.w / pane.size[0] - rect[0]) / rect[2]
            local y = (tonumber(fields[6]) * pane.h / pane.size[1] - rect[1]) / rect[3]
            for slot, box in pairs(pane.slots or {}) do
                if x >= box[1] and x <= box[3] and y >= box[2] and y <= box[4] then
                    if slot == "spectators" then
                        return_requested = true
                    elseif slot == "guest" and lobby.seats.host and not lobby.seats.guest then
                        claim_requested = true
                    end
                end
            end
        elseif kind == 0x300 and fields[5] == 108 and lobby and not lobby.playing then
            return_requested = true -- L opens the lobby
        elseif kind == 0x300 and fields[5] == 27 then
            exit_requested = true -- Escape
        end
        return 0
    end
    jit.off(filter, true)
    filter_events = ffi.cast("WarPaneFilter", filter)
    local pump = love.event.pump
    local function pump_panes(...)
        if main_window then
            sdl.SDL_PumpEvents()
            sdl.SDL_FilterEvents(filter_events, nil)
            if exit_requested then
                G.FUNCS.war_stop_watch()
            elseif return_requested then
                G.FUNCS.war_watch_lobby()
            elseif claim_requested then
                claim_requested = nil
                G.FUNCS.war_take_guest()
            end
        end
        return pump(...)
    end
    jit.off(pump_panes, true)
    love.event.pump = pump_panes
end

local function title(role, live, name)
    return "War - " .. (name or (role == "host" and "Host" or "Guest"))
        .. (live and "" or " (waiting)")
        .. (lobby and not lobby.playing and "  |  L: lobby" or "")
        .. "  |  Esc or close to leave"
end

local function update_title(role, pane)
    if not pane.placement_until then
        local caption = title(role, pane.live, pane.name)
        sdl.SDL_SetWindowTitle(pane.window, pane.stats and caption .. "  |  " .. pane.stats or caption)
    end
end

local function stop_h264(pane)
    if pane.h264 then
        pane.h264.input:clear()
        pane.h264.input:push(false)
    end
    pane.h264 = nil
end

local function stop_decoder(pane)
    if pane.decoder then
        pane.decoder.input:clear()
        for _ = 1, #pane.decoder.threads do pane.decoder.input:push(false) end
        pane.decoder = nil
    end
end

local function add_decoder_thread(d)
    local thread = love.thread.newThread(d.program)
    thread:start(d.input, d.ready, d.recycle)
    d.threads[#d.threads+1] = thread
end

local function start_decoder()
    local code = (SMODS.NFS or NFS).read(WAR.ROOT .. "core/spectator_decode.lua")
    local d = {
        program = love.filesystem.newFileData(code, "war-spectator-decode.lua"),
        threads = {}, inflight = {}, completed = {}, next_id = 0,
        input   = love.thread.newChannel(),
        ready   = love.thread.newChannel(),
        recycle = love.thread.newChannel(),
    }
    add_decoder_thread(d)
    return d
end

local function destroy_pane(pane)
    stop_decoder(pane)
    stop_h264(pane)
    if pane.texture ~= nil then sdl.SDL_DestroyTexture(pane.texture) end
    if pane.renderer ~= nil then sdl.SDL_DestroyRenderer(pane.renderer) end
    if pane.context ~= nil then sdl.SDL_GL_DeleteContext(pane.context) end
    if pane.rgba then sdl.SDL_FreeSurface(pane.rgba) end
    if pane.scaled then sdl.SDL_FreeSurface(pane.scaled) end
    sdl.SDL_DestroyWindow(pane.window)
end

-- Use D3D11 for scaling and conversion without waiting for vsync.
-- https://wiki.libsdl.org/SDL2/SDL_CreateRenderer
local function create_renderer(win)
    if os.getenv("WAR_PANE_SURFACE") == "1" then return nil end
    local ok, renderer = pcall(function()
        local old = sdl.SDL_GetHint("SDL_RENDER_DRIVER")
        old = old ~= nil and ffi.string(old) or nil
        sdl.SDL_SetHint("SDL_RENDER_DRIVER", "direct3d11")
        -- Match the BT.601 conversion in the capture shader.
        sdl.SDL_SetYUVConversionMode(1)
        local r = sdl.SDL_CreateRenderer(win, -1, 0x2) -- accelerated, no vsync
        sdl.SDL_SetHint("SDL_RENDER_DRIVER", old or "")
        if r == nil then return nil end
        local info = ffi.new("WarRendererInfo")
        if sdl.SDL_GetRendererInfo(r, info) ~= 0 or ffi.string(info.name) ~= "direct3d11" then
            sdl.SDL_DestroyRenderer(r)
            return nil
        end
        return r
    end)
    if not ok then WAR.log("[WAR] Spectator renderer: " .. tostring(renderer)) end
    return ok and renderer or nil
end

local function pane_texture(pane, format, w, h)
    if pane.texture ~= nil and pane.texture_format == format and pane.texture_w == w and pane.texture_h == h then
        return pane.texture
    end
    if pane.texture ~= nil then sdl.SDL_DestroyTexture(pane.texture) end
    pane.texture = sdl.SDL_CreateTexture(pane.renderer, format, 1, w, h) -- streaming
    if pane.texture == nil then return nil end
    sdl.SDL_SetTextureScaleMode(pane.texture, 1) -- linear
    pane.texture_format, pane.texture_w, pane.texture_h = format, w, h
    return pane.texture
end

local function close_panes()
    if main_hidden then sdl.SDL_ShowWindow(main_window) end
    main_hidden = false
    for _, pane in pairs(panes) do destroy_pane(pane) end
    if main_window then sdl.SDL_RaiseWindow(main_window) end
    main_window, exit_requested, panes_by_id = nil, false, {}
    panes, ready_frames, ack = {}, {}, {}
    return_requested, claim_requested = false, nil
end

local function stop_encoder()
    if input then input:push(false) end
    encoder, input, output, pending_frame, frames_in_flight, last_draw = nil, nil, nil, nil, 0, nil
    next_capture = 0
    sync_cache, retry_width_at = {}, {}
end

function S.reset()
    stop_encoder()
    WAR.NET.set_watch_token(nil)
    watch_token, second_link = nil, false
    close_panes()
    lobby, lobby_preview, switching = nil, false, nil
    capture_until = 0
    retry_width_at = {}
    watching, pending = false, false
end

local function start_encoder()
    local script = (SMODS.NFS or NFS).read(WAR.ROOT .. "core/spectator_encode.lua")
    local thread = love.thread.newThread(love.filesystem.newFileData(script, "war-spectator-encode.lua"))
    local incoming, outgoing = love.thread.newChannel(), love.thread.newChannel()
    thread:start(incoming, outgoing, mf_source())
    encoder, input, output = thread, incoming, outgoing
end

local previous_quit = love.quit
function love.quit(...)
    if previous_quit and previous_quit(...) then return true end
    for _, pane in pairs(panes) do stop_decoder(pane); stop_h264(pane) end
    stop_encoder()
end

local function open_panes(names)
    backend()
    if not linux_gl and linear_stretch == nil then
        local ok, fn = pcall(function() return sdl.SDL_SoftStretchLinear end)
        linear_stretch = ok and fn or false
    end
    install_controls()
    local main = main_window or sdl.SDL_GL_GetCurrentWindow()
    assert(main ~= nil, "Could not locate the Balatro window")
    local bounds = ffi.new("int[4]")
    local display = math.max(0, sdl.SDL_GetWindowDisplayIndex(main))
    if sdl.SDL_GetDisplayUsableBounds(display, bounds) ~= 0 and sdl.SDL_GetDisplayBounds(display, bounds) ~= 0 then
        bounds[2], bounds[3] = love.window.getDesktopDimensions(display+1)
    end
    -- Host on the left. Keep the layout in sync with pane_rect in spectator_hyprland.py
    -- and placePanes in spectator_kwin.lua.
    -- https://wiki.libsdl.org/SDL2/SDL_GetDisplayUsableBounds
    local w = math.floor(bounds[2] / 2) - 16
    local h = math.min(bounds[3] - 100, math.floor(w * 9 / 16))
    local layout = {}
    for i, role in ipairs(roles) do
        local occupied = not lobby or lobby.seats[role]
        local pane = panes[role]
        if occupied and not pane then
            local name = names and names[role]
            local x, y = bounds[0]+8+(i-1)*(w+16), bounds[1]+40
            local caption = title(role, false, name)
            if place_panes then
                pane_serial = pane_serial + 1
                -- The compositor uses this title to tell clients apart.
                caption = string.format("War pane %d-%d-%s", ffi.C.getpid(), pane_serial, role)
                local output = sdl.SDL_GetDisplayName(display)
                layout[#layout+1] = {
                    title = caption, role = role,
                    output = output ~= nil and ffi.string(output) or nil
                }
            end
            local win = sdl.SDL_CreateWindow(caption, x, y, w, h, linux_gl and 0x26 or 0x24)
            assert(win ~= nil, "Could not open " .. role .. " window")
            panes[role] = {
                window = win, name = name, w = w, h = h,
                size = ffi.new("int[2]"), clip = ffi.new("int[4]")
            }
            if place_panes then panes[role].placement_until = love.timer.getTime() + 4 end
            panes_by_id[tonumber(sdl.SDL_GetWindowID(win))] = panes[role]
            sdl.SDL_SetWindowMinimumSize(win, 240, 135)
            if not linux_gl then panes[role].renderer = create_renderer(win) end
        elseif not occupied and pane then
            panes_by_id[tonumber(sdl.SDL_GetWindowID(pane.window))] = nil
            destroy_pane(pane)
            panes[role], ready_frames[role] = nil, nil
        end
    end
    if not next(panes) then
        close_panes()
        lobby_preview = false
    elseif not main_window then
        main_window = main
    end
    if #layout > 0 then
        local ok, err = pcall(place_panes, layout)
        if not ok then WAR.log("[WAR] Could not position spectator panes: " .. tostring(err)) end
    end
end

function S.track_slot(node, slot)
    if not node then return end
    local draw = node.draw_self
    function node:draw_self(...)
        if capture_until > love.timer.getTime() and self.states.visible and not G.OVERLAY_MENU and not G.screenwipe then
            prep_draw(self, 1)
            local x1, y1 = love.graphics.transformPoint(0, 0)
            local x2, y2 = love.graphics.transformPoint(self.VT.w, self.VT.h)
            love.graphics.pop()
            slot_bounds[slot] = {x1, y1, x2, y2, draw=G.FRAMES.DRAW}
        end
        return draw(self, ...)
    end
end

local function frame_slots(width, height, scale, sw)
    if WAR.GAME.active or not WAR.LOBBY.code or G.OVERLAY_MENU or G.screenwipe then return end
    local slots = {}
    local pad = (width-sw*scale)/2
    for slot, box in pairs(slot_bounds) do
        if box.draw == G.FRAMES.DRAW then
            slots[slot] = {(pad+box[1]*scale)/width, box[2]*scale/height,
                           (pad+box[3]*scale)/width, box[4]*scale/height}
        end
    end
    return slots
end

local function blit_frame(pane, src, dest, rect, w, h)
    local dw, dh = rect[2], rect[3]
    if linear_stretch and (dw ~= w or dh ~= h) then
        local argb8888 = 0x16362004
        local format = ffi.cast("WarSurface*", dest).format
        local target_format = format.bytes == 4 and tonumber(format.format) or argb8888
        if pane.rgba == nil or pane.rw ~= w or pane.rh ~= h or pane.rgb_format ~= target_format then
            if pane.rgba then sdl.SDL_FreeSurface(pane.rgba) end
            pane.rgba = sdl.SDL_CreateRGBSurfaceWithFormat(0, w, h, 32, target_format)
            pane.rw, pane.rh, pane.rgb_format = w, h, target_format
        end
        if pane.rgba ~= nil and sdl.SDL_UpperBlit(src, nil, pane.rgba, nil) == 0 then
            if format.bytes == 4 and linear_stretch(pane.rgba, nil, dest, rect) == 0 then return true end
            if pane.scaled == nil or pane.dw ~= dw or pane.dh ~= dh or pane.scaled_format ~= target_format then
                if pane.scaled ~= nil then sdl.SDL_FreeSurface(pane.scaled) end
                pane.scaled = sdl.SDL_CreateRGBSurfaceWithFormat(0, dw, dh, 32, target_format)
                pane.dw, pane.dh, pane.scaled_format = dw, dh, target_format
            end
            if pane.scaled ~= nil and linear_stretch(pane.rgba, nil, pane.scaled, nil) == 0 then
                return sdl.SDL_UpperBlit(pane.scaled, nil, dest, rect) == 0
            end
        end
    end
    return sdl.SDL_UpperBlitScaled(src, nil, dest, rect) == 0
end

local function upload(pane, msg, w, h)
    if msg.nv12 and msg.stride and msg.rows then
        local texture = pane_texture(pane, 0x3231564E, w, h) -- NV12
        if texture ~= nil then
            local y = ffi.cast("const uint8_t*", msg.nv12:getFFIPointer())
            if sdl.SDL_UpdateNVTexture(texture, nil, y, msg.stride, y+msg.stride*msg.rows, msg.stride) == 0 then return true end
        end
    end
    local bytes = msg.raw
    if not bytes and (msg.nv12 or (msg.pixels and #msg.pixels > 0)) then
        local ok, raw = pcall(decode, msg)
        if ok then bytes = raw end
    end
    if not bytes or bytes:getSize() ~= w*h*2 then return false end
    msg.raw, msg.pixels = bytes, nil
    local texture = pane_texture(pane, 0x15151002, w, h) -- RGB565
    return texture ~= nil and sdl.SDL_UpdateTexture(texture, nil, bytes:getFFIPointer(), w*2) == 0
end

-- Keep the lobby visible until the first frame is on screen.
local function show_pane(pane)
    if not main_window or main_hidden then return end
    sdl.SDL_HideWindow(main_window)
    sdl.SDL_RaiseWindow(pane.window)
    main_hidden = true
end

local function paint_gpu(role, pane, msg)
    local r = pane.renderer
    sdl.SDL_GetRendererOutputSize(r, pane.clip+2, pane.clip+3)
    local ow, oh = pane.clip[2], pane.clip[3]
    if ow <= 0 or oh <= 0 or pane.size[0] <= 0 or pane.size[1] <= 0 then return end
    local needs_redraw = pane.w ~= ow or pane.h ~= oh or pane.redraw
    pane.w, pane.h, pane.redraw = ow, oh, false
    pane.slots, pane.frame_rect = nil, nil
    local live = false
    local w, h = msg.width or 480, tonumber(msg.height) or 0
    if type(w) == "number" and w >= 480 and w <= 3840 and w%2 == 0 and h >= 1 and h <= math.min(2160, w*0.75)
        and upload(pane, msg, w, h) then
        local scale = math.min(ow/w, oh/h)
        local w2, h2 = math.floor(scale*w), math.floor(scale*h)
        local rect = ffi.new("int[4]", {math.floor((ow-w2)/2), math.floor((oh-h2)/2), w2, h2})
        sdl.SDL_SetRenderDrawColor(r, 0, 0, 0, 255)
        sdl.SDL_RenderClear(r)
        live = sdl.SDL_RenderCopy(r, pane.texture, nil, rect) == 0
        if live then pane.slots, pane.frame_rect = msg.slots, rect end
    end
    if not live then
        if pane.live == false and not needs_redraw then return end
        sdl.SDL_SetRenderDrawColor(r, 0, 0, 0, 255)
        sdl.SDL_RenderClear(r)
    end
    if pane.live ~= live then
        pane.live = live
        update_title(role, pane)
    end
    sdl.SDL_RenderPresent(r)
    if live then show_pane(pane) end
    return live
end

local function paint(role, msg)
    local pane = panes[role]
    if not pane then return end
    if pane.last_frame ~= msg and pane.last_frame and pane.last_frame.scaled and pane.decoder then
        pane.decoder.recycle:push(pane.last_frame.scaled)
        pane.last_frame.scaled = nil
    end
    pane.last_frame = msg
    sdl.SDL_GetWindowSize(pane.window, pane.size, pane.size+1)
    if pane.renderer ~= nil then return paint_gpu(role, pane, msg) end
    local dest
    if linux_gl then
        sdl.SDL_GL_GetDrawableSize(pane.window, pane.clip+2, pane.clip+3)
    else
        dest = sdl.SDL_GetWindowSurface(pane.window)
        if dest == nil then return end
        local format = ffi.cast("WarSurface*", dest).format
        pane.surface_format = format.bytes == 4 and tonumber(format.format) or nil
        sdl.SDL_GetClipRect(dest, pane.clip)
    end
    if pane.clip[2] <= 0 or pane.clip[3] <= 0 or pane.size[0] <= 0 or pane.size[1] <= 0 then return end
    local needs_redraw = pane.w ~= pane.clip[2] or pane.h ~= pane.clip[3] or pane.redraw
    pane.w, pane.h, pane.redraw = pane.clip[2], pane.clip[3], false
    pane.slots, pane.frame_rect = nil, nil
    local h = tonumber(msg.height) or 0
    local live = false
    local w = msg.width or 480
    if type(w) ~= "number" or w < 480 or w > 3840 or w%2 ~= 0 then return end
    if h >= 1 and h <= math.min(2160, w*0.75) and (msg.raw or msg.nv12 or #msg.pixels > 0) then
        local bytes = msg.raw
        local scale = math.min(pane.w/w, pane.h/h)
        local w2, h2 = math.floor(scale*w), math.floor(scale*h)
        local prepared = not linux_gl and msg.scaled and msg.scaled_w == w2 and msg.scaled_h == h2
            and msg.surface_format == pane.surface_format
        if not bytes and not prepared then
            local ok, raw = pcall(decode, msg)
            if not ok or not raw then return end
            bytes = raw
        end
        if prepared or bytes:getSize() == w*h*2 then
            if bytes then msg.raw, msg.pixels = bytes, nil end
            local rect = ffi.new("int[4]", {(pane.w-w2)/2, (pane.h-h2)/2, w2, h2})
            if linux_gl then
                S.present_gl(sdl, pane, bytes:getFFIPointer(), w, h, rect)
                live = true
            else
                if needs_redraw or pane.height ~= h or pane.width ~= w then sdl.SDL_FillRect(dest, nil, 0) end
                pane.height, pane.width = h, w
                if prepared then
                    local src = sdl.SDL_CreateRGBSurfaceWithFormatFrom(msg.scaled:getFFIPointer(), w2, h2, 32, w2*4, msg.surface_format)
                    if src ~= nil then
                        live = sdl.SDL_UpperBlit(src, nil, dest, rect) == 0
                        sdl.SDL_FreeSurface(src)
                    end
                end
                if not live and bytes then
                    local src = sdl.SDL_CreateRGBSurfaceFrom(bytes:getFFIPointer(), w, h, 16, w*2, 0xf800, 0x7e0, 0x1f, 0)
                    if src ~= nil then
                        live = blit_frame(pane, src, dest, rect, w, h)
                        sdl.SDL_FreeSurface(src)
                    end
                end
            end
            if live then pane.slots, pane.frame_rect = msg.slots, rect end
        end
    end
    if not live then
        if pane.live == false and not needs_redraw then return end
        if linux_gl then S.present_gl(sdl, pane) else sdl.SDL_FillRect(dest, nil, 0) end
    end
    if pane.live ~= live then
        pane.live = live
        update_title(role, pane)
    end
    local presented = linux_gl or sdl.SDL_UpdateWindowSurface(pane.window) == 0
    if presented and live then show_pane(pane) end
    return presented and live
end

local function send_capture(source, sw, sh, width)
    local scale = math.min(width/sw, math.min(2160, width*0.75)/sh)
    local height = math.max(1, math.floor(sh*scale))
    local target = capture_targets[width]
    if not target or target:getHeight() ~= height then
        target = love.graphics.newCanvas(width/2, height, { format = "rgba8", dpiscale = 1 })
        capture_targets[width] = target
    end
    if not pack_shader then
        -- Pack two RGB565 pixels into each RGBA texel, low byte first.
        pack_shader = love.graphics.newShader([[
            extern number halfStep;
            vec2 pack565(vec3 color) {
                vec3 q = floor(clamp(color, 0.0, 1.0) * vec3(31.0, 63.0, 31.0) + 0.5);
                return vec2(mod(q.g, 8.0)*32.0+q.b, q.r*8.0+floor(q.g/8.0))/255.0;
            }
            vec4 effect(vec4 tint, Image tex, vec2 uv, vec2 screen) {
                vec2 dx = vec2(halfStep, 0.0);
                return vec4(pack565(Texel(tex, uv-dx).rgb), pack565(Texel(tex, uv+dx).rgb));
            }
        ]])
    end
    local step = 0.5/(sw*scale)
    if step ~= shader_step then pack_shader:send("halfStep", step); shader_step = step end
    love.graphics.push("all")
    love.graphics.setCanvas(target)
    love.graphics.origin()
    love.graphics.setShader(pack_shader)
    love.graphics.setBlendMode("replace", "premultiplied")
    love.graphics.setScissor()
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.draw(source, (width-sw*scale)/4, 0, 0, scale/2, scale)
    love.graphics.pop()
    local image = target:newImageData()
    local frame = {
        width = width, height = height, image = image,
        time  = love.timer.getTime(),
        slots = frame_slots(width, height, scale, sw),
    }
    if not encoder and not worker_failed then
        local ok, err = pcall(start_encoder)
        if not ok then
            worker_failed = true
            WAR.log("[WAR] Spectator encoder: " .. tostring(err))
        end
    end
    if encoder then
        input:push(frame)
        image:release()
        frames_in_flight = frames_in_flight + 1
    else
        pending_frame = encode(frame, sync_cache)
    end
end

local function use_h264()
    if stream_codec ~= "h264" or h264_failed or worker_failed then return false end
    if h264_ready == nil then
        local formats = love.graphics.getCanvasFormats and love.graphics.getCanvasFormats() or {}
        h264_ready = ffi.os == "Windows" and formats.r8 == true and formats.rg8 == true
    end
    return h264_ready
end

-- The capture shaders write the Y and UV planes of limited-range BT.601 NV12.
local function send_capture_h264(source, sw, sh, width)
    local scale = math.min(width/sw, math.min(2160, width*0.75)/sh)
    local height = math.max(2, math.floor(sh*scale/2)*2)
    local t = nv12_targets[width]
    if not t or t.height ~= height then
        t = {
            height = height,
            y      = love.graphics.newCanvas(width, height, { format = "r8", dpiscale = 1 }),
            uv     = love.graphics.newCanvas(width/2, height/2, { format = "rg8", dpiscale = 1 }),
        }
        nv12_targets[width] = t
    end
    if not y_shader then
        y_shader = love.graphics.newShader([[
            vec4 effect(vec4 tint, Image tex, vec2 uv, vec2 screen) {
                vec3 c = Texel(tex, uv).rgb;
                return vec4(16.0/255.0 + dot(c, vec3(0.257, 0.504, 0.098)), 0.0, 0.0, 1.0);
            }
        ]])
        uv_shader = love.graphics.newShader([[
            vec4 effect(vec4 tint, Image tex, vec2 uv, vec2 screen) {
                vec3 c = Texel(tex, uv).rgb;
                return vec4(0.5 + dot(c, vec3(-0.148, -0.291, 0.439)), 0.5 + dot(c, vec3(0.439, -0.368, -0.071)), 0.0, 1.0);
            }
        ]])
    end
    local x = (width-sw*scale)/2
    love.graphics.push("all")
    love.graphics.origin()
    love.graphics.setBlendMode("replace", "premultiplied")
    love.graphics.setScissor()
    love.graphics.setCanvas(t.y)
    love.graphics.clear(16/255, 0, 0, 1)
    love.graphics.setShader(y_shader)
    love.graphics.draw(source, x, 0, 0, scale, scale)
    love.graphics.setCanvas(t.uv)
    love.graphics.clear(0.5, 0.5, 0, 1)
    love.graphics.setShader(uv_shader)
    love.graphics.draw(source, x/2, 0, 0, scale/2, scale/2)
    love.graphics.pop()
    local frame = {
        width = width, height = height,
        y = t.y:newImageData(), uv = t.uv:newImageData(),
        time      = love.timer.getTime(),
        bitrate   = h264_bitrates[width] or 15e6,
        force_key = force_key or nil,
        slots     = frame_slots(width, height, scale, sw),
    }
    force_key = false
    if not encoder then
        local ok, err = pcall(start_encoder)
        if not ok then
            worker_failed = true
            WAR.log("[WAR] Spectator encoder: " .. tostring(err))
        end
    end
    local y, uv = frame.y, frame.uv
    if encoder then
        input:push(frame)
        frames_in_flight = frames_in_flight + 1
    else
        h264_failed = true
    end
    y:release(); uv:release()
end

-- Capture before the CRT effect so card text stays sharp.
local function capture_sharp()
    local source = G.CANVAS
    local sw, sh = source:getDimensions()
    local native_w = source:getPixelDimensions()
    local first_width_index = #resolutions
    for i, width in ipairs(resolutions) do
        if width <= capture_width then
            first_width_index = i
            if width <= native_w or not resolutions[i + 1] or resolutions[i + 1] < native_w then
                break
            end
        end
    end
    local now = love.timer.getTime()
    for i = first_width_index, #resolutions do
        local width = resolutions[i]
        local retry_at = retry_width_at[width]
        if not retry_at or now >= retry_at then
            if use_h264() then
                send_capture_h264(source, sw, sh, width)
            else
                send_capture(source, sw, sh, width)
            end
            return
        end
    end
end

local function leave()
    WAR.NET.send({ action="unwatch" })
    S.reset()
end

local function seat_request(action, role)
    local version, smods = WAR.mod_versions()
    WAR.NET.send({ action=action, seat=role, stream=1, codec="lz4",
                   mod_version = version, smods_version = smods,
                   pfp = WAR.AVATAR and WAR.AVATAR.selected or "default" })
end

function G.FUNCS.war_give_up_seat()
    if WAR.LOBBY.code and not WAR.GAME.active then
        switching = WAR.LOBBY.code
        seat_request("giveUpSeat")
    end
end

function G.FUNCS.war_take_guest() seat_request("takeSeat", "guest") end

local function show_roster()
    local rows = {}
    local function label(text)
        return { n=G.UIT.R, config={ align="cm" }, nodes={
            { n=G.UIT.T, config={ text=text, scale=0.4, colour=G.C.WHITE }},
        }}
    end

    rows[1] = label("Spectating lobby " .. lobby.code)
    for _, role in ipairs(roles) do
        local name = lobby.seats[role]
        local seat = role == "host" and "Host" or "Guest"
        if name then
            rows[#rows+1] = label(seat .. " - " .. name .. (lobby[role .. "_ready"] and " (ready)" or ""))
        elseif role == "guest" and lobby.seats.host then
            rows[#rows+1] = UIBox_button({ label={"Take open " .. seat .. " seat"},
                                           button="war_take_" .. role, minw=5 })
        else
            rows[#rows+1] = label(seat .. " - waiting")
        end
    end
    rows[#rows+1] = label("Spectators: " .. lobby.viewers)
    local names = {}
    for i, name in ipairs(S.viewer_names(lobby.code)) do
        names[i] = i == own_roster_row and (name .. " (you)") or name
    end
    if #names > 3 then
        rows[#rows+1] = create_option_cycle({
            options = names, current_option = own_roster_row or 1,
            no_pips = true, w = 5, scale = 0.8, colour = G.C.GREY,
        })
    else
        for _, name in ipairs(names) do rows[#rows+1] = label(name) end
    end
    if lobby.seats.host or lobby.seats.guest then
        rows[#rows+1] = UIBox_button({ label={"Spectate room"}, button="war_preview_lobby", minw=5 })
    end
    WAR.UI.open_instant(create_UIBox_generic_options({ back_func="war_stop_watch", contents=rows }))
end

function G.FUNCS.war_watch_lobby()
    close_panes()
    lobby_preview = false
    show_roster()
end

local function display_panes(names)
    local ok, err = pcall(open_panes, names)
    if not ok then
        leave()
        WAR.UI.show_message(tostring(err))
    end
end

function G.FUNCS.war_preview_lobby()
    if not watching or not lobby or main_window then return end
    lobby_preview = true
    display_panes(lobby.seats)
    for role in pairs(panes) do paint(role, { height = 0, pixels = "" }) end
end

local function update_roster(state, names)
    if not state then return end
    local old = lobby
    lobby = state
    if main_window and (not old or old.seats.host ~= state.seats.host or old.seats.guest ~= state.seats.guest
        or old.playing ~= state.playing) then
        display_panes(names)
        if not watching then return end
        for role, pane in pairs(panes) do
            pane.redraw = true
            local same_player = old and old.seats[role] == state.seats[role]
            if not same_player then
                stop_decoder(pane)
                ready_frames[role], pane.last_pixels, pane.last_present = nil, nil, nil
                pane.pending, pane.pending_bytes, pane.next_play, pane.arrived, pane.sample_clock = nil, 0, nil, nil, nil
            end
            paint(role, same_player and pane.last_frame or { height = 0, pixels = "" })
        end
    end
    if state.playing then
        if not main_window then display_panes(names) end
    elseif not main_window and (not old or old.viewers ~= state.viewers
        or old.host_ready ~= state.host_ready or old.guest_ready ~= state.guest_ready
        or old.seats.host ~= state.seats.host or old.seats.guest ~= state.seats.guest) then
        show_roster()
    end
end

function G.FUNCS.war_stop_watch()
    leave()
    G.FUNCS.war_private()
end

function G.FUNCS.war_spectate()
    local code = (WAR.UI._join_code.code or ""):upper()
    if not code or #code ~= 5 then return end
    local ok, err = WAR.NET.connect()
    if not ok then WAR.UI.show_message(tostring(err)); return end
    pending, deadline = true, love.timer.getTime() + 8
    WAR.NET.send({ action="spectate", code=code, codec="lz4", stream=1 })
    WAR.UI.open(create_UIBox_generic_options({
        back_func = "war_stop_watch",
        contents = {
            UIBox_button({ label={"Stop spectating"}, button="war_stop_watch", minw=5 }),
        },
    }))
end

local function report_pane(role, pane, t)
    pane.interval = pane.interval or t
    local elapsed = t-pane.interval
    if elapsed < 2 then return end
    local count = pane.count or 0
    local gap = math.max(pane.gap or 0, pane.last_present and t-pane.last_present or 0)*1000
    local w, h = pane.picture_width or 0, pane.picture_height or 0
    pane.stats = string.format("%dx%d | %.1f FPS | max gap %.0f ms", w, h, count/elapsed, gap)
    local still = count == 0 and pane.repeat_at and t-pane.repeat_at < 1.5
    if still then pane.stats = string.format("%dx%d | source picture unchanged", w, h) end
    update_title(role, pane)
    pane.interval, pane.count, pane.gap = t, 0, 0
end

local function viewer_supports_h264()
    if viewer_h264 == nil then
        viewer_h264 = false
        if ffi.os == "Windows" then
            local ok, mf = pcall(function() return assert(loadstring(mf_source(), "war-spectator-mf.lua"))() end)
            viewer_h264 = ok and mf and mf.available() or false
        end
    end
    return viewer_h264
end

local function h264_decoder(pane)
    if pane.h264 == nil then
        local ok, d = pcall(function()
            local code = (SMODS.NFS or NFS).read(WAR.ROOT .. "core/spectator_h264.lua")
            local thread = love.thread.newThread(love.filesystem.newFileData(code, "war-spectator-h264.lua"))
            local d = {
                thread = thread,
                input  = love.thread.newChannel(),
                output = love.thread.newChannel(),
            }
            thread:start(d.input, d.output, mf_source())
            return d
        end)
        if not ok then
            WAR.log("[WAR] Spectator H.264 decoder: " .. tostring(d))
            viewer_h264 = false
        end
        pane.h264 = ok and d or false
    end
    return pane.h264
end

local function want_keyframe(role, pane)
    pane.h264_wait_key = true
    local t = love.timer.getTime()
    if t-(pane.key_asked or -10) > 0.5 then
        pane.key_asked = t
        WAR.NET.send({ action="watchKeyframe", role=role })
    end
end

local function receive_h264(role, pane, m)
    local d = h264_decoder(pane)
    if not d then return end
    if pane.h264_wait_key and not m.key then
        want_keyframe(role, pane)
        return
    end
    if d.input:getCount() > 24 then
        -- Skip the backlog and resume at the next keyframe.
        d.input:clear()
        d.input:push({ reset = true })
        if not m.key then
            want_keyframe(role, pane)
            return
        end
    end
    pane.h264_wait_key = false
    d.input:push(m)
end

local function take_pending(pane)
    local frame = table.remove(pane.pending, 1)
    pane.pending_bytes = pane.pending_bytes-(frame.pending_size or #frame.pixels)
    return frame
end

local function queue_frame(pane, frame, size)
    pane.pending = pane.pending or {}
    pane.pending_bytes = (pane.pending_bytes or 0) + size
    pane.pending[#pane.pending + 1] = frame
    while #pane.pending > 1 and pane.pending_bytes > pending_byte_limit do
        take_pending(pane)
    end
end

local function collect_h264(role, pane)
    local d = pane.h264
    if not d then return end
    local frame = d.output:pop()
    while frame do
        if frame.failed then
            pane.h264_failures = (pane.h264_failures or 0)+1
            if pane.h264_failures == 1 or pane.h264_failures == 6 then
                WAR.log("[WAR] Spectator H.264 decode: " .. tostring(frame.failed))
            end
            if pane.h264_failures > 5 then viewer_h264 = false end
            want_keyframe(role, pane)
        elseif frame.nv12 then
            queue_frame(pane, frame, frame.pending_size)
        end
        frame = d.output:pop()
    end
    if not d.dead and not d.thread:isRunning() then
        d.dead = true
        WAR.log("[WAR] Spectator H.264 decoder: " .. tostring(d.thread:getError()))
        viewer_h264 = false
    end
end

local function update_pacing(pane, frame)
    local t = frame.received_at
    local clock = frame.capture_time or t
    local gap = pane.arrived and t-pane.arrived
    if not gap or gap > 0.5 then
        pane.next_play = gap and t or t+0.048
        pane.sample_clock, pane.samples, pane.period, pane.jitter = clock, 0, 1/60, 0
    else
        pane.samples = pane.samples+1
        local elapsed = clock-pane.sample_clock
        if elapsed >= 0.75 then
            pane.period = math.min(0.1, elapsed/pane.samples)
            pane.sample_clock, pane.samples = clock, 0
        end
        pane.jitter = math.max(0, gap-pane.period, pane.jitter*math.exp(-gap/60))
    end
    -- Let the buffer shrink gradually after a stall.
    pane.reserve = math.min(0.3, 0.032+pane.jitter)
end

local function prepare_pictures(role, pane, t)
    collect_h264(role, pane)
    local pending = pane.pending
    if not pending then return end
    local ready = ready_frames[role] or {}
    local d = pane.decoder
    if d then
        local frame = d.ready:pop()
        while frame do
            d.completed[frame.decode_id] = frame
            if frame.prepare_ms then
                local cost = frame.scaled and frame.prepare_ms or 0
                d.scale_cost = d.scale_cost and d.scale_cost+(cost-d.scale_cost)/8 or cost
            end
            frame = d.ready:pop()
        end
        local failed = false
        for _, thread in ipairs(d.threads) do
            if not thread:isRunning() then
                WAR.log("[WAR] Spectator decoder: " .. tostring(thread:getError()))
                failed = true
                break
            end
        end
        -- Keep the original frame until playback in case a worker fails.
        while d.inflight[1] do
            local input = d.inflight[1]
            local result = d.completed[input.decode_id]
            if not result and not failed then break end
            table.remove(d.inflight, 1)
            d.completed[input.decode_id] = nil
            if not result then ready[#ready+1] = input
            elseif result.raw or result.scaled or result.nv12 then ready[#ready+1] = result end
        end
        if failed then
            stop_decoder(pane)
            pane.decode_inline, d = true, nil
        elseif #d.threads == 1 and not d.single_only and (d.scale_cost or 0) >= 10 and #pending+#d.inflight >= 2 then
            local ok, err = pcall(add_decoder_thread, d)
            if not ok then
                d.single_only = true
                WAR.log("[WAR] Extra spectator decoder: " .. tostring(err))
            end
        end
    end
    while #pending > 1 and t-pending[1].received_at > math.max(0.25, (pane.reserve or 0)+0.1) do
        take_pending(pane)
    end
    -- Frames still being decoded count toward the limit.
    while #pending > 0 and #ready+(d and #d.inflight or 0) < 3 do
        local frame = take_pending(pane)
        if d then
            d.next_id = d.next_id+1
            frame.decode_id = d.next_id
            frame.pane_w, frame.pane_h, frame.surface_format = pane.w, pane.h, pane.surface_format
            frame.gpu = pane.renderer ~= nil or nil
            d.input:push(frame)
            d.inflight[#d.inflight+1] = frame
        else
            ready[#ready+1] = frame
        end
    end
    ready_frames[role] = #ready > 0 and ready or nil
end

local function record_presentation(pane, frame)
    if frame.raw and pane.last_pixels and pane.picture_width == frame.width and pane.picture_height == frame.height
        and ffi.C.memcmp(frame.raw:getFFIPointer(), pane.last_pixels:getFFIPointer(), frame.raw:getSize()) == 0 then
        pane.repeat_at = love.timer.getTime()
        return
    end

    local now = love.timer.getTime()
    local gap = pane.last_present and now - pane.last_present or 0
    pane.last_present, pane.last_pixels = now, frame.raw
    pane.picture_width, pane.picture_height = frame.width, frame.height
    pane.count = (pane.count or 0) + 1
    pane.gap = math.max(pane.gap or 0, gap)
end

local function present_next(role, pane, t)
    local queue = ready_frames[role]
    if not queue or pane.next_play > t + 0.001 then return end
    local frame = table.remove(queue, 1)
    if #queue == 0 then ready_frames[role] = nil end
    pane.received_at = t

    -- Speed up a little when the queue grows past the jitter buffer.
    local buffered = #queue + #pane.pending + (pane.decoder and #pane.decoder.inflight or 0)
    local target = pane.reserve / pane.period
    local correction = math.max(-0.18, math.min(0.12, (target - buffered) * 0.045))
    local period = pane.period * (1 + correction)
    pane.next_play = math.max(t + period * 0.5, pane.next_play + period)

    if paint(role, frame) then record_presentation(pane, frame) end
end

function S.tick()
    local t = love.timer.getTime()
    if capture_until > t and (WAR.GAME.active or WAR.LOBBY.code) then
        -- Later H.264 frames can depend on this one.
        if encoder and frames_in_flight > 0 and not pending_frame then
            pending_frame = output:pop()
            if pending_frame then
                frames_in_flight = frames_in_flight - 1
            elseif not encoder:isRunning() then
                WAR.log("[WAR] Spectator encoder: " .. tostring(encoder:getError()))
                stop_encoder()
                worker_failed = true
            end
        end
        local frame = pending_frame
        if frame and frame.h264_failed then
            WAR.log("[WAR] Spectator H.264 encoder: " .. tostring(frame.h264_failed))
            h264_failed, frame.h264_failed = true, nil
        end
        if frame and (frame.unchanged or not frame.pixels or WAR.NET.frame_writable()) then
            if frame.pixels then
                WAR.NET.send_frame(frame.width, frame.height, frame.codec, frame.slots,
                    frame.pixels:getString(), frame.time, frame.key)
            end
            retry_width_at[frame.width] = nil
            if not frame.unchanged and not frame.pixels then retry_width_at[frame.width] = t+2 end
            pending_frame = nil
        end
        -- Allow one more capture while the H.264 encoder is busy.
        if G.CANVAS and not pending_frame and last_draw ~= G.FRAMES.DRAW
            and (frames_in_flight == 0 or frames_in_flight < 2 and stream_codec == "h264" and use_h264())
            and t >= next_capture-0.004 then
            capture_sharp()
            last_draw = G.FRAMES.DRAW
            next_capture = math.max(next_capture+capture_period, t-capture_period)
        end
    elseif capture_until ~= 0 then
        stop_encoder()
        capture_until = 0
    end
    if watching then
        for role, pane in pairs(panes) do
            prepare_pictures(role, pane, t)
            if pane.placement_until and t >= pane.placement_until then
                pane.placement_until = nil
                update_title(role, pane)
            end
            if pane.received_at and t - pane.received_at > 2 and not ready_frames[role] then
                pane.received_at = nil
                paint(role, { height = 0, pixels = "" })
            elseif pane.redraw and pane.last_frame and not ready_frames[role] then
                paint(role, pane.last_frame)
            end
        end
        for _, role in ipairs(roles) do
            local pane = panes[role]
            if pane then
                present_next(role, pane, t)
                report_pane(role, pane, love.timer.getTime())
            end
        end
        if t >= next_ack and (ack.host or ack.guest) then
            WAR.NET.send({ action="watchAck", host=ack.host, guest=ack.guest })
            ack, next_ack = {}, t+1/60
        end
    end
    if pending and t > deadline then
        leave()
        WAR.UI.show_message("Spectator relay timed out")
    elseif watching and not pending and t >= next_pull then
        pending, deadline = true, t + 8
        next_pull = t + 0.5
        local widths = {}
        for role, pane in pairs(panes) do
            widths[role] = math.max(1, math.min(3840, pane.w))
        end
        WAR.NET.send({
            action          = "watchPull",
            lobby_preview   = lobby_preview or nil,
            pane_widths     = widths,
            binary_pictures = true,
            h264            = viewer_supports_h264() or nil,
        })
    end
end

local function receive_frame(m)
    local role = m.role
    if not watching or not m.frame or (role ~= "host" and role ~= "guest") then return end

    local h264 = m.codec == "h264"
    if watch_token and h264 ~= second_link then
        second_link = h264
        WAR.NET.set_watch_token(h264 and watch_token or nil)
    end

    local pane = panes[role]
    if pane and m.second_link then pane.two_links = true end
    local last = pane and pane.two_links and pane.frame_number
    if last then
        -- Both links use the same frame numbers.
        if m.frame <= last and m.frame > last - 120 then return end
        if h264 and m.frame > last + 1 and m.frame < last + 120 then
            want_keyframe(role, pane)
        end
    end
    ack[role] = m.frame
    if not pane then return end

    pane.frame_number = m.frame
    m.received_at = love.timer.getTime()
    update_pacing(pane, m)
    if not pane.decoder and not pane.decode_inline then
        local ok, decoder = pcall(start_decoder)
        if ok then pane.decoder = decoder else pane.decode_inline = true end
    end
    if h264 then
        receive_h264(role, pane, m)
    else
        queue_frame(pane, m, #m.pixels)
    end

    pane.arrived = m.received_at
end

function S.handle(m)
    if m.action == "spectatorRoster" then
        if m.code == WAR.LOBBY.code or (watching and lobby and lobby.code == m.code) then
            roster_code, roster_names, own_roster_row = m.code, m.names, m.your_row
            if watching and lobby and not main_window and not lobby.playing then
                show_roster()
            elseif G.WAR_LOBBY_SPECTATORS and WAR.LOBBY.code == m.code then
                WAR.UI.create_lobby_panels()
            end
        end
    elseif m.action == "watchCapture" then
        capture_width = tonumber(m.width) or 960
        stream_codec = m.codec == "h264" and "h264" or "lz4"
        WAR.NET.set_video_token(m.video_token)
        if m.stream == 1 and m.binary_pictures and (WAR.GAME.active or m.lobby_preview) then
            capture_until = love.timer.getTime()+1.5
        end
    elseif m.action == "watchKeyframe" then
        force_key = true
    elseif m.action == "watchJoined" then
        local from_join = WAR.LOBBY_STATE == "joining"
        if from_join then WAR.LOBBY_STATE = "none" end
        local from_seat = m.switched and m.lobby and switching == m.lobby.code
            and WAR.LOBBY.code == switching
        switching = nil
        if from_seat then
            WAR.LOBBY.leave_local()
            WAR.UI.hide_lobby()
        end
        if (pending and not watching) or from_join or from_seat then
            watching, pending, next_pull = true, false, 0
            watch_token = m.video_token
            if m.lobby then
                update_roster(m.lobby, m.names)
            else
                display_panes(m.names)
            end
        end
    elseif watching and (m.action == "joined" or m.action == "promoted_to_host") then
        S.reset()
        WAR.LOBBY_STATE = "in_lobby"
        return false
    elseif m.action == "seatUnavailable" then
        switching = nil
        if watching then
            next_pull = 0
        elseif m.reason == "last_player" then
            WAR.UI.show_message("Another player needs to join before you can spectate.")
        else
            WAR.UI.show_message("Seats are locked during a match.")
        end
    elseif m.action == "watchView" then
        receive_frame(m)
    elseif m.action == "watchReady" then
        if not watching then return true end
        update_roster(m.lobby, m.names)
        if m.names then
            for role, pane in pairs(panes) do
                if pane.name ~= m.names[role] then
                    pane.name = m.names[role]
                    update_title(role, pane)
                end
            end
        end
        pending = false
    elseif m.action == "watchEnded" then
        S.reset()
        WAR.UI.show_message(m.reason or "Room closed")
    else
        return false
    end
    return true
end
