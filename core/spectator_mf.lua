-- core/spectator_mf.lua
-- Windows Media Foundation H.264 encoder and decoder.
-- https://learn.microsoft.com/windows/win32/medfound/h-264-video-encoder
-- https://learn.microsoft.com/windows/win32/medfound/h-264-video-decoder

local ffi = require("ffi")
if ffi.os ~= "Windows" then return nil end
local band, rshift = bit.band, bit.rshift

if not pcall(ffi.typeof, "WarGUID") then
    ffi.cdef[[
        typedef struct { uint32_t a; uint16_t b, c; uint8_t d[8]; } WarGUID;
        typedef struct { WarGUID major; WarGUID sub; } WarMFTTypeInfo;
        typedef struct { uint32_t id; void* sample; uint32_t status; void* events; } WarMFTOutput;
        typedef struct { uint32_t flags; uint32_t size; uint32_t align; } WarMFTOutputInfo;
        typedef struct { uint16_t vt, r1, r2, r3; uint64_t val; uint64_t pad; } WarVariant;
        int QueryPerformanceCounter(int64_t*);
        int QueryPerformanceFrequency(int64_t*);
        long CoInitializeEx(void*, uint32_t);
        void CoTaskMemFree(void*);
        void Sleep(uint32_t);
    ]]
end
local ok_lib, mfplat = pcall(ffi.load, "mfplat")
if not ok_lib then return nil end
if not pcall(ffi.typeof, "WarMFStartupDeclared") then
    ffi.cdef[[
        typedef int WarMFStartupDeclared;
        long MFStartup(uint32_t, uint32_t);
        long MFTEnumEx(WarGUID, uint32_t, const WarMFTTypeInfo*, const WarMFTTypeInfo*, void***, uint32_t*);
        long MFCreateMediaType(void**);
        long MFCreateSample(void**);
        long MFCreateMemoryBuffer(uint32_t, void**);
    ]]
end
local ole = ffi.load("ole32")

local function guid(s)
    local g = ffi.new("WarGUID")
    local a, b, c = s:match("^(%x+)%-(%x+)%-(%x+)%-")
    g.a, g.b, g.c = tonumber(a, 16), tonumber(b, 16), tonumber(c, 16)
    local rest = s:sub(-17):gsub("%-", "")
    for i = 0, 7 do g.d[i] = tonumber(rest:sub(i*2+1, i*2+2), 16) end
    return g
end

local G = {
    video          = guid("73646976-0000-0010-8000-00AA00389B71"),
    h264           = guid("34363248-0000-0010-8000-00AA00389B71"),
    nv12           = guid("3231564E-0000-0010-8000-00AA00389B71"),
    major          = guid("48eba18e-f8c9-4687-bf11-0a74c9f96a8f"),
    subtype        = guid("f7e34c9a-42e8-4714-b74b-cb29d72c35e5"),
    frame_size     = guid("1652c33d-d6b2-4012-b834-72030849a37d"),
    frame_rate     = guid("c459a2e8-3d2c-4e44-b132-fee5156c7bb0"),
    bitrate        = guid("20332624-fb0d-4d9e-bd0d-cbf6786c102e"),
    interlace      = guid("e2724bb8-e676-4806-b4b2-a8d6efb44ccd"),
    aspect         = guid("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6"),
    profile        = guid("ad76a80b-2d5c-4e0b-b375-64e520137036"),
    stride         = guid("644b4e48-1e02-4516-b0eb-c01ca9d49ac6"),
    encoder        = guid("f79eac7d-e545-4387-bdee-d647d7bde42a"),
    decoder        = guid("d6c02d4b-6833-45b4-971a-05a4b04bab91"),
    async_unlock   = guid("e5666d6b-3422-4eb6-a421-da7db1f8e207"),
    low_latency    = guid("9c27891a-ed7a-40e1-88e8-b22727a024ee"),
    clean_point    = guid("9cdf01d8-a0f0-43ba-b077-eaa06cbd728a"),
    transform      = guid("bf94c121-5b05-4e6f-8000-ba598961414d"),
    events         = guid("2CD0BD52-BCD5-4B89-B62C-EADC0C031E7D"),
    codecapi       = guid("901db4c7-31ce-41a2-85dc-8fa0bf41b8da"),
    rate_control   = guid("1c0608e9-370c-4710-8a58-cb6181c42423"),
    gop            = guid("95f31b26-95a4-41aa-9303-246a7fc6eef1"),
    bframes        = guid("8d390aac-dc5c-4200-b57f-814d04babab2"),
    force_key      = guid("398c1b98-8353-475a-9ef2-8f265d260345"),
    decode_threads = guid("9561c3e8-ea9e-4435-9b1e-a93e691894d8"),
    d3d11_aware    = guid("206b4fc8-fcf9-4c51-afe3-9764369e33a0"),
    multithread    = guid("9B7E4E00-342C-4106-A19F-4F2704F689F0"),
    dxgi_buffer    = guid("e7174cfa-1c9e-48b1-8866-626226bfc258"),
    texture2d      = guid("6f15aaf2-d208-4e89-9ab4-489535d34f9c"),
}

