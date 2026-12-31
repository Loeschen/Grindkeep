--[[
    Grindkeep - KasseUI.lua (seit 1.6.0)

    Reiter "Meine Kasse" im Hauptfenster (Daten: Kasse.lua):
    - oben in der Leiste: Zeitraum (Heute, Gestern, 7 Tage, 30 Tage) und
      fuer wen (dieser Charakter oder alle Charaktere),
    - vier Kacheln: eingenommen, ausgegeben, Gewinn, Kontostand,
    - links Gold nach Herkunft (Einnahmen, Ausgaben), rechts Waehrungen,
    - unten Gewinn pro Tag als Saeulen (7 oder 30 Tage).
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local Kasse = _G.GrindkeepKasse

local GAP = 8
local CARD_HEIGHT = 58
local HIST_HEIGHT = 118
local ROW_H = 24
local CUR_ROW_H = 24
local MAX_ROWS = 9
local MAX_CUR_ROWS = 12
local MAX_BARS = 30

local GREEN = { 0x2e / 255, 0xcc / 255, 0x71 / 255, 1 }
local RED = { 0xe7 / 255, 0x4c / 255, 0x3c / 255, 1 }

local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

local IN_LABEL = {
    auction = L["KASSE_IN_AUCTION"], loot = L["KASSE_IN_LOOT"], merchant = L["KASSE_IN_MERCHANT"],
    quest = L["KASSE_IN_QUEST"], mail = L["KASSE_IN_MAIL"], trade = L["KASSE_IN_TRADE"],
    guildbank = L["KASSE_IN_GUILDBANK"], other = L["KASSE_IN_OTHER"],
}
local OUT_LABEL = {
    repair = L["KASSE_OUT_REPAIR"], auction = L["KASSE_OUT_AUCTION"], merchant = L["KASSE_OUT_MERCHANT"],
    taxi = L["KASSE_OUT_TAXI"], trainer = L["KASSE_OUT_TRAINER"], mail = L["KASSE_OUT_MAIL"],
    trade = L["KASSE_OUT_TRADE"], guildbank = L["KASSE_OUT_GUILDBANK"], other = L["KASSE_OUT_OTHER"],
}

-- ============================================================
-- Zahlen
-- ============================================================
local function Thousands(n)
    if BreakUpLargeNumbers then
        local ok, s = pcall(BreakUpLargeNumbers, n)
        if ok and type(s) == "string" then return s end
    end
    local s = tostring(n)
    local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
    return (out:gsub("^%.", ""))
end

-- full = mit Kupfer (Kacheln); sonst ab 1 Gold nur Gold und Silber
local function Coins(copper, full)
    copper = math.floor(math.abs(copper or 0))
    local g = math.floor(copper / 10000)
    local s = math.floor(copper / 100) % 100
    local c = copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = Thousands(g) .. GOLD end
    if s > 0 or (g > 0 and (full or c > 0)) then parts[#parts + 1] = string.format(g > 0 and "%02d" or "%d", s) .. SILVER end
    if full or g == 0 then
        -- voll: immer bis zum Kupfer, damit die Kacheln gleich aufgebaut sind
        if c > 0 or #parts == 0 or full then parts[#parts + 1] = string.format((g > 0 or s > 0) and "%02d" or "%d", c) .. COPPER end
    end
    return table.concat(parts, " ")
end

local function Signed(copper, full)
    if (copper or 0) > 0 then return "+" .. Coins(copper, full) end
    if (copper or 0) < 0 then return "-" .. Coins(copper, full) end
    return Coins(0, full)
end

-- Kurzform fuer die Saeulen: "+34g", unter 1 Gold "+50s"
local function ShortCoins(copper)
    local a = math.abs(copper or 0)
    local sign = (copper or 0) > 0 and "+" or ((copper or 0) < 0 and "-" or "")
    if a >= 10000 then return sign .. Thousands(math.floor(a / 10000 + 0.5)) .. "g" end
    if a >= 100 then return sign .. math.floor(a / 100 + 0.5) .. "s" end
    if a == 0 then return "0" end
    return sign .. a .. "c"
end

local function NetColor(v)
    if (v or 0) > 0 then return GREEN end
    if (v or 0) < 0 then return RED end
    return Theme.Color("textDim")
end

-- ============================================================
-- Bausteine
-- ============================================================
local function Text(parent, template, colorName)
    local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    if colorName then Theme.TextColor(fs, colorName) end
    return fs
end

local function Tooltip(frame, fn)
    frame:EnableMouse(true)
    frame:SetScript("OnEnter", function(self)
        local lines = fn(self)
        if not lines or #lines == 0 then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        for i, line in ipairs(lines) do
            if i == 1 then GameTooltip:SetText(line) else GameTooltip:AddLine(line, 1, 1, 1, true) end
        end
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function MakeSegments(parent, entries, onSelect)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetHeight(20)
    holder.buttons = {}
    local prev, total = nil, 0
    for _, e in ipairs(entries) do
        local b = CreateFrame("Button", nil, holder, "BackdropTemplate")
        b:SetHeight(20)
        b.label = Text(b, "GameFontHighlightSmall")
        b.label:SetPoint("CENTER")
        b.label:SetText(e.label)
        b.key = e.key
        local w = math.max(38, (tonumber(b.label:GetStringWidth()) or 30) + 18)
        b:SetWidth(w)
        total = total + w - (prev and 1 or 0)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", -1, 0) else b:SetPoint("LEFT", holder, "LEFT", 0, 0) end
        b:SetScript("OnClick", function() onSelect(e.key) end)
        holder.buttons[#holder.buttons + 1] = b
        prev = b
    end
    holder:SetWidth(total)
    function holder:SetLabel(key, text)
        local w, sum = 0, 0
        for i, b in ipairs(self.buttons) do
            if b.key == key then
                b.label:SetText(text)
                b:SetWidth(math.max(38, (tonumber(b.label:GetStringWidth()) or 30) + 18))
            end
            w = tonumber(b:GetWidth()) or 0
            sum = sum + w - (i > 1 and 1 or 0)
        end
        self:SetWidth(sum)
    end
    function holder:SetActive(key)
        for _, b in ipairs(self.buttons) do Theme.StyleSegment(b, b.label, b.key == key) end
        self.active = key
    end
    Theme.OnChange(function() if holder.active then holder:SetActive(holder.active) end end)
    return holder
end

-- ---------- Zeilen mit Gegenstaenden (seit 1.12.0) ----------
-- Rahmen in der Farbe der Seltenheit um das Symbol und ein Balken hinter
-- der Zeile, der den Anteil am wertvollsten Eintrag zeigt.
local function Decorate(r, icon)
    r.share = r:CreateTexture(nil, "BACKGROUND")
    r.share:SetPoint("TOPLEFT", r, "TOPLEFT", 0, -1)
    r.share:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 0, 1)
    r.share:Hide()
    if icon then
        r.rim = CreateFrame("Frame", nil, r, "BackdropTemplate")
        r.rim:SetPoint("TOPLEFT", icon, "TOPLEFT", -1, 1)
        r.rim:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, -1)
        if r.rim.SetBackdrop then r.rim:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 }) end
    end
end

-- share: 0 bis 1, width: Breite der Zeile, q: Seltenheit (nil = grau)
local function SetDecor(r, share, width, q)
    local w = (tonumber(width) or 0) * math.max(0, math.min(1, share or 0))
    r.share:SetShown(w >= 2)
    if w >= 2 then
        r.share:SetWidth(w)
        local m = Theme.Color("money")
        Theme.Gradient(r.share, "HORIZONTAL", { m[1], m[2], m[3], 0.02 }, { m[1], m[2], m[3], 0.15 })
    end
    if r.rim and r.rim.SetBackdropBorderColor then
        local c = q and q ~= 1 and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
        if c and c.r then r.rim:SetBackdropBorderColor(c.r, c.g, c.b, 1) else r.rim:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9) end
    end
