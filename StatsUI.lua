--[[
    Grindkeep - StatsUI.lua (seit 1.10.0)

    Reiter "Statistik" im Hauptfenster (Daten: Stats.lua):
    - in der Leiste: Zeitraum (4 Wochen, 12 Wochen, Alles)
    - vier Kacheln: Bankgold, Gold rein/raus, Gegenstaende rein/raus,
      knapp oder leer
    - links: Reichweite und Bankgold-Verlauf pro Kalenderwoche
    - rechts: Bestenliste und Aktivitaet nach Wochentag
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local Stats = _G.GrindkeepStats
local KUI = _G.GrindkeepKasseUI
if not (Stats and KUI and KUI._H) then return end
local H = KUI._H

local Text, Tooltip, Coins, Thousands = H.Text, H.Tooltip, H.Coins, H.Thousands
local GREEN, RED, GAP, CARD_HEIGHT = H.GREEN, H.RED, H.GAP, H.CARD_HEIGHT
local ShortCoins = H.ShortCoins
local YELLOW = { 1, 0.77, 0.42, 1 }
local GOLDBAR = { 0.79, 0.60, 0.18, 1 }
local BLUE = { 0.24, 0.56, 0.84, 1 }

local ROW_H = 22
local MAX_REACH = 9
local MAX_BOARD = 8
local CHART_H = 96

local period, board
local function LoadView() -- noch einmal bei ADDON_LOADED, siehe UI.ApplySavedSettings
    period = DB.GetSetting("statsPeriod") or "4w"
    if period ~= "4w" and period ~= "12w" and period ~= "all" then period = "4w" end
    board = DB.GetSetting("statsBoard") or "gold"
    if board ~= "gold" and board ~= "items" and board ~= "net" then board = "gold" end
end
LoadView()

local Refresh -- Vorwaertsdeklaration

local function OneDecimal(v)
    local s = string.format("%.1f", v or 0)
    if GetLocale and GetLocale() == "deDE" then s = s:gsub("%.", ",") end
    return s
end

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

local function Gold(copper)
    if not copper then return "-" end
    if math.abs(copper) >= 10000 then return Thousands(math.floor(copper / 10000 + (copper >= 0 and 0.5 or -0.5))) .. "g" end
    return ShortCoins(copper)
end

local function SignedGold(copper)
    if (copper or 0) > 0 then return "+" .. Gold(copper) end
    if (copper or 0) < 0 then return "-" .. Gold(-copper) end
    return "0"
end

-- Reichweite als Text: "ca. 2 Tage", "ca. 7 Wochen", "leer"
local function ReachText(e)
    if e.empty then return L["STATS_REACH_EMPTY"] end
    local d = e.days or 0
    if d < 1 then return L["STATS_REACH_TODAY"] end
    if d < 14 then
        local n = math.floor(d + 0.5)
        return string.format(n == 1 and L["STATS_REACH_DAY"] or L["STATS_REACH_DAYS"], n)
    end
    if d >= 365 then return L["STATS_REACH_YEAR"] end
    return string.format(L["STATS_REACH_WEEKS"], math.floor(d / 7 + 0.5))
end

local function ReachColor(e)
    if e.empty or (e.days or 0) < Stats.SHORT_DAYS then return RED end
    if (e.days or 0) < 21 then return YELLOW end
    return GREEN
end

local function PeriodWord()
    if period == "4w" then return L["STATS_IN_4W"] end
    if period == "12w" then return L["STATS_IN_12W"] end
    return L["STATS_IN_ALL"]
end

-- ============================================================
-- Seite und Leiste
-- ============================================================
local StatsFrame = CreateFrame("Frame", "GrindkeepStatsFrame", UIParent, "BackdropTemplate")
StatsFrame:SetSize(794, 400)
StatsFrame:SetPoint("CENTER")
StatsFrame:Hide()

local bar = CreateFrame("Frame", nil, StatsFrame)
bar:SetHeight(22)
bar:SetPoint("TOPLEFT", 0, 0)
bar:SetPoint("TOPRIGHT", 0, 0)
bar:Hide()

local periodSeg
periodSeg = H.MakeSegments(bar, {
    { key = "4w", label = L["STATS_PERIOD_4W"] },
    { key = "12w", label = L["STATS_PERIOD_12W"] },
    { key = "all", label = L["STATS_PERIOD_ALL"] },
}, function(key)
    period = key
    DB.SetSetting("statsPeriod", key)
    periodSeg:SetActive(key)
    Refresh()
end)
periodSeg:SetPoint("LEFT", bar, "LEFT", 2, 0)
local sinceText = Text(bar, "GameFontHighlightSmall", "textDim")
sinceText:SetPoint("LEFT", periodSeg, "RIGHT", 14, 0)
sinceText:SetJustifyH("LEFT")
sinceText:SetWordWrap(false)

local view = CreateFrame("Frame", nil, StatsFrame)
view:SetAllPoints(StatsFrame)

-- ---------- Kacheln ----------
local cardRow = CreateFrame("Frame", nil, view)
cardRow:SetPoint("TOPLEFT", 0, 0)
cardRow:SetPoint("TOPRIGHT", 0, 0)
cardRow:SetHeight(CARD_HEIGHT)
local cards = {}
for i = 1, 4 do
    local card = CreateFrame("Button", nil, cardRow, "BackdropTemplate")
    Theme.Skin(card, "card")
    card:SetHeight(CARD_HEIGHT)
    card.label = Text(card, "GameFontDisableSmall", "textDim")
    card.label:SetPoint("TOPLEFT", 10, -8)
    card.label:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.label:SetJustifyH("LEFT")
    card.label:SetWordWrap(false)
    card.sub = Text(card, "GameFontDisableSmall", "textDim")
    card.sub:SetPoint("BOTTOMRIGHT", -10, 13)
    card.sub:SetJustifyH("RIGHT")
    card.sub:SetWordWrap(false)
    card.value = Text(card, "GameFontHighlightLarge")
    card.value:SetPoint("BOTTOMLEFT", 10, 11)
    card.value:SetJustifyH("LEFT")
    card.value:SetWordWrap(false)
    Tooltip(card, function(self) return self.tip end)
    cards[i] = card
end

local function LayoutCards()
    local w = tonumber(cardRow:GetWidth()) or 0
    if w <= 0 then return end
    local cw = (w - GAP * 3) / 4
    -- Hohe Seite (seit 1.12.0): Zusatz unter dem Wert statt daneben
    local hero = (tonumber(view:GetHeight()) or 0) >= 380
    local ch = hero and H.HERO_HEIGHT or CARD_HEIGHT
    cardRow:SetHeight(ch)
    for i, card in ipairs(cards) do
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", cardRow, "TOPLEFT", (i - 1) * (cw + GAP), 0)
        card:SetSize(cw, ch)
        card.value:ClearAllPoints()
        card.sub:ClearAllPoints()
        if hero then
            card.value:SetPoint("BOTTOMLEFT", 10, 28)
            card.sub:SetPoint("BOTTOMLEFT", 10, 10)
            card.sub:SetJustifyH("LEFT")
            card.sub:SetWidth(cw - 18)
        else
            card.value:SetPoint("BOTTOMLEFT", 10, 11)
            card.sub:SetPoint("BOTTOMRIGHT", -10, 13)
            card.sub:SetJustifyH("RIGHT")
            card.sub:SetWidth(math.max(20, cw * 0.55))
        end
    end
end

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
    leftPanel:SetPoint("TOPLEFT", cardRow, "BOTTOMLEFT", 0, -GAP)
    leftPanel:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 0, 0)
    leftPanel:SetWidth(lw)
    rightPanel:ClearAllPoints()
    rightPanel:SetPoint("TOPLEFT", leftPanel, "TOPRIGHT", GAP, 0)
    rightPanel:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
end

local function Line(r)
    r.line = r:CreateTexture(nil, "BACKGROUND")
    r.line:SetHeight(1)
    r.line:SetPoint("BOTTOMLEFT")
    r.line:SetPoint("BOTTOMRIGHT")
    r.line:SetColorTexture(1, 1, 1, 0.05)
end

local function Head(parent, key, right, leftPad)
    local fs = Text(parent, "GameFontDisableSmall", "textDim")
    fs:SetText(L[key])
    if right then
        fs:SetPoint("RIGHT", parent, "RIGHT", -right, 0)
        fs:SetJustifyH("RIGHT")
    else
        fs:SetPoint("LEFT", parent, "LEFT", leftPad or 0, 0)
    end
    return fs
end

-- ---------- Reichweite ----------
local reachTitle = Text(leftPanel, "GameFontNormal", "text")
reachTitle:SetPoint("TOPLEFT", 10, -8)
reachTitle:SetText(L["STATS_REACH"])

local COL_LEFT, COL_USE, COL_STOCK = 86, 104, 60
local reachHead = CreateFrame("Frame", nil, leftPanel)
reachHead:SetHeight(14)
reachHead:SetPoint("TOPLEFT", 10, -28)
reachHead:SetPoint("TOPRIGHT", -10, -28)
Head(reachHead, "STATS_COL_ITEM", nil, 26)
Head(reachHead, "STATS_COL_LEFT", 0)
Head(reachHead, "STATS_COL_USE", COL_LEFT)
Head(reachHead, "STATS_COL_STOCK", COL_LEFT + COL_USE)

local reachRows = {}
for i = 1, MAX_REACH do
    local r = CreateFrame("Frame", nil, leftPanel)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 10, -44 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", leftPanel, "RIGHT", -10, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT", 0, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.left = Text(r, "GameFontHighlightSmall")
    r.left:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.use = Text(r, "GameFontHighlightSmall", "text")
    r.use:SetPoint("RIGHT", r, "RIGHT", -COL_LEFT, 0)
    r.stock = Text(r, "GameFontHighlightSmall", "text")
    r.stock:SetPoint("RIGHT", r, "RIGHT", -(COL_LEFT + COL_USE), 0)
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
    r.name:SetPoint("RIGHT", r.stock, "LEFT", -(COL_STOCK - 12), 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    Line(r)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    reachRows[i] = r
end
local reachEmpty = Text(leftPanel, "GameFontHighlightSmall", "textDim")
reachEmpty:SetPoint("TOPLEFT", 10, -50)
reachEmpty:SetPoint("RIGHT", leftPanel, "RIGHT", -10, 0)
reachEmpty:SetJustifyH("LEFT")
reachEmpty:SetText(L["STATS_REACH_NONE"])

-- ---------- Saeulen (Bankgold, Aktivitaet) ----------
local function MakeChart(panel, maxBars, color)
    local c = { bars = {} }
    c.title = Text(panel, "GameFontNormal", "text")
    c.frame = CreateFrame("Frame", nil, panel)
    c.frame:SetHeight(CHART_H)
    c.frame:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 10, 26)
    c.frame:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -10, 26)
    c.title:SetPoint("BOTTOMLEFT", c.frame, "TOPLEFT", 0, 6)
    local base = c.frame:CreateTexture(nil, "ARTWORK")
    base:SetHeight(1)
    base:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", 0, 16)
    base:SetPoint("BOTTOMRIGHT", c.frame, "BOTTOMRIGHT", 0, 16)
    Theme.Tint(base, "line")
    for i = 1, maxBars do
        local b = CreateFrame("Frame", nil, c.frame)
        b.fill = b:CreateTexture(nil, "ARTWORK")
        b.fill:SetColorTexture(unpack(color))
        b.value = Text(c.frame, "GameFontHighlightSmall")
        b.label = Text(c.frame, "GameFontDisableSmall", "textDim")
        Tooltip(b, function(self) return self.tip end)
        b:Hide()
        c.bars[i] = b
    end
    c.note = Text(panel, "GameFontDisableSmall", "textDim")
    c.note:SetPoint("BOTTOMLEFT", 10, 8)
    c.note:SetPoint("BOTTOMRIGHT", -10, 8)
    c.note:SetJustifyH("LEFT")
    c.note:SetWordWrap(false)
    c.color = color
    return c
