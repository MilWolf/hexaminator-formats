-- MP3 (MPEG-1 Audio Layer III) format: an optional leading ID3v2 tag, a run of audio frames,
-- and an optional trailing 128-byte ID3v1 tag. Only the MPEG-1/Layer-III bitrate and sample
-- rate tables are implemented.

local bitrateV1L3 = {0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0}
local samplerateV1 = {44100, 48000, 32000, 0}

local function Id3v2Header()
    char("Magic", 3, "#E6194B")
    u8("MajorVersion", "#3CB44B")
    u8("Revision", "#4363D8")
    u8("Flags", "#F58231")
    local sizeByte0 = u8("sizeByte0")
    local sizeByte1 = u8("sizeByte1")
    local sizeByte2 = u8("sizeByte2")
    local sizeByte3 = u8("sizeByte3")
    -- Synchsafe integer: 7 significant bits per byte.
    local declaredSize = bit32.bor(
        bit32.lshift(sizeByte0, 21),
        bit32.lshift(sizeByte1, 14),
        bit32.lshift(sizeByte2, 7),
        sizeByte3)
    raw("Data", declaredSize, "#911EB4")
end

local function Id3v1Tag()
    raw("tag", 128, "#D14FB1")
end

-- The unofficial-but-universal "LAME tag" an encoder appends right after the Xing/Info VBR
-- header, 36 bytes total: a 9-byte identification string (what shows up as visible ASCII
-- inside what would otherwise look like opaque audio data -- "LAME3.100" and similar), then a
-- handful of well-documented encoder settings. The replay-gain/encoder-delay/preset/CRC fields
-- that follow have bit layouts that have proven inconsistent across LAME versions in the wild;
-- rather than risk a confidently-wrong decode of those, they're left as one opaque, correctly-
-- sized span.
local function LameTag()
    char("EncoderVersion", 9, "#E6194B")
    bits("InfoTagRevision", 4, "#3CB44B")
    bits("VbrMethod", 4, "#4363D8")
    u8("LowpassFilter", "#F58231")
    raw("Extra", 25, "#9B9B9B")
end

-- LAME (and other encoders) replace the very first frame's real audio with statistics about
-- the whole file -- "Xing" when the file is VBR, "Info" when it's CBR -- placed right after
-- the side info every frame reserves for the decoder's bit reservoir, whether or not that
-- particular frame is real audio.
local function VbrHeader()
    char("Tag", 4, "#E6194B")
    local flags = u32("Flags", "#3CB44B")
    if bit32.band(flags, 0x1) ~= 0 then
        u32("Frames", "#4363D8")
    end
    if bit32.band(flags, 0x2) ~= 0 then
        u32("Bytes", "#F58231")
    end
    if bit32.band(flags, 0x4) ~= 0 then
        raw("Toc", 100, "#911EB4")
    end
    if bit32.band(flags, 0x8) ~= 0 then
        u32("Quality", "#42D4F4")
    end
    if peekString(pos(), 4) == "LAME" then
        struct("lame", "LameTag", LameTag, "#F032E6")
    end
end

local function Frame()
    u8("sync8", "#E6194B")
    bits("sync3", 3)
    local version = bits("version", 2, "#3CB44B")
    local layer = bits("layer", 2, "#4363D8")
    bits("protection", 1)
    local bitrateIndex = bits("bitrateIndex", 4, "#F58231")
    local sampleRateIndex = bits("sampleRateIndex", 2, "#911EB4")
    local padding = bits("padding", 1)
    bits("priv", 1)
    local channelMode = bits("channelMode", 2, "#42D4F4")
    bits("modeExt", 2)
    bits("copyright", 1)
    bits("original", 1)
    bits("emphasis", 2)

    local bitrateKbps = bitrateV1L3[bitrateIndex + 1]
    local sampleRateHz = samplerateV1[sampleRateIndex + 1]
    local frameSize = math.floor(144 * bitrateKbps * 1000 / sampleRateHz) + padding
    local audioSize = frameSize - 4

    -- Side info is 32 bytes for MPEG1 stereo/joint-stereo/dual-channel, 17 for MPEG1 mono
    -- (channelMode 3) -- checking right after it for "Xing"/"Info" is how a real decoder finds
    -- this header too, rather than assuming it's always on literally the first frame.
    local sideInfoSize = (channelMode == 3) and 17 or 32
    local hasVbrHeader = sideInfoSize < audioSize and (
        peekString(pos() + sideInfoSize, 4) == "Xing" or peekString(pos() + sideInfoSize, 4) == "Info")

    if hasVbrHeader then
        local audioStart = pos()
        raw("SideInfo", sideInfoSize, "#888888")
        struct("vbrHeader", "VbrHeader", VbrHeader)
        local remaining = audioSize - (pos() - audioStart)
        if remaining > 0 then
            raw("AudioData", remaining, "#4FD1A0")
        end
    else
        raw("AudioData", audioSize, "#4FD1A0")
    end
end

format {
    name = "MP3",
    pattern = "*.mp3",
    root = "Mp3File",
    endian = "big",
}

function Mp3File()
    local hasId3v2 = peekString(0, 3) == "ID3"
    if hasId3v2 then
        struct("tag", "Id3v2Header", Id3v2Header)
    end

    while pos() < eof() do
        if peekString(pos(), 3) == "TAG" then
            break
        end
        struct("frame", "Frame", Frame)
    end

    local hasId3v1 = peekString(eof() - 128, 3) == "TAG"
    if hasId3v1 then
        struct("tail", "Id3v1Tag", Id3v1Tag)
    end
end
