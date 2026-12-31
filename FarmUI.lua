--[[
    Grindkeep - FarmUI.lua (seit 1.7.0)

    Ansicht "Farmen" im Reiter "Meine Kasse" (Daten: Farm.lua):
    - in der Leiste: Status der Runde und die Knoepfe Starten, Pause, Beenden,
    - vier Kacheln: aktive Zeit, geschaetzter Wert, Gold pro Stunde, echter Erloes,
    - links was in der Runde gesammelt wurde, rechts fruehere Runden
      (anklicken zeigt deren Inhalt),
    - eine kleine, verschiebbare Leiste waehrend der Runde, damit
      Grindkeep nicht offen sein muss,
    - bei Dungeonlaeufen (seit 1.8.0) Dungeon, Datum mit Uhrzeit und die
      Gruppe.
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local Farm = _G.GrindkeepFarm
local KUI = _G.GrindkeepKasseUI
if not (Farm and KUI and KUI.RegisterFarm) then return end
local H = KUI._H

local Text, Tooltip, Coins, Thousands = H.Text, H.Tooltip, H.Coins, H.Thousands
local GREEN, RED, GAP, CARD_HEIGHT = H.GREEN, H.RED, H.GAP, H.CARD_HEIGHT

local ROW_H = 24
local MAX_ITEMS = 14
local MAX_RUNS = 12

-- ============================================================
-- Formatierung
-- ============================================================
local function Duration(sec)
    sec = math.floor(sec or 0)
    if sec < 3600 then return string.format(L["FARM_MIN"], math.floor(sec / 60)) end
    return string.format(L["FARM_HOURS"], math.floor(sec / 3600), math.floor(sec / 60) % 60)
end

local function ShortDuration(sec)
    sec = math.floor(sec or 0)
    return string.format("%d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60)
end

local function PerHour(copper)
    if not copper then return "-" end
    return string.format(L["FARM_PER_HOUR"], Coins(copper))
end

local function WhenLabel(t)
    if not t then return "" end
    local ago = _G.GrindkeepTag.Word(t) -- nil = nach Mitternacht: dann das echte Datum
    local clock = date("%H:%M", t)
    if ago == 0 then return string.format(L["FARM_TODAY_AT"], clock) end
    if ago == 1 then return string.format(L["FARM_YESTERDAY_AT"], clock) end
    return date("%d.%m. ", t) .. clock
end

-- Dungeonlauf: "08.12.2026, 21:14 bis 21:52"
local function FullWhen(run)
    if not run or not run.start then return "" end
    local day = date("%d.%m.%Y", run.start)
    local from = date("%H:%M", run.start)
    if run.ende then return string.format(L["FARM_DJ_WHEN"], day, from, date("%H:%M", run.ende)) end
    return string.format(L["FARM_DJ_SINCE"], day, from)
end

local function ClassHex(class)
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if not c then return nil end
    if type(c.colorStr) == "string" then return c.colorStr end
    if c.r then return string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) end
    return nil
end

-- "Gruppe: Thrall, Jaina" in Klassenfarben, oder "allein"
local function GroupLine(run, plain)
    local names = {}
    for _, m in ipairs(run and run.group or {}) do
        local short = (m.name or ""):match("^[^-]+") or m.name
        local hex = not plain and ClassHex(m.class)
        names[#names + 1] = hex and ("|c" .. hex .. short .. "|r") or short
    end
    if #names == 0 then return L["FARM_DJ_ALONE"] end
    return string.format(L["FARM_DJ_GROUP"], table.concat(names, ", "))
end

local function Button(parent, label, width)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 90, 20)
    b:SetText(label)
    if Theme.SkinButton then pcall(Theme.SkinButton, b) end
    return b
end

-- ============================================================
-- Leiste im Hauptfenster
-- ============================================================
local bar = KUI.Bar
local stopBtn = Button(bar, L["FARM_STOP"], 110)
stopBtn:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
local pauseBtn = Button(bar, L["FARM_PAUSE"], 80)
pauseBtn:SetPoint("RIGHT", stopBtn, "LEFT", -6, 0)
local startBtn = Button(bar, L["FARM_START"], 140)
startBtn:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
local statusText = Text(bar, "GameFontHighlightSmall")
statusText:SetPoint("RIGHT", pauseBtn, "LEFT", -10, 0)
statusText:SetJustifyH("RIGHT")

local Refresh -- Vorwaertsdeklaration
local runOffset = 0 -- seit 1.13.0: mit dem Mausrad durch die frueheren Runden
local selected -- nil = laufende Runde (oder die letzte), sonst Index in Farm.Runs()
startBtn:SetScript("OnClick", function() selected = nil Farm.Start() end)
pauseBtn:SetScript("OnClick", function() Farm.TogglePause() end)
stopBtn:SetScript("OnClick", function() selected = nil Farm.Stop() end)

-- ============================================================
-- Ansicht
-- ============================================================
local view = CreateFrame("Frame", nil, KUI.Frame)
view:SetAllPoints(KUI.Frame)

local cardRow = CreateFrame("Frame", nil, view)
cardRow:SetPoint("TOPLEFT", 0, 0)
cardRow:SetPoint("TOPRIGHT", 0, 0)
cardRow:SetHeight(CARD_HEIGHT)
local cards = {}
for i, key in ipairs({ "FARM_CARD_TIME", "FARM_CARD_VALUE", "FARM_CARD_PERHOUR", "FARM_CARD_SOLD" }) do
    local card = CreateFrame("Frame", nil, cardRow, "BackdropTemplate")
    Theme.Skin(card, "card")
    card:SetHeight(CARD_HEIGHT)
    card.label = Text(card, "GameFontDisableSmall", "textDim")
    card.label:SetPoint("TOPLEFT", 10, -8)
    card.label:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.label:SetJustifyH("LEFT")
    card.label:SetWordWrap(false)
    card.label:SetText(L[key])
    card.value = Text(card, "GameFontHighlightLarge")
    card.value:SetPoint("BOTTOMLEFT", 10, 9)
    card.value:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.value:SetJustifyH("LEFT")
    card.value:SetWordWrap(false)
    Tooltip(card, function(self) return self.tip end)
    cards[i] = card
end
local function LayoutCards()
    local w = tonumber(cardRow:GetWidth()) or 0
    if w <= 0 then return end
    local cw = (w - GAP * 3) / 4
    for i, card in ipairs(cards) do
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", cardRow, "TOPLEFT", (i - 1) * (cw + GAP), 0)
        card:SetWidth(cw)
    end
end

-- ---------- Schaetzung gegen echten Erloes (seit 1.15.0) ----------
local Erloes = _G.GrindkeepErloes
local strip = _G.GrindkeepErloesUI.Strip(view)
strip:SetPoint("TOPLEFT", cardRow, "BOTTOMLEFT", 0, -GAP)
strip:SetPoint("TOPRIGHT", cardRow, "BOTTOMRIGHT", 0, -GAP)

local itemPanel = CreateFrame("Frame", nil, view, "BackdropTemplate")
Theme.Skin(itemPanel, "panel")
local runPanel = CreateFrame("Frame", nil, view, "BackdropTemplate")
Theme.Skin(runPanel, "panel")
local function LayoutPanels()
    local w = tonumber(view:GetWidth()) or 0
    if w <= 0 then return end
    local lw = math.floor((w - GAP) * 0.6)
    itemPanel:ClearAllPoints()
    strip:SetHero((tonumber(view:GetHeight()) or 0) >= 380)
    itemPanel:SetPoint("TOPLEFT", strip, "BOTTOMLEFT", 0, -GAP)
    itemPanel:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 0, 0)
    itemPanel:SetWidth(lw)
    runPanel:ClearAllPoints()
    runPanel:SetPoint("TOPLEFT", itemPanel, "TOPRIGHT", GAP, 0)
    runPanel:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
end

-- ---------- Gesammelte Gegenstaende ----------
local itemTitle = Text(itemPanel, "GameFontNormal", "text")
itemTitle:SetPoint("TOPLEFT", 10, -8)
local itemNote = Text(itemPanel, "GameFontDisableSmall", "textDim")
itemNote:SetPoint("TOPRIGHT", -10, -9)
itemNote:SetJustifyH("RIGHT")

-- Spalten von rechts: verkauft, Wert, Stueckpreis, Menge
local COL_SOLD, COL_VALUE, COL_UNIT, COL_N = 74, 70, 74, 40
local head = CreateFrame("Frame", nil, itemPanel)
head:SetHeight(14)
head:SetPoint("TOPLEFT", 10, -28)
head:SetPoint("TOPRIGHT", -10, -28)
local function HeadCol(key, right, anchorLeft)
    local fs = Text(head, "GameFontDisableSmall", "textDim")
    fs:SetText(L[key])
    if anchorLeft then
        fs:SetPoint("LEFT", head, "LEFT", 26, 0)
    else
        fs:SetPoint("RIGHT", head, "RIGHT", -right, 0)
        fs:SetJustifyH("RIGHT")
    end
end
HeadCol("FARM_COL_ITEM", 0, true)
HeadCol("FARM_COL_SOLD", 0)
HeadCol("FARM_COL_VALUE", COL_SOLD)
HeadCol("FARM_COL_UNIT", COL_SOLD + COL_VALUE)
HeadCol("FARM_COL_N", COL_SOLD + COL_VALUE + COL_UNIT)

local itemRows = {}
for i = 1, MAX_ITEMS do
    local r = CreateFrame("Frame", nil, itemPanel)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", itemPanel, "TOPLEFT", 10, -44 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", itemPanel, "RIGHT", -10, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT", 0, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    H.Decorate(r, r.icon)
    r.sold = Text(r, "GameFontHighlightSmall")
    r.sold:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.value = Text(r, "GameFontHighlightSmall")
    r.value:SetPoint("RIGHT", r, "RIGHT", -COL_SOLD, 0)
    r.unit = Text(r, "GameFontHighlightSmall", "textMid")
    r.unit:SetPoint("RIGHT", r, "RIGHT", -(COL_SOLD + COL_VALUE), 0)
    r.n = Text(r, "GameFontHighlightSmall", "text")
    r.n:SetPoint("RIGHT", r, "RIGHT", -(COL_SOLD + COL_VALUE + COL_UNIT), 0)
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
    r.name:SetPoint("RIGHT", r.n, "LEFT", -(COL_N - 14), 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.line = r:CreateTexture(nil, "BACKGROUND")
    r.line:SetHeight(1)
    r.line:SetPoint("BOTTOMLEFT")
    r.line:SetPoint("BOTTOMRIGHT")
    r.line:SetColorTexture(1, 1, 1, 0.05)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    itemRows[i] = r
end

local itemEmpty = Text(itemPanel, "GameFontHighlightSmall", "textDim")
itemEmpty:SetPoint("TOPLEFT", 10, -50)
itemEmpty:SetPoint("RIGHT", itemPanel, "RIGHT", -10, 0)
itemEmpty:SetJustifyH("LEFT")

local itemHint = Text(itemPanel, "GameFontDisableSmall", "textDim")
itemHint:SetPoint("BOTTOMLEFT", 10, 8)
itemHint:SetPoint("BOTTOMRIGHT", -10, 8)
itemHint:SetJustifyH("LEFT")
itemHint:SetText(L["FARM_HINT"])

-- ---------- Fruehere Runden ----------
local runTitle = Text(runPanel, "GameFontNormal", "text")
runTitle:SetPoint("TOPLEFT", 10, -8)
runTitle:SetText(L["FARM_RUNS"])
local runNote = Text(runPanel, "GameFontDisableSmall", "textDim")
runNote:SetPoint("TOPRIGHT", -10, -9)
runNote:SetText(L["FARM_RUNS_NOTE"])

local runRows = {}
for i = 1, MAX_RUNS do
    local r = CreateFrame("Button", nil, runPanel)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", runPanel, "TOPLEFT", 10, -28 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", runPanel, "RIGHT", -10, 0)
    r.hl = r:CreateTexture(nil, "BACKGROUND")
    r.hl:SetAllPoints()
    Theme.Tint(r.hl, "rowSelect")
    r.hl:Hide()
    r.hover = r:CreateTexture(nil, "HIGHLIGHT")
    r.hover:SetAllPoints()
    Theme.Tint(r.hover, "rowHover")
    r.rate = Text(r, "GameFontHighlightSmall")
    r.rate:SetPoint("RIGHT", r, "RIGHT", -2, 0)
    r.dur = Text(r, "GameFontHighlightSmall", "textMid")
    r.dur:SetPoint("RIGHT", r, "RIGHT", -78, 0)
    r.label = Text(r, "GameFontHighlightSmall", "text")
    r.label:SetPoint("LEFT", r, "LEFT", 4, 0)
    r.label:SetPoint("RIGHT", r.dur, "LEFT", -8, 0)
    r.label:SetJustifyH("LEFT")
    r.label:SetWordWrap(false)
    r:SetScript("OnClick", function(self)
        selected = self.runIndex
        Refresh()
    end)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    runRows[i] = r
end
if runPanel.EnableMouseWheel then
    runPanel:EnableMouseWheel(true)
    runPanel:SetScript("OnMouseWheel", function(_, delta)
        runOffset = math.max(0, runOffset - (delta or 0) * 3)
        Refresh()
    end)
end
local runEmpty = Text(runPanel, "GameFontHighlightSmall", "textDim")
runEmpty:SetPoint("TOPLEFT", 10, -32)
runEmpty:SetText(L["FARM_NO_RUNS"])

-- ============================================================
-- Kleine Leiste waehrend der Runde
-- ============================================================
local mini = CreateFrame("Frame", "GrindkeepFarmBar", UIParent, "BackdropTemplate")
mini:SetSize(380, 30)
mini:SetFrameStrata("MEDIUM")
mini:SetClampedToScreen(true)
mini:SetMovable(true)
mini:EnableMouse(true)
mini:RegisterForDrag("LeftButton")
if mini.SetDontSavePosition then pcall(mini.SetDontSavePosition, mini, true) end
Theme.Skin(mini, "window")
mini:Hide()
local function PlaceMini()
    local pos = DB.GetSetting("farmBarPos")
    mini:ClearAllPoints()
    if type(pos) == "table" and pos.point then
        mini:SetPoint(pos.point, UIParent, pos.rel or pos.point, tonumber(pos.x) or 0, tonumber(pos.y) or 0)
    else
        mini:SetPoint("TOP", UIParent, "TOP", 0, -120)
    end
end
mini:SetScript("OnDragStart", function(self) self:StartMoving() end)
mini:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, rel, x, y = self:GetPoint(1)
    if point then DB.SetSetting("farmBarPos", { point = point, rel = rel, x = x, y = y }) end
end)
local miniStop = Button(mini, L["FARM_STOP_SHORT"], 50)
miniStop:SetHeight(18)
miniStop:SetPoint("RIGHT", mini, "RIGHT", -6, 0)
miniStop:SetScript("OnClick", function() selected = nil Farm.Stop() end)
local miniPause = Button(mini, L["FARM_PAUSE"], 60)
miniPause:SetHeight(18)
miniPause:SetPoint("RIGHT", miniStop, "LEFT", -4, 0)
miniPause:SetScript("OnClick", function() Farm.TogglePause() end)
local miniText = Text(mini, "GameFontHighlightSmall", "text")
miniText:SetPoint("LEFT", mini, "LEFT", 10, 0)
miniText:SetPoint("RIGHT", miniPause, "LEFT", -8, 0)
miniText:SetJustifyH("LEFT")
miniText:SetWordWrap(false)
mini:EnableMouse(true)
mini:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" and _G.GrindkeepKasseUI then _G.GrindkeepKasseUI.ShowFarm() end
end)
Tooltip(mini, function() return { L["FARM_BAR_TIP_TITLE"], L["FARM_BAR_TIP"] } end)

