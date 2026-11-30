local Journal = {}

local UI = Hub.ui
local valid, try = UI.valid, UI.try

local VISIBLE, COLLAPSED, SELF_ONLY, PASS_THROUGH = 0, 1, 4, 3
local LEFT, RIGHT = 0, 2
local WIDTH_SHARE, HEIGHT_SHARE, INSET_SHARE, SPLIT_SHARE, GAP_SHARE = 1.25, 0.84, 0.035, 0.4, 0.03
local TITLE_SHARE, HEADER_SHARE, TEXT_SHARE, SMALL_SHARE = 2.2, 1.25, 1.0, 0.8
local BACKDROP = { R = 0, G = 0, B = 0, A = 0.8 }
local PAPER = { R = 0.012, G = 0.011, B = 0.009, A = 0.96 }
local TOP_LAYER, SEARCH_DEPTH = 100, 6
local TONES = {
    title = { R = 0.9, G = 0.86, B = 0.74, A = 1 },
    header = { R = 0.85, G = 0.78, B = 0.6, A = 1 },
    normal = { R = 1, G = 1, B = 1, A = 0.88 },
    dim = { R = 1, G = 1, B = 1, A = 0.55 },
    death = { R = 0.92, G = 0.4, B = 0.32, A = 1 },
    good = { R = 0.62, G = 0.85, B = 0.5, A = 1 },
    danger = { R = 0.95, G = 0.72, B = 0.3, A = 1 },
}

local state = { open = false, built = nil, hud = nil }

