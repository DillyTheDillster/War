-- core/net.lua
-- Relay networking. Both players connect to the relay server.
-- Relay assigns lobby codes and forwards messages between clients.

local json = require("json")

WAR.NET.RELAY_HOST = "167.71.87.77"
WAR.NET.RELAY_PORT = 7777

local sock      = nil
local unsent, send_at = "", 1
local fragments = {}
local picture, remaining
local relay_host, relay_port

-- Reconnect the upload without dropping the player.
local video, next_video, video_token
local video_retry, video_retry_at = 3, 0

-- Both links carry the same H.264 frames. Keep the first copy to arrive.
local watch_link, watch_token, watch_retry_at = nil, nil, 0
local newest_frame = {}

local FRAME_MAX      = 1536 * 1024
local READ_SIZE      = 128 * 1024
local READ_BUDGET    = 0.003  -- seconds per socket per poll
local FRAME_WINDOW   = 120
local BUSY_FRACTION  = 0.75
local MIN_UPLOAD_FPS = 55

local function valid_frame_size(n)
    return type(n) == "number" and n >= 1 and n <= FRAME_MAX and n % 1 == 0
end

-- Frame numbers can reset when a stream restarts.
local function duplicate_frame(m)
    if not watch_token then return false end
    local last = newest_frame[m.role]
    return type(m.frame) == "number" and last ~= nil and m.frame <= last and m.frame > last - FRAME_WINDOW
end

local function remember_frame(m)
    if type(m.frame) == "number" and m.role then newest_frame[m.role] = m.frame end
end

WAR.NET._expected_seq = nil   -- next expected _seq from server; nil = first message

function WAR.NET.connect()
    if sock then return true end
    local host = WAR.NET.RELAY_HOST
    local port = WAR.beta_test == 1 and 7778 or WAR.NET.RELAY_PORT
    relay_host, relay_port = host, port
    local socket = require("socket")
    local s = socket.tcp()
    s:settimeout(8)
    local ok, err = s:connect(host, port)
    if not ok then s:close(); return false, err end
    s:settimeout(0)
    -- Ask the OS to send keepalive probes on idle connections.
    -- This catches dead sockets that TCP itself wouldn't detect for minutes.
    pcall(function() s:setoption("keepalive", true) end)
    pcall(function() s:setoption("tcp-nodelay", true) end)
    sock = s
    WAR.NET.sock = sock
    fragments = {}
    WAR.NET._expected_seq = nil
    WAR.log(string.format("[WAR NET] connected to relay %s:%d", host, port))
    return true
end

local function close_video(v)
    if v then pcall(function() v.sock:close() end) end
end

function WAR.NET.disconnect()
    close_video(video)
    close_video(next_video)
    video, next_video, video_token = nil, nil, nil
    close_video(watch_link)
    watch_link, watch_token, watch_retry_at = nil, nil, 0
    newest_frame = {}
    video_retry, video_retry_at = 3, 0
    if sock then
        pcall(function() sock:close() end)
        unsent, send_at = "", 1
        sock = nil
        WAR.NET.sock = nil
        fragments, picture, remaining = {}, nil, nil
        WAR.NET._expected_seq = nil
    end
end

function WAR.NET.connected()
    return sock ~= nil
end

function WAR.NET.frame_writable()
    if video then return video.unsent == "" end
    return sock ~= nil and unsent == ""
end

local function open_link(token)
    if not relay_host then return end
    local s = require("socket").tcp()
    s:settimeout(0)
    local ok, err = s:connect(relay_host, relay_port)
    if not ok and err ~= "timeout" then s:close(); return end
    pcall(function() s:setoption("tcp-nodelay", true) end)
    return {
        sock = s, connected = ok ~= nil, opened = love.timer.getTime(),
        unsent = json.encode({ action = "videoAttach", token = token }) .. "\n",
        send_at = 1, inbox = "", line = {}, parts = {},
    }
end

local function link_connected(link)
    if not link.connected then
        local _, writable = require("socket").select(nil, {link.sock}, 0)
        link.connected = #writable > 0
    end
    return link.connected
end

local function open_video()
    if next_video or not video_token then return end
    next_video = open_link(video_token)
end

