--[[
    Grindkeep - WeekUI.lua (seit 1.9.0)

    Ansicht "Wochenbilanz" im Reiter "Meine Kasse" (Daten: Week.lua):
    - in der Leiste: Zeitraum (Diese Woche, Letzte Woche, 4 Wochen) und
      fuer wen (dieser Charakter oder alle Charaktere),
    - vier Kacheln: Lorenhallreals gegen das Wochenziel (anklicken zum
      Aendern), Reals pro Tag, Gold-Gewinn, Wert des Gesammelten,
    - links Reals je Dungeon (die 5 zuletzt gelaufenen, Rest
      zusammengefasst) und darunter Reals pro Tag bzw. pro Woche,
    - rechts alles Gesammelte mit Filter nach Beruf und Vergleich zum
      Zeitraum davor.
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local Week = _G.GrindkeepWeek
local KUI = _G.GrindkeepKasseUI
if not (Week and KUI and KUI.RegisterWeek) then return end
local H = KUI._H

local Text, Tooltip, Coins, Signed, Thousands = H.Text, H.Tooltip, H.Coins, H.Signed, H.Thousands
local GREEN, RED, GAP, CARD_HEIGHT = H.GREEN, H.RED, H.GAP, H.CARD_HEIGHT

local ROW_H = 22
local MAX_DUNGEON_ROWS = Week.MAX_DUNGEONS + 1
local MAX_ITEMS = 26
local MAX_BARS = 7
local MIN_CHART_H, MAX_CHART_H = 60, 600
local FIND_H = 40           -- Kasten "Fund der Woche" (seit 1.12.0)
local FIND_MIN = 10000      -- erst ab 1 Gold Stueckwert zeigen

local period, scope, filter
local function LoadView() -- noch einmal bei ADDON_LOADED, siehe UI.ApplySavedSettings
    period = DB.GetSetting("weekPeriod") or "week"
    if period ~= "week" and period ~= "last" and period ~= "4w" then period = "week" end
    scope = DB.GetSetting("weekScope") == "all" and "all" or "me"
    filter = DB.GetSetting("weekFilter") or "all"
end
LoadView()

local Refresh -- Vorwaertsdeklaration

local function ItemIcon(id)
    if C_Item and C_Item.GetItemIconByID then
        local ok, icon = pcall(C_Item.GetItemIconByID, id)
        if ok and icon then return icon end
    end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function QualityColor(q)
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c and c.r then return { c.r, c.g, c.b, 1 } end
    return Theme.Color("text")
end

local function OneDecimal(v)
    local s = string.format("%.1f", v or 0)
    if GetLocale and GetLocale() == "deDE" then s = s:gsub("%.", ",") end
    return s
end

-- ============================================================
-- Leiste
-- ============================================================
local bar = KUI.Bar
local periodSeg
periodSeg = H.MakeSegments(bar, {
    { key = "week", label = L["WEEK_PERIOD_WEEK"] },
    { key = "last", label = L["WEEK_PERIOD_LAST"] },
    { key = "4w", label = L["WEEK_PERIOD_4W"] },
}, function(key)
    period = key
    DB.SetSetting("weekPeriod", key)
    periodSeg:SetActive(key)
    Refresh()
end)
periodSeg:SetPoint("LEFT", bar, "LEFT", 0, 0)

local scopeSeg
scopeSeg = H.MakeSegments(bar, {
    { key = "me", label = L["KASSE_ME"] },
    { key = "all", label = L["KASSE_ALL_CHARS"] },
}, function(key)
    scope = key
    DB.SetSetting("weekScope", key)
    scopeSeg:SetActive(key)
    Refresh()
end)
scopeSeg:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
local scopeLabel = Text(bar, "GameFontHighlightSmall", "textDim")
scopeLabel:SetPoint("RIGHT", scopeSeg, "LEFT", -8, 0)
scopeLabel:SetText(L["KASSE_FOR"])
local rangeText = Text(bar, "GameFontHighlightSmall", "textDim")
rangeText:SetPoint("RIGHT", scopeLabel, "LEFT", -12, 0)

-- ============================================================
-- Ansicht
-- ============================================================
local view = CreateFrame("Frame", nil, KUI.Frame)
view:SetAllPoints(KUI.Frame)

-- ---------- Kacheln ----------
local cardRow = CreateFrame("Frame", nil, view)
cardRow:SetPoint("TOPLEFT", 0, 0)
cardRow:SetPoint("TOPRIGHT", 0, 0)
cardRow:SetHeight(CARD_HEIGHT)
local cards = {}
for i, key in ipairs({ "WEEK_CARD_REALS", "WEEK_CARD_AVG", "WEEK_CARD_GOLD", "WEEK_CARD_VALUE" }) do
    local card = CreateFrame("Button", nil, cardRow, "BackdropTemplate")
    Theme.Skin(card, "card")
    card:SetHeight(CARD_HEIGHT)
    card.label = Text(card, "GameFontDisableSmall", "textDim")
    card.label:SetPoint("TOPLEFT", 10, -8)
    card.label:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.label:SetJustifyH("LEFT")
    card.label:SetWordWrap(false)
    card.label:SetText(L[key])
    card.value = Text(card, "GameFontHighlightLarge")
    card.value:SetPoint("BOTTOMLEFT", 10, 11)
    card.value:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.value:SetJustifyH("LEFT")
    card.value:SetWordWrap(false)
    Tooltip(card, function(self) return self.tip end)
    H.HeroCard(card, 11)
    cards[i] = card
end

-- Ring um die Zahl der Reals (grosse Kacheln, seit 1.12.0): 60 Bogenstuecke,
-- jedes 6 Grad, so viele sichtbar wie vom Wochenziel geschafft
local RING_SIZE, RING_PARTS = 60, 60
local ASSETS = "Interface\\AddOns\\Grindkeep\\Assets\\"
local ring = CreateFrame("Frame", nil, cards[1])
ring:SetSize(RING_SIZE, RING_SIZE)
ring:SetPoint("LEFT", 11, 0)
ring:Hide()
local ringBack = ring:CreateTexture(nil, "BACKGROUND")
ringBack:SetAllPoints()
ringBack:SetTexture(ASSETS .. "ring.tga")
ringBack:SetVertexColor(1, 1, 1, 0.1)
local ringParts = {}
for i = 1, RING_PARTS do
    local t = ring:CreateTexture(nil, "ARTWORK")
    t:SetAllPoints()
    t:SetTexture(ASSETS .. "ringseg.tga")
    if t.SetRotation then t:SetRotation(-(i - 1) * 2 * math.pi / RING_PARTS) end
    t:Hide()
    ringParts[i] = t
end
local ringText = Text(ring, "GameFontHighlightLarge")
ringText:SetPoint("CENTER", 0, 0)
local function SetRing(share, color)
    local n = math.floor(RING_PARTS * math.max(0, math.min(1, share)) + 0.5)
    for i, t in ipairs(ringParts) do
        t:SetShown(i <= n)
        t:SetVertexColor(color[1], color[2], color[3], 1)
    end
end

-- Fortschritt zum Wochenziel (Kachel 1)
local goalTrack = cards[1]:CreateTexture(nil, "ARTWORK")
goalTrack:SetHeight(3)
goalTrack:SetPoint("BOTTOMLEFT", 10, 5)
goalTrack:SetPoint("BOTTOMRIGHT", -10, 5)
goalTrack:SetColorTexture(1, 1, 1, 0.08)
local goalFill = cards[1]:CreateTexture(nil, "OVERLAY")
goalFill:SetHeight(3)
goalFill:SetPoint("BOTTOMLEFT", 10, 5)
goalFill:SetColorTexture(unpack(GREEN))

-- Ziel aendern per Klick auf die Kachel
if StaticPopupDialogs then
    StaticPopupDialogs["GRINDKEEP_WEEK_GOAL"] = {
        text = L["WEEK_GOAL_POPUP"],
        button1 = OKAY or "OK",
        button2 = CANCEL or "Cancel",
        hasEditBox = true,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        OnShow = function(self)
            local eb = self.editBox or self.EditBox
            if eb then eb:SetText(tostring(Week.Goal())) eb:HighlightText() end
        end,
        OnAccept = function(self)
            local eb = self.editBox or self.EditBox
            if eb and Week.SetGoal(eb:GetText()) then Refresh() end
        end,
        EditBoxOnEnterPressed = function(self)
            local parent = self:GetParent()
            if Week.SetGoal(self:GetText()) then Refresh() end
            if parent and parent.Hide then parent:Hide() end
        end,
    }
end
cards[1]:SetScript("OnClick", function()
    if StaticPopup_Show then StaticPopup_Show("GRINDKEEP_WEEK_GOAL") end
end)

local hero, strip = false, nil
local function LayoutCards()
    hero = (tonumber(view:GetHeight()) or 0) >= 380
    cardRow:SetHeight(hero and H.HERO_HEIGHT or CARD_HEIGHT)
    for i, card in ipairs(cards) do card:SetHero(hero, (hero and i == 1) and RING_SIZE + 24 or 10) end
    strip:SetHero(hero)
    ring:SetShown(hero)
    goalTrack:SetShown(not hero)
    H.SpreadCards(cardRow, cards, hero and 1.3 or 1)
end

-- ---------- Schaetzung gegen echten Erloes (seit 1.15.0) ----------
local Erloes = _G.GrindkeepErloes
strip = _G.GrindkeepErloesUI.Strip(view)
strip:SetPoint("TOPLEFT", cardRow, "BOTTOMLEFT", 0, -GAP)
strip:SetPoint("TOPRIGHT", cardRow, "BOTTOMRIGHT", 0, -GAP)

-- ---------- Panels ----------
local leftPanel = CreateFrame("Frame", nil, view, "BackdropTemplate")
Theme.Skin(leftPanel, "panel")
local rightPanel = CreateFrame("Frame", nil, view, "BackdropTemplate")
Theme.Skin(rightPanel, "panel")
local function LayoutPanels()
    local w = tonumber(view:GetWidth()) or 0
    if w <= 0 then return end
    local lw = math.floor((w - GAP) * 0.5)
    leftPanel:ClearAllPoints()
    leftPanel:SetPoint("TOPLEFT", strip, "BOTTOMLEFT", 0, -GAP)
    leftPanel:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 0, 0)
    leftPanel:SetWidth(lw)
    rightPanel:ClearAllPoints()
    rightPanel:SetPoint("TOPLEFT", leftPanel, "TOPRIGHT", GAP, 0)
    rightPanel:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
end

-- ---------- Reals je Dungeon ----------
-- Eigener Kasten unten im linken Feld (seit 1.12.0), darueber fuellt das
-- Diagramm den Platz, der uebrig bleibt
local dunBox = CreateFrame("Frame", nil, leftPanel)
dunBox:SetPoint("BOTTOMLEFT", leftPanel, "BOTTOMLEFT", 10, 26)
dunBox:SetPoint("BOTTOMRIGHT", leftPanel, "BOTTOMRIGHT", -10, 26)
dunBox:SetHeight(36 + MAX_DUNGEON_ROWS * ROW_H)
local dunTitle = Text(dunBox, "GameFontNormal", "text")
dunTitle:SetPoint("TOPLEFT", 0, 0)
dunTitle:SetText(L["WEEK_DUNGEONS"])

local COL_TODAY, COL_AVG, COL_REALS, COL_RUNS = 70, 70, 50, 44
local dunHead = CreateFrame("Frame", nil, dunBox)
dunHead:SetHeight(14)
dunHead:SetPoint("TOPLEFT", 0, -20)
dunHead:SetPoint("TOPRIGHT", 0, -20)
local function DunHead(key, right)
    local fs = Text(dunHead, "GameFontDisableSmall", "textDim")
    fs:SetText(L[key])
    if right then
        fs:SetPoint("RIGHT", dunHead, "RIGHT", -right, 0)
        fs:SetJustifyH("RIGHT")
    else
        fs:SetPoint("LEFT", dunHead, "LEFT", 0, 0)
    end
end
DunHead("WEEK_COL_DUNGEON")
DunHead("WEEK_COL_TODAY", 0)
DunHead("WEEK_COL_AVG", COL_TODAY)
DunHead("WEEK_COL_REALS", COL_TODAY + COL_AVG)
DunHead("WEEK_COL_RUNS", COL_TODAY + COL_AVG + COL_REALS)

local dunRows = {}
for i = 1, MAX_DUNGEON_ROWS do
    local r = CreateFrame("Frame", nil, dunBox)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", dunBox, "TOPLEFT", 0, -36 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", dunBox, "RIGHT", 0, 0)
    H.Decorate(r)
    r.today = Text(r, "GameFontHighlightSmall")
    r.today:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.avg = Text(r, "GameFontHighlightSmall", "text")
    r.avg:SetPoint("RIGHT", r, "RIGHT", -COL_TODAY, 0)
    r.reals = Text(r, "GameFontHighlightSmall")
    r.reals:SetPoint("RIGHT", r, "RIGHT", -(COL_TODAY + COL_AVG), 0)
    r.runs = Text(r, "GameFontHighlightSmall", "text")
    r.runs:SetPoint("RIGHT", r, "RIGHT", -(COL_TODAY + COL_AVG + COL_REALS), 0)
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r, "LEFT", 0, 0)
    r.name:SetPoint("RIGHT", r.runs, "LEFT", -(COL_RUNS - 10), 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.line = r:CreateTexture(nil, "BACKGROUND")
    r.line:SetHeight(1)
    r.line:SetPoint("BOTTOMLEFT")
    r.line:SetPoint("BOTTOMRIGHT")
    r.line:SetColorTexture(1, 1, 1, 0.05)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    dunRows[i] = r
end
local dunEmpty = Text(dunBox, "GameFontHighlightSmall", "textDim")
dunEmpty:SetPoint("TOPLEFT", 0, -42)
dunEmpty:SetPoint("RIGHT", dunBox, "RIGHT", 0, 0)
dunEmpty:SetJustifyH("LEFT")
dunEmpty:SetText(L["WEEK_NO_DUNGEONS"])

-- ---------- Reals pro Tag / Woche ----------
local chartTitle = Text(leftPanel, "GameFontNormal", "text")
chartTitle:SetPoint("TOPLEFT", 10, -8)
local chartNote = Text(leftPanel, "GameFontDisableSmall", "textDim")
chartNote:SetPoint("TOPRIGHT", -10, -10)
local chart = CreateFrame("Frame", nil, leftPanel)
local chartH = 96
chart:SetHeight(chartH)
chart:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 10, -26)
chart:SetPoint("TOPRIGHT", leftPanel, "TOPRIGHT", -10, -26)
-- Linie fuer das Tages- oder Wochenziel (seit 1.12.0)
local goalLine = chart:CreateTexture(nil, "BORDER")
goalLine:SetHeight(1)
goalLine:SetColorTexture(1, 1, 1, 0.3)
goalLine:Hide()
local baseLine = chart:CreateTexture(nil, "ARTWORK")
baseLine:SetHeight(1)
baseLine:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", 0, 16)
baseLine:SetPoint("BOTTOMRIGHT", chart, "BOTTOMRIGHT", 0, 16)
Theme.Tint(baseLine, "line")
local bars = {}
for i = 1, MAX_BARS do
    local b = CreateFrame("Frame", nil, chart)
    b.fill = b:CreateTexture(nil, "ARTWORK")
    b.fill:SetColorTexture(unpack(GREEN))
    b.value = Text(chart, "GameFontHighlightSmall")
    b.day = Text(chart, "GameFontDisableSmall", "textDim")
    Tooltip(b, function(self) return self.tip end)
    b:Hide()
    bars[i] = b
