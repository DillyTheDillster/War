-- core/spectator_encode.lua

local ffi = require("ffi")
ffi.cdef("int memcmp(const void*, const void*, size_t);")

local function encode(frame, cache)
    local image = frame.image
    frame.image = nil
    local same = cache.width == frame.width and cache.height == frame.height and
        ffi.C.memcmp(image:getFFIPointer(), cache.image:getFFIPointer(), image:getSize()) == 0
    if not same then
        if cache.image then cache.image:release() end
        local compressed = love.data.compress("data", "lz4", image)
        local bytes = compressed
        local codec = "lz4"
        if frame.width == 480 and bytes:getSize() >= image:getSize() then
            codec, bytes = nil, image
        end
        cache.image, cache.width, cache.height = image, frame.width, frame.height
        cache.codec, cache.pixels = codec, nil
        if bytes:getSize() <= (frame.width > 960 and 1536 * 1024 or 346000) then
            cache.pixels = bytes
        end
        if cache.pixels ~= compressed then compressed:release() end
    else
        image:release()
        if cache.pixels and frame.time - cache.sent < 0.75 then
            frame.unchanged = true
            return frame
        end
    end
    frame.codec, frame.pixels = cache.codec, cache.pixels
    cache.sent = frame.time
    return frame
end

local function encode_h264(frame, cache, mf_source)
    local y, uv = frame.y, frame.uv
    frame.y, frame.uv = nil, nil
    local w, h = frame.width, frame.height
    local same = cache.y and cache.w == w and cache.h == h and cache.y:getSize() == y:getSize()
        and ffi.C.memcmp(y:getFFIPointer(), cache.y:getFFIPointer(), y:getSize()) == 0
        and ffi.C.memcmp(uv:getFFIPointer(), cache.uv:getFFIPointer(), uv:getSize()) == 0
    if cache.y then cache.y:release(); cache.uv:release() end
    cache.y, cache.uv = y, uv
    if same and not frame.force_key and frame.time - (cache.sent or 0) < 0.75 then
        frame.unchanged = true
        return frame
    end
    local ok, err = pcall(function()
        if not cache.mf then
            local load_mf = assert(loadstring(mf_source, "war-spectator-mf.lua"))
            cache.mf = assert(load_mf(), "H.264 unavailable")
        end
        if not cache.encoder or cache.w ~= w or cache.h ~= h then
            if cache.encoder then cache.encoder:close() end
            cache.encoder = nil
            cache.encoder = cache.mf.encoder(w, h, frame.bitrate)
        end
        cache.w, cache.h = w, h
        local data, key = cache.encoder:encode(y:getFFIPointer(), y:getSize(), uv:getFFIPointer(), uv:getSize(),
            math.floor(frame.time*1e7), frame.force_key)
        if data then
            frame.codec, frame.pixels, frame.key = "h264", love.data.newByteData(data), key
            cache.sent = frame.time
        else
            frame.unchanged = true -- still buffered by the encoder
        end
    end)
    if not ok then
        if cache.encoder then pcall(cache.encoder.close, cache.encoder) end
        cache.encoder = nil
        frame.h264_failed = tostring(err)
        frame.unchanged = true
    end
    return frame
end

local incoming, outgoing, mf_source = ...
if not incoming then return encode end
require("love.image")
require("love.data")
local cache, h264_cache = {}, {}
while true do
    local frame = incoming:demand()
    if frame == false then
        if h264_cache.encoder then h264_cache.encoder:close() end
        return
    end
    if frame.y then
        outgoing:push(encode_h264(frame, h264_cache, mf_source))
    else
        outgoing:push(encode(frame, cache))
    end
end
