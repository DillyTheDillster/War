-- core/spectator_decode.lua

local ffi = require("ffi")
local bor, lshift, rshift, arshift = bit.bor, bit.lshift, bit.rshift, bit.arshift

-- BT.601 limited-range conversion for panes that need RGB565.
local ytab, rv, gu, gv, bu = ffi.new("int32_t[256]"), ffi.new("int32_t[256]"), ffi.new("int32_t[256]"),
    ffi.new("int32_t[256]"), ffi.new("int32_t[256]")
local clamp5, clamp6 = ffi.new("uint16_t[1024]"), ffi.new("uint16_t[1024]")
for i = 0, 255 do
    ytab[i] = 298*(i-16)+128
    rv[i], gu[i], gv[i], bu[i] = 409*(i-128), -100*(i-128), -208*(i-128), 516*(i-128)
end
for i = 0, 1023 do
    local v = math.max(0, math.min(255, i-384))
    clamp5[i], clamp6[i] = rshift(v, 3), rshift(v, 2)
end

local function rgb565(c, r, g, b)
    return bor(lshift(clamp5[arshift(c + r, 8) + 384], 11),
               lshift(clamp6[arshift(c + g, 8) + 384], 5),
               clamp5[arshift(c + b, 8) + 384])
end

local function nv12_to_rgb565(src, stride, rows, w, h, dst)
    local y = ffi.cast("const uint8_t*", src)
    local uv = y+stride*rows
    local d = ffi.cast("uint16_t*", dst)
    for row = 0, h-1 do
        local yr, ur, dr = row*stride, rshift(row, 1)*stride, row*w
        for col = 0, w-1, 2 do
            local u, v = uv[ur+col], uv[ur+col+1]
            local r, g, b = rv[v], gu[u]+gv[v], bu[u]
            d[dr+col] = rgb565(ytab[y[yr+col]], r, g, b)
            d[dr+col+1] = rgb565(ytab[y[yr+col+1]], r, g, b)
        end
    end
end

local function decode(frame)
    local w, h = frame.width or 480, frame.height
    if type(w) ~= "number" or w < 480 or w > 3840 or w%2 ~= 0 or type(h) ~= "number"
        or h < 1 or h%1 ~= 0 or h > math.min(2160, w*0.75) then return end
    if frame.nv12 then
        local stride, rows = frame.stride, frame.rows
        if type(stride) ~= "number" or type(rows) ~= "number" or stride < w or rows < h or h%2 ~= 0
            or frame.nv12:getSize() < stride*rows*3/2 then return end
        local out = love.data.newByteData(w*h*2)
        nv12_to_rgb565(frame.nv12:getFFIPointer(), stride, rows, w, h, out:getFFIPointer())
        return out
    end
    local bytes = frame.pixels
    if type(bytes) ~= "string" then return end
    if frame.codec == "lz4" then
        if #bytes < 5 or love.data.unpack("<I4", bytes) ~= w*h*2 then return end
        return love.data.decompress("data", "lz4", bytes)
    end
    if #bytes == w*h*2 then return love.data.newByteData(bytes) end
end

local incoming, ready, recycle = ...
if not incoming then return decode end
require("love.data")
require("love.timer")
local sdl, rgba, convert_w, convert_h, convert_format
if ffi.os == "Windows" then
    ffi.cdef[[
        void* SDL_CreateRGBSurfaceWithFormatFrom(void*,int,int,int,int,unsigned int);
        void* SDL_CreateRGBSurfaceWithFormat(unsigned int,int,int,int,unsigned int);
        void SDL_FreeSurface(void*);
        int SDL_UpperBlit(void*,const void*,void*,void*);
        int SDL_SoftStretchLinear(void*,const void*,void*,const void*);
        int SDL_ConvertPixels(int,int,unsigned int,const void*,int,unsigned int,void*,int);
    ]]
    local ok, lib = pcall(ffi.load, "SDL2")
    if ok and pcall(function() return lib.SDL_SoftStretchLinear end) then sdl = lib end
end
local nv12_rgba, nv12_ok = nil, sdl and pcall(function() return sdl.SDL_ConvertPixels end)