local function StatusLine(cur, ev)
    if Farm.IsPaused() then return "|cffe67e22" .. L["FARM_STATUS_PAUSED"] .. "|r" end
    if cur.dj then
        if cur.outside then return "|cfff1c40f" .. L["FARM_DJ_OUTSIDE"] .. "|r" end
        return "|cff2ecc71" .. L["FARM_DJ_RUNNING"] .. (cur.zone and (" · " .. cur.zone) or "") .. "|r"
    end
    if Farm.IsIdle() then return "|cfff1c40f" .. L["FARM_STATUS_IDLE"] .. "|r" end
    local zone = cur.zone and (" · " .. cur.zone) or ""
    return "|cff2ecc71" .. L["FARM_STATUS_RUNNING"] .. zone .. "|r"
end

local function UpdateMini()
    local cur = Farm.Current()
    local want = cur ~= nil and DB.GetSetting("farmBarShown") ~= false
    if not want then mini:Hide() return end
    if not mini:IsShown() then PlaceMini() mini:Show() end
    local ev = Farm.Evaluate(cur)
    local count = 0
    for _, e in ipairs(ev.items) do count = count + e.n end
    local state
    if Farm.IsPaused() then state = "|cffe67e22" .. L["FARM_STATUS_PAUSED"] .. "|r"
    elseif cur.dj and cur.outside then state = "|cfff1c40f" .. L["FARM_DJ_OUTSIDE"] .. "|r"
    elseif cur.dj then state = "|cff2ecc71" .. (cur.zone or L["FARM_DJ_RUNNING"]) .. "|r"
    elseif Farm.IsIdle() then state = "|cfff1c40f" .. L["FARM_STATUS_IDLE"] .. "|r"
    else state = "|cff2ecc71" .. L["FARM_STATUS_RUNNING"] .. "|r" end
    miniText:SetText(string.format(L["FARM_BAR_TEXT"], state, ShortDuration(ev.active),
        ev.perHour and ("~" .. PerHour(ev.perHour)) or "-", Thousands(count)))
    miniPause:SetText(Farm.IsPaused() and L["FARM_RESUME"] or L["FARM_PAUSE"])