end

local dunNote = Text(leftPanel, "GameFontDisableSmall", "textDim")
dunNote:SetPoint("BOTTOMLEFT", 10, 8)
dunNote:SetPoint("BOTTOMRIGHT", -10, 8)
dunNote:SetJustifyH("LEFT")
dunNote:SetWordWrap(false)
dunNote:SetText(L["WEEK_DUNGEON_NOTE"])

-- ---------- Gesammelt ----------
local itemTitle = Text(rightPanel, "GameFontNormal", "text")
itemTitle:SetPoint("TOPLEFT", 10, -8)
itemTitle:SetText(L["WEEK_ITEMS"])

local filterSeg
filterSeg = H.MakeSegments(rightPanel, {
    { key = "all", label = L["WEEK_FILTER_ALL"] },
    { key = "skin", label = L["WEEK_FILTER_SKIN"] },
    { key = "herb", label = L["WEEK_FILTER_HERB"] },
    { key = "cloth", label = L["WEEK_FILTER_CLOTH"] },
    { key = "other", label = L["WEEK_FILTER_OTHER"] },
}, function(key)
    filter = key
    DB.SetSetting("weekFilter", key)
    filterSeg:SetActive(key)
    Refresh()
end)
filterSeg:SetPoint("TOPRIGHT", rightPanel, "TOPRIGHT", -10, -6)

