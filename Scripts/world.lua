local World = {}

local UI = Hub.ui
local valid, try = UI.valid, UI.try

local DAYS_PER_MONTH, MONTHS = 30, 12
local GENERATED, HUB_LEVEL, TERRAIN = "/WorldGeneration/", "L_SafeHub", "L_MainTerrain"
local NO_COLOR = { R = 0, G = 0, B = 0, A = 0 }
local TRACE_DEPTH = 600
local PERMADEATH = "Permadeath_97_DD607D42F3A248A8BFC462E461A6C6B8"
local WORDS = {
    Veh = "Vehicle", Cemetry = "Cemetery", Bomb = "Bomb", Electric = "Electric", Hole = "Hole",
}

local cache = {}

local function instance(name)
    local object = cache[name]
    if valid(object) then return object end
    for _, candidate in ipairs(FindAllOf(name) or {}) do
        if valid(candidate) and not (try(function() return candidate:GetFullName() end) or "Default__"):find("Default__", 1, true) then
            cache[name] = candidate
            return candidate
        end
    end
end
World.instance = instance

function World.reset() cache = {} end

function World.player() return instance("BP_PlayerInventory_C") end

function World.calendar()
    local weather = instance("BP_MultiplayerDynamicWeatherManager_C")
    if not weather then return nil end
    local day = try(function() return weather["Current Day"] end)
    local month = try(function() return weather["Current Month"] end)
    local time = try(function() return weather["Current Time"] end)
    if type(day) ~= "number" or type(month) ~= "number" or type(time) ~= "number" then return nil end
    return { dayOfYear = (month - 1) * DAYS_PER_MONTH + day, time = time }
end

World.YEAR = DAYS_PER_MONTH * MONTHS

function World.clock(time)
    local hours = math.floor(time / 100) % 24
    local minutes = math.floor((time % 100) * 0.6)
    return string.format("%02d:%02d", hours, minutes)
end

function World.permadeath()
    local game = instance("BP_SGKGameInstance_C")
    return game ~= nil and try(function() return game.GameplaySettings[PERMADEATH] end) == true
end

function World.emissions()
    local manager = instance("BP_GlobalManager_C")
    return manager and try(function() return manager.EmissionsCount end)
end

function World.vitals(player)
    local function number(name) return tonumber(try(function() return player[name] end)) end
    return {
        health = number("CurrentHealth"), maxHealth = number("MaxHealth"), hunger = number("CurrentHunger"),
        thirst = number("CurrentThirst"), radiation = number("CurrentRadiation"), maxRadiation = number("MaxRadiation"),
        bleeding = try(function() return player.Bleeding end) == true,
    }
end

local function prettify(level)
    local core = level:gsub("^L_", ""):gsub("%d+$", "")
    local words = {}
    for part in core:gmatch("[^_]+") do
        local spaced = part:gsub("%d+$", ""):gsub("(%l)(%u)", "%1 %2")
        local list = {}
        for word in spaced:gmatch("%S+") do list[#list + 1] = WORDS[word] or word end
        if #list > 0 then words[#words + 1] = table.concat(list, " ") end
    end
    if #words == 0 then return nil end
    local name = words[1]
    if #words > 1 then name = name .. ", " .. table.concat(words, " ", 2) end
    return name:sub(1, 1):upper() .. name:sub(2):lower()
end
World.prettify = prettify

function World.placeUnder(pawn)
    local here = try(function() return pawn:K2_GetActorLocation() end)
    local kismet = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not here or not valid(kismet) then return nil end
    local hit = {}
    local ok = pcall(function()
        kismet:LineTraceSingle(pawn, here, { X = here.X, Y = here.Y, Z = here.Z - TRACE_DEPTH }, 0, false, { pawn }, 0, hit, true, NO_COLOR, NO_COLOR, 0)
    end)
    if not ok or not hit.bBlockingHit then return nil end
    local owner = try(function() return hit.Component:Get():GetOwner() end)
    local name = valid(owner) and try(function() return owner:GetFullName() end) or ""
    if not name:find(GENERATED, 1, true) then return nil end
    local level = name:match("/%d+_%d+_%d+%.(L_[%w_]+):")
    if not level then
        level = name:match("%.(L_[%w_]+):")
        if level == HUB_LEVEL then return { key = HUB_LEVEL, hub = true } end
        return nil
    end
    if level == TERRAIN then return nil end
    return { key = level, level = level, name = prettify(level) }
end


function World.builtDevices()
    local list = {}
    for _, class in ipairs({ "BP_CookingComponent_C", "BP_MasterPowerComponent_C" }) do
        for _, component in ipairs(FindAllOf(class) or {}) do
            local owner = valid(component) and try(function() return component:GetOwner() end)
            local name = valid(owner) and try(function() return owner:GetFullName() end) or ""
            if name:find(":PersistentLevel.", 1, true) and not name:find(GENERATED, 1, true) then
                local spot = try(function() return owner:K2_GetActorLocation() end)
                if spot then list[#list + 1] = { X = spot.X, Y = spot.Y, Z = spot.Z } end
            end
        end
    end
    return list
end

function World.location(pawn)
    return try(function() return pawn:K2_GetActorLocation() end)
end

return World