end

-- ============================================================
-- Fuellen
-- ============================================================
local function ShownRun()
    local cur = Farm.Current()
    local runs = Farm.Runs()
    if selected and runs[selected] then return runs[selected], false end
    selected = nil
    if cur then return cur, true end
    return runs[1], false, 1
end

local function FillItems(run, ev, isCurrent, sum)
    local h = tonumber(itemPanel:GetHeight()) or 0
    local fits = math.max(1, math.min(MAX_ITEMS, math.floor((h - 44 - 36) / ROW_H)))
    local list = {}
    for _, e in ipairs(ev.items) do list[#list + 1] = e end
    if (ev.gold or 0) > 0 then list[#list + 1] = { gold = true, value = ev.gold } end
    local top = 0
    for _, e in ipairs(list) do if (e.value or 0) > top then top = e.value end end
    local rowW = (tonumber(itemPanel:GetWidth()) or 0) - 20
    for i, r in ipairs(itemRows) do
        local e = list[i]
        if e and i <= fits then
            H.SetDecor(r, top > 0 and (e.value or 0) / top or 0, rowW, e.quality)
            if e.gold then
                r.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
                r.name:SetText(L["FARM_LOOT_GOLD"])
                r.n:SetText("-")
                r.unit:SetText("-")
                r.value:SetText(Coins(e.value))
                r.value:SetTextColor(unpack(GREEN))
                r.sold:SetText("-")
                r.sold:SetTextColor(unpack(Theme.Color("textDim")))
                r.tip = { L["FARM_LOOT_GOLD"], Coins(e.value, true) }
            else
                r.icon:SetTexture(e.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
                r.name:SetText(e.name or ("#" .. e.id))
                if e.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.quality] then
                    local c = ITEM_QUALITY_COLORS[e.quality]
                    if c.r then r.name:SetTextColor(c.r, c.g, c.b) end
                else
                    r.name:SetTextColor(unpack(Theme.Color("text")))
                end
                r.n:SetText(Thousands(e.n))
                r.unit:SetText(e.unit > 0 and Coins(e.unit) or "-")
                r.value:SetText(e.value > 0 and Coins(e.value) or "-")
                r.value:SetTextColor(unpack(e.value > 0 and GREEN or Theme.Color("textDim")))
                r.sold:SetText(string.format(L["FARM_SOLD_OF"], e.soldN, e.n))
                r.sold:SetTextColor(unpack((e.soldN >= e.n and e.n > 0) and GREEN or Theme.Color("textDim")))
                local src = e.source == "ah" and L["FARM_SRC_AH"] or (e.source == "vendor" and L["FARM_SRC_VENDOR"] or L["FARM_SRC_NONE"])
                local tip = { e.name or ("#" .. e.id), string.format(L["FARM_TIP_UNIT"], e.unit > 0 and Coins(e.unit, true) or "-", src) }
                if e.age and e.age > 0 then tip[#tip + 1] = string.format(L["FARM_TIP_AGE"], e.age) end
                _G.GrindkeepErloesUI.ItemTip(tip, sum, e.id)
                r.tip = tip
            end
            r:Show()
        else
            r:Hide()
        end
    end
    itemEmpty:SetShown(#list == 0)
    if not run then
        itemEmpty:SetText(L["FARM_EMPTY_NONE"])
    else
        itemEmpty:SetText(isCurrent and L["FARM_EMPTY_CURRENT"] or L["FARM_EMPTY_RUN"])
    end
end

local function FillRuns()
    local runs = Farm.Runs()
    local h = tonumber(runPanel:GetHeight()) or 0
    local fits = math.max(1, math.min(MAX_RUNS, math.floor((h - 36) / ROW_H)))
    runOffset = math.max(0, math.min(runOffset, #runs - fits))
    for i, r in ipairs(runRows) do
        local index = i + runOffset
        local run = runs[index]
        if run and i <= fits then
            r.runIndex = index
            r.label:SetText(WhenLabel(run.start) .. (run.zone and (" · " .. run.zone) or ""))
            r.dur:SetText(ShortDuration(run.active))
            local hours = (run.active or 0) / 3600
            local value = run.value or Farm.Evaluate(run).value
            r.rate:SetText(hours > 0 and Coins(value / hours) or "-")
            r.rate:SetTextColor(unpack(GREEN))
            r.hl:SetShown(selected == index)
            if run.dj then
                r.tip = { run.zone or L["FARM_DJ_RUNNING"], FullWhen(run), GroupLine(run) }
            else
                r.tip = nil
            end
            r:Show()
        else
            r:Hide()
        end
    end
    runEmpty:SetShown(#runs == 0)
    runNote:SetText(#runs > fits and string.format(L["FARM_RUNS_SCROLL"], runOffset + 1, runOffset + fits, #runs) or L["FARM_RUNS_NOTE"])
end

function Refresh()
    local cur = Farm.Current()
    -- Leiste
    startBtn:SetShown(cur == nil)
    pauseBtn:SetShown(cur ~= nil)
    stopBtn:SetShown(cur ~= nil)
    pauseBtn:SetText(Farm.IsPaused() and L["FARM_RESUME"] or L["FARM_PAUSE"])
    if cur then
        statusText:ClearAllPoints()
        statusText:SetPoint("RIGHT", pauseBtn, "LEFT", -10, 0)
        statusText:SetText(StatusLine(cur))
    else
        statusText:ClearAllPoints()
        statusText:SetPoint("RIGHT", startBtn, "LEFT", -10, 0)
        statusText:SetText(Farm.HasAuctionator() and "" or ("|cffe67e22" .. L["FARM_NO_AUCTIONATOR"] .. "|r"))
    end

    LayoutCards()
    LayoutPanels()
    local run, isCurrent = ShownRun()
    local ev = run and Farm.Evaluate(run) or { items = {}, value = 0, gold = 0, soldMoney = 0, active = 0 }
    cards[1].value:SetText(Duration(ev.active))
    cards[1].tip = { L["FARM_CARD_TIME"], L["FARM_TIP_TIME"] }
    cards[2].value:SetText(Coins(ev.value, true))
    cards[2].value:SetTextColor(unpack(ev.value > 0 and GREEN or Theme.Color("text")))
    cards[2].tip = { L["FARM_CARD_VALUE"], L["FARM_TIP_VALUE"] }
    cards[3].value:SetText(ev.perHour and (ev.active >= 60) and PerHour(ev.perHour) or "-")
    cards[3].value:SetTextColor(unpack(ev.perHour and GREEN or Theme.Color("text")))
    cards[3].tip = { L["FARM_CARD_PERHOUR"], L["FARM_TIP_PERHOUR"] }
    local total, soldN = 0, 0
    for _, e in ipairs(ev.items) do total = total + e.n soldN = soldN + e.soldN end
    cards[4].value:SetText(Coins(ev.soldMoney, true))
    cards[4].value:SetTextColor(unpack(Theme.Color("text")))
    local tip4 = { L["FARM_CARD_SOLD"], string.format(L["FARM_TIP_SOLD_ALL"], soldN, total) }
    if total > 0 and soldN >= total and ev.active >= 60 then
        tip4[#tip4 + 1] = string.format(L["FARM_TIP_REAL_RATE"], PerHour((ev.soldMoney + ev.gold) / (ev.active / 3600)))
    else
        tip4[#tip4 + 1] = L["FARM_TIP_REAL_LATER"]
    end
    cards[4].tip = tip4

    if not run then
        itemTitle:SetText(L["FARM_ITEMS_CURRENT"])
        itemNote:SetText("")
    elseif run.dj then
        itemTitle:SetText((run.zone or L["FARM_DJ_RUNNING"]) .. " · " .. FullWhen(run))
        itemNote:SetText(isCurrent and (Farm.HasAuctionator() and L["FARM_NOTE_AH"] or L["FARM_NOTE_VENDOR"]) or L["FARM_NOTE_OLD"])
    elseif isCurrent then
        itemTitle:SetText(L["FARM_ITEMS_CURRENT"])
        itemNote:SetText(Farm.HasAuctionator() and L["FARM_NOTE_AH"] or L["FARM_NOTE_VENDOR"])
    else
        itemTitle:SetText(string.format(L["FARM_ITEMS_RUN"], WhenLabel(run.start)))
        itemNote:SetText(L["FARM_NOTE_OLD"])
    end
    -- Unten: bei Dungeonlaeufen die Gruppe, sonst der Hinweis zu den Preisen
    if run and run.dj then
        itemHint:SetText(GroupLine(run))
        itemHint:SetTextColor(unpack(Theme.Color("text")))
    else
        itemHint:SetText(L["FARM_HINT"])
        itemHint:SetTextColor(unpack(Theme.Color("textDim")))
    end
    local sum = Erloes.Run(run)
    strip:Fill(sum, isCurrent and "now" or "run")
    FillItems(run, ev, isCurrent, sum)
    FillRuns()
    UpdateMini()
end

KUI.RegisterFarm(view, { statusText, startBtn, pauseBtn, stopBtn }, function() Refresh() end)

-- Bei jeder Aenderung (auch jede Sekunde waehrend der Runde) die kleine
-- Leiste nachziehen und die Seite, falls sie offen ist
Farm.OnChange(function()
    UpdateMini()
    if view:IsVisible() then Refresh() end
end)

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_ENTERING_WORLD")
login:SetScript("OnEvent", function() UpdateMini() end)

_G.GrindkeepFarmUI = {
    Refresh = function() Refresh() end,
    UpdateMini = UpdateMini,
    -- Nur fuer Tests
    _Strip = strip,
    _Cards = cards, _ItemRows = itemRows, _RunRows = runRows, _Mini = mini, _MiniText = miniText,
    _Duration = Duration, _Select = function(i) selected = i end,
    _ItemTitle = itemTitle, _ItemHint = itemHint, _StatusText = statusText, _GroupLine = GroupLine,
}