local types = {}
local function call(obj, index, signature, ...)
    types[signature] = types[signature] or ffi.typeof(signature)
    return ffi.cast(types[signature], ffi.cast("void***", obj)[0][index])(obj, ...)
end

local function hr(v) return tonumber(ffi.cast("int32_t", v)) end

local function check(v, what)
    if hr(v) < 0 then error(string.format("%s failed: 0x%08X", what, hr(v) % 2^32), 2) end
end

local function release(obj)
    if obj ~= nil then call(obj, 2, "uint32_t(*)(void*)") end
end

local function query(obj, iid)
    local p = ffi.new("void*[1]")
    if hr(call(obj, 0, "long(*)(void*, const WarGUID*, void**)", iid, p)) < 0 then return nil end
    return p[0]
end

local function set_u32(obj, key, v)
    return hr(call(obj, 21, "long(*)(void*, const WarGUID*, uint32_t)", key, v))
end

local function set_u64(obj, key, v)
    return hr(call(obj, 22, "long(*)(void*, const WarGUID*, uint64_t)", key, v))
end

local function set_guid(obj, key, v)
    return hr(call(obj, 24, "long(*)(void*, const WarGUID*, const WarGUID*)", key, v))
end

local function get_u32(obj, key)
    local v = ffi.new("uint32_t[1]")
    if hr(call(obj, 7, "long(*)(void*, const WarGUID*, uint32_t*)", key, v)) < 0 then return nil end
    return v[0]
end

local function get_u64(obj, key)
    local v = ffi.new("uint64_t[1]")
    if hr(call(obj, 8, "long(*)(void*, const WarGUID*, uint64_t*)", key, v)) < 0 then return nil end
    return v[0]
end

local function same_guid(a, b) return a ~= nil and ffi.string(a, 16) == ffi.string(b, 16) end

local function get_guid(obj, key)
    local g = ffi.new("WarGUID")
    if hr(call(obj, 10, "long(*)(void*, const WarGUID*, WarGUID*)", key, g)) < 0 then return nil end
    return g
end

local qpc, qpf = ffi.new("int64_t[1]"), ffi.new("int64_t[1]")
ffi.C.QueryPerformanceFrequency(qpf)

local function now()
    ffi.C.QueryPerformanceCounter(qpc)
    return tonumber(qpc[0]) / tonumber(qpf[0])
end

-- Yield while waiting for the encoder. A 1 ms sleep can cost several milliseconds.
local function wait_for(done, limit)
    local start = now()
    while not done() do
        local waited = now()-start
        if waited > limit then return false end
        ffi.C.Sleep(waited < 0.02 and 0 or 1)
    end
    return true
end

local started = false
local function startup()
    if started then return end
    ole.CoInitializeEx(nil, 0)
    check(mfplat.MFStartup(0x00020070, 0), "MFStartup")
    started = true
end