function WAR.NET.set_watch_token(token)
    if token ~= nil and (type(token) ~= "string" or #token ~= 32) then return end
    newest_frame = {}
    if token == watch_token then return end
    close_video(watch_link)
    watch_link, watch_token, watch_retry_at = nil, token, 0
end

function WAR.NET.set_video_token(token)
    if type(token) ~= "string" or #token ~= 32 or token == video_token then return end
    video_token = token
    close_video(next_video)
    next_video = nil
    open_video()
end

-- On timeout, LuaSocket returns the index of the last byte sent.
local function send_pending(s, data, first)
    local sent, err, partial = s:send(data, first)
    if sent then return "", 1 end
    return data, partial and partial + 1 or first, err
end

local function flush_video(v)
    if v.unsent == "" then return true end
    local err
    v.unsent, v.send_at, err = send_pending(v.sock, v.unsent, v.send_at)
    return err == nil or err == "timeout"
end

local function read_video(v)
    local chunk, err, partial = v.sock:receive(8192)
    v.inbox = v.inbox .. (chunk or partial or "")
    local msgs = {}
    while true do
        local stop = v.inbox:find("\n", 1, true)
        if not stop then break end
        local ok, m = pcall(json.decode, v.inbox:sub(1, stop - 1))
        v.inbox = v.inbox:sub(stop + 1)
        if ok and type(m) == "table" then msgs[#msgs+1] = m end
    end
    if err == "closed" or #v.inbox > 65536 then return nil end
    return msgs
end

local function attach_video(v, t)
    local msgs = link_connected(v) and flush_video(v) and read_video(v)
    if (v.connected and not msgs) or t - v.opened > 5 then
        close_video(v)
        next_video = nil
        return
    end
    if not msgs then return end

    for _, m in ipairs(msgs) do
        if m.action == "ping" then
            v.unsent = v.unsent .. '{"action":"pong"}\n'
        elseif m.action == "videoRejected" then
            close_video(v)
            next_video = nil
            return
        elseif m.action == "videoAttached" then
            v.attached = true
        end
    end
    if not v.attached then return end

    -- The relay has already closed the old connection.
    close_video(video)
    video, next_video = v, nil
    v.window, v.pictures, v.busy, v.last = t, 0, 0, t
end

local function service_video(t)
    if next_video then attach_video(next_video, t) end
    local v = video
    if not v then return end
    local msgs = flush_video(v) and read_video(v)
    if not msgs then
        close_video(v)
        video = nil
        open_video()
        return
    end
    for _, m in ipairs(msgs) do
        if m.action == "ping" then v.unsent = v.unsent .. '{"action":"pong"}\n' end
    end

    -- A slow game alone shouldn't trigger a reconnect.
    if v.unsent ~= "" then v.busy = v.busy + (t - v.last) end
    v.last = t
    local elapsed = t - v.window
    if elapsed >= 2 then
        local slow = v.busy / elapsed > BUSY_FRACTION and v.pictures / elapsed < MIN_UPLOAD_FPS
        v.healthy = slow and 0 or (v.healthy or 0) + elapsed
        if slow and t >= video_retry_at then
            open_video()
            video_retry_at = t + video_retry
            video_retry = math.min(60, video_retry * 2)
        elseif v.healthy >= 10 then
            video_retry = 3
        end
        v.window, v.pictures, v.busy = t, 0, 0
    end
end

local function flush()
    local err
    unsent, send_at, err = send_pending(sock, unsent, send_at)
    if err and err ~= "timeout" then WAR.log("[WAR NET] send err: " .. tostring(err)) end
end

function WAR.NET.send(msg)
    if not sock then return end
    local ok_enc, encoded = pcall(json.encode, msg)
    if not ok_enc then
        WAR.log("[WAR NET] json.encode failed: " .. tostring(encoded))
        return
    end
    unsent, send_at = unsent:sub(send_at) .. encoded .. "\n", 1
    flush()
end

function WAR.NET.send_frame(width, height, codec, slots, pixels, capture_time, key)
    if not WAR.NET.frame_writable() then return end
    local metadata = json.encode({
        action = "watchFrame", width = width, height = height, codec = codec,
        slots = slots, pixel_bytes = #pixels, capture_time = capture_time, key = key or nil,
    })
    local message = metadata .. "\n" .. pixels
    if video then
        video.unsent, video.send_at = message, 1
        video.pictures = video.pictures + 1
        flush_video(video)
        return
    end
    unsent, send_at = message, 1
    flush()
end

-- Achievement plumbing. Call sites name the achievement key and nothing else,
-- so the wire shape lives in one place per direction.
function WAR.NET.claim_achievement(key)
    if not key then return end
    WAR.NET.send({ action = "claimAchievement", key = key })
end

function WAR.NET.increment_achievement(key, count)
    if not key or not count or count <= 0 then return end
    WAR.NET.send({ action = "incrementAchievement", key = key, count = count })
end

local function drop_watch_link()
    close_video(watch_link)
    watch_link = nil
end

local function read_frame_part(bytes, start, remaining, parts, skip)
    local count = math.min(remaining, #bytes - start + 1)
    if not skip then parts[#parts+1] = bytes:sub(start, start + count - 1) end
    return remaining - count, start + count
end

local function service_watch(t, msgs)
    local v = watch_link
    if not v then
        if watch_token and t >= watch_retry_at then
            watch_link, watch_retry_at = open_link(watch_token), t + 3
        end
        return
    end
    if not link_connected(v) then
        if t - v.opened > 5 then drop_watch_link() end
        return
    end
    if not flush_video(v) then drop_watch_link(); return end
    local deadline = t + READ_BUDGET
    repeat
        local chunk, err, partial = v.sock:receive(READ_SIZE)
        local bytes = chunk or partial or ""
        local start = 1
        while start <= #bytes do
            if v.picture then
                v.remaining, start = read_frame_part(bytes, start, v.remaining, v.parts, v.skip)
                if v.remaining == 0 then
                    if not v.skip and not duplicate_frame(v.picture) then
                        v.picture.pixels, v.picture.second_link = table.concat(v.parts), true
                        remember_frame(v.picture)
                        msgs[#msgs+1] = v.picture
                    end
                    v.picture, v.parts = nil, {}
                end
            else
                local stop = bytes:find("\n", start, true)
                if not stop then
                    v.line[#v.line+1] = bytes:sub(start)
                    break
                end
                v.line[#v.line+1] = bytes:sub(start, stop - 1)
                local line = table.concat(v.line)
                v.line, start = {}, stop + 1
                local ok, m = pcall(json.decode, line)
                if ok and type(m) == "table" then
                    if m.action == "ping" then
                        v.unsent = v.unsent .. '{"action":"pong"}\n'
                    elseif m.action == "videoRejected" then
                        drop_watch_link()
                        return
                    elseif m.action == "watchView" then
                        local n = m.pixel_bytes
                        if not valid_frame_size(n) then drop_watch_link(); return end
                        v.picture, v.remaining, v.parts, v.skip = m, n, {}, duplicate_frame(m)
                    end
                end
            end
        end
        if err == "closed" or #v.line > 64 then drop_watch_link(); return end
        if not chunk then break end
    until love.timer.getTime() >= deadline
end

local function accept_message(decoded, msgs)
    -- Track sequence numbers from server to detect relay bugs.
    local seq = decoded._seq
    if seq ~= nil then
        if WAR.NET._expected_seq ~= nil and seq ~= WAR.NET._expected_seq then
            WAR.log("[WAR NET] seq gap: expected " .. WAR.NET._expected_seq
                  .. " got " .. seq)
        end
        WAR.NET._expected_seq = seq + 1
    end

    -- Respond to heartbeat pings here, before they reach game logic.
    if decoded.action == "ping" then
        WAR.NET.send({action = "pong"})
    else
        msgs[#msgs+1] = decoded
    end
end

-- Proactive keepalive: send a pong every ~8 seconds regardless of whether the
-- relay asked for one. Any message reaching the relay clears its _waiting_pong
-- flag, so a brief stall that delays a real pong response won't kill the
-- connection as long as the client was recently sending anything at all.
local _keepalive_last = 0
local KEEPALIVE_INTERVAL = 8

function WAR.NET.keepalive()
    if not sock then return end
    local now = (love and love.timer and love.timer.getTime()) or 0
    if now - _keepalive_last < KEEPALIVE_INTERVAL then return end
    _keepalive_last = now
    WAR.NET.send({ action = "pong" })
end

-- Frame data can contain newlines. Read pixel_bytes before looking for the next header.
local function parse_messages(bytes, msgs)
    local start = 1
    while start <= #bytes do
        if picture then
            remaining, start = read_frame_part(bytes, start, remaining, fragments, picture.skip)
            if remaining == 0 then
                if picture.skip or duplicate_frame(picture) then
                    if picture._seq then WAR.NET._expected_seq = picture._seq + 1 end
                else
                    picture.pixels = table.concat(fragments)
                    remember_frame(picture)
                    accept_message(picture, msgs)
                end
                picture, fragments = nil, {}
            end
        else
            local stop = bytes:find("\n", start, true)
            if not stop then
                fragments[#fragments+1] = bytes:sub(start)
                break
            end
            local line = bytes:sub(start, stop - 1)
            if #fragments > 0 then
                fragments[#fragments+1] = line
                line, fragments = table.concat(fragments), {}
            end
            start = stop + 1
            local ok, decoded = pcall(json.decode, line)
            if ok and type(decoded) == "table" then
                if decoded.action == "watchView" then
                    local n = decoded.pixel_bytes
                    if not valid_frame_size(n) then return false end
                    picture, remaining = decoded, n
                    picture.skip = duplicate_frame(decoded)
                else
                    accept_message(decoded, msgs)
                end
            end
        end
    end
    return true
end

function WAR.NET.poll()
    if not sock then return {} end
    if unsent ~= "" then flush() end
    if video or next_video then service_video(love.timer.getTime()) end

    local msgs = {}
    local deadline = love.timer.getTime() + READ_BUDGET
    repeat
        local chunk, err, partial = sock:receive(READ_SIZE)
        local bytes = chunk or partial or ""
        if #bytes > 0 and not parse_messages(bytes, msgs) then
            WAR.NET.disconnect()
            WAR.NET.on_relay_disconnected()
            return {}
        end
        if err == "closed" and #bytes == 0 then
            WAR.log("[WAR NET] relay disconnected")
            WAR.NET.disconnect()
            WAR.NET.on_relay_disconnected()
            break
        end
        if not chunk then break end
    until love.timer.getTime() >= deadline

    if sock and (watch_link or watch_token) then service_watch(love.timer.getTime(), msgs) end
    return msgs
end

function WAR.NET.on_relay_disconnected() end

WAR.log("[WAR] net loaded")
