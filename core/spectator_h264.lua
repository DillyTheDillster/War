-- core/spectator_h264.lua
-- Each pane needs its frames decoded in order. Scaling can run in parallel.

local incoming, outgoing, mf_source = ...
require("love.data")
local ok, mf = pcall(function()
    local load_mf = assert(loadstring(mf_source, "war-spectator-mf.lua"))
    return assert(load_mf(), "H.264 unavailable")
end)
local decoder

local function alloc(len)
    local data = love.data.newByteData(len)
    return data:getFFIPointer(), data
end

while true do
    local frame = incoming:demand()
    if frame == false then break end
    if frame.reset then
        if decoder then pcall(decoder.close, decoder) end
        decoder = nil
    else
        local pixels = frame.pixels
        frame.pixels = ""
        local done, picture, stride, rows, size = pcall(function()
            assert(ok, mf)
            decoder = decoder or mf.decoder()
            return decoder:decode(pixels, math.floor((frame.capture_time or 0)*1e7), alloc)
        end)
        if not done then
            frame.failed = tostring(picture)
            if decoder then pcall(decoder.close, decoder) end
            decoder = nil
        elseif picture then
            frame.nv12, frame.stride, frame.rows, frame.pending_size = picture, stride, rows, size
        end
        outgoing:push(frame)
    end
end
if decoder then pcall(decoder.close, decoder) end