-- Only the game thread draws to the window.
local function scale(frame)
    local w, h, format = frame.width, frame.height, frame.surface_format
    local ratio = math.min(frame.pane_w/w, frame.pane_h/h)
    local dw, dh = math.floor(w*ratio), math.floor(h*ratio)
    if (dw == w and dh == h) or dw < 1 or dh < 1 or dw*dh > 3840*2160 then return end
    if rgba == nil or convert_w ~= w or convert_h ~= h or convert_format ~= format then
        if rgba ~= nil then sdl.SDL_FreeSurface(rgba) end
        rgba = sdl.SDL_CreateRGBSurfaceWithFormat(0, w, h, 32, format)
        convert_w, convert_h, convert_format = w, h, format
    end
    if rgba == nil then return end
    local src = sdl.SDL_CreateRGBSurfaceWithFormatFrom(frame.raw:getFFIPointer(), w, h, 16, w*2, 0x15151002)
    if src == nil then return end
    local converted = sdl.SDL_UpperBlit(src, nil, rgba, nil)
    sdl.SDL_FreeSurface(src)
    if converted ~= 0 then return end
    local size = dw*dh*4
    local pixels = recycle:pop()
    if not pixels or pixels:getSize() ~= size then pixels = love.data.newByteData(size) end
    local dest = sdl.SDL_CreateRGBSurfaceWithFormatFrom(pixels:getFFIPointer(), dw, dh, 32, dw*4, format)
    if dest == nil then return end
    local ok = sdl.SDL_SoftStretchLinear(rgba, nil, dest, nil) == 0
    sdl.SDL_FreeSurface(dest)
    if ok then frame.scaled, frame.scaled_w, frame.scaled_h = pixels, dw, dh end
end

-- Convert NV12 directly to the pane format when SDL supports it.
-- https://wiki.libsdl.org/SDL2/SDL_ConvertPixels
local function scale_nv12(frame)
    local w, h, format, stride, rows = frame.width, frame.height, frame.surface_format, frame.stride, frame.rows
    if type(w) ~= "number" or type(h) ~= "number" or w < 2 or h < 2 or w%2 ~= 0 or h%2 ~= 0
        or type(stride) ~= "number" or type(rows) ~= "number" or stride < w or rows < h or rows%2 ~= 0
        or frame.nv12:getSize() < stride*rows*3/2 then return end
    local ratio = math.min(frame.pane_w/w, frame.pane_h/h)
    local dw, dh = math.floor(w*ratio), math.floor(h*ratio)
    if dw < 1 or dh < 1 or dw*dh > 3840*2160 then return end
    local size = w*rows*4
    if not nv12_rgba or nv12_rgba:getSize() ~= size then nv12_rgba = love.data.newByteData(size) end
    if sdl.SDL_ConvertPixels(w, rows, 0x3231564E, frame.nv12:getFFIPointer(), stride,
            format, nv12_rgba:getFFIPointer(), w*4) ~= 0 then return end
    local pixels = recycle:pop()
    if not pixels or pixels:getSize() ~= dw*dh*4 then pixels = love.data.newByteData(dw*dh*4) end
    if dw == w and dh == h then
        ffi.copy(pixels:getFFIPointer(), nv12_rgba:getFFIPointer(), w*h*4)
    else
        local src = sdl.SDL_CreateRGBSurfaceWithFormatFrom(nv12_rgba:getFFIPointer(), w, rows, 32, w*4, format)
        if src == nil then return end
        local dest = sdl.SDL_CreateRGBSurfaceWithFormatFrom(pixels:getFFIPointer(), dw, dh, 32, dw*4, format)
        if dest == nil then sdl.SDL_FreeSurface(src); return end
        local ok = sdl.SDL_SoftStretchLinear(src, ffi.new("int[4]", {0, 0, w, h}), dest, nil) == 0
        sdl.SDL_FreeSurface(src)
        sdl.SDL_FreeSurface(dest)
        if not ok then return end
    end
    frame.scaled, frame.scaled_w, frame.scaled_h = pixels, dw, dh
    return true
end

local function prepare(frame)
    if frame.gpu and frame.nv12 then
        frame.pixels, frame.prepare_ms = nil, 0
        return frame
    end

    local started = love.timer.getTime()
    local scaled = frame.nv12 and nv12_ok and frame.surface_format
        and pcall(scale_nv12, frame) and frame.scaled
    -- Keep the NV12 source if the pane could resize before the blit.
    if not scaled then
        local ok, raw = pcall(decode, frame)
        if not ok or not raw then return { decode_id = frame.decode_id } end
        frame.raw = raw
        if frame.nv12 then
            frame.nv12:release()
            frame.nv12 = nil
        end
        if sdl and frame.surface_format then scale(frame) end
    end
    frame.pixels = nil
    frame.prepare_ms = (love.timer.getTime() - started) * 1000
    return frame
end

while true do
    local frame = incoming:demand()
    if frame == false then break end
    ready:push(prepare(frame))
end
if rgba ~= nil then sdl.SDL_FreeSurface(rgba) end