-- Fund der Woche (seit 1.12.0)
local findBox = CreateFrame("Frame", nil, rightPanel)
findBox:SetHeight(FIND_H)
findBox:SetPoint("TOPLEFT", 10, -32)
findBox:SetPoint("TOPRIGHT", -10, -32)
findBox:Hide()
findBox.bg = findBox:CreateTexture(nil, "BACKGROUND")
findBox.bg:SetAllPoints()
findBox.mark = findBox:CreateTexture(nil, "ARTWORK")
findBox.mark:SetWidth(3)
findBox.mark:SetPoint("TOPLEFT")
findBox.mark:SetPoint("BOTTOMLEFT")
findBox.icon = findBox:CreateTexture(nil, "ARTWORK")
findBox.icon:SetSize(28, 28)
findBox.icon:SetPoint("LEFT", 11, 0)
findBox.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
H.Decorate(findBox, findBox.icon)
findBox.label = Text(findBox, "GameFontDisableSmall", "textDim")
findBox.label:SetPoint("TOPLEFT", findBox.icon, "TOPRIGHT", 9, 1)
findBox.value = Text(findBox, "GameFontHighlight")
findBox.value:SetPoint("RIGHT", -8, 0)
findBox.name = Text(findBox, "GameFontHighlight")
findBox.name:SetPoint("BOTTOMLEFT", findBox.icon, "BOTTOMRIGHT", 9, -1)
findBox.name:SetPoint("RIGHT", findBox.value, "LEFT", -8, 0)
findBox.name:SetJustifyH("LEFT")
findBox.name:SetWordWrap(false)
Tooltip(findBox, function(self) return self.tip end)