end

-- ---------- Grosse Kacheln (seit 1.12.0) ----------
-- Mit Unterzeile und kleiner Verlaufslinie; nur wenn die Seite hoch genug ist.
local HERO_HEIGHT = 82
local SPARK_W, SPARK_H, SPARK_MAX = 72, 30, 28
local function HeroCard(card, valueY)
    card.sub = Text(card, "GameFontDisableSmall", "textDim")
    card.sub:SetPoint("BOTTOMLEFT", 10, 9)
    card.sub:SetJustifyH("LEFT")
    card.sub:SetWordWrap(false)
    card.spark = CreateFrame("Frame", nil, card)
    card.spark:SetSize(SPARK_W, SPARK_H)
    card.spark:SetPoint("BOTTOMRIGHT", -10, 27)
    card.lines = {}
    function card:SetHero(on, x)
        x = x or 10
        self.label:ClearAllPoints()
        self.label:SetPoint("TOPLEFT", x, on and -10 or -8)
        self.label:SetPoint("RIGHT", self, "RIGHT", -8, 0)
        self.value:ClearAllPoints()
        self.value:SetPoint("BOTTOMLEFT", x, on and 28 or valueY)
        self.value:SetPoint("RIGHT", self, "RIGHT", -8, 0)
        self.sub:ClearAllPoints()
        self.sub:SetPoint("BOTTOMLEFT", x, 10)
        self.sub:SetPoint("RIGHT", self, "RIGHT", -8, 0)
        self.sub:SetShown(on)
        self.spark:SetShown(on)
        self:SetHeight(on and HERO_HEIGHT or CARD_HEIGHT)
    end
    -- values: Zahlen von links nach rechts
    function card:SetSpark(values, color)
        local n = math.min(SPARK_MAX, values and #values or 0)
        local mx, mn = nil, nil
        for i = 1, n do
            local v = values[i]
            if not mx or v > mx then mx = v end
            if not mn or v < mn then mn = v end
        end
        local span = (mx or 0) - (mn or 0)
        local use = n >= 2 and span > 0 and self.spark.CreateLine ~= nil
        for i = 1, SPARK_MAX - 1 do
            local ln = self.lines[i]
            if use and i < n then
                if not ln then
                    ln = self.spark:CreateLine(nil, "ARTWORK")
                    ln:SetThickness(1.5)
                    self.lines[i] = ln
                end
                local function at(k) return (k - 1) * SPARK_W / (n - 1), 2 + (values[k] - mn) / span * (SPARK_H - 4) end
                local x1, y1 = at(i)
                local x2, y2 = at(i + 1)
                ln:SetStartPoint("BOTTOMLEFT", self.spark, x1, y1)
                ln:SetEndPoint("BOTTOMLEFT", self.spark, x2, y2)
                ln:SetColorTexture(color[1], color[2], color[3], 0.9)
                ln:Show()
            elseif ln then
                ln:Hide()
            end
        end
    end
end

-- Vier Kacheln verteilen; first = Breite der ersten im Verhaeltnis zu den anderen
local function SpreadCards(row, cards, first)
    local w = tonumber(row:GetWidth()) or 0
    if w <= 0 then return end
    first = first or 1
    local cw = (w - GAP * (#cards - 1)) / (#cards - 1 + first)
    local x = 0
    for i, card in ipairs(cards) do
        local this = i == 1 and cw * first or cw
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", row, "TOPLEFT", x, 0)
        card:SetWidth(this)
        x = x + this + GAP
    end
end

-- ============================================================
-- Rahmen
-- ============================================================
local KasseFrame = CreateFrame("Frame", "GrindkeepKasseFrame", UIParent, "BackdropTemplate")
KasseFrame:SetSize(794, 400)
KasseFrame:SetPoint("CENTER")
KasseFrame:Hide()

local Refresh -- Vorwaertsdeklaration
local range, scope, mode

-- ---------- Leiste (liegt in der Zeitraum-Leiste des Hauptfensters) ----------
local bar = CreateFrame("Frame", nil, KasseFrame)
bar:SetHeight(28)
bar:Hide()

-- Ansichten; umgeschaltet wird in der Seitenleiste des Hauptfensters
-- Beim Laden dieser Datei gibt es die gespeicherten Daten noch nicht, deshalb
-- liest UI.ApplySavedSettings die Auswahl bei ADDON_LOADED noch einmal
local function LoadView()
    range = DB.GetSetting("kasseRange") or "today"
    scope = DB.GetSetting("kasseScope") or "me"
    mode = DB.GetSetting("kasseMode")
    if mode ~= "farm" and mode ~= "week" and mode ~= "crates" and not (mode == "market" and _G.GrindkeepAuktion.Drafts()) then mode = "gold" end
end
LoadView()
local farm -- { view, barParts, refresh } aus FarmUI.lua
local week -- { view, barParts, refresh } aus WeekUI.lua (seit 1.9.0)
local crates -- { view, barParts, refresh } aus CratesUI.lua (seit 1.11.0)
local market -- { view, barParts, refresh } aus MarktUI.lua (Entwurf, seit 1.15.0)
local MODES = {
    { key = "gold", label = L["KASSE_MODE_GOLD"] },
    { key = "farm", label = L["KASSE_MODE_FARM"] },
    { key = "week", label = L["KASSE_MODE_WEEK"] },
    { key = "crates", label = L["KASSE_MODE_CRATES"] },
    { key = "market", label = L["KASSE_MODE_MARKET"], draft = true }, -- nur mit Schalter in den Optionen
}
local function VisibleModes()
    local list = {}
    for _, m in ipairs(MODES) do
        if not m.draft or (market and _G.GrindkeepAuktion.Drafts()) then list[#list + 1] = m end
    end
    return list
end
local function SetMode(key)
    mode = key
    DB.SetSetting("kasseMode", key)
    Refresh()
    if _G.GrindkeepUI and _G.GrindkeepUI.RefreshRail then _G.GrindkeepUI.RefreshRail() end
end
-- Bis 1.6.0 stand hier "Zeitraum:"; neben dem Umschalter fehlt der Platz
local rangeLabel = Text(bar, "GameFontHighlightSmall", "textDim")
rangeLabel:SetText(L["UI_PERIOD_LABEL"])
rangeLabel:Hide()

local rangeSeg
rangeSeg = MakeSegments(bar, {
    { key = "today", label = L["KASSE_TODAY"] },
    { key = "yesterday", label = L["KASSE_YESTERDAY"] },
    { key = "7", label = L["UI_PERIOD_7"] },
    { key = "30", label = L["UI_PERIOD_30"] },
}, function(key)
    range = key
    DB.SetSetting("kasseRange", key)
    rangeSeg:SetActive(key)
    Refresh()
end)
rangeSeg:SetPoint("LEFT", bar, "LEFT", 0, 0)

local scopeSeg
scopeSeg = MakeSegments(bar, {
    { key = "me", label = L["KASSE_ME"] },
    { key = "all", label = L["KASSE_ALL_CHARS"] },
}, function(key)
    scope = key
    DB.SetSetting("kasseScope", key)
    scopeSeg:SetActive(key)
    Refresh()
end)
scopeSeg:SetPoint("RIGHT", bar, "RIGHT", -2, 0)

local scopeLabel = Text(bar, "GameFontHighlightSmall", "textDim")
scopeLabel:SetPoint("RIGHT", scopeSeg, "LEFT", -8, 0)
scopeLabel:SetText(L["KASSE_FOR"])

-- Passt die Leiste nicht in die Breite (schmales Fenster), weichen erst die
-- Beschriftungen, dann werden die Knoepfe fuer die Charaktere kuerzer
-- (seit 1.11.0, durch die vierte Ansicht ist es enger geworden)
local function FitBar(left, right, label, extra)
    local name = Kasse.PlayerName() or L["KASSE_ME"]
    right:SetLabel("me", name)
    right:SetLabel("all", L["KASSE_ALL_CHARS"])
    local avail = tonumber(bar:GetWidth()) or 0
    local function width(part) return part and (tonumber(part:GetWidth()) or 0) or 0 end
    local base = width(left) + 10 + 2
    local labelW = label and (tonumber(label:GetStringWidth()) or 0) + 8 or 0
    local extraW = extra and (tonumber(extra:GetStringWidth()) or 0) + 12 or 0
    local known = avail > 1
    if extra then extra:SetShown(not known or base + width(right) + labelW + extraW <= avail) end
    if label then label:SetShown(not known or base + width(right) + labelW <= avail) end
    if known and base + width(right) > avail then right:SetLabel("all", L["KASSE_ALL_SHORT"]) end
    if known and base + width(right) > avail then right:SetLabel("me", name:match("^%S+") or name) end
end

-- ---------- Kacheln ----------
local cardRow = CreateFrame("Frame", nil, KasseFrame)
cardRow:SetPoint("TOPLEFT", 0, 0)
cardRow:SetPoint("TOPRIGHT", 0, 0)
cardRow:SetHeight(CARD_HEIGHT)

local cards = {}
for i, key in ipairs({ "KASSE_CARD_IN", "KASSE_CARD_OUT", "KASSE_CARD_NET", "KASSE_CARD_MONEY" }) do
    local card = CreateFrame("Frame", nil, cardRow, "BackdropTemplate")
    Theme.Skin(card, "card")
    card:SetHeight(CARD_HEIGHT)
    card.label = Text(card, "GameFontDisableSmall", "textDim")
    card.label:SetPoint("TOPLEFT", 10, -8)
    card.label:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.label:SetJustifyH("LEFT")
    card.label:SetText(L[key])
    card.value = Text(card, "GameFontHighlightLarge")
    card.value:SetPoint("BOTTOMLEFT", 10, 9)
    card.value:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.value:SetJustifyH("LEFT")
    card.value:SetWordWrap(false)
    Tooltip(card, function(self) return self.tip end)
    cards[i] = card
end
cards[4].label:SetText(L["KASSE_CARD_MONEY"])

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
cardRow:SetScript("OnSizeChanged", LayoutCards)

-- ---------- Verlauf (unten) ----------
local hist = CreateFrame("Frame", nil, KasseFrame, "BackdropTemplate")
Theme.Skin(hist, "panel")
hist:SetPoint("BOTTOMLEFT", 0, 0)
hist:SetPoint("BOTTOMRIGHT", 0, 0)
hist:SetHeight(HIST_HEIGHT)

local histTitle = Text(hist, "GameFontNormal", "text")
histTitle:SetPoint("TOPLEFT", 10, -8)
local histLegend = Text(hist, "GameFontDisableSmall", "textDim")
histLegend:SetPoint("TOPRIGHT", -10, -9)
histLegend:SetText(L["KASSE_HIST_LEGEND"])

local chart = CreateFrame("Frame", nil, hist)
chart:SetPoint("TOPLEFT", 10, -26)
chart:SetPoint("BOTTOMRIGHT", -10, 4)

local zeroLine = chart:CreateTexture(nil, "ARTWORK")
zeroLine:SetHeight(1)
Theme.Tint(zeroLine, "line")

local bars = {}
for i = 1, MAX_BARS do
    local b = CreateFrame("Button", nil, chart)
    b.fill = b:CreateTexture(nil, "ARTWORK")
    b.fill:SetColorTexture(1, 1, 1, 1)
    b.value = Text(chart, "GameFontHighlightSmall")
    b.day = Text(chart, "GameFontDisableSmall", "textDim")
    Tooltip(b, function(self) return self.tip end)
    b:Hide()
    bars[i] = b
end

-- ---------- Mitte: Herkunft links, Waehrungen rechts ----------
local mid = CreateFrame("Frame", nil, KasseFrame)
mid:SetPoint("TOPLEFT", cardRow, "BOTTOMLEFT", 0, -GAP)
mid:SetPoint("BOTTOMRIGHT", hist, "TOPRIGHT", 0, GAP)

local srcPanel = CreateFrame("Frame", nil, mid, "BackdropTemplate")
Theme.Skin(srcPanel, "panel")
local curPanel = CreateFrame("Frame", nil, mid, "BackdropTemplate")
Theme.Skin(curPanel, "panel")

local function LayoutMid()
    local w = tonumber(mid:GetWidth()) or 0
    if w <= 0 then return end
    local lw = math.floor((w - GAP) * 0.56)
    srcPanel:ClearAllPoints()
    srcPanel:SetPoint("TOPLEFT", mid, "TOPLEFT", 0, 0)
    srcPanel:SetPoint("BOTTOMLEFT", mid, "BOTTOMLEFT", 0, 0)
    srcPanel:SetWidth(lw)
    curPanel:ClearAllPoints()
    curPanel:SetPoint("TOPLEFT", srcPanel, "TOPRIGHT", GAP, 0)
    curPanel:SetPoint("BOTTOMRIGHT", mid, "BOTTOMRIGHT", 0, 0)
end
mid:SetScript("OnSizeChanged", function() LayoutMid() if Refresh then Refresh() end end)

local srcTitle = Text(srcPanel, "GameFontNormal", "text")
srcTitle:SetPoint("TOPLEFT", 10, -8)
srcTitle:SetText(L["KASSE_SOURCES"])

local function MakeColumn(headerKey)
    local col = CreateFrame("Frame", nil, srcPanel)
    col.head = Text(col, "GameFontDisableSmall", "textDim")
    col.head:SetPoint("TOPLEFT", 0, 0)
    col.head:SetText(L[headerKey])
    col.empty = Text(col, "GameFontDisableSmall", "textDim")
    col.empty:SetPoint("TOPLEFT", 0, -18)
    col.empty:SetText(L["KASSE_NOTHING"])
    col.rows = {}
    for i = 1, MAX_ROWS do
        local r = CreateFrame("Frame", nil, col)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", col, "TOPLEFT", 0, -16 - (i - 1) * ROW_H)
        r:SetPoint("RIGHT", col, "RIGHT", 0, 0)
        r.name = Text(r, "GameFontHighlightSmall", "text")
        r.name:SetPoint("TOPLEFT", 0, -3)
        r.name:SetJustifyH("LEFT")
        r.amount = Text(r, "GameFontHighlightSmall")
        r.amount:SetPoint("TOPRIGHT", 0, -3)
        r.amount:SetJustifyH("RIGHT")
        r.name:SetPoint("RIGHT", r.amount, "LEFT", -6, 0)
        r.name:SetWordWrap(false)
        r.track = r:CreateTexture(nil, "BACKGROUND")
        r.track:SetHeight(3)
        r.track:SetPoint("BOTTOMLEFT", 0, 3)
        r.track:SetPoint("BOTTOMRIGHT", 0, 3)
        r.track:SetColorTexture(1, 1, 1, 0.08)
        r.fill = r:CreateTexture(nil, "ARTWORK")
        r.fill:SetHeight(3)
        r.fill:SetPoint("BOTTOMLEFT", 0, 3)
        r.fill:SetColorTexture(1, 1, 1, 1)
        Tooltip(r, function(self) return self.tip end)
        r:Hide()
        col.rows[i] = r
    end
    return col
end

local inCol = MakeColumn("KASSE_INCOME")
local outCol = MakeColumn("KASSE_EXPENSES")

local function LayoutColumns()
    local w = tonumber(srcPanel:GetWidth()) or 0
    local cw = math.max(60, (w - 20 - 14) / 2)
    inCol:ClearAllPoints()
    inCol:SetPoint("TOPLEFT", srcPanel, "TOPLEFT", 10, -28)
    inCol:SetPoint("BOTTOM", srcPanel, "BOTTOM", 0, 6)
    inCol:SetWidth(cw)
    outCol:ClearAllPoints()
    outCol:SetPoint("TOPLEFT", inCol, "TOPRIGHT", 14, 0)
    outCol:SetPoint("BOTTOM", srcPanel, "BOTTOM", 0, 6)
    outCol:SetWidth(cw)
    return cw
end

local curTitle = Text(curPanel, "GameFontNormal", "text")
curTitle:SetPoint("TOPLEFT", 10, -8)
curTitle:SetText(L["KASSE_CURRENCIES"])

local COL_HAVE, COL_LOSS, COL_GAIN = 58, 50, 58
local curHead = CreateFrame("Frame", nil, curPanel)
curHead:SetHeight(14)
curHead:SetPoint("TOPLEFT", 10, -28)
curHead:SetPoint("TOPRIGHT", -10, -28)
local function HeadText(key, right)
    local fs = Text(curHead, "GameFontDisableSmall", "textDim")
    fs:SetText(L[key])
    fs:SetJustifyH("RIGHT")
    fs:SetPoint("RIGHT", curHead, "RIGHT", -right, 0)
    return fs
end
local hName = Text(curHead, "GameFontDisableSmall", "textDim")
hName:SetPoint("LEFT", 24, 0)
hName:SetText(L["KASSE_COL_NAME"])
HeadText("KASSE_COL_HAVE", 0)
HeadText("KASSE_COL_LOSS", COL_HAVE)
HeadText("KASSE_COL_GAIN", COL_HAVE + COL_LOSS)

local curRows = {}
for i = 1, MAX_CUR_ROWS do
    local r = CreateFrame("Frame", nil, curPanel)
    r:SetHeight(CUR_ROW_H)
    r:SetPoint("TOPLEFT", curPanel, "TOPLEFT", 10, -44 - (i - 1) * CUR_ROW_H)
    r:SetPoint("RIGHT", curPanel, "RIGHT", -10, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT", 0, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.have = Text(r, "GameFontHighlightSmall", "text")
    r.have:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.loss = Text(r, "GameFontHighlightSmall")
    r.loss:SetPoint("RIGHT", r, "RIGHT", -COL_HAVE, 0)
    r.gain = Text(r, "GameFontHighlightSmall")
    r.gain:SetPoint("RIGHT", r, "RIGHT", -(COL_HAVE + COL_LOSS), 0)
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.name:SetPoint("RIGHT", r.gain, "LEFT", -(COL_GAIN - 12), 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.line = r:CreateTexture(nil, "BACKGROUND")
    r.line:SetHeight(1)
    r.line:SetPoint("BOTTOMLEFT")
    r.line:SetPoint("BOTTOMRIGHT")
    r.line:SetColorTexture(1, 1, 1, 0.05)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    curRows[i] = r
end

local curEmpty = Text(curPanel, "GameFontDisableSmall", "textDim")
curEmpty:SetPoint("TOPLEFT", 10, -48)
curEmpty:SetText(L["KASSE_NO_CURRENCY"])

local curHint = Text(curPanel, "GameFontDisableSmall", "textDim")
curHint:SetPoint("BOTTOMLEFT", 10, 8)
curHint:SetPoint("BOTTOMRIGHT", -10, 8)
curHint:SetJustifyH("LEFT")
curHint:SetText(L["KASSE_CURRENCY_HINT"])

local offText = Text(KasseFrame, "GameFontHighlight", "textDim")
offText:SetPoint("CENTER")
offText:SetText(L["KASSE_DISABLED"])
offText:Hide()

-- ============================================================
-- Fuellen
-- ============================================================
local function FillColumn(col, values, order, labels, color, width)
    local list = {}
    local maxV = 0
    for idx, cat in ipairs(order) do
        local v = values[cat] or 0
        if v > 0 then
            list[#list + 1] = { cat = cat, v = v, idx = idx }
            if v > maxV then maxV = v end
        end
    end
    table.sort(list, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.idx < b.idx end)
    local h = tonumber(col:GetHeight()) or 0
    local fits = math.max(1, math.min(MAX_ROWS, math.floor((h - 16) / ROW_H)))
    -- Passt nicht alles hin: der Rest landet zusammengefasst in der letzten Zeile
    if #list > fits then
        local rest = 0
        for i = fits, #list do rest = rest + list[i].v end
        for i = #list, fits, -1 do list[i] = nil end
        list[fits] = { cat = "other", v = rest, merged = true }
    end
    for i, r in ipairs(col.rows) do
        local e = list[i]
        if e then
            r.name:SetText(labels[e.cat] or e.cat)
            r.amount:SetText((color == GREEN and "+" or "-") .. Coins(e.v))
            r.amount:SetTextColor(unpack(color))
            r.fill:SetColorTexture(unpack(color))
            r.fill:SetWidth(math.max(1, (width or 100) * (maxV > 0 and e.v / maxV or 0)))
            r.tip = { labels[e.cat] or e.cat, Coins(e.v, true) }
            r:Show()
        else
            r:Hide()
        end
    end
    col.empty:SetShown(#list == 0)
end

local function FillCurrencies(cur)
    local list = {}
    for id, e in pairs(cur) do
        local meta = Kasse.CurrencyMeta(id)
        if meta and meta.name then
            list[#list + 1] = { id = id, name = meta.name, icon = meta.icon, max = meta.max,
                g = e.g or 0, l = e.l or 0, have = e.have or 0 }
        end
    end
    table.sort(list, function(a, b)
        local aa, ba = a.g + a.l, b.g + b.l
        if (aa > 0) ~= (ba > 0) then return aa > 0 end
        if a.g ~= b.g then return a.g > b.g end
        return a.name < b.name
    end)
    local h = tonumber(curPanel:GetHeight()) or 0
    local fits = math.max(1, math.min(MAX_CUR_ROWS, math.floor((h - 44 - 24) / CUR_ROW_H)))
    for i, r in ipairs(curRows) do
        local e = list[i]
        if e and i <= fits then
            r.icon:SetTexture(e.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            r.name:SetText(e.name)
            r.gain:SetText(e.g > 0 and ("+" .. Thousands(e.g)) or "-")
            r.gain:SetTextColor(unpack(e.g > 0 and GREEN or Theme.Color("textDim")))
            r.loss:SetText(e.l > 0 and ("-" .. Thousands(e.l)) or "-")
            r.loss:SetTextColor(unpack(e.l > 0 and RED or Theme.Color("textDim")))
            r.have:SetText(Thousands(e.have))
            local tip = { e.name, string.format(L["KASSE_CUR_TIP"], Thousands(e.g), Thousands(e.l), Thousands(e.have)) }
            if e.max then tip[#tip + 1] = string.format(L["KASSE_CUR_MAX"], Thousands(e.max)) end
            r.tip = tip
            r:Show()
        else
            r:Hide()
        end
    end
    curEmpty:SetShown(#list == 0)
end

local function WeekdayShort(t)
    local names = {}
    for n in (L["KASSE_WEEKDAYS"] .. ","):gmatch("([^,]*),") do names[#names + 1] = n end
    local d = date("*t", t)
    return names[d.wday] or ""
end

local function FillHistory()
    local days = (range == "30") and 30 or 7
    histTitle:SetText(string.format(L["KASSE_HIST_TITLE"], days))
    local list = Kasse.Daily(days, scope)
    local W = tonumber(chart:GetWidth()) or 0
    local H = tonumber(chart:GetHeight()) or 0
    if W <= 0 or H <= 0 then return end
    local top, bottom = 14, 16
    local plotH = math.max(10, H - top - bottom)
    local mx, mn = 0, 0
    for _, e in ipairs(list) do
        if e.net > mx then mx = e.net end
        if e.net < mn then mn = e.net end
    end
    local span = mx - mn
    if span <= 0 then span = 1 end
    local zeroY = top + plotH * (mx / span)
    if mx == 0 and mn == 0 then zeroY = top + plotH end
    zeroLine:ClearAllPoints()
    zeroLine:SetPoint("TOPLEFT", chart, "TOPLEFT", 0, -zeroY)
    zeroLine:SetPoint("TOPRIGHT", chart, "TOPRIGHT", 0, -zeroY)
    local slot = W / days
    local bw = math.max(3, slot * (days > 7 and 0.6 or 0.45))
    for i, b in ipairs(bars) do
        local e = list[i]
        if e then
            local cx = (i - 0.5) * slot
            local hgt = math.abs(e.net) / span * plotH
            local y = e.net >= 0 and (zeroY - hgt) or zeroY
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", chart, "TOPLEFT", cx - slot / 2, 0)
            b:SetSize(slot, H)
            b.fill:ClearAllPoints()
            b.fill:SetPoint("TOPLEFT", chart, "TOPLEFT", cx - bw / 2, -y)
            b.fill:SetSize(bw, math.max(1, hgt))
            local col = NetColor(e.net)
            b.fill:SetColorTexture(col[1], col[2], col[3], e.net == 0 and 0.5 or 1)
            b.value:ClearAllPoints()
            if days <= 7 or e.today then
                b.value:SetText(ShortCoins(e.net))
                b.value:SetTextColor(unpack(col))
                if e.net >= 0 then
                    b.value:SetPoint("BOTTOM", chart, "TOPLEFT", cx, -(y - 2))
                else
                    b.value:SetPoint("LEFT", chart, "TOPLEFT", cx + bw / 2 + 3, -(zeroY + hgt / 2))
                end
                b.value:Show()
            else
                b.value:Hide()
            end
            b.day:ClearAllPoints()
            b.day:SetPoint("BOTTOM", chart, "BOTTOMLEFT", cx, 0)
            local label
            if e.today then
                label = L["KASSE_TODAY"]
            elseif days <= 7 then
                label = WeekdayShort(e.time)
            elseif (days - i) % 5 == 0 then
                label = date("%d.%m.", e.time)
            end
            b.day:SetText(label or "")
            b.day:SetShown(label ~= nil)
            if e.today then b.day:SetTextColor(unpack(Theme.Color("text"))) else b.day:SetTextColor(unpack(Theme.Color("textDim"))) end
            b.tip = { (e.today and L["KASSE_TODAY"] or (WeekdayShort(e.time) .. " " .. date("%d.%m.%Y", e.time))),
                string.format(L["KASSE_DAY_NET"], Signed(e.net, true)) }
            if e.today then b.tip[3] = string.format(L["TAG_RESET_TIP"], _G.GrindkeepTag.Clock()) end
            b:Show()
        else
            b:Hide()
            b.value:Hide()
            b.day:Hide()
        end
    end
end

local retried = false -- je Anzeigen hoechstens ein zweiter Versuch
function Refresh()
    if not KasseFrame:IsShown() then return end
    -- Direkt nach dem Anzeigen kennt das Spiel die Groessen oft noch nicht:
    -- dann im naechsten Bild noch einmal zeichnen (genau einmal)
    if (tonumber(mid:GetHeight()) or 0) < 1 and not retried and C_Timer and C_Timer.After then
        retried = true
        C_Timer.After(0, function() Refresh() end)
    end
    local on = Kasse.Enabled()
    local showFarm = on and mode == "farm" and farm ~= nil
    local showWeek = on and mode == "week" and week ~= nil
    local showCrates = on and mode == "crates" and crates ~= nil
    local showMarket = on and mode == "market" and market ~= nil and _G.GrindkeepAuktion.Drafts()
    local showGold = on and not showFarm and not showWeek and not showCrates and not showMarket
    cardRow:SetShown(showGold)
    mid:SetShown(showGold)
    hist:SetShown(showGold)
    rangeSeg:SetShown(showGold)
    scopeSeg:SetShown(showGold)
    scopeLabel:SetShown(showGold)
    if farm then
        farm.view:SetShown(showFarm)
        for _, part in ipairs(farm.barParts) do part:SetShown(showFarm) end
    end
    if week then
        week.view:SetShown(showWeek)
        for _, part in ipairs(week.barParts) do part:SetShown(showWeek) end
    end
    if crates then
        crates.view:SetShown(showCrates)
        for _, part in ipairs(crates.barParts) do part:SetShown(showCrates) end
    end
    if market then
        market.view:SetShown(showMarket)
        for _, part in ipairs(market.barParts) do part:SetShown(showMarket) end
    end
    offText:SetShown(not on)
    if not on then return end
    if showFarm then
        farm.refresh()
        return
    end
    if showWeek then
        week.refresh()
        return
    end
    if showCrates then
        crates.refresh()
        return
    end
    if showMarket then
        market.refresh()
        return
    end

    FitBar(rangeSeg, scopeSeg, scopeLabel)
    rangeSeg:SetActive(range)
    scopeSeg:SetActive(scope)
    LayoutCards()
    LayoutMid()
    local colW = LayoutColumns()

    local rangeArg = (range == "today" or range == "yesterday") and range or tonumber(range)
    local s = Kasse.Summary(rangeArg, scope)
    cards[1].value:SetText(Signed(s.totalIn, true))
    cards[1].value:SetTextColor(unpack(s.totalIn > 0 and GREEN or Theme.Color("text")))
    cards[1].tip = { L["KASSE_CARD_IN"], Coins(s.totalIn, true) }
    cards[2].value:SetText(Signed(-s.totalOut, true))
    cards[2].value:SetTextColor(unpack(s.totalOut > 0 and RED or Theme.Color("text")))
    cards[2].tip = { L["KASSE_CARD_OUT"], Coins(s.totalOut, true) }
    cards[3].value:SetText(Signed(s.net, true))
    cards[3].value:SetTextColor(unpack(NetColor(s.net)))
    cards[3].tip = { L["KASSE_CARD_NET"], Signed(s.net, true) }
    cards[4].label:SetText(scope == "all" and string.format(L["KASSE_CARD_MONEY_ALL"], s.chars) or L["KASSE_CARD_MONEY"])
    cards[4].value:SetText(Coins(s.money, true))
    cards[4].value:SetTextColor(unpack(Theme.Color("text")))
    cards[4].tip = { cards[4].label:GetText(), Coins(s.money, true) }

    FillColumn(inCol, s.inn, Kasse.IN_CATEGORIES, IN_LABEL, GREEN, colW)
    FillColumn(outCol, s.out, Kasse.OUT_CATEGORIES, OUT_LABEL, RED, colW)
    FillCurrencies(s.cur)
    FillHistory()
end

KasseFrame:SetScript("OnShow", function() retried = false Refresh() end)
KasseFrame:SetScript("OnSizeChanged", function() Refresh() end)
Theme.OnChange(function() Refresh() end)

-- ============================================================
-- Einbetten ins Hauptfenster
-- ============================================================
local embedded = false
local function Embed(parent, barParent)
    if embedded then return KasseFrame end
    embedded = true
    _G.GrindkeepStyle.EmbedFrame(KasseFrame, parent)
    if barParent then
        bar:SetParent(barParent)
        bar:ClearAllPoints()
        bar:SetAllPoints(barParent)
        if _G.GrindkeepStyle.ApplyToFrame then pcall(_G.GrindkeepStyle.ApplyToFrame, bar) end
    end
    return KasseFrame
end

_G.GrindkeepKasseUI = {
    Frame = KasseFrame,
    Bar = bar,
    -- FarmUI.lua meldet hier ihre Ansicht an (seit 1.7.0)
    RegisterFarm = function(view, barParts, refresh)
        farm = { view = view, barParts = barParts or {}, refresh = refresh }
        view:Hide()
        for _, part in ipairs(farm.barParts) do part:Hide() end
    end,
    -- WeekUI.lua meldet hier ihre Ansicht an (seit 1.9.0)
    RegisterWeek = function(view, barParts, refresh)
        week = { view = view, barParts = barParts or {}, refresh = refresh }
        view:Hide()
        for _, part in ipairs(week.barParts) do part:Hide() end
    end,
    -- CratesUI.lua meldet hier ihre Ansicht an (seit 1.11.0)
    RegisterCrates = function(view, barParts, refresh)
        crates = { view = view, barParts = barParts or {}, refresh = refresh }
        view:Hide()
        for _, part in ipairs(crates.barParts) do part:Hide() end
    end,
    -- MarktUI.lua meldet hier ihre Ansicht an (seit 1.15.0)
    RegisterMarket = function(view, barParts, refresh)
        market = { view = view, barParts = barParts or {}, refresh = refresh }
        view:Hide()
        for _, part in ipairs(market.barParts) do part:Hide() end
    end,
    ShowCrates = function()
        SetMode("crates")
        if embedded and _G.GrindkeepUI and _G.GrindkeepUI.ShowTab then
            _G.GrindkeepUI.ShowTab("kasse")
        end
        Refresh()
    end,
    ShowWeek = function()
        SetMode("week")
        if embedded and _G.GrindkeepUI and _G.GrindkeepUI.ShowTab then
            _G.GrindkeepUI.ShowTab("kasse")
        end
        Refresh()
    end,
    ShowFarm = function()
        SetMode("farm")
        if embedded and _G.GrindkeepUI and _G.GrindkeepUI.ShowTab then
            _G.GrindkeepUI.ShowTab("kasse")
        end
        Refresh()
    end,
    Mode = function() return mode end,
    LoadView = LoadView,
    SetMode = SetMode,                          -- seit 1.12.0, fuer die Seitenleiste
    Modes = VisibleModes,
    AllModes = function() return MODES end,     -- seit 1.15.0, auch die ausgeschalteten
    -- Bausteine fuer FarmUI.lua
    _H = { Text = Text, Tooltip = Tooltip, MakeSegments = MakeSegments, Coins = Coins, Signed = Signed,
        Thousands = Thousands, GREEN = GREEN, RED = RED, GAP = GAP, CARD_HEIGHT = CARD_HEIGHT,
        Decorate = Decorate, SetDecor = SetDecor, HeroCard = HeroCard, SpreadCards = SpreadCards,
        HERO_HEIGHT = HERO_HEIGHT, FitBar = FitBar, ShortCoins = ShortCoins, WeekdayShort = WeekdayShort, NetColor = NetColor },
    Embed = Embed,
    Refresh = function() if KasseFrame:IsShown() then Refresh() end end,
    SetBarShown = function(shown) bar:SetShown(shown and true or false) end,
    Show = function()
        if embedded and _G.GrindkeepUI and _G.GrindkeepUI.ShowTab then
            _G.GrindkeepUI.ShowTab("kasse")
        else
            KasseFrame:Show()
        end
    end,
    -- Nur fuer Tests
    _Coins = Coins,
    _ShortCoins = ShortCoins,
    _Cards = cards,
    _InRows = inCol.rows,
    _OutRows = outCol.rows,
    _CurRows = curRows,
    _Bars = bars,
    _SetRange = function(key) range = key end,
    _SetScope = function(key) scope = key end,
}
