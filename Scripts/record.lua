local Record = {}

local VERSION, JOURNAL_LIMIT, ARCHIVE_LIMIT, BURST = 1, 400, 30, 4

local function encode(value, indent)
    local kind = type(value)
    if kind == "number" then return value == math.floor(value) and string.format("%d", value) or string.format("%.3f", value) end
    if kind == "string" then return string.format("%q", value) end
    if kind == "boolean" then return tostring(value) end
    if kind ~= "table" then return "nil" end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then return a < b end
        return type(a) == "number"
    end)
    local inner = indent .. " "
    local parts = {}
    for _, key in ipairs(keys) do
        local label = type(key) == "number" and "[" .. key .. "]" or "[" .. string.format("%q", key) .. "]"
        parts[#parts + 1] = inner .. label .. " = " .. encode(value[key], inner)
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

function Record.encode(value) return "return " .. encode(value, "") .. "\n" end

function Record.decode(text)
    if type(text) ~= "string" or text == "" then return nil end
    local chunk = load(text, "chronicle", "t", {})
    if not chunk then return nil end
    local ok, value = pcall(chunk)
    if ok and type(value) == "table" then return value end
end

function Record.read(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("a")
    file:close()
    return Record.decode(text)
end

function Record.write(path, value)
    local temporary = path .. ".tmp"
    local file = io.open(temporary, "w")
    if not file then return false end
    file:write(Record.encode(value))
    file:close()
    os.remove(path)
    return os.rename(temporary, path) ~= nil
end

local COUNTERS = {
    "distance", "days", "emissions", "deaths", "closeCalls", "damage", "worstHit", "crafted", "recipes", "meals", "drinks",
    "medicine", "containers", "trades", "trips", "maxRadiation",
}

function Record.new(day)
    local record = { version = VERSION, startDay = day, stats = {}, kills = {}, statCounts = {}, eaten = {}, crafts = {}, places = {}, journal = {}, startedAt = os.time() }
    for _, name in ipairs(COUNTERS) do record.stats[name] = 0 end
    return record
end

function Record.repair(record, day)
    if type(record) ~= "table" or record.version ~= VERSION then return Record.new(day) end
    for _, field in ipairs({ "stats", "kills", "statCounts", "eaten", "crafts", "places", "journal" }) do
        if type(record[field]) ~= "table" then record[field] = {} end
    end
    for _, name in ipairs(COUNTERS) do
        if type(record.stats[name]) ~= "number" then record.stats[name] = 0 end
    end
    if type(record.startDay) ~= "number" then record.startDay = day end
    Record.dropBursts(record)
    return record
end

function Record.dropBursts(record)
    local counts = {}
    local function key(entry) return tostring(entry.day) .. "|" .. tostring(entry.time) .. "|" .. tostring(entry.tone) end
    for _, entry in ipairs(record.journal) do counts[key(entry)] = (counts[key(entry)] or 0) + 1 end
    local kept = {}
    for _, entry in ipairs(record.journal) do
        if entry.tone ~= "good" or counts[key(entry)] < BURST then kept[#kept + 1] = entry end
    end
    record.journal = kept
end

function Record.add(record, entry)
    local journal = record.journal
    journal[#journal + 1] = entry
    while #journal > JOURNAL_LIMIT do table.remove(journal, 1) end
end

function Record.bump(map, key, amount)
    map[key] = (map[key] or 0) + (amount or 1)
    return map[key]
end

function Record.total(map)
    local sum = 0
    for _, value in pairs(map) do sum = sum + value end
    return sum
end

function Record.top(map)
    local best, bestValue
    for key, value in pairs(map) do
        if not bestValue or value > bestValue or (value == bestValue and key < best) then best, bestValue = key, value end
    end
    return best, bestValue
end

function Record.archive(path, summary)
    local list = Record.read(path) or {}
    list[#list + 1] = summary
    while #list > ARCHIVE_LIMIT do table.remove(list, 1) end
    return Record.write(path, list)
end

return Record