local function enum(category, flags, input, output)
    local inp, out = ffi.new("WarMFTTypeInfo"), ffi.new("WarMFTTypeInfo")
    inp.major, inp.sub, out.major, out.sub = G.video, input, G.video, output
    local list, count = ffi.new("void**[1]"), ffi.new("uint32_t[1]")
    check(mfplat.MFTEnumEx(category, flags, inp, out, list, count), "MFTEnumEx")
    local result = {}
    for i = 0, count[0]-1 do result[#result+1] = list[0][i] end
    ole.CoTaskMemFree(list[0])
    return result
end

local function media_type(sub, w, h, fps)
    local p = ffi.new("void*[1]")
    check(mfplat.MFCreateMediaType(p), "MFCreateMediaType")
    local t = p[0]
    set_guid(t, G.major, G.video)
    set_guid(t, G.subtype, sub)
    if w then set_u64(t, G.frame_size, ffi.cast("uint64_t", w)*2^32 + h) end
    set_u64(t, G.frame_rate, ffi.cast("uint64_t", fps or 60)*2^32 + 1)
    set_u32(t, G.interlace, 2)
    set_u64(t, G.aspect, ffi.cast("uint64_t", 1)*2^32 + 1)
    return t
end

local function sample_of(a, alen, b, blen, time)
    local buffer = ffi.new("void*[1]")
    check(mfplat.MFCreateMemoryBuffer(alen + (blen or 0), buffer), "MFCreateMemoryBuffer")
    local p = ffi.new("uint8_t*[1]")
    check(call(buffer[0], 3, "long(*)(void*, uint8_t**, uint32_t*, uint32_t*)", p, nil, nil), "Lock")
    ffi.copy(p[0], a, alen)
    if b then ffi.copy(p[0] + alen, b, blen) end
    call(buffer[0], 4, "long(*)(void*)")
    call(buffer[0], 6, "long(*)(void*, uint32_t)", alen + (blen or 0))
    local sample = ffi.new("void*[1]")
    check(mfplat.MFCreateSample(sample), "MFCreateSample")
    call(sample[0], 42, "long(*)(void*, void*)", buffer[0])
    release(buffer[0])
    call(sample[0], 36, "long(*)(void*, int64_t)", time)
    call(sample[0], 38, "long(*)(void*, int64_t)", 166667)
    return sample[0]
end

local function empty_sample(size)
    local buffer, sample = ffi.new("void*[1]"), ffi.new("void*[1]")
    check(mfplat.MFCreateMemoryBuffer(size, buffer), "MFCreateMemoryBuffer")
    check(mfplat.MFCreateSample(sample), "MFCreateSample")
    call(sample[0], 42, "long(*)(void*, void*)", buffer[0])
    release(buffer[0])
    return sample[0]
end

-- The pointer is only valid while the sample is locked.
local function with_bytes(sample, fn)
    local buffer = ffi.new("void*[1]")
    check(call(sample, 41, "long(*)(void*, void**)", buffer), "ConvertToContiguousBuffer")
    local p, len = ffi.new("uint8_t*[1]"), ffi.new("uint32_t[1]")
    check(call(buffer[0], 3, "long(*)(void*, uint8_t**, uint32_t*, uint32_t*)", p, nil, len), "Lock")
    local ok, a, b = pcall(fn, p[0], len[0])
    call(buffer[0], 4, "long(*)(void*)")
    release(buffer[0])
    if not ok then error(a, 0) end
    return a, b
end

local NEED_MORE, STREAM_CHANGE, NO_EVENTS = -1072861838, -1072861855, -1072873856

local function pull(transform, size)
    local info = ffi.new("WarMFTOutputInfo")
    call(transform, 7, "long(*)(void*, uint32_t, WarMFTOutputInfo*)", 0, info)
    local out, status = ffi.new("WarMFTOutput[1]"), ffi.new("uint32_t[1]")
    if band(info.flags, 0x100 + 0x200) == 0 then out[0].sample = empty_sample(info.size > 0 and info.size or size) end
    local result = hr(call(transform, 25, "long(*)(void*, uint32_t, uint32_t, WarMFTOutput*, uint32_t*)",
        0, 1, out, status))
    return result, out[0].sample, out[0].events
end

local function codec_value(transform, key, value, kind)
    local api = query(transform, G.codecapi)
    if not api then return false end
    local v = ffi.new("WarVariant")
    v.vt, v.val = kind or 19, value
    local result = hr(call(api, 9, "long(*)(void*, const WarGUID*, WarVariant*)", key, v))
    release(api)
    return result >= 0
end

local M = {}

-- The encoder can buffer a frame and return nil.
function M.encoder(w, h, bitrate)
    startup()
    local candidates = {}
    for _, hardware in ipairs({true, false}) do
        local flags = hardware and (0x2 + 0x4 + 0x40) or (0x1 + 0x40)
        for _, act in ipairs(enum(G.encoder, flags, G.nv12, G.h264)) do
            candidates[#candidates+1] = { act = act, async = hardware }
        end
    end
    local last_error
    for _, c in ipairs(candidates) do
        local ok, enc = pcall(function()
            local p = ffi.new("void*[1]")
            check(call(c.act, 33, "long(*)(void*, const WarGUID*, void**)", G.transform, p), "ActivateObject")
            local t = p[0]
            local attrs = ffi.new("void*[1]")
            if hr(call(t, 8, "long(*)(void*, void**)", attrs)) >= 0 and attrs[0] ~= nil then
                if c.async then set_u32(attrs[0], G.async_unlock, 1) end
                set_u32(attrs[0], G.low_latency, 1)
                release(attrs[0])
            end
            codec_value(t, G.rate_control, 0)
            codec_value(t, G.gop, 3600)
            codec_value(t, G.bframes, 0)
            codec_value(t, G.low_latency, 0xFFFF, 11)
            local out = media_type(G.h264, w, h)
            set_u32(out, G.bitrate, bitrate)
            set_u32(out, G.profile, 100)
            check(call(t, 16, "long(*)(void*, uint32_t, void*, uint32_t)", 0, out, 0), "SetOutputType")
            release(out)
            local inp = media_type(G.nv12, w, h)
            check(call(t, 15, "long(*)(void*, uint32_t, void*, uint32_t)", 0, inp, 0), "SetInputType")
            release(inp)
            call(t, 23, "long(*)(void*, uint32_t, uintptr_t)", 0x10000000, 0)
            call(t, 23, "long(*)(void*, uint32_t, uintptr_t)", 0x10000003, 0)
            return {
                transform = t, async = c.async,
                events = c.async and query(t, G.events) or nil, credit = 0
            }
        end)
        if ok then
            for _, other in ipairs(candidates) do release(other.act) end
            enc.size = w*h*3/2
            enc.frames = 0
            return setmetatable(enc, {__index = M.Encoder})
        end
        last_error = enc
    end
    for _, other in ipairs(candidates) do release(other.act) end
    error(last_error or "no H.264 encoder")
end

M.Encoder = {}
local function take(enc, sample)
    local key = get_u32(sample, G.clean_point) == 1
    local data = with_bytes(sample, function(p, len) return ffi.string(p, len) end)
    release(sample)
    return data, key
end

local function events(enc, out)
    local e, kind = ffi.new("void*[1]"), ffi.new("uint32_t[1]")
    while true do
        local result = hr(call(enc.events, 3, "long(*)(void*, uint32_t, void**)", 1, e))
        if result == NO_EVENTS then return end
        check(result, "GetEvent")
        call(e[0], 33, "long(*)(void*, uint32_t*)", kind)
        release(e[0])
        if kind[0] == 601 then enc.credit = enc.credit + 1
        elseif kind[0] == 602 then
            local status, sample, evts = pull(enc.transform, enc.size)
            if evts ~= nil then release(evts) end
            if status >= 0 and sample ~= nil then out[#out+1] = {take(enc, sample)}
            elseif sample ~= nil then release(sample) end
        end
    end
end

function M.Encoder:encode(y, ylen, uv, uvlen, time, force_key)
    if force_key then codec_value(self.transform, G.force_key, 1) end
    local sample = sample_of(y, ylen, uv, uvlen, time)
    local out = {}
    if self.async then
        if not wait_for(function() events(self, out); return self.credit > 0 end, 0.25) then
            release(sample)
            error("hardware encoder stalled")
        end
        self.credit = self.credit - 1
        check(call(self.transform, 24, "long(*)(void*, uint32_t, void*, uint32_t)", 0, sample, 0), "ProcessInput")
        release(sample)
        wait_for(function() events(self, out); return #out > 0 end, 0.1)
    else
        check(call(self.transform, 24, "long(*)(void*, uint32_t, void*, uint32_t)", 0, sample, 0), "ProcessInput")
        release(sample)
        while true do
            local status, s, evts = pull(self.transform, self.size)
            if evts ~= nil then release(evts) end
            if status < 0 then if s ~= nil then release(s) end; break end
            if s ~= nil then out[#out+1] = {take(self, s)} end
        end
    end
    if #out == 0 then return nil end
    local parts, key = {}, false
    for i, o in ipairs(out) do parts[i] = o[1]; key = key or o[2] end
    self.frames = self.frames + 1
    return table.concat(parts), key
end

function M.Encoder:close()
    if self.events then release(self.events) end
    release(self.transform)
end

-- https://learn.microsoft.com/windows/win32/medfound/supporting-direct3d-11-video-decoding-in-media-foundation
local function d3d_manager()
    local ok, d3d = pcall(ffi.load, "d3d11")
    if not ok then return nil end
    if not pcall(ffi.typeof, "WarD3DDeclared") then
        ffi.cdef[[
            typedef int WarD3DDeclared;
            typedef struct { uint32_t Width, Height, MipLevels, ArraySize, Format, Count, Quality, Usage, BindFlags, CPUAccessFlags, MiscFlags; } WarTex2DDesc;
            typedef struct { void* pData; uint32_t RowPitch, DepthPitch; } WarMapped;
            long D3D11CreateDevice(void*, int, void*, uint32_t, const int*, uint32_t, uint32_t, void**, int*, void**);
            long MFCreateDXGIDeviceManager(uint32_t*, void**);
        ]]
    end
    local device, context = ffi.new("void*[1]"), ffi.new("void*[1]")
    -- Hardware driver, video and BGRA support, SDK version 7.
    if hr(d3d.D3D11CreateDevice(nil, 1, nil, 0x800 + 0x20, nil, 0, 7, device, nil, context)) < 0 then return nil end
    release(context[0])
    local protect = query(device[0], G.multithread)
    if protect then call(protect, 5, "int(*)(void*, int)", 1); release(protect) end
    local token, manager = ffi.new("uint32_t[1]"), ffi.new("void*[1]")
    if hr(mfplat.MFCreateDXGIDeviceManager(token, manager)) < 0 then release(device[0]); return nil end
    if hr(call(manager[0], 7, "long(*)(void*, void*, uint32_t)", device[0], token[0])) < 0 then
        release(manager[0]); release(device[0]); return nil
    end
    return manager[0], device[0]
end

function M.decoder()
    startup()
    local list = enum(G.decoder, 0x1 + 0x40, G.h264, G.nv12)
    assert(#list > 0, "no H.264 decoder")
    local p = ffi.new("void*[1]")
    local result = call(list[1], 33, "long(*)(void*, const WarGUID*, void**)", G.transform, p)
    for _, act in ipairs(list) do release(act) end
    check(result, "ActivateObject")
    local t = p[0]
    local attrs = ffi.new("void*[1]")
    local aware = false
    if hr(call(t, 8, "long(*)(void*, void**)", attrs)) >= 0 and attrs[0] ~= nil then
        set_u32(attrs[0], G.low_latency, 1)
        aware = get_u32(attrs[0], G.d3d11_aware) == 1
        release(attrs[0])
    end
    local dec = setmetatable({ transform = t }, { __index = M.Decoder })
    if aware and os.getenv("WAR_DECODE_HW") ~= "0" then
        local manager, device = d3d_manager()
        if manager then
            -- Set the D3D manager before negotiating media types.
            if hr(call(t, 23, "long(*)(void*, uint32_t, uintptr_t)", 2, ffi.cast("uintptr_t", manager))) >= 0 then
                dec.manager, dec.device = manager, device
                local context = ffi.new("void*[1]")
                call(device, 40, "void(*)(void*, void**)", context) -- GetImmediateContext
                dec.context = context[0]
            else
                release(manager); release(device)
            end
        end
    end
    local inp = media_type(G.h264)
    check(call(t, 15, "long(*)(void*, uint32_t, void*, uint32_t)", 0, inp, 0), "decoder SetInputType")
    release(inp)
    dec:output_type()
    call(t, 23, "long(*)(void*, uint32_t, uintptr_t)", 0x10000000, 0)
    return dec
end

M.Decoder = {}
function M.Decoder:output_type()
    for i = 0, 63 do
        local p = ffi.new("void*[1]")
        if hr(call(self.transform, 14, "long(*)(void*, uint32_t, uint32_t, void**)", 0, i, p)) < 0 then break end
        if same_guid(get_guid(p[0], G.subtype), G.nv12) then
            local ok = hr(call(self.transform, 16, "long(*)(void*, uint32_t, void*, uint32_t)", 0, p[0], 0)) >= 0
            local size = get_u64(p[0], G.frame_size)
            local stride = get_u32(p[0], G.stride)
            release(p[0])
            if ok then
                if size then self.w, self.h = tonumber(rshift(size, 32)), tonumber(band(size, 0xFFFFFFFF)) end
                self.stride = stride and tonumber(ffi.cast("int32_t", stride)) or self.w
                if not self.stride or self.stride <= 0 then self.stride = self.w end
                return true
            end
        else
            release(p[0])
        end
    end
    return false
end

-- Use a staging texture to avoid locking the decoder surface on every frame.
local function read_texture(self, sample, alloc)
    local buffer = ffi.new("void*[1]")
    if hr(call(sample, 40, "long(*)(void*, uint32_t, void**)", 0, buffer)) < 0 then return nil end
    local dxgi = query(buffer[0], G.dxgi_buffer)
    release(buffer[0])
    if not dxgi then return nil end
    local texture, index = ffi.new("void*[1]"), ffi.new("uint32_t[1]")
    local got = hr(call(dxgi, 3, "long(*)(void*, const WarGUID*, void**)", G.texture2d, texture)) >= 0
    call(dxgi, 4, "long(*)(void*, uint32_t*)", index)
    release(dxgi)
    if not got then return nil end
    local desc = ffi.new("WarTex2DDesc")
    call(texture[0], 10, "void(*)(void*, WarTex2DDesc*)", desc)
    if desc.Height % 2 ~= 0 then release(texture[0]); return nil end
    if not self.staging or self.staging_w ~= desc.Width or self.staging_h ~= desc.Height then
        if self.staging then release(self.staging) end
        self.staging = nil
        local want = ffi.new("WarTex2DDesc")
        want.Width, want.Height, want.MipLevels, want.ArraySize, want.Format = desc.Width, desc.Height, 1, 1, desc.Format
        want.Count, want.Usage, want.CPUAccessFlags = 1, 3, 0x20000 -- staging, cpu read
        local staging = ffi.new("void*[1]")
        if hr(call(self.device, 5, "long(*)(void*, const WarTex2DDesc*, const void*, void**)", want, nil, staging)) < 0 then
            release(texture[0]); return nil
        end
        self.staging, self.staging_w, self.staging_h = staging[0], desc.Width, desc.Height
    end
    call(self.context, 46, "void(*)(void*, void*, uint32_t, uint32_t, uint32_t, uint32_t, void*, uint32_t, const void*)",
        self.staging, 0, 0, 0, 0, texture[0], index[0], nil)
    release(texture[0])
    local mapped = ffi.new("WarMapped")
    if hr(call(self.context, 14, "long(*)(void*, void*, uint32_t, int, uint32_t, WarMapped*)",
            self.staging, 0, 1, 0, mapped)) < 0 then
        return nil
    end
    local pitch, rows = mapped.RowPitch, desc.Height
    local len = pitch*rows*3/2
    local obj
    if alloc then
        local ptr
        ptr, obj = alloc(len)
        ffi.copy(ptr, mapped.pData, len)
    else
        obj = ffi.string(mapped.pData, len)
    end
    call(self.context, 15, "void(*)(void*, void*, uint32_t)", self.staging, 0)
    return obj, pitch, rows, len
end

-- Keep the buffer owner alive while writing through its pointer.
function M.Decoder:decode(bytes, time, alloc)
    local sample = sample_of(bytes, #bytes, nil, nil, time or 0)
    local result = hr(call(self.transform, 24, "long(*)(void*, uint32_t, void*, uint32_t)", 0, sample, 0))
    release(sample)
    check(result, "decoder ProcessInput")
    local info = ffi.new("WarMFTOutputInfo")
    local picture, size
    for _ = 1, 8 do
        call(self.transform, 7, "long(*)(void*, uint32_t, WarMFTOutputInfo*)", 0, info)
        local provides = band(info.flags, 0x100 + 0x200) ~= 0
        local need = info.size > 0 and info.size or (self.w or 1920)*(self.h or 1088)*3/2
        if not provides and (not self.sample or self.sample_size ~= need) then
            if self.sample then release(self.sample) end
            self.sample, self.sample_size = empty_sample(need), need
        end
        local out, status = ffi.new("WarMFTOutput[1]"), ffi.new("uint32_t[1]")
        if not provides then
            -- The decoder expects an empty output buffer.
            local buffer = ffi.new("void*[1]")
            if hr(call(self.sample, 40, "long(*)(void*, uint32_t, void**)", 0, buffer)) >= 0 then
                call(buffer[0], 6, "long(*)(void*, uint32_t)", 0)
                release(buffer[0])
            end
            out[0].sample = self.sample
        end
        local r = hr(call(self.transform, 25, "long(*)(void*, uint32_t, uint32_t, WarMFTOutput*, uint32_t*)",
            0, 1, out, status))
        if out[0].events ~= nil then release(out[0].events) end
        local s = out[0].sample
        if r == STREAM_CHANGE then
            if provides and s ~= nil then release(s) end
            assert(self:output_type(), "decoder output type")
        elseif r < 0 then
            if provides and s ~= nil then release(s) end
            break
        elseif s ~= nil and self.context and select(1, (function()
            local obj, pitch, rows, len = read_texture(self, s, alloc)
            if obj then picture, size, self.read_stride, self.read_rows = obj, len, pitch, rows end
            return obj ~= nil
        end)()) then
            if provides then release(s) end
        elseif s ~= nil then
            self.read_stride = nil
            picture, size = with_bytes(s, function(p, len)
                if alloc then
                    local ptr, obj = alloc(len)
                    ffi.copy(ptr, p, len)
                    return obj, len
                end
                return ffi.string(p, len), len
            end)
            if provides then release(s) end
        end
    end
    if not picture then return nil end
    if self.read_stride then return picture, self.read_stride, self.read_rows, size end
    -- NV12 rows and planes can both include padding.
    local stride = self.stride or self.w
    return picture, stride, math.floor(size / (stride*1.5)), size
end

function M.Decoder:close()
    if self.sample then release(self.sample) end
    if self.staging then release(self.staging) end
    if self.context then release(self.context) end
    release(self.transform)
    if self.manager then release(self.manager) end
    if self.device then release(self.device) end
end

function M.available()
    local ok, result = pcall(function()
        startup()
        local list = enum(G.decoder, 0x1 + 0x40, G.h264, G.nv12)
        for _, act in ipairs(list) do release(act) end
        return #list > 0
    end)
    return ok and result
end

return M