local itemBox = CreateFrame("Frame", nil, rightPanel)
itemBox:SetPoint("TOPLEFT", 10, -32)
itemBox:SetPoint("BOTTOMRIGHT", -10, 0)

local COL_VALUE, COL_PREV, COL_N = 84, 62, 48
local itemHead = CreateFrame("Frame", nil, itemBox)
itemHead:SetHeight(14)
itemHead:SetPoint("TOPLEFT", 0, 0)
itemHead:SetPoint("TOPRIGHT", 0, 0)
local function ItemHead(key, right)
    local fs = Text(itemHead, "GameFontDisableSmall", "textDim")
    fs:SetText(L[key])
    if right then
        fs:SetPoint("RIGHT", itemHead, "RIGHT", -right, 0)
        fs:SetJustifyH("RIGHT")
    else
        fs:SetPoint("LEFT", itemHead, "LEFT", 26, 0)
    end
end
ItemHead("WEEK_COL_ITEM")
ItemHead("WEEK_COL_VALUE", 0)
ItemHead("WEEK_COL_PREV", COL_VALUE)
ItemHead("WEEK_COL_N", COL_VALUE + COL_PREV)

local itemRows = {}
for i = 1, MAX_ITEMS do
    local r = CreateFrame("Frame", nil, itemBox)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", itemBox, "TOPLEFT", 0, -16 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", itemBox, "RIGHT", 0, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT", 0, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    H.Decorate(r, r.icon)
    r.value = Text(r, "GameFontHighlightSmall", "text")
    r.value:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.prev = Text(r, "GameFontHighlightSmall")
    r.prev:SetPoint("RIGHT", r, "RIGHT", -COL_VALUE, 0)
    r.n = Text(r, "GameFontHighlightSmall", "text")
    r.n:SetPoint("RIGHT", r, "RIGHT", -(COL_VALUE + COL_PREV), 0)
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
    r.name:SetPoint("RIGHT", r.n, "LEFT", -(COL_N - 12), 0)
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
local itemEmpty = Text(itemBox, "GameFontHighlightSmall", "textDim")
itemEmpty:SetPoint("TOPLEFT", 0, -22)
itemEmpty:SetPoint("RIGHT", itemBox, "RIGHT", 0, 0)
itemEmpty:SetJustifyH("LEFT")
itemEmpty:SetText(L["WEEK_NO_ITEMS"])
local itemNote = Text(rightPanel, "GameFontDisableSmall", "textDim")
itemNote:SetPoint("BOTTOMLEFT", 10, 8)
itemNote:SetPoint("BOTTOMRIGHT", -10, 8)
itemNote:SetJustifyH("LEFT")
itemNote:SetWordWrap(false)
itemNote:SetText(L["WEEK_ITEMS_NOTE"])