local function firstText(root)
    local pending = { root }
    while #pending > 0 do
        local widget = table.remove(pending, 1)
        if UI.className(widget) == "TextBlock" then return widget end
        for _, child in ipairs(UI.children(widget)) do pending[#pending + 1] = child end
    end
end

local function field(object, name)
    local value = valid(object) and try(function() return object[name] end)
    if valid(value) then return value end
end

local function shallowFind(root, name)
    local level = { root }
    for _ = 1, SEARCH_DEPTH do
        local next = {}
        for _, widget in ipairs(level) do
            if UI.nameOf(widget) == name then return widget end
            for _, child in ipairs(UI.children(widget)) do next[#next + 1] = child end
        end
        level = next
    end
end

local function templates(hud)
    local hudRoot = UI.treeRoot(hud)
    if not hudRoot then return nil end
    local list = field(hud, "BP_CharacterInvList")
    local listRoot = list and UI.treeRoot(list)
    local dialog = field(hud, "BP_AreYouSureMenu")
    local dialogRoot = dialog and UI.treeRoot(dialog)
    local found = {
        canvas = hudRoot,
        plate = field(list, "Border_126") or (listRoot and shallowFind(listRoot, "Border_126")),
        text = field(dialog, "WarningDescriptionText") or (dialogRoot and shallowFind(dialogRoot, "WarningDescriptionText")),
    }
    if not valid(found.plate) or not valid(found.text) then
        local itemName = field(hud, "BP_ItemName") or UI.find(hudRoot, "BP_ItemName")
        local itemRoot = valid(itemName) and UI.treeRoot(itemName)
        if not valid(found.plate) then found.plate = itemRoot and UI.find(itemRoot, "Backround") end
        if not valid(found.text) then found.text = itemRoot and firstText(itemRoot) end
    end
    return found
end

local function viewport(pawn)
    local layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    local size = valid(layout) and try(function() return layout:GetViewportSize(pawn) end)
    local scale = valid(layout) and try(function() return layout:GetViewportScale(pawn) end)
    if not size or type(size.X) ~= "number" or size.X <= 0 or type(scale) ~= "number" or scale <= 0 then return nil end
    return { width = size.X / scale, height = size.Y / scale }
end

local function add(parent, widget, alignX, alignY)
    local slot = try(function() return parent:AddChildToCanvas(widget) end)
    if not valid(slot) then return nil end
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
        slot:SetAlignment({ X = alignX or 0, Y = alignY or 0 })
        slot:SetAutoSize(false)
    end)
    return slot
end

local function stretch(parent, widget)
    local slot = try(function() return parent:AddChildToCanvas(widget) end)
    if not valid(slot) then return nil end
    pcall(function()
        slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
        slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end)
    return slot
end

local function place(slot, x, y, width, height)
    pcall(function()
        slot:SetPosition({ X = x, Y = y })
        if width then slot:SetSize({ X = width, Y = height }) end
    end)
end

local function setTone(block, tone)
    pcall(function() block:SetColorAndOpacity({ SpecifiedColor = TONES[tone] or TONES.normal, ColorUseRule = 0 }) end)
end

local function text(built, value, tone, share, wrap)
    local block = UI.make(built.hud, "TextBlock")
    if not valid(block) then return nil end
    pcall(function()
        local font = block.Font
        font.FontObject = built.fontObject
        font.TypefaceFontName = built.typeface
        font.Size = math.max(1, math.floor(built.fontSize * (share or TEXT_SHARE) + 0.5))
        block:SetFont(font)
    end)
    pcall(function()
        block:SetVisibility(PASS_THROUGH)
        block:SetJustification(LEFT)
        if wrap then block:SetAutoWrapText(true) end
    end)
    setTone(block, tone)
    UI.setText(block, value)
    return block
end

local STAGES = {
    function(built)
        local root = UI.make(built.hud, "CanvasPanel")
        if not valid(root) then return false end
        pcall(function() root:SetVisibility(COLLAPSED) end)
        local rootSlot = stretch(built.t.canvas, root)
        if not rootSlot then return false end
        pcall(function() rootSlot:SetZOrder(TOP_LAYER) end)
        built.root = root
        local backdrop = UI.make(built.hud, "Image")
        if valid(backdrop) then
            pcall(function()
                backdrop:SetVisibility(VISIBLE)
                backdrop:SetColorAndOpacity(BACKDROP)
            end)
            stretch(root, backdrop)
        end
        return true
    end,
    function(built)
        local frame = UI.make(built.hud, "CanvasPanel")
        if not valid(frame) then return false end
        pcall(function() frame:SetVisibility(SELF_ONLY) end)
        built.frame, built.frameSlot = frame, add(built.root, frame)
        local fill = UI.make(built.hud, "Image")
        if valid(fill) then
            pcall(function()
                fill:SetVisibility(PASS_THROUGH)
                fill:SetColorAndOpacity(PAPER)
            end)
            stretch(frame, fill)
        end
        return true
    end,
    function(built)
        local plate = UI.make(built.hud, "Border")
        if valid(plate) then
            if valid(built.t.plate) then UI.copyStyle(plate, built.t.plate) end
            pcall(function() plate:SetVisibility(PASS_THROUGH) end)
            stretch(built.frame, plate)
        end
        return true
    end,
    function(built)
        built.title = text(built, "", "title", TITLE_SHARE)
        built.titleSlot = built.title and add(built.frame, built.title, 0.5, 0)
        built.subtitle = text(built, "", "dim", SMALL_SHARE)
        built.subtitleSlot = built.subtitle and add(built.frame, built.subtitle, 0.5, 0)
        for _, slot in ipairs({ built.titleSlot, built.subtitleSlot }) do pcall(function() slot:SetAutoSize(true) end) end
        return built.title ~= nil and built.subtitle ~= nil
    end,
    function(built)
        built.stats, built.statsBox = UI.make(built.hud, "ScrollBox"), UI.make(built.hud, "VerticalBox")
        if not (valid(built.stats) and valid(built.statsBox)) then return false end
        pcall(function()
            built.stats:SetVisibility(VISIBLE)
            built.statsBox:SetVisibility(PASS_THROUGH)
            built.stats:AddChild(built.statsBox)
        end)
        built.statsSlot = add(built.frame, built.stats)
        return true
    end,
    function(built)
        built.scroll, built.list = UI.make(built.hud, "ScrollBox"), UI.make(built.hud, "VerticalBox")
        if not (valid(built.scroll) and valid(built.list)) then return false end
        pcall(function()
            built.scroll:SetVisibility(VISIBLE)
            built.list:SetVisibility(PASS_THROUGH)
            built.scroll:AddChild(built.list)
        end)
        built.scrollSlot = add(built.frame, built.scroll)
        return true
    end,
    function(built)
        built.hint = text(built, "", "dim", SMALL_SHARE)
        built.hintSlot = built.hint and add(built.frame, built.hint, 0.5, 1)
        if built.hintSlot then pcall(function() built.hintSlot:SetAutoSize(true) end) end
        return true
    end,
}

local function start(hud)
    local t = templates(hud)
    if not t or not valid(t.canvas) then return nil end
    local font = valid(t.text) and UI.structValue(t.text, "Font", "font")
    if not font then return nil end
    return {
        hud = hud, t = t, statRows = {}, entryRows = {}, stage = 1,
        fontObject = font.FontObject, typeface = font.TypefaceFontName, fontSize = tonumber(font.Size) or 16,
    }
end

local function advance(built)
    local stage = STAGES[built.stage]
    if not stage then return true end
    if not stage(built) then
        built.broken = true
        return true
    end
    built.stage = built.stage + 1
    return built.stage > #STAGES
end

local function complete(built)
    while not built.broken and built.stage <= #STAGES do advance(built) end
    return not built.broken
end

local function layout(built, view)
    local height = view.height * HEIGHT_SHARE
    local width = math.min(view.width * 0.92, height * WIDTH_SHARE)
    local inset = height * INSET_SHARE
    local left, top = (view.width - width) / 2, (view.height - height) / 2
    place(built.frameSlot, left, top, width, height)
    local titleSize = try(function() return built.title.Font.Size end) or 24
    local smallSize = try(function() return built.subtitle.Font.Size end) or 16
    place(built.titleSlot, width / 2, inset)
    place(built.subtitleSlot, width / 2, inset + titleSize * 1.5)
    local bodyTop = inset + titleSize * 1.5 + smallSize * 3.2
    local bodyHeight = height - bodyTop - inset - smallSize * 2
    local inner = width - inset * 2
    local gap = width * GAP_SHARE
    local statsWidth = inner * SPLIT_SHARE
    place(built.statsSlot, inset, bodyTop, statsWidth, bodyHeight)
    place(built.scrollSlot, inset + statsWidth + gap, bodyTop, inner - statsWidth - gap, bodyHeight)
    place(built.hintSlot, width / 2, height - inset * 0.8)
end

local function setField(entry, key, block, value, tone)
    if entry[key] ~= value then
        entry[key] = value
        UI.setText(block, value)
    end
    if tone and entry[key .. "Tone"] ~= tone then
        entry[key .. "Tone"] = tone
        setTone(block, tone)
    end
end

local function show(entry, visible)
    if entry.shown == visible then return end
    entry.shown = visible
    pcall(function() entry.root:SetVisibility(visible and PASS_THROUGH or COLLAPSED) end)
end

local function makeHeader(built)
    local block = text(built, "", "header", HEADER_SHARE)
    local slot = block and try(function() return built.statsBox:AddChildToVerticalBox(block) end)
    local size = try(function() return block.Font.Size end) or 16
    if valid(slot) then pcall(function() slot:SetPadding({ Left = 0, Top = size * 0.7, Right = 0, Bottom = size * 0.15 }) end) end
    return block and { kind = "header", root = block, block = block, shown = true }
end

local function makeLine(built)
    local line = UI.make(built.hud, "HorizontalBox")
    if not valid(line) then return nil end
    pcall(function() line:SetVisibility(PASS_THROUGH) end)
    local label, value = text(built, "", "normal", TEXT_SHARE), text(built, "", "normal", TEXT_SHARE)
    if not label or not value then return nil end
    local slot = try(function() return line:AddChildToHorizontalBox(label) end)
    if valid(slot) then pcall(function() slot:SetSize({ SizeRule = 1, Value = 1.0 }) end) end
    pcall(function() value:SetJustification(RIGHT) end)
    slot = try(function() return line:AddChildToHorizontalBox(value) end)
    if valid(slot) then pcall(function() slot:SetHorizontalAlignment(RIGHT) end) end
    pcall(function() built.statsBox:AddChildToVerticalBox(line) end)
    return { kind = "line", root = line, label = label, value = value, shown = true }
end

local function makeEntry(built)
    local box = UI.make(built.hud, "VerticalBox")
    if not valid(box) then return nil end
    pcall(function() box:SetVisibility(PASS_THROUGH) end)
    local when, body = text(built, "", "dim", SMALL_SHARE), text(built, "", "normal", TEXT_SHARE, true)
    if not when or not body then return nil end
    pcall(function() box:AddChildToVerticalBox(when) end)
    pcall(function() box:AddChildToVerticalBox(body) end)
    local slot = try(function() return built.list:AddChildToVerticalBox(box) end)
    local size = try(function() return body.Font.Size end) or 16
    if valid(slot) then pcall(function() slot:SetPadding({ Left = 0, Top = 0, Right = size * 0.6, Bottom = size * 0.6 }) end) end
    return { root = box, when = when, body = body, shown = true }
end

local function renderStats(built, rows)
    local pool = built.statRows
    for index, row in ipairs(rows) do
        local kind = row.header and "header" or "line"
        local entry = pool[index]
        if entry and entry.kind ~= kind then
            for rest = index, #pool do pcall(function() pool[rest].root:RemoveFromParent() end) pool[rest] = nil end
            entry = nil
        end
        if not entry then
            entry = kind == "header" and makeHeader(built) or makeLine(built)
            pool[index] = entry
        end
        if entry then
            show(entry, true)
            if kind == "header" then
                setField(entry, "text", entry.block, row.header)
            else
                setField(entry, "label", entry.label, row.label, row.tone or "normal")
                setField(entry, "value", entry.value, row.value, row.tone or "normal")
            end
        end
    end
    for index = #rows + 1, #pool do show(pool[index], false) end
end

local function renderEntries(built, entries)
    local pool = built.entryRows
    for index, item in ipairs(entries) do
        local entry = pool[index] or makeEntry(built)
        pool[index] = entry
        if entry then
            show(entry, true)
            setField(entry, "whenText", entry.when, item.when)
            setField(entry, "bodyText", entry.body, item.text, item.tone or "normal")
        end
    end
    for index = #entries + 1, #pool do show(pool[index], false) end
end

local function render(built, content)
    UI.setText(built.title, content.title)
    UI.setText(built.subtitle, content.subtitle)
    UI.setText(built.hint, content.hint)
    renderStats(built, content.stats)
    renderEntries(built, content.entries)
    built.signature = content.signature
end

local function inputMode(controller, focus)
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    if not valid(library) or not valid(controller) then return end
    pcall(function()
        if focus then library:SetInputMode_UIOnlyEx(controller, focus, 0, false) else library:SetInputMode_GameOnly(controller, false) end
    end)
    pcall(function() controller.bShowMouseCursor = focus ~= nil end)
end

function Journal.isOpen() return state.open end

local function ensure(hud, full)
    local built = state.built
    if built and (state.hud ~= hud:GetAddress() or built.broken or (built.root and not valid(built.root))) then Journal.destroy() end
    if not state.built then
        state.built = start(hud)
        state.hud = state.built and hud:GetAddress() or nil
    end
    built = state.built
    if built and full and not complete(built) then return nil end
    return built
end

function Journal.prepare(hud, content)
    local built = ensure(hud, false)
    if not built then return false end
    local kinds = {}
    for index, row in ipairs(content.stats) do kinds[index] = row.header and "header" or "line" end
    state.targets = { kinds = kinds, entries = #content.entries }
    return true
end

function Journal.grow()
    local built, targets = state.built, state.targets
    if not built or not targets or built.broken then return false end
    if built.stage <= #STAGES then
        advance(built)
        return not built.broken
    end
    for index, kind in ipairs(targets.kinds) do
        local entry = built.statRows[index]
        if not entry then
            built.statRows[index] = kind == "header" and makeHeader(built) or makeLine(built)
            if built.statRows[index] then show(built.statRows[index], false) end
            return true
        end
        if entry.kind ~= kind then return false end
    end
    if #built.entryRows < targets.entries then
        local entry = makeEntry(built)
        built.entryRows[#built.entryRows + 1] = entry
        if entry then show(entry, false) end
        return entry ~= nil
    end
    return false
end

function Journal.open(hud, pawn, content)
    if state.open then return true end
    local built = ensure(hud, true)
    if not built then return false end
    local view = viewport(pawn)
    if not view then return false end
    layout(built, view)
    render(built, content)
    pcall(function() built.root:SetVisibility(SELF_ONLY) end)
    pcall(function() built.scroll:ScrollToStart() end)
    state.controller = try(function() return pawn:GetController() end)
    inputMode(state.controller, built.scroll)
    state.open = true
    return true
end

function Journal.update(content)
    local built = state.built
    if not state.open or not built or built.signature == content.signature then return end
    local offset = try(function() return built.scroll:GetScrollOffset() end)
    render(built, content)
    if type(offset) == "number" then pcall(function() built.scroll:SetScrollOffset(offset) end) end
end

function Journal.close()
    if not state.open then return end
    state.open = false
    inputMode(state.controller, nil)
    if state.built and valid(state.built.root) then pcall(function() state.built.root:SetVisibility(COLLAPSED) end) end
end

function Journal.destroy()
    Journal.close()
    if state.built and valid(state.built.root) then pcall(function() state.built.root:RemoveFromParent() end) end
    state.built, state.hud, state.targets = nil, nil, nil
end

function Journal.debug()
    local built = state.built
    return {
        open = state.open, built = built ~= nil,
        stats = built and try(function() return built.statsBox:GetChildrenCount() end) or 0,
        entries = built and try(function() return built.list:GetChildrenCount() end) or 0,
    }
end

return Journal
