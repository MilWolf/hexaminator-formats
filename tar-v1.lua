-- TAR archive format (POSIX ustar / GNU tar's compatible base layout): a sequence of 512-byte
-- headers, each followed by that entry's file data padded up to a multiple of 512 bytes,
-- terminated by two consecutive all-zero 512-byte blocks. Only this common ustar-style layout
-- is decoded -- the older pre-POSIX "v7" header (no magic/version/uname/gname/prefix fields)
-- and GNU tar's own extensions (long names via "@LongLink" pseudo-entries, sparse files, pax
-- extended headers) still parse fine as ordinary 512-byte headers, just without their
-- extension data being interpreted specially.

local BLOCK_SIZE = 512

-- The numeric header fields are ASCII octal digits, NUL/space-padded -- tonumber's own base-8
-- mode does the actual conversion once the padding is trimmed off.
local function octalToNumber(str)
    local digits = string.match(str, "^[0-7]*")
    if digits == nil or digits == "" then
        return 0
    end
    return tonumber(digits, 8)
end

-- How much space an entry's data actually occupies in the archive, padding included.
local function paddedSize(size)
    local remainder = size % BLOCK_SIZE
    if remainder == 0 then
        return size
    end
    return size + (BLOCK_SIZE - remainder)
end

-- struct(...) discards whatever the function it wraps returns (there's no enclosing frame to
-- hand a value back to), so the entry's data size -- decoded from a field this same function
-- reads -- is threaded back out to Entry() through a shared upvalue instead.
local lastEntrySize = 0

local function Header()
    char("Name", 100, "#E6194B")
    char("Mode", 8, "#3CB44B")
    char("Uid", 8, "#4363D8")
    char("Gid", 8, "#F58231")
    local sizeField = char("Size", 12, "#911EB4")
    char("Mtime", 12, "#42D4F4")
    char("Checksum", 8, "#F032E6")
    char("TypeFlag", 1, "#FFE119")
    char("LinkName", 100, "#BFEF45")
    char("Magic", 6, "#469990")
    char("Version", 2, "#9A6324")
    char("UserName", 32, "#800000")
    char("GroupName", 32, "#000075")
    char("DevMajor", 8, "#F58231")
    char("DevMinor", 8, "#42D4F4")
    char("Prefix", 155, "#E6194B")
    raw("Padding", 12, "#808080")
    lastEntrySize = octalToNumber(sizeField)
end

local function Entry()
    struct("header", "Header", Header)
    local size = lastEntrySize
    if size > 0 then
        raw("Data", size, "#4FD1A0")
        local padding = paddedSize(size) - size
        if padding > 0 then
            raw("Padding", padding, "#9B9B9B")
        end
    end
end

format {
    name = "TAR",
    pattern = "*.tar",
    root = "TarFile",
    endian = "big",
}

function TarFile()
    while pos() + BLOCK_SIZE <= eof() do
        -- The end-of-archive marker is two consecutive all-zero blocks; a real header's Name
        -- never starts with four NUL bytes, so that's enough to tell the two apart cheaply
        -- without reading (and comparing) the whole 512-byte block.
        if peek(pos(), 4) == 0 then
            break
        end
        struct("entry", "Entry", Entry)
    end

    if pos() < eof() then
        raw("EndOfArchive", eof() - pos(), "#808080")
    end
end