-- ============================================================
-- Fuellen
-- ============================================================
local function FillCards(s)
    local c1 = cards[1]
    local money = Theme.Color("money")
    local done = s.reals >= s.goal
    if hero then
        c1.value:SetText(done and L["WEEK_GOAL_DONE"] or string.format(L["WEEK_GOAL_TODO"], Thousands(s.goal - s.reals)))
        c1.value:SetTextColor(unpack(Theme.Color("text")))
        if s.reals > s.goal then
            c1.sub:SetText(string.format(L["WEEK_GOAL_MORE"], Thousands(s.reals), Thousands(s.goal), Thousands(s.reals - s.goal)))
        else
            c1.sub:SetText(string.format(L["WEEK_GOAL_OF"], Thousands(s.reals), Thousands(s.goal)))
        end
        ringText:SetText(Thousands(s.reals))
        SetRing(s.goal > 0 and s.reals / s.goal or 0, Theme.Accent())
    else
        c1.value:SetText(string.format(L["WEEK_GOAL_FMT"], Thousands(s.reals), Thousands(s.goal)))
        c1.value:SetTextColor(unpack(done and GREEN or Theme.Color("text")))
    end
    local w = (tonumber(goalTrack:GetWidth()) or 0)
    local share = s.goal > 0 and math.min(1, s.reals / s.goal) or 0
    goalFill:SetWidth(math.max(1, w * share))
    goalFill:SetShown(share > 0 and not hero)
    local tip = { L["WEEK_CARD_REALS"] }
    if s.reals >= s.goal then
        tip[#tip + 1] = L["WEEK_GOAL_REACHED"]
    else
        tip[#tip + 1] = string.format(L["WEEK_GOAL_LEFT"], Thousands(s.goal - s.reals))
    end
    tip[#tip + 1] = string.format(L["WEEK_PREV_FMT"], Thousands(s.realsPrev))
    tip[#tip + 1] = L["WEEK_GOAL_TIP"]
    c1.tip = tip

    local c2 = cards[2]
    c2.value:SetText(OneDecimal(s.avgPerDay))
    c2.value:SetTextColor(unpack(Theme.Color("text")))
    if s.best and s.best.reals > 0 then
        c2.tip = { L["WEEK_CARD_AVG"], string.format(L["WEEK_BEST_DAY"],
            H.WeekdayShort(s.best.time) .. " " .. date("%d.%m.", s.best.time), Thousands(s.best.reals)) }
    else
        c2.tip = { L["WEEK_CARD_AVG"] }
    end
    c2.sub:SetText(s.best and s.best.reals > 0 and string.format(L["WEEK_SUB_BEST"], H.WeekdayShort(s.best.time), Thousands(s.best.reals)) or "")
    c2:SetSpark(s.lineReals, Theme.Color("accent"))

    local c3 = cards[3]
    c3.value:SetText(Signed(s.net))
    c3.value:SetTextColor(unpack(s.net >= 0 and GREEN or RED))
    c3.tip = { L["WEEK_CARD_GOLD"], string.format(L["WEEK_GOLD_SUB"], Coins(s.inn, true), Coins(s.out, true)) }
    c3.sub:SetText(string.format(L["WEEK_SUB_IN"], Coins(s.inn)))
    c3:SetSpark(s.lineGold, s.net >= 0 and GREEN or RED)

    local c4 = cards[4]
    c4.value:SetText(Coins(s.itemValue))
    c4.value:SetTextColor(unpack(money))
    local count = 0
    for _, e in ipairs(s.items) do count = count + e.n end
    c4.tip = { L["WEEK_CARD_VALUE"], string.format(L["WEEK_VALUE_SUB"], Thousands(count)) }
    c4.sub:SetText(string.format(L["WEEK_VALUE_SUB"], Thousands(count)))
    c4:SetSpark(s.lineValue, money)
end

local function FillDungeons(s)
    local rows = {}
    for _, g in ipairs(s.dungeons) do rows[#rows + 1] = g end
    -- Hoehe aufteilen: unten so viele Zeilen wie noetig, oben das Diagramm
    local h = tonumber(leftPanel:GetHeight()) or 0
    local want = #rows + (s.rest.count > 0 and 1 or 0)
    local fits = h > 0 and math.floor((h - 26 - MIN_CHART_H - 14 - 36 - 28) / ROW_H) or MAX_DUNGEON_ROWS
    local count = math.max(1, math.min(want, math.max(1, fits)))
    dunBox:SetHeight(36 + count * ROW_H)
    chartH = math.max(MIN_CHART_H, math.min(MAX_CHART_H, h - 26 - 14 - 36 - count * ROW_H - 28))
    chart:SetHeight(chartH)
    local most = 0
    for _, g in ipairs(rows) do if g.runs > most then most = g.runs end end
    local rowW = (tonumber(leftPanel:GetWidth()) or 0) - 20
    for i, r in ipairs(dunRows) do
        local g = rows[i]
        H.SetDecor(r, g and most > 0 and g.runs / most or 0, rowW)
        if i > count then
            r:Hide()
        elseif g then
            r.name:SetText(g.label)
            r.runs:SetText(Thousands(g.runs))
            if g.known > 0 then
                r.reals:SetText(Thousands(g.reals))
                r.reals:SetTextColor(unpack(GREEN))
                r.avg:SetText(g.avg and OneDecimal(g.avg) or "-")
            else
                r.reals:SetText("-")
                r.reals:SetTextColor(unpack(Theme.Color("textDim")))
                r.avg:SetText("-")
            end
            if s.period == "last" then
                r.today:SetText("")
            elseif g.today then
                r.today:SetText(L["WEEK_TODAY_DONE"])
                r.today:SetTextColor(unpack(GREEN))
            else
                r.today:SetText(L["WEEK_TODAY_OPEN"])
                r.today:SetTextColor(unpack(Theme.Color("textDim")))
            end
            r.tip = { g.label, string.format(L["WEEK_DUNGEON_TIP"], Thousands(g.runs), Thousands(g.known), Thousands(g.bosses)) }
            if s.period ~= "last" then
                local at, src = Week.LastDailyReset()
                r.tip[3] = string.format(L[src == "game" and "WEEK_RESET_GAME" or "WEEK_RESET_FALLBACK"],
                    H.WeekdayShort(at) .. " " .. date("%d.%m. %H:%M", at))
            end
            r:Show()
        elseif i == #rows + 1 and s.rest.count > 0 then
            r.name:SetText(string.format(L["WEEK_REST"], Thousands(s.rest.count), Thousands(s.rest.reals)))
            r.runs:SetText(Thousands(s.rest.runs))
            r.reals:SetText("")
            r.avg:SetText("")
            r.today:SetText("")
            r.tip = nil
            r:Show()
        else
            r:Hide()
        end
    end
    dunEmpty:SetShown(#rows == 0)
end

local function FillChart(s)
    -- 7 Tage: eine Saeule pro Tag; 4 Wochen: eine Saeule pro Woche
    local list = {}
    if s.days <= 7 then
        for _, d in ipairs(s.perDay) do
            list[#list + 1] = { v = d.reals, label = d.ago == 0 and L["KASSE_TODAY"] or H.WeekdayShort(d.time),
                tip = H.WeekdayShort(d.time) .. " " .. date("%d.%m.", d.time), today = d.ago == 0 }
        end
        chartTitle:SetText(L["WEEK_CHART_DAYS"])
    else
        for i = 1, #s.perDay, 7 do
            local sum, first = 0, s.perDay[i]
            for j = i, math.min(i + 6, #s.perDay) do sum = sum + s.perDay[j].reals end
            local label = string.format(L["WEEK_WEEK_LABEL"], date("%d.%m.", first.time))
            list[#list + 1] = { v = sum, label = label, tip = label }
        end
        chartTitle:SetText(L["WEEK_CHART_WEEKS"])
    end
    local W = tonumber(chart:GetWidth()) or 0
    if W <= 0 then return end
    local plotH = chartH - 16 - 14
    local mx = 0
    for _, e in ipairs(list) do if e.v > mx then mx = e.v end end
    -- Ziel je Saeule: Tagesziel bzw. Wochenziel. Zu hoch fuer das Diagramm
    -- (mehr als das Anderthalbfache der hoechsten Saeule): keine Linie.
    local goal = s.days <= 7 and s.goal / 7 or s.goal / math.max(1, s.weeks)
    local showGoal = mx > 0 and goal > 0 and goal <= mx * 1.5
    if showGoal and goal > mx then mx = goal end
    goalLine:SetShown(showGoal)
    chartNote:SetShown(showGoal)
    if showGoal then
        goalLine:ClearAllPoints()
        goalLine:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", 0, 16 + goal / mx * plotH)
        goalLine:SetPoint("BOTTOMRIGHT", chart, "BOTTOMRIGHT", 0, 16 + goal / mx * plotH)
        chartNote:SetText(string.format(L[s.days <= 7 and "WEEK_LINE_DAY" or "WEEK_LINE_WEEK"], Thousands(math.floor(goal + 0.5))))
    end
    local top, bottom = Theme.Color("barTop"), Theme.Color("barBottom")
    local nowTop = Theme.Color("barNowTop")
    local valueColor = Theme.Color("text")
    local slot = W / math.max(1, #list)
    local bw = math.max(3, slot * 0.5)
    for i, b in ipairs(bars) do
        local e = list[i]
        if e then
            local cx = (i - 0.5) * slot
            local hgt = mx > 0 and (e.v / mx * plotH) or 0
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", cx - slot / 2, 0)
            b:SetSize(slot, chartH)
            b.fill:ClearAllPoints()
            b.fill:SetPoint("BOTTOM", chart, "BOTTOMLEFT", cx, 16)
            b.fill:SetSize(bw, math.max(1, hgt))
            b.fill:SetAlpha(e.v > 0 and 1 or 0.3)
            Theme.Gradient(b.fill, "VERTICAL", e.today and Theme.Accent() or bottom, e.today and nowTop or top)
            b.value:ClearAllPoints()
            b.value:SetPoint("BOTTOM", chart, "BOTTOMLEFT", cx, 16 + hgt + 2)
            b.value:SetText(Thousands(e.v))
            b.value:SetTextColor(unpack(e.v > 0 and valueColor or Theme.Color("textDim")))
            b.value:Show()
            b.day:ClearAllPoints()
            b.day:SetPoint("BOTTOM", chart, "BOTTOMLEFT", cx, 0)
            b.day:SetText(e.label)
            if e.today then b.day:SetTextColor(unpack(Theme.Color("text"))) else b.day:SetTextColor(unpack(Theme.Color("textDim"))) end
            b.day:Show()
            b.tip = { e.tip, string.format(L["WEEK_DAY_TIP"], Thousands(e.v)) }
            if e.today then b.tip[3] = string.format(L["TAG_RESET_TIP"], _G.GrindkeepTag.Clock()) end
            b:Show()
        else
            b:Hide()
            b.value:Hide()
            b.day:Hide()
        end
    end
end

local function FillItems(s, sum)
    local list = Week.Filter(s.items, filter)
    local h = tonumber(rightPanel:GetHeight()) or 0
    local money = Theme.Color("money")
    -- Kasten mit dem besten Fund: nur bei "Alle" und wenn genug Platz ist
    local find = s.find
    local showFind = filter == "all" and find ~= nil and find.unit >= FIND_MIN and h >= 280
    findBox:SetShown(showFind)
    -- schmales Fenster: die Filter gehen vor, sonst liegt die Ueberschrift darunter
    itemTitle:SetShown((tonumber(rightPanel:GetWidth()) or 0) <= 0 or rightPanel:GetWidth() - 28
        >= (tonumber(itemTitle:GetStringWidth()) or 0) + (tonumber(filterSeg:GetWidth()) or 0))
    itemBox:ClearAllPoints()
    itemBox:SetPoint("TOPLEFT", 10, showFind and -(32 + FIND_H + 8) or -32)
    itemBox:SetPoint("BOTTOMRIGHT", -10, 0)
    if showFind then
        local c = QualityColor(find.q)
        Theme.Gradient(findBox.bg, "HORIZONTAL", { c[1], c[2], c[3], 0.16 }, { c[1], c[2], c[3], 0.02 })
        findBox.mark:SetColorTexture(c[1], c[2], c[3], 1)
        findBox.icon:SetTexture(ItemIcon(find.id))
        H.SetDecor(findBox, 0, 0, find.q)
        findBox.label:SetText(L[s.period == "4w" and "WEEK_FIND_4W" or "WEEK_FIND"])
        findBox.name:SetText(find.name or ("#" .. find.id))
        findBox.name:SetTextColor(unpack(c))
        findBox.value:SetText(Coins(find.unit))
        findBox.value:SetTextColor(unpack(Theme.Color("money")))
        findBox.tip = { find.name or ("#" .. find.id), string.format(L["WEEK_ITEM_TIP"], Thousands(find.n), Thousands(find.prev), Coins(find.value, true)) }
        if find.n == 1 then -- steht schon im Kasten
            local rest = {}
            for _, e in ipairs(list) do if e ~= find then rest[#rest + 1] = e end end
            list = rest
        end
    end
    local fits = math.max(1, math.min(MAX_ITEMS, math.floor((h - 48 - 26 - (showFind and FIND_H + 8 or 0)) / ROW_H)))
    local most = list[1] and list[1].value or 0
    local rowW = (tonumber(rightPanel:GetWidth()) or 0) - 20
    for i, r in ipairs(itemRows) do
        local e = list[i]
        if e and i <= fits then
            H.SetDecor(r, most > 0 and e.value / most or 0, rowW, e.q)
            r.value:SetTextColor(unpack(money))
            r.icon:SetTexture(ItemIcon(e.id))
            r.name:SetText(e.name or ("#" .. e.id))
            r.name:SetTextColor(unpack(QualityColor(e.q)))
            r.n:SetText(Thousands(e.n))
            if e.diff > 0 then
                r.prev:SetText("+" .. Thousands(e.diff))
                r.prev:SetTextColor(unpack(GREEN))
            elseif e.diff < 0 then
                r.prev:SetText("-" .. Thousands(-e.diff))
                r.prev:SetTextColor(unpack(RED))
            else
                r.prev:SetText("0")
                r.prev:SetTextColor(unpack(Theme.Color("textDim")))
            end
            r.value:SetText(e.value > 0 and Coins(e.value) or "-")
            r.tip = { e.name or ("#" .. e.id), string.format(L["WEEK_ITEM_TIP"], Thousands(e.n), Thousands(e.prev), Coins(e.value, true)) }
            _G.GrindkeepErloesUI.ItemTip(r.tip, sum, e.id, "ERLOES_ROW_WEEK")
            r:Show()
        else
            r:Hide()
        end
    end
    itemEmpty:SetShown(#list == 0 and not showFind)
end

function Refresh()
    if not view:IsShown() then return end
    LayoutCards()
    LayoutPanels()
    periodSeg:SetActive(period)
    scopeSeg:SetActive(scope)
    filterSeg:SetActive(filter)
    local ok, s = pcall(Week.Summary, period, scope, L)
    if not ok or type(s) ~= "table" then return end
    if s.firstTime and s.lastTime then
        rangeText:SetText(string.format(L["WEEK_RANGE"], date("%d.%m.", s.firstTime), date("%d.%m.", s.lastTime)))
    end
    H.FitBar(periodSeg, scopeSeg, scopeLabel, rangeText)
    FillCards(s)
    FillDungeons(s)
    FillChart(s)
    local sum, looted = Erloes.Week(period, scope), 0
    for _, e in ipairs(s.items) do looted = looted + math.max(0, e.n - (sum.byId[e.id] and sum.byId[e.id].n or 0)) end
    strip:Fill(sum, "week", looted)
    FillItems(s, sum)
end

view:SetScript("OnShow", function() Refresh() end)
view:SetScript("OnSizeChanged", function() if view:IsShown() then Refresh() end end)
Theme.OnChange(function() if view:IsShown() then Refresh() end end)

KUI.RegisterWeek(view, { periodSeg, scopeSeg, scopeLabel, rangeText }, function() Refresh() end)

-- Neue Beute oder Reals: offene Ansicht nachziehen
if _G.GrindkeepFarm and _G.GrindkeepFarm.OnChange then
    _G.GrindkeepFarm.OnChange(function() if view:IsVisible() then Refresh() end end)
end

_G.GrindkeepWeekUI = {
    LoadView = LoadView,
    Refresh = function() Refresh() end,
    -- Nur fuer Tests
    _Strip = strip,
    _Cards = cards, _DunRows = dunRows, _ItemRows = itemRows, _Bars = bars,
    _SetPeriod = function(k) period = k end, _SetScope = function(k) scope = k end,
    _SetFilter = function(k) filter = k end,
    _FindBox = findBox, _RingParts = ringParts, _GoalLine = goalLine,
}