end

-- list: { { v, value = Text, label = Text, tip = {...}, dim = bool, highlight = bool } }
local function FillChart(c, list)
    local W = tonumber(c.frame:GetWidth()) or 0
    if W <= 0 then return end
    local plotH = CHART_H - 16 - 14
    local mx = 0
    for _, e in ipairs(list) do if e.v > mx then mx = e.v end end
    local slot = W / math.max(1, #list)
    local bw = math.max(3, slot * 0.55)
    for i, b in ipairs(c.bars) do
        local e = list[i]
        if e then
            local cx = (i - 0.5) * slot
            local hgt = mx > 0 and (e.v / mx * plotH) or 0
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", cx - slot / 2, 0)
            b:SetSize(slot, CHART_H)
            b.fill:ClearAllPoints()
            b.fill:SetPoint("BOTTOM", c.frame, "BOTTOMLEFT", cx, 16)
            b.fill:SetSize(bw, math.max(1, hgt))
            b.fill:SetAlpha(e.dim and 0.45 or 1)
            b.value:ClearAllPoints()
            b.value:SetPoint("BOTTOM", c.frame, "BOTTOMLEFT", cx, 16 + hgt + 2)
            b.value:SetText(e.value or "")
            b.value:SetTextColor(unpack(e.v > 0 and c.color or Theme.Color("textDim")))
            b.value:SetShown(slot >= 26 or e.highlight)
            b.label:ClearAllPoints()
            b.label:SetPoint("BOTTOM", c.frame, "BOTTOMLEFT", cx, 0)
            b.label:SetText(e.label or "")
            b.label:SetTextColor(unpack(Theme.Color(e.highlight and "text" or "textDim")))
            b.label:Show()
            b.tip = e.tip
            b:Show()
        else
            b:Hide()
            b.value:Hide()
            b.label:Hide()
        end
    end
end

local goldChart = MakeChart(leftPanel, Stats.MAX_WEEKS, GOLDBAR)
goldChart.title:SetText(L["STATS_GOLD_CHART"])
local actChart = MakeChart(rightPanel, 7, BLUE)
actChart.title:SetText(L["STATS_ACT_CHART"])

-- ---------- Bestenliste ----------
local boardTitle = Text(rightPanel, "GameFontNormal", "text")
boardTitle:SetPoint("TOPLEFT", 10, -8)
boardTitle:SetText(L["STATS_BOARD"])

local boardSeg
boardSeg = H.MakeSegments(rightPanel, {
    { key = "gold", label = L["STATS_BOARD_GOLD"] },
    { key = "items", label = L["STATS_BOARD_ITEMS"] },
    { key = "net", label = L["STATS_BOARD_NET"] },
}, function(key)
    board = key
    DB.SetSetting("statsBoard", key)
    boardSeg:SetActive(key)
    Refresh()
end)
boardSeg:SetPoint("TOPRIGHT", rightPanel, "TOPRIGHT", -10, -6)

local COL_B2, COL_B1 = 70, 86
local boardHead = CreateFrame("Frame", nil, rightPanel)
boardHead:SetHeight(14)
boardHead:SetPoint("TOPLEFT", 10, -32)
boardHead:SetPoint("TOPRIGHT", -10, -32)
Head(boardHead, "STATS_COL_RANK")
Head(boardHead, "STATS_COL_PLAYER", nil, 24)
local headB2 = Head(boardHead, "STATS_COL_SHARE", 0)
local headB1 = Head(boardHead, "STATS_COL_GOLD", COL_B2)

local boardRows = {}
for i = 1, MAX_BOARD do
    local r = CreateFrame("Frame", nil, rightPanel)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", rightPanel, "TOPLEFT", 10, -48 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", rightPanel, "RIGHT", -10, 0)
    r.rank = Text(r, "GameFontHighlightSmall", "textDim")
    r.rank:SetPoint("LEFT", r, "LEFT", 0, 0)
    r.b2 = Text(r, "GameFontHighlightSmall", "text")
    r.b2:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.b1 = Text(r, "GameFontHighlightSmall")
    r.b1:SetPoint("RIGHT", r, "RIGHT", -COL_B2, 0)
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r, "LEFT", 24, 0)
    r.name:SetPoint("RIGHT", r.b1, "LEFT", -(COL_B1 - 20), 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    Line(r)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    boardRows[i] = r
end
local boardEmpty = Text(rightPanel, "GameFontHighlightSmall", "textDim")
boardEmpty:SetPoint("TOPLEFT", 10, -54)
boardEmpty:SetPoint("RIGHT", rightPanel, "RIGHT", -10, 0)
boardEmpty:SetJustifyH("LEFT")
boardEmpty:SetText(L["STATS_BOARD_NONE"])

local noGuild = Text(view, "GameFontHighlight", "textDim")
noGuild:SetPoint("CENTER")
noGuild:SetText(L["STATS_NO_GUILD"])
noGuild:Hide()

-- ============================================================
-- Fuellen
-- ============================================================
local function FillCards(s)
    local word = PeriodWord()
    local c1 = cards[1]
    c1.label:SetText(L["STATS_CARD_BANK"])
    c1.value:SetText(s.bankMoney and Gold(s.bankMoney) or "-")
    c1.value:SetTextColor(unpack(YELLOW))
    if s.weekChange then
        c1.sub:SetText(string.format(L["STATS_CARD_BANK_SUB"], SignedGold(s.weekChange)))
    else
        c1.sub:SetText("")
    end
    c1.tip = { L["STATS_CARD_BANK"] }
    if s.bankMoneyAt then c1.tip[#c1.tip + 1] = string.format(L["STATS_SEEN_AT"], date("%d.%m.%Y %H:%M", s.bankMoneyAt)) end
    if s.weekChange then c1.tip[#c1.tip + 1] = string.format(L["STATS_WEEK_CHANGE"], SignedGold(s.weekChange)) end
    if s.moneyAtStart then c1.tip[#c1.tip + 1] = string.format(L["STATS_AT_START"], Gold(s.moneyAtStart)) end

    local c2 = cards[2]
    c2.label:SetText(string.format(L["STATS_CARD_GOLD"], word))
    c2.value:SetText(SignedGold(s.goldIn))
    c2.value:SetTextColor(unpack(s.goldIn > 0 and GREEN or Theme.Color("text")))
    c2.sub:SetText(string.format(L["STATS_CARD_GOLD_SUB"], Gold(s.goldOut)))
    c2.tip = { c2.label:GetText(), string.format(L["STATS_GOLD_TIP"], Gold(s.goldIn), Gold(s.goldOut), SignedGold(s.goldIn - s.goldOut)) }

    local c3 = cards[3]
    c3.label:SetText(string.format(L["STATS_CARD_ITEMS"], word))
    c3.value:SetText(string.format(L["STATS_CARD_ITEMS_FMT"], Thousands(s.itemsIn), Thousands(s.itemsOut)))
    c3.value:SetTextColor(unpack(Theme.Color("text")))
    c3.sub:SetText("")
    c3.tip = { c3.label:GetText(), string.format(L["STATS_ITEMS_TIP"], Thousands(s.itemsIn), Thousands(s.itemsOut)) }
    if s.mostTaken then
        c3.tip[#c3.tip + 1] = string.format(L["STATS_MOST_TAKEN"], s.mostTaken.name or "?", Thousands(s.mostTaken.n))
    end

    local c4 = cards[4]
    c4.label:SetText(L["STATS_CARD_SHORT"])
    c4.value:SetText(Thousands(s.short))
    c4.value:SetTextColor(unpack(s.short > 0 and RED or GREEN))
    c4.sub:SetText(string.format(L["STATS_CARD_SHORT_SUB"], Stats.SHORT_DAYS))
    c4.tip = { L["STATS_CARD_SHORT"], string.format(L["STATS_SHORT_TIP"], Stats.SHORT_DAYS) }
end

local function FillReach(s)
    local h = tonumber(leftPanel:GetHeight()) or 0
    -- Platz unter der Liste: Diagramm (CHART_H + Abstand + Titel) und Hinweis
    local fits = math.max(1, math.min(MAX_REACH, math.floor((h - 44 - CHART_H - 26 - 26) / ROW_H)))
    for i, r in ipairs(reachRows) do
        local e = s.reach[i]
        if e and i <= fits then
            r.icon:SetTexture(ItemIcon(e.id))
            r.name:SetText(e.name or ("#" .. e.id))
            r.name:SetTextColor(unpack(QualityColor(e.q)))
            r.stock:SetText(Thousands(e.stock))
            r.use:SetText(OneDecimal(e.perWeek))
            r.left:SetText(ReachText(e))
            r.left:SetTextColor(unpack(ReachColor(e)))
            r.tip = { e.name or ("#" .. e.id),
                string.format(L["STATS_REACH_TIP_TAKEN"], Thousands(e.taken), Thousands(e.count), PeriodWord()),
                string.format(L["STATS_REACH_TIP_STOCK"], Thousands(e.bank), Thousands(e.storage)),
                string.format(L["STATS_REACH_TIP_LAST"], date("%d.%m.%Y", e.last)) }
            r:Show()
        else
            r:Hide()
        end
    end
    reachEmpty:SetShown(#s.reach == 0)
end

local function FillGold(s)
    local list, approx = {}, false
    local many = #s.weeks > 8
    for i, w in ipairs(s.weeks) do
        local m = w.money or 0
        if w.approx then approx = true end
        local label = (not many or i % 2 == #s.weeks % 2) and string.format(L["STATS_KW"], w.kw) or ""
        local tip = { string.format(L["STATS_KW_RANGE"], w.kw, date("%d.%m.", w.start), date("%d.%m.", math.min(w.stop, w.start + 6 * 86400))) }
        if w.money then
            tip[#tip + 1] = string.format(w.current and L["STATS_GOLD_NOW"] or L["STATS_GOLD_WEEK_END"], Gold(w.money))
            if w.approx then tip[#tip + 1] = L["STATS_GOLD_APPROX"] end
        else
            tip[#tip + 1] = L["STATS_GOLD_UNKNOWN"]
        end
        list[#list + 1] = { v = math.max(0, m), value = w.money and Gold(w.money) or "-", label = label, tip = tip,
            dim = w.approx, highlight = w.current }
    end
    FillChart(goldChart, list)
    goldChart.note:SetText(approx and L["STATS_GOLD_NOTE_APPROX"] or L["STATS_GOLD_NOTE"])
end

local function FillBoard(s)
    local list = s.board[board] or {}
    if board == "gold" then
        headB1:SetText(L["STATS_COL_GOLD"]) headB2:SetText(L["STATS_COL_SHARE"])
    elseif board == "items" then
        headB1:SetText(L["STATS_COL_ITEMS"]) headB2:SetText(L["STATS_COL_SHARE"])
    else
        headB1:SetText(L["STATS_COL_GOLD_NET"]) headB2:SetText(L["STATS_COL_ITEMS_NET"])
    end
    local h = tonumber(rightPanel:GetHeight()) or 0
    local fits = math.max(1, math.min(MAX_BOARD, math.floor((h - 48 - CHART_H - 26 - 26) / ROW_H)))
    for i, r in ipairs(boardRows) do
        local e = list[i]
        if e and i <= fits then
            r.rank:SetText(tostring(i))
            r.name:SetText(e.name)
            if board == "gold" then
                r.b1:SetText(Gold(e.goldIn))
                r.b1:SetTextColor(unpack(YELLOW))
                r.b2:SetText(s.board.totalGold > 0 and (math.floor(e.goldIn / s.board.totalGold * 100 + 0.5) .. " %") or "-")
            elseif board == "items" then
                r.b1:SetText(Thousands(e.itemsIn))
                r.b1:SetTextColor(unpack(Theme.Color("text")))
                r.b2:SetText(s.board.totalItems > 0 and (math.floor(e.itemsIn / s.board.totalItems * 100 + 0.5) .. " %") or "-")
            else
                r.b1:SetText(SignedGold(e.goldNet))
                r.b1:SetTextColor(unpack(H.NetColor(e.goldNet)))
                r.b2:SetText((e.itemsNet > 0 and "+" or "") .. Thousands(e.itemsNet))
            end
            r.tip = { e.name,
                string.format(L["STATS_BOARD_TIP_GOLD"], Gold(e.goldIn), Gold(e.goldOut)),
                string.format(L["STATS_BOARD_TIP_ITEMS"], Thousands(e.itemsIn), Thousands(e.itemsOut)) }
            r:Show()
        else
            r:Hide()
        end
    end
    boardEmpty:SetShown(#list == 0)
end

local function FillActivity(s)
    local a = s.activity
    local list = {}
    for i = 1, 7 do
        local tip = { L["STATS_DAY_" .. i], string.format(L["STATS_ACT_TIP"], Thousands(a.days[i])) }
        for _, t in ipairs(a.top[i]) do
            tip[#tip + 1] = string.format(L["STATS_ACT_HOUR"], t.h, (t.h + 1) % 24, Thousands(t.n))
        end
        list[i] = { v = a.days[i], value = Thousands(a.days[i]), label = L["STATS_DAYS_SHORT_" .. i], tip = tip,
            highlight = a.peakDay == i }
    end
    FillChart(actChart, list)
    if a.peakDay and a.peakHour then
        actChart.note:SetText(string.format(L["STATS_ACT_NOTE"], L["STATS_DAY_" .. a.peakDay], a.peakHour))
    else
        actChart.note:SetText(L["STATS_ACT_NONE"])
    end
end

function Refresh()
    if not StatsFrame:IsShown() then return end
    LayoutCards()
    LayoutPanels()
    periodSeg:SetActive(period)
    boardSeg:SetActive(board)
    local ok, s = pcall(Stats.Summary, period)
    if not ok or type(s) ~= "table" then
        noGuild:Show()
        cardRow:Hide() leftPanel:Hide() rightPanel:Hide()
        sinceText:SetText("")
        return
    end
    noGuild:Hide()
    cardRow:Show() leftPanel:Show() rightPanel:Show()
    if s.firstData then
        sinceText:SetText(string.format(L["STATS_SINCE"], date("%d.%m.%Y", s.firstData)))
    else
        sinceText:SetText("")
    end
    FillCards(s)
    FillReach(s)
    FillGold(s)
    FillBoard(s)
    FillActivity(s)
end

StatsFrame:SetScript("OnShow", function() Refresh() end)
StatsFrame:SetScript("OnSizeChanged", function() if StatsFrame:IsShown() then Refresh() end end)
Theme.OnChange(function() if StatsFrame:IsShown() then Refresh() end end)

-- ============================================================
-- Einbetten ins Hauptfenster (Leiste wandert in die Zeitraum-Leiste)
-- ============================================================
local embedded = false
local function Embed(parent, barParent)
    if embedded then return StatsFrame end
    embedded = true
    _G.GrindkeepStyle.EmbedFrame(StatsFrame, parent)
    if barParent then
        bar:SetParent(barParent)
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", barParent, "TOPLEFT", 0, 0)
        bar:SetPoint("BOTTOMLEFT", barParent, "BOTTOMLEFT", 0, 0)
        bar:SetWidth(420)
        if _G.GrindkeepStyle.ApplyToFrame then pcall(_G.GrindkeepStyle.ApplyToFrame, bar) end
    end
    return StatsFrame
end

_G.GrindkeepStatsUI = {
    LoadView = LoadView,
    Frame = StatsFrame,
    Embed = Embed,
    Refresh = function() if StatsFrame:IsShown() then Refresh() end end,
    SetBarShown = function(shown) bar:SetShown(shown and true or false) end,
    -- Nur fuer Tests
    _Cards = cards, _ReachRows = reachRows, _BoardRows = boardRows,
    _GoldBars = goldChart.bars, _ActBars = actChart.bars,
    _SetPeriod = function(k) period = k end, _SetBoard = function(k) board = k end,
    _ActNote = actChart.note, _GoldNote = goldChart.note, _ReachText = ReachText,
}
