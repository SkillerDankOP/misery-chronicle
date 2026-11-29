local Record = require("record")
local World = require("world")
local Journal = require("journal")
local T = require("lang")

local TAG = "[MiseryChronicle] "
local function log(message) print(TAG .. message .. "\n") end
local valid, try = Hub.ui.valid, Hub.ui.try

local settings = Hub.settings({
    title = "Chronicle",
    translate = T,
    { key = "journalKey", label = "Open the chronicle", type = "keybind", default = "J" },
    { key = "notes", label = "Show milestones as notes", type = "toggle", default = true },
})

local INVENTORY = "/Game/SurvivalGameKitV2/Components/BP_PlayerInventory.BP_PlayerInventory_C"
local HOOKS = {
    death = "/Game/SurvivalGameKitV2/Blueprints/Characters/BP_SGKMasterCharacter.BP_SGKMasterCharacter_C:OnDied",
    save = "/Game/SurvivalGameKitV2/Blueprints/Saving/BP_SaveSystem.BP_SaveSystem_C:SaveGame",
}
local ITEM_ID = "ID_2_84C2CB8945979246059C568DCD463423"
local NOTE = { message = "Message_2_7839810D4B82BA098B267494175BD032", color = "TextColor_6_3EB6E95D4D2888E776728988C692E288" }
local NOTE_COLOR = { R = 0.85, G = 0.9, B = 0.7, A = 1 }
local POLL_MS, PLACE_SECONDS, BASE_SECONDS, NAMES_PER_TICK = 1000, 3, 60, 60
local SHOWN_ENTRIES, PREPARE_SECONDS, PREPARE_DELAY = 80, 30, 15
local MAX_SPEED, CLOSE_CALL, RECOVERED, RADIATION_WARN = 2500, 0.15, 0.4, 0.5
local HOME_RADIUS, BASE_SPREAD, TRIP_HOURS, LOAD_TOLERANCE, WARMUP_SECONDS = 4000, 4000, 1, 60, 10
local KILL_MILESTONES = { [10] = true, [25] = true, [50] = true, [100] = true, [250] = true, [500] = true, [1000] = true }
local DAY_MILESTONES = { [7] = true, [14] = true, [30] = true, [50] = true, [100] = true, [200] = true, [365] = true }
local KM_MILESTONES = { [1] = true, [5] = true, [10] = true, [25] = true, [50] = true, [100] = true, [250] = true }
local CREATURES = { DEER = "Deer", BANDIT = "Bandit", DWARF = "Dwarf", PLAGUEDOCTOR = "Plague doctor", CRAYFISH = "Crayfish", DOG = "Dog", BOAR = "Boar", WOLF = "Wolf" }

local state = { record = nil, hooked = {}, opened = {}, names = nil }

local function sanitize(slot) return (slot or "default"):gsub("[^%w_%-]", "_") end
local function runPath(slot) return Hub.dataPath("run-" .. sanitize(slot) .. ".txt") end
local ARCHIVE = Hub.dataPath("archive.txt")

local function notify(text)
    if not settings.notes then return end
    if Hub.notify then Hub.notify(text, NOTE_COLOR) return end
    local player = World.player()
    if player then pcall(function() player:ClientCreateNotification({ [NOTE.message] = FText(text), [NOTE.color] = NOTE_COLOR }) end) end
end

local function claimScreen()
    local open = Journal.isOpen()
    if not Hub.layout or state.claimed == open then return end
    state.claimed = open
    if open then Hub.layout.claim("journal") else Hub.layout.release("journal") end
end

local function stepNames()
    if state.names and state.names.done then return end
    local instance = World.instance("BP_SGKGameInstance_C")
    if not instance then return end
    if not state.names then
        local pending = {}
        pcall(function()
            instance.CachedItemIDToDetailsIndex:ForEach(function(key, value) pending[#pending + 1] = { key:get():ToString(), value:get() + 1 } end)
        end)
        if #pending == 0 then return end
        state.names = { pending = pending, position = 1, map = {}, details = instance.CachedItemDetails }
    end
    local names = state.names
    local last = math.min(#names.pending, names.position + NAMES_PER_TICK - 1)
    for index = names.position, last do
        local id, position = names.pending[index][1], names.pending[index][2]
        local name = try(function() return names.details[position]["Name_126_D03100674B3BD75EEF9FD9A1E4F9CC34"]:ToString() end)
        if name and name ~= "" then names.map[id] = name end
    end
    names.position = last + 1
    names.done = names.position > #names.pending
end

local function prettyId(id)
    local core = tostring(id):gsub("^%u%l+_", ""):gsub("_", " "):gsub("(%l)(%u)", "%1 %2")
    return core:sub(1, 1):upper() .. core:sub(2):lower()
end

local function itemName(id)
    return state.names and state.names.map[id] or prettyId(id)
end

local function creatureName(kind)
    local known = CREATURES[kind]
    if known then return T(known) end
    local words = kind:gsub("_", " "):lower()
    return words:sub(1, 1):upper() .. words:sub(2)
end

local function dayNumber() return state.record and state.record.stats.days + 1 or 1 end

local function note(text, tone, loud)
    local record = state.record
    if not record then return end
    local calendar = World.calendar()
    Record.add(record, { day = dayNumber(), time = calendar and calendar.time or 0, text = text, tone = tone })
    log("entry " .. text)
    if loud then notify(text) end
end

local function isLocal(param)
    local self = try(function() return param:get() end)
    local player = World.player()
    return valid(self) and player ~= nil and self:GetAddress() == player:GetAddress()
end

local function arg(param)
    local ok, value = pcall(function() return param:get() end)
    if ok then return value end
end

local function onStat(context, nameParam, amountParam)
    local record = state.record
    if not record or not isLocal(context) then return end
    local name = try(function() return arg(nameParam):ToString() end)
    local amount = tonumber(arg(amountParam)) or 1
    if not name then return end
    Record.bump(record.statCounts, name, amount)
    local kind = name:match("^(.-)_KILLED$")
    if not kind then return end
    local before = Record.total(record.kills)
    if not record.kills[kind] then note(T("First kill: %s.", creatureName(kind)), "danger", false) end
    Record.bump(record.kills, kind, amount)
    local after = before + amount
    for count = before + 1, after do
        if KILL_MILESTONES[count] then note(T("Kill number %d.", count), "danger", true) end
    end
end

local function onConsume(context, itemParam)
    local record = state.record
    if not record or not isLocal(context) then return end
    local id = try(function() return arg(itemParam)[ITEM_ID]:ToString() end)
    if not id or id == "None" then return end
    if id:find("^Consumable") then
        record.stats.medicine = record.stats.medicine + 1
    elseif id:find("^Drink") or id:lower():find("water", 1, true) then
        record.stats.drinks = record.stats.drinks + 1
    else
        record.stats.meals = record.stats.meals + 1
        Record.bump(record.eaten, id)
    end
end

local function onCraft(context, nameParam, amountParam)
    local record = state.record
    if not record or not isLocal(context) then return end
    local name = try(function() return arg(nameParam):ToString() end)
    local amount = tonumber(arg(amountParam)) or 1
    if not name or name == "None" then return end
    record.stats.crafted = record.stats.crafted + amount
    if not record.crafts[name] then note(T("Crafted %s for the first time.", itemName(name)), "good", false) end
    Record.bump(record.crafts, name, amount)
end

local function onRecipe(context, handleParam)
    local record = state.record
    if not record or not isLocal(context) then return end
    local row = try(function() return arg(handleParam).RowName:ToString() end)
    record.stats.recipes = record.stats.recipes + 1
    if row and row ~= "None" then note(T("Learned a recipe: %s.", itemName(row)), "good", false) end
end

local function onTrade(context)
    local record = state.record
    if record and isLocal(context) then record.stats.trades = record.stats.trades + 1 end
end

local function onOpen(context, inventoryParam)
    local record = state.record
    if not record or not isLocal(context) then return end
    local inventory = arg(inventoryParam)
    local owner = valid(inventory) and try(function() return inventory:GetOwner() end)
    local name = valid(owner) and try(function() return owner:GetFullName() end) or ""
    if not name:find("/WorldGeneration/", 1, true) or state.opened[name] then return end
    state.opened[name] = true
    record.stats.containers = record.stats.containers + 1
end

local function onDamage(context, damageParam)
    local record = state.record
    if not record or not isLocal(context) then return end
    local damage = tonumber(arg(damageParam)) or 0
    record.stats.damage = record.stats.damage + damage
    record.stats.worstHit = math.max(record.stats.worstHit, damage)
end

local function deathText(vitals)
    if vitals.hunger and vitals.hunger <= 0 then return T("Died of hunger.") end
    if vitals.thirst and vitals.thirst <= 0 then return T("Died of thirst.") end
    if vitals.radiation and vitals.maxRadiation and vitals.maxRadiation > 0 and vitals.radiation >= vitals.maxRadiation * 0.95 then return T("Died of radiation.") end
    if vitals.bleeding then return T("Bled to death.") end
    if state.place and state.place.name then return T("Died near %s.", state.place.name) end
    return T("Died.")
end

local function onDeath(context)
    local record = state.record
    local character = try(function() return context:get() end)
    local player = World.player()
    local pawn = player and try(function() return player.SGKCharacter end)
    if not record or not valid(character) or not valid(pawn) or character:GetAddress() ~= pawn:GetAddress() then return end
    record.stats.deaths = record.stats.deaths + 1
    local text = deathText(World.vitals(player))
    note(text, "death", false)
    if World.permadeath() then
        Record.archive(ARCHIVE, { when = os.date("%Y-%m-%d"), days = dayNumber(), kills = Record.total(record.kills), text = text })
        state.archive = nil
    end
end

local function onSave(_, slotParam)
    local record = state.record
    if not record then return end
    local slot = try(function() return arg(slotParam):ToString() end)
    if not slot or slot == "" then return end
    local calendar = World.calendar()
    record.savedAt = calendar and { dayOfYear = calendar.dayOfYear, time = calendar.time } or nil
    record.savedStamp = os.time()
    local ok = Record.write(runPath(slot), record)
    log(string.format("saved with %s (%s)", slot, ok and "ok" or "failed"))
end

local function hook(key, path, fn)
    if state.hooked[key] then return end
    local ok, problem = pcall(RegisterHook, path, function(...)
        local done, failure = pcall(fn, ...)
        if not done and not state.hookReported then
            state.hookReported = true
            log(key .. " hook failed: " .. tostring(failure))
        end
    end)
    state.hooked[key] = true
    if not ok then log(key .. " hook unavailable: " .. tostring(problem)) end
end

local function hookAll()
    hook("stat", INVENTORY .. ":AddStat", onStat)
    hook("consume", INVENTORY .. ":ConsumeItem", onConsume)
    hook("craft", INVENTORY .. ":GetCraftAchievement", onCraft)
    hook("recipe", INVENTORY .. ":LearnNewRecipe", onRecipe)
    hook("sell", INVENTORY .. ":ServerSellVendorItems", onTrade)
    hook("buy", INVENTORY .. ":ServerBuyVendorItems", onTrade)
    hook("window", INVENTORY .. ":ServerOpenContainerWindow", onOpen)
    hook("panel", INVENTORY .. ":ClientOpenExtInv", onOpen)
    hook("damage", INVENTORY .. ":TakeDamage", onDamage)
    hook("death", HOOKS.death, onDeath)
    hook("save", HOOKS.save, onSave)
end

local function stamp(calendar) return calendar.dayOfYear * 2400 + calendar.time end

local function chooseRecord(slot, calendar)
    local base = slot:gsub("_Auto$", "")
    local names, seen = { slot, base, base .. "_Auto" }, {}
    local best, bestGap, newest
    for _, name in ipairs(names) do
        if not seen[name] then
            seen[name] = true
            local record = Record.read(runPath(name))
            if record then
                if not newest or (record.savedStamp or 0) > (newest.savedStamp or 0) then newest = record end
                if calendar and record.savedAt then
                    local gap = stamp(calendar) - stamp(record.savedAt)
                    if gap >= -LOAD_TOLERANCE and (not bestGap or gap < bestGap) then best, bestGap = record, gap end
                end
            end
        end
    end
    return best or newest
end

local function loadWorld(slot)
    local calendar = World.calendar()
    local record = Record.repair(chooseRecord(slot, calendar), calendar and calendar.dayOfYear or 1)
    state.record, state.slot, state.opened = record, slot, {}
    state.lastDay = calendar and calendar.dayOfYear
    state.lastEmissions, state.lastSpot, state.place, state.trip, state.low, state.irradiated = nil, nil, nil, nil, nil, nil
    state.placeAt, state.baseAt, state.base, state.loadedAt, state.preparedFor = -100, -100, nil, os.clock(), nil
    if #record.journal == 0 then state.pendingStart = true end
    log(string.format("world %s: day %d, %d entries", slot, dayNumber(), #record.journal))
end

local function startLife()
    state.lastSpot, state.place, state.trip, state.low, state.irradiated = nil, nil, nil, nil, nil
    state.placeAt, state.baseAt, state.loadedAt = -100, -100, os.clock()
    log(string.format("respawned in %s: keeping %d entries", state.slot, #state.record.journal))
end

local function settling() return os.clock() - state.loadedAt < WARMUP_SECONDS end

local function advanceDays(calendar)
    local record = state.record
    if not state.lastDay or settling() then state.lastDay = calendar.dayOfYear return end
    local delta = calendar.dayOfYear - state.lastDay
    if delta < 0 then delta = delta + World.YEAR end
    if delta <= 0 or delta > 30 then
        state.lastDay = calendar.dayOfYear
        return
    end
    state.lastDay = calendar.dayOfYear
    for _ = 1, delta do
        record.stats.days = record.stats.days + 1
        if DAY_MILESTONES[record.stats.days] then note(T("Survived %d days.", record.stats.days), "good", true) end
    end
end

local function walk(pawn)
    local record = state.record
    local spot = World.location(pawn)
    if not spot then return end
    local now = os.clock()
    local last = state.lastSpot
    state.lastSpot = { X = spot.X, Y = spot.Y, at = now }
    if not last then return end
    local meters = math.sqrt((spot.X - last.X) ^ 2 + (spot.Y - last.Y) ^ 2) / 100
    local seconds = math.max(0.001, now - last.at)
    if meters * 100 / seconds > MAX_SPEED or meters < 0.05 then return end
    local before = math.floor(record.stats.distance / 1000)
    record.stats.distance = record.stats.distance + meters
    local after = math.floor(record.stats.distance / 1000)
    for km = before + 1, after do
        if KM_MILESTONES[km] then note(T("Walked %d km in total.", km), "good", true) end
    end
end

local function watchVitals(player)
    if os.clock() - state.loadedAt < WARMUP_SECONDS then return end
    local record = state.record
    local vitals = World.vitals(player)
    if vitals.health and vitals.maxHealth and vitals.maxHealth > 0 and vitals.health > 0 then
        local share = vitals.health / vitals.maxHealth
        if state.low == nil then
            state.low = share <= CLOSE_CALL
        elseif share <= CLOSE_CALL and not state.low then
            state.low = true
            record.stats.closeCalls = record.stats.closeCalls + 1
            note(T("Close call: health fell to %d%%.", math.floor(share * 100 + 0.5)), "danger", false)
        elseif share >= RECOVERED then
            state.low = false
        end
    end
    if vitals.radiation and vitals.maxRadiation and vitals.maxRadiation > 0 then
        local share = vitals.radiation / vitals.maxRadiation
        local percent = math.floor(share * 100 + 0.5)
        record.stats.maxRadiation = math.max(record.stats.maxRadiation, percent)
        if state.irradiated == nil then
            state.irradiated = share >= RADIATION_WARN
        elseif share >= RADIATION_WARN and not state.irradiated then
            state.irradiated = true
            note(T("Heavy radiation: %d%%.", percent), "danger", false)
        elseif share < RADIATION_WARN * 0.5 then
            state.irradiated = false
        end
    end
end

local function watchEmissions()
    local record = state.record
    local count = World.emissions()
    if type(count) ~= "number" then return end
    if state.lastEmissions and count == state.lastEmissions + 1 and not settling() then
        note(T("Lived through emission %d.", count), "good", true)
    end
    state.lastEmissions = count
    if not settling() then record.stats.emissions = count end
end

local function baseCenter()
    local now = os.clock()
    if now - state.baseAt < BASE_SECONDS then return state.base end
    state.baseAt = now
    local shared = Hub.shared and Hub.shared("MiseryStorage")
    local places = shared and shared.places and try(shared.places) or {}
    if #places == 0 then places = World.builtDevices() end
    local best, bestCount = nil, 0
    for _, center in ipairs(places) do
        local count, x, y = 0, 0, 0
        for _, other in ipairs(places) do
            if (other.X - center.X) ^ 2 + (other.Y - center.Y) ^ 2 <= BASE_SPREAD * BASE_SPREAD then count, x, y = count + 1, x + other.X, y + other.Y end
        end
        if count > bestCount then best, bestCount = { X = x / count, Y = y / count }, count end
    end
    state.base = best
    return best
end

local function placeCounts(record)
    local counts = {}
    for key in pairs(record.places) do counts[key] = 1 end
    return counts
end

local function hours(calendar)
    return (state.record.stats.days * 2400 + calendar.time) / 100
end

local function watchPlace(pawn, calendar)
    local record = state.record
    local now = os.clock()
    if now - state.placeAt < PLACE_SECONDS then return end
    state.placeAt = now
    local place = World.placeUnder(pawn)
    if place then
        state.place = place
        if place.name and not record.places[place.key] then
            record.places[place.key] = place.name
            note(T("Reached %s.", place.name), "normal", false)
            if not settling() then notify(T("New place: %s", place.name)) end
        end
    end
    if state.pendingStart then
        state.pendingStart = false
        note(state.place and state.place.name and T("The chronicle begins at %s.", state.place.name) or T("The chronicle begins."), "title", false)
    end
    local base, spot = baseCenter(), World.location(pawn)
    local home = (place and place.hub) or (base and spot and (spot.X - base.X) ^ 2 + (spot.Y - base.Y) ^ 2 <= HOME_RADIUS * HOME_RADIUS)
    if not base and not (place and place.hub) then return end
    if not home and not state.trip then
        state.trip = { hours = hours(calendar), distance = record.stats.distance, kills = Record.total(record.kills), places = Record.total(placeCounts(record)) }
    elseif home and state.trip then
        local trip = state.trip
        state.trip = nil
        local spent = hours(calendar) - trip.hours
        if spent >= TRIP_HOURS then
            record.stats.trips = record.stats.trips + 1
            note(T("Back at base after %d h. Walked %.1f km, kills: %d, new places: %d.", math.floor(spent + 0.5), (record.stats.distance - trip.distance) / 1000,
                Record.total(record.kills) - trip.kills, Record.total(placeCounts(record)) - trip.places), "normal", true)
        end
    end
end

local function placeCount(record) return Record.total(placeCounts(record)) end

local function content()
    local record = state.record
    local stats = record.stats
    local calendar = World.calendar()
    local rows = {}
    local function header(label) rows[#rows + 1] = { header = T(label) } end
    local function row(label, value, tone) rows[#rows + 1] = { label = T(label), value = tostring(value), tone = tone } end
    header("Survival")
    row("Days survived", dayNumber())
    row("Distance walked", T("%.1f km", stats.distance / 1000))
    row("Emissions survived", stats.emissions)
    row("Close calls", stats.closeCalls)
    row("Deaths", stats.deaths, stats.deaths > 0 and "death" or nil)
    row("Damage taken", stats.damage)
    row("Worst hit", stats.worstHit)
    row("Highest radiation", stats.maxRadiation .. "%")
    header("Hunting")
    row("Kills", Record.total(record.kills))
    local kinds = {}
    for kind, count in pairs(record.kills) do kinds[#kinds + 1] = { kind = kind, count = count } end
    table.sort(kinds, function(a, b) if a.count ~= b.count then return a.count > b.count end return a.kind < b.kind end)
    for index = 1, math.min(#kinds, 6) do rows[#rows + 1] = { label = "  " .. creatureName(kinds[index].kind), value = tostring(kinds[index].count), tone = "dim" } end
    header("Camp")
    row("Meals eaten", stats.meals)
    row("Drinks", stats.drinks)
    row("Medicine used", stats.medicine)
    local favourite = Record.top(record.eaten)
    if favourite then row("Favourite food", itemName(favourite)) end
    row("Items crafted", stats.crafted)
    row("Recipes learned", stats.recipes)
    row("Trades", stats.trades)
    header("Exploring")
    row("Places reached", placeCount(record))
    row("Containers searched", stats.containers)
    row("Trips from base", stats.trips)
    state.archive = state.archive or Record.read(ARCHIVE) or {}
    local archive = state.archive
    if #archive > 0 then
        header("Past runs")
        for index = #archive, math.max(1, #archive - 4), -1 do
            local run = archive[index]
            rows[#rows + 1] = { label = T("%s: day %d, kills %d", tostring(run.when), tonumber(run.days) or 0, tonumber(run.kills) or 0), value = "", tone = "dim" }
        end
    end
    local entries = {}
    for index = #record.journal, math.max(1, #record.journal - SHOWN_ENTRIES + 1), -1 do
        local entry = record.journal[index]
        entries[#entries + 1] = { when = T("Day %d, %s", entry.day or 1, World.clock(entry.time or 0)), text = entry.text, tone = entry.tone }
    end
    if #entries == 0 then entries[1] = { when = "", text = T("Nothing yet"), tone = "dim" } end
    local key = settings.journalKey ~= "" and settings.journalKey or nil
    local parts = {}
    for _, value in ipairs({ dayNumber(), math.floor(stats.distance), Record.total(record.kills), #record.journal, stats.meals, stats.crafted, stats.containers, stats.damage, #archive }) do
        parts[#parts + 1] = tostring(value)
    end
    return {
        title = T("Chronicle"),
        subtitle = calendar and T("Day %d, %s", dayNumber(), World.clock(calendar.time)) or T("Day %d", dayNumber()),
        hint = key and T("Wheel: scroll   %s or Esc: close", key) or T("Esc: close"),
        stats = rows, entries = entries, signature = table.concat(parts, ":"),
    }
end

local function handleKeys()
    local toggle, close = state.toggle, state.close
    state.toggle, state.close = nil, nil
    local hud, pawn, player = state.hudObject, state.pawnObject, World.player()
    if not state.record or not valid(hud) or not valid(pawn) or not player then return end
    if close or (toggle and Journal.isOpen()) then
        Journal.close()
    elseif toggle and try(function() return player.InventoryOpen end) ~= true then
        Journal.open(hud, pawn, content())
    end
    claimScreen()
end

settings.onPress("journalKey", function()
    state.toggle = true
    ExecuteInGameThread(function() pcall(handleKeys) end)
end)
pcall(RegisterKeyBind, Key.ESCAPE, function()
    if not Journal.isOpen() then return end
    state.close = true
    ExecuteInGameThread(function() pcall(handleKeys) end)
end)

local marks = {}
local function mark(label) marks[#marks + 1] = { label, os.clock() } end

local function startGrowing()
    if state.growHandle then return end
    state.growHandle = LoopInGameThreadAfterFrames(1, function()
        local started = os.clock()
        local ok, more = pcall(Journal.grow)
        state.slowestGrow = math.max(state.slowestGrow or 0, math.floor((os.clock() - started) * 1000 + 0.5))
        if not (ok and more == true) and state.growHandle then
            CancelDelayedAction(state.growHandle)
            state.growHandle = nil
        end
    end)
end

local function tick()
    stepNames()
    mark("names")
    local player = World.player()
    local pawn = player and try(function() return player.SGKCharacter end)
    local hud = player and try(function() return player.PlayerHUD end)
    local system = World.instance("BP_SaveSystem_C")
    local ready = valid(pawn) and valid(hud) and system and try(function() return system.FirstLoadDone end) == true
    if not ready then
        if state.world then
            state.world, state.record = nil, nil
            Journal.destroy()
            World.reset()
        end
        return
    end
    local slot = try(function() return system.SlotName:ToString() end)
    slot = (slot and slot ~= "") and slot or "default"
    local world = pawn:GetAddress() .. ":" .. slot
    if state.world ~= world then
        Journal.destroy()
        local respawned = state.record ~= nil and state.slot == slot
        state.world = world
        hookAll()
        if respawned then startLife() else loadWorld(slot) end
    end
    mark("world")
    local calendar = World.calendar()
    if calendar then advanceDays(calendar) end
    walk(pawn)
    watchVitals(player)
    watchEmissions()
    mark("watch")
    if calendar then watchPlace(pawn, calendar) end
    mark("place")
    local inventoryOpen = try(function() return player.InventoryOpen end) == true
    state.hudObject, state.pawnObject = hud, pawn
    if Journal.isOpen() then
        if inventoryOpen then Journal.close() else Journal.update(content()) end
    elseif os.clock() - state.loadedAt > PREPARE_DELAY and os.clock() - (state.preparedAt or -100) > PREPARE_SECONDS
        and state.preparedFor ~= #state.record.journal then
        state.preparedAt, state.preparedFor = os.clock(), #state.record.journal
        local prepared = content()
        mark("content")
        if Journal.prepare(hud, prepared) then startGrowing() end
    end
    claimScreen()
end

local reported = false
LoopInGameThreadWithDelay(POLL_MS, function()
    local started = os.clock()
    marks = {}
    local ok, problem = pcall(tick)
    local spent = (os.clock() - started) * 1000
    state.slowest = math.max(state.slowest or 0, math.floor(spent + 0.5))
    if spent >= 4 then
        local parts, previous = {}, started
        for _, entry in ipairs(marks) do
            parts[#parts + 1] = string.format("%s=%.0f", entry[1], (entry[2] - previous) * 1000)
            previous = entry[2]
        end
        parts[#parts + 1] = string.format("ui=%.0f", (os.clock() - previous) * 1000)
        log(string.format("slow frame %.1fms: %s", spent, table.concat(parts, " ")))
    end
    if not ok and not reported then
        reported = true
        log("tick failed: " .. tostring(problem))
    end
end)

if Hub.share then
    Hub.share({
        note = function(text)
            if type(text) == "string" and text ~= "" then note(text:sub(1, 200), "normal", false) return true end
            return false
        end,
        debug = function()
            local record = state.record
            if not record then return { ready = false } end
            local last = record.journal[#record.journal]
            return {
                ready = true, slot = state.slot, day = dayNumber(), distance = math.floor(record.stats.distance), kills = Record.total(record.kills),
                entries = #record.journal, last = last and last.text, place = state.place and (state.place.name or state.place.key),
                stats = record.stats, journal = Journal.debug(), trip = state.trip ~= nil, base = state.base ~= nil, slowest = state.slowest, slowestGrow = state.slowestGrow,
            }
        end,
    })
end

Hub.onUnload(function() Journal.destroy() end)
log("START")
