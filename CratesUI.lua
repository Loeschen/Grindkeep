--[[
    Grindkeep - CratesUI.lua (seit 1.11.0)

    Ansicht "Kisten" im Reiter "Meine Kasse" (Daten: Crates.lua):
    - in der Leiste: Zeitraum (7 Tage, 30 Tage, Alles) und fuer wen,
    - vier Kacheln: Kisten geoeffnet, Gold pro Kiste, Gold pro Real, Gesamtwert,
    - links die Fundstatistik (in wie vielen Kisten, Chance, Menge, Wert),
    - rechts "Kiste oder sparen?" mit Reals gegen die Obergrenze und den
      Angeboten von Pix Xizzix, darunter die zuletzt geoeffneten Kisten.

    Seit 1.13.0 oben drei Reiter: Undermine (wie bisher), Andere Kisten
    (je Sorte, ob Oeffnen oder Verkaufen mehr bringt) und Truhen in
    Instanzen (je Dungeon). Bei den beiden neuen links die Gruppen zum
    Anklicken, rechts der Inhalt der gewaehlten Gruppe.
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local Crates = _G.GrindkeepCrates
local KUI = _G.GrindkeepKasseUI
if not (Crates and KUI and KUI.RegisterCrates) then return end
local H = KUI._H

local Text, Tooltip, Coins, Thousands = H.Text, H.Tooltip, H.Coins, H.Thousands
local GREEN, RED, GAP, CARD_HEIGHT = H.GREEN, H.RED, H.GAP, H.CARD_HEIGHT
local YELLOW = { 1, 0.77, 0.42, 1 }

local ROW_H = 22
local MAX_ITEMS = 24
local MAX_LAST = 12
local FEW = 20 -- unter so vielen Kisten weist der Tooltip auf den unsicheren Schnitt hin

local period, scope, tab
local function LoadView() -- noch einmal bei ADDON_LOADED, siehe UI.ApplySavedSettings
    period = DB.GetSetting("cratesPeriod")
    if period ~= "7" and period ~= "30" then period = "all" end
    scope = DB.GetSetting("cratesScope") == "all" and "all" or "me"
    tab = DB.GetSetting("cratesTab")
    if tab ~= "other" and tab ~= "chests" then tab = "undermine" end
end
LoadView()
local picked = {} -- gewaehlte Gruppe je Reiter (nil = alle)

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

local function Percent(share)
    local p = (share or 0) * 100
    local s = (p > 0 and p < 10) and OneDecimal(p) or tostring(math.floor(p + 0.5))
    return string.format(L["CRATE_PERCENT"], s)
end

local function When(t) return date("%d.%m. %H:%M", t) end

local function ItemName(id)
    local m = Crates.ItemMeta(id)
    return m and m.name or ("#" .. tostring(id))
end

-- Inhalt einer Kiste, das Wertvollste zuerst: "1x Schwarzer Lotus, 3x Traumblatt"
local function Content(rec, units)
    local list = {}
    for id, n in pairs(rec.items or {}) do list[#list + 1] = { id = id, n = n, v = (units[id] or 0) * n } end
    table.sort(list, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.id < b.id end)
    local parts = {}
    for _, e in ipairs(list) do parts[#parts + 1] = e.n .. "x " .. ItemName(e.id) end
    if (rec.gold or 0) > 0 then parts[#parts + 1] = Coins(rec.gold) end
    if #parts == 0 then return L["CRATE_NOTHING_IN"] end
    return table.concat(parts, ", ")
end

-- ============================================================
-- Leiste
-- ============================================================
local bar = KUI.Bar
local periodSeg
periodSeg = H.MakeSegments(bar, {
    { key = "7", label = L["UI_PERIOD_7"] },
    { key = "30", label = L["UI_PERIOD_30"] },
    { key = "all", label = L["STATS_PERIOD_ALL"] },
}, function(key)
    period = key
    DB.SetSetting("cratesPeriod", key)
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
    DB.SetSetting("cratesScope", key)
    scopeSeg:SetActive(key)
    Refresh()
end)
scopeSeg:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
local scopeLabel = Text(bar, "GameFontHighlightSmall", "textDim")
scopeLabel:SetPoint("RIGHT", scopeSeg, "LEFT", -8, 0)
scopeLabel:SetText(L["KASSE_FOR"])

-- ============================================================
-- Ansicht
-- ============================================================
local view = CreateFrame("Frame", nil, KUI.Frame)
view:SetAllPoints(KUI.Frame)

-- ---------- Reiter ----------
local TAB_H = 28
local tabSeg
tabSeg = H.MakeSegments(view, {
    { key = "undermine", label = L["CRATE_TAB_UNDERMINE"] },
    { key = "other", label = L["CRATE_TAB_OTHER"] },
    { key = "chests", label = L["CRATE_TAB_CHESTS"] },
}, function(key)
    tab = key
    DB.SetSetting("cratesTab", key)
    Refresh()
end)
tabSeg:SetPoint("TOPLEFT", view, "TOPLEFT", 0, 0)

-- ---------- Kacheln ----------
local cardRow = CreateFrame("Frame", nil, view)
cardRow:SetPoint("TOPLEFT", 0, -TAB_H)
cardRow:SetPoint("TOPRIGHT", 0, -TAB_H)
cardRow:SetHeight(CARD_HEIGHT)
local cards = {}
for i, key in ipairs({ "CRATE_CARD_OPENED", "CRATE_CARD_PERCRATE", "CRATE_CARD_PERREAL", "CRATE_CARD_TOTAL" }) do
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
    card.value:SetPoint("BOTTOMLEFT", 10, 10)
    card.value:SetPoint("RIGHT", card, "RIGHT", -8, 0)
    card.value:SetJustifyH("LEFT")
    card.value:SetWordWrap(false)
    Tooltip(card, function(self) return self.tip end)
    H.HeroCard(card, 10)
    cards[i] = card
end

local strip
local function LayoutCards()
    local hero = (tonumber(view:GetHeight()) or 0) >= 380 + TAB_H
    cardRow:SetHeight(hero and H.HERO_HEIGHT or CARD_HEIGHT)
    for _, card in ipairs(cards) do card:SetHero(hero) end
    strip:SetHero(hero)
    H.SpreadCards(cardRow, cards)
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
-- fuer "Andere Kisten" und "Truhen": Gruppen links, Inhalt rechts
local groupPanel = CreateFrame("Frame", nil, view, "BackdropTemplate")
Theme.Skin(groupPanel, "panel")
local contentPanel = CreateFrame("Frame", nil, view, "BackdropTemplate")
Theme.Skin(contentPanel, "panel")
local function LayoutPair(left, right, w)
    left:ClearAllPoints()
    left:SetPoint("TOPLEFT", strip, "BOTTOMLEFT", 0, -GAP)
    left:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 0, 0)
    left:SetWidth(math.floor((w - GAP) * 0.5))
    right:ClearAllPoints()
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", GAP, 0)
    right:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", 0, 0)
end
local function LayoutPanels()
    local w = tonumber(view:GetWidth()) or 0
    if w <= 0 then return end
    LayoutPair(leftPanel, rightPanel, w)
    LayoutPair(groupPanel, contentPanel, w)
end

local function HeadLine(parent, y)
    local h = CreateFrame("Frame", nil, parent)
    h:SetHeight(14)
    h:SetPoint("TOPLEFT", 10, y)
    h:SetPoint("TOPRIGHT", -10, y)
    return h
end
local function Head(line, key, right, left)
    local fs = Text(line, "GameFontDisableSmall", "textDim")
    fs:SetText(L[key])
    if right then
        fs:SetPoint("RIGHT", line, "RIGHT", -right, 0)
        fs:SetJustifyH("RIGHT")
    else
        fs:SetPoint("LEFT", line, "LEFT", left or 0, 0)
    end
    return fs
end
local function RowLine(r)
    local line = r:CreateTexture(nil, "BACKGROUND")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    line:SetColorTexture(1, 1, 1, 0.05)
end

-- ---------- Fundstatistik (links) ----------
local COL_VALUE, COL_N, COL_CHANCE, COL_IN = 86, 40, 52, 64
local function MakeFinds(panel, inKey)
    local findTitle = Text(panel, "GameFontNormal", "text")
    findTitle:SetPoint("TOPLEFT", 10, -8)
    findTitle:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
    findTitle:SetJustifyH("LEFT")
    findTitle:SetWordWrap(false)
    findTitle:SetText(L["CRATE_FINDS"])
    local findHead = HeadLine(panel, -28)
    Head(findHead, "CRATE_COL_ITEM", nil, 26)
    Head(findHead, "CRATE_COL_VALUE", 0)
    Head(findHead, "CRATE_COL_N", COL_VALUE)
    Head(findHead, "CRATE_COL_CHANCE", COL_VALUE + COL_N)
    local inHead = Head(findHead, inKey, COL_VALUE + COL_N + COL_CHANCE)

    local itemRows = {}
    for i = 1, MAX_ITEMS do
        local r = CreateFrame("Frame", nil, panel)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -44 - (i - 1) * ROW_H)
        r:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(18, 18)
        r.icon:SetPoint("LEFT", 0, 0)
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        H.Decorate(r, r.icon)
        r.value = Text(r, "GameFontHighlightSmall", "text")
        r.value:SetPoint("RIGHT", r, "RIGHT", 0, 0)
        r.n = Text(r, "GameFontHighlightSmall", "text")
        r.n:SetPoint("RIGHT", r, "RIGHT", -COL_VALUE, 0)
        r.chance = Text(r, "GameFontHighlightSmall")
        r.chance:SetPoint("RIGHT", r, "RIGHT", -(COL_VALUE + COL_N), 0)
        r.chance:SetTextColor(unpack(YELLOW))
        r.inn = Text(r, "GameFontHighlightSmall", "text")
        r.inn:SetPoint("RIGHT", r, "RIGHT", -(COL_VALUE + COL_N + COL_CHANCE), 0)
        r.name = Text(r, "GameFontHighlightSmall", "text")
        r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
        r.name:SetPoint("RIGHT", r, "RIGHT", -(COL_VALUE + COL_N + COL_CHANCE + COL_IN), 0)
        r.name:SetJustifyH("LEFT")
        r.name:SetWordWrap(false)
        RowLine(r)
        Tooltip(r, function(self) return self.tip end)
        r:Hide()
        itemRows[i] = r
    end
    local empty = Text(panel, "GameFontHighlightSmall", "textDim")
    empty:SetPoint("TOPLEFT", 10, -52)
    empty:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
    empty:SetJustifyH("LEFT")
    empty:SetText(L["CRATE_EMPTY"])
    local more = Text(panel, "GameFontDisableSmall", "textDim")
    more:SetPoint("BOTTOMLEFT", 10, 8)
    more:SetPoint("BOTTOMRIGHT", -10, 8)
    more:SetJustifyH("LEFT")
    more:SetWordWrap(false)
    return { panel = panel, title = findTitle, inHead = inHead, rows = itemRows, empty = empty, more = more }
end
local finds = MakeFinds(leftPanel, "CRATE_COL_IN")
local content = MakeFinds(contentPanel, "CRATE_COL_IN")
local itemRows = finds.rows

-- ---------- Kiste oder sparen? (rechts oben) ----------
local saveTitle = Text(rightPanel, "GameFontNormal", "text")
saveTitle:SetPoint("TOPLEFT", 10, -8)
saveTitle:SetText(L["CRATE_SAVE"])

local capRow = CreateFrame("Frame", nil, rightPanel)
capRow:SetHeight(18)
capRow:SetPoint("TOPLEFT", 10, -26)
capRow:SetPoint("TOPRIGHT", -10, -26)
capRow.label = Text(capRow, "GameFontHighlightSmall", "text")
capRow.label:SetPoint("LEFT", 0, 0)
capRow.label:SetText(L["CRATE_REALS"])
capRow.value = Text(capRow, "GameFontHighlightSmall", "text")
capRow.value:SetPoint("RIGHT", 0, 0)
capRow.track = capRow:CreateTexture(nil, "BACKGROUND")
capRow.track:SetHeight(6)
capRow.track:SetPoint("LEFT", capRow.label, "RIGHT", 10, 0)
capRow.track:SetPoint("RIGHT", capRow.value, "LEFT", -10, 0)
capRow.track:SetColorTexture(1, 1, 1, 0.08)
capRow.fill = capRow:CreateTexture(nil, "ARTWORK")
capRow.fill:SetHeight(6)
capRow.fill:SetPoint("LEFT", capRow.track, "LEFT", 0, 0)
Tooltip(capRow, function(self) return self.tip end)

local COL_MISSING, COL_WORTH = 130, 92
local offerHead = HeadLine(rightPanel, -48)
Head(offerHead, "CRATE_COL_OFFER")
Head(offerHead, "CRATE_COL_MISSING", 0)
Head(offerHead, "CRATE_COL_WORTH", COL_MISSING)
Head(offerHead, "CRATE_COL_PRICE", COL_MISSING + COL_WORTH)

local offerRows = {}
for i = 1, #Crates.OFFERS do
    local r = CreateFrame("Frame", nil, rightPanel)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", rightPanel, "TOPLEFT", 10, -64 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", rightPanel, "RIGHT", -10, 0)
    r.missing = Text(r, "GameFontHighlightSmall", "text")
    r.missing:SetPoint("RIGHT", r, "RIGHT", 0, 0)
    r.worth = Text(r, "GameFontHighlightSmall")
    r.worth:SetPoint("RIGHT", r, "RIGHT", -COL_MISSING, 0)
    r.price = Text(r, "GameFontHighlightSmall", "text")
    r.price:SetPoint("RIGHT", r, "RIGHT", -(COL_MISSING + COL_WORTH), 0)
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r, "LEFT", 0, 0)
    r.name:SetPoint("RIGHT", r, "RIGHT", -(COL_MISSING + COL_WORTH + 40), 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    RowLine(r)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    offerRows[i] = r
end

-- ---------- Letzte Kisten (rechts unten) ----------
local function MakeLast(panel)
    local lastBox = CreateFrame("Frame", nil, panel)
    lastBox:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -10, 6)
    local lastTitle = Text(lastBox, "GameFontNormal", "text")
    lastTitle:SetPoint("TOPLEFT", 0, 0)
    lastTitle:SetText(L["CRATE_LAST"])
    local bestText = Text(lastBox, "GameFontHighlightSmall")
    bestText:SetPoint("TOPRIGHT", 0, -2)
    bestText:SetTextColor(unpack(YELLOW))
    local lastRows = {}
    for i = 1, MAX_LAST do
        local r = CreateFrame("Frame", nil, lastBox)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", lastBox, "TOPLEFT", 0, -18 - (i - 1) * ROW_H)
        r:SetPoint("RIGHT", lastBox, "RIGHT", 0, 0)
        r.hl = r:CreateTexture(nil, "BACKGROUND")
        r.hl:SetAllPoints()
        r.hl:SetColorTexture(1, 0.77, 0.42, 0.08)
        r.hl:Hide()
        r.when = Text(r, "GameFontDisableSmall", "textDim")
        r.when:SetPoint("LEFT", 2, 0)
        r.value = Text(r, "GameFontHighlightSmall")
        r.value:SetPoint("RIGHT", -2, 0)
        r.what = Text(r, "GameFontHighlightSmall", "text")
        r.what:SetPoint("LEFT", r, "LEFT", 82, 0)
        r.what:SetPoint("RIGHT", r, "RIGHT", -74, 0)
        r.what:SetJustifyH("LEFT")
        r.what:SetWordWrap(false)
        RowLine(r)
        Tooltip(r, function(self) return self.tip end)
        r:Hide()
        lastRows[i] = r
    end
    return { panel = panel, box = lastBox, title = lastTitle, best = bestText, rows = lastRows }
end
local last = MakeLast(rightPanel)
local contentLast = MakeLast(contentPanel)
local lastRows = last.rows

-- ---------- Gruppen (links bei "Andere Kisten" und "Truhen") ----------
local MAX_GROUPS = 20
local G1, G2, G3, G4 = 66, 74, 74, 62 -- Spalten von rechts: letzte, vorletzte, ...
local groupTitle = Text(groupPanel, "GameFontNormal", "text")
groupTitle:SetPoint("TOPLEFT", 10, -8)
local groupHead = HeadLine(groupPanel, -28)
local groupHeads = {
    Head(groupHead, "CRATE_COL_KIND", nil, 26),
    Head(groupHead, "CRATE_COL_BETTER", 0),
    Head(groupHead, "CRATE_COL_SELL", G1),
    Head(groupHead, "CRATE_COL_AVG", G1 + G2),
    Head(groupHead, "CRATE_COL_COUNT", G1 + G2 + G3),
}
local groupRows = {}
for i = 1, MAX_GROUPS do
    local r = CreateFrame("Button", nil, groupPanel)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", groupPanel, "TOPLEFT", 10, -44 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", groupPanel, "RIGHT", -10, 0)
    r.hl = r:CreateTexture(nil, "BACKGROUND")
    r.hl:SetAllPoints()
    Theme.Tint(r.hl, "rowSelect")
    r.hl:Hide()
    r.hover = r:CreateTexture(nil, "HIGHLIGHT")
    r.hover:SetAllPoints()
    Theme.Tint(r.hover, "rowHover")
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT", 0, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.cols = {}
    for k, right in ipairs({ 0, G1, G1 + G2, G1 + G2 + G3 }) do
        local fs = Text(r, "GameFontHighlightSmall", "text")
        fs:SetPoint("RIGHT", r, "RIGHT", -right, 0)
        r.cols[k] = fs
    end
    r.name = Text(r, "GameFontHighlightSmall", "text")
    r.name:SetPoint("LEFT", r, "LEFT", 26, 0)
    r.name:SetPoint("RIGHT", r, "RIGHT", -(G1 + G2 + G3 + G4), 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    RowLine(r)
    r:SetScript("OnClick", function(self)
        if picked[tab] == self.key then picked[tab] = nil else picked[tab] = self.key end
        Refresh()
    end)
    Tooltip(r, function(self) return self.tip end)
    r:Hide()
    groupRows[i] = r
end
local groupNote = Text(groupPanel, "GameFontDisableSmall", "textDim")
groupNote:SetPoint("BOTTOMLEFT", 10, 8)
groupNote:SetPoint("BOTTOMRIGHT", -10, 8)
groupNote:SetJustifyH("LEFT")
local groupEmpty = Text(groupPanel, "GameFontHighlightSmall", "textDim")
groupEmpty:SetPoint("TOPLEFT", 10, -52)
groupEmpty:SetPoint("RIGHT", groupPanel, "RIGHT", -10, 0)
groupEmpty:SetJustifyH("LEFT")

-- ============================================================
-- Fuellen
-- ============================================================
local function CardLabels(...)
    for i, key in ipairs({ ... }) do cards[i].label:SetText(L[key]) end
end

local function FillCards(s)
    CardLabels("CRATE_CARD_OPENED", "CRATE_CARD_PERCRATE", "CRATE_CARD_PERREAL", "CRATE_CARD_TOTAL")
    cards[1].sub:SetText(string.format(L["CRATE_SUB_SPENT"], Thousands(s.spent)))
    cards[2].sub:SetText(s.best and string.format(L["CRATE_SUB_BEST"], Coins(s.best.value)) or "")
    cards[3].sub:SetText(string.format(L["CRATE_SUB_PRICE"], Crates.PRICE))
    cards[4].sub:SetText(L["CRATE_SUB_TOTAL"])
    local text = Theme.Color("text")
    cards[1].value:SetText(Thousands(s.opened))
    cards[1].value:SetTextColor(unpack(text))
    local tip = { L["CRATE_CARD_OPENED"], string.format(L["CRATE_TIP_SPENT"], Thousands(s.spent)) }
    local inBag = Crates.BagCount() or 0
    if inBag > 0 then
        if s.perCrate then
            tip[#tip + 1] = string.format(L["CRATE_TIP_BAG_WORTH"], Thousands(inBag), Coins(s.perCrate * inBag))
        else
            tip[#tip + 1] = string.format(L["CRATE_TIP_BAG"], Thousands(inBag))
        end
    end
    cards[1].tip = tip

    cards[2].value:SetText(s.perCrate and Coins(s.perCrate) or "-")
    cards[2].value:SetTextColor(unpack(s.perCrate and YELLOW or text))
    tip = { L["CRATE_CARD_PERCRATE"] }
    if s.best then tip[#tip + 1] = string.format(L["CRATE_TIP_BEST"], Coins(s.best.value), When(s.best.t)) end
    if s.opened > 0 and s.opened < FEW then tip[#tip + 1] = L["CRATE_TIP_FEW"] end
    cards[2].tip = tip

    cards[3].value:SetText(s.perReal and Coins(s.perReal) or "-")
    cards[3].value:SetTextColor(unpack(s.perReal and YELLOW or text))
    cards[3].tip = { L["CRATE_CARD_PERREAL"], string.format(L["CRATE_TIP_PRICE"], Crates.PRICE) }

    cards[4].value:SetText(Coins(s.value))
    cards[4].value:SetTextColor(unpack(s.value > 0 and GREEN or text))
    cards[4].tip = { L["CRATE_CARD_TOTAL"], L["CRATE_TIP_VALUE"] }
end

-- f: Tabelle aus MakeFinds, keep: Platz, der unten frei bleibt, chests: Truhen statt Kisten
local function FillFinds(f, s, keep, chests, sum)
    local h = tonumber(f.panel:GetHeight()) or 0
    local fits = math.max(1, math.min(MAX_ITEMS, math.floor((h - 44 - 24 - (keep or 0)) / ROW_H)))
    local most = s.items[1] and s.items[1].value or 0
    local rowW = (tonumber(f.panel:GetWidth()) or 0) - 20
    f.inHead:SetText(L[chests and "CRATE_COL_IN_CHEST" or "CRATE_COL_IN"])
    for i, r in ipairs(f.rows) do
        local e = s.items[i]
        if e and i <= fits then
            H.SetDecor(r, most > 0 and e.value / most or 0, rowW, e.q)
            r.icon:SetTexture(ItemIcon(e.id))
            r.name:SetText(e.name or ItemName(e.id))
            r.name:SetTextColor(unpack(QualityColor(e.q)))
            r.inn:SetText(string.format(L["CRATE_IN_FMT"], Thousands(e.k), Thousands(s.opened)))
            r.chance:SetText(Percent(e.chance))
            r.n:SetText(Thousands(e.n))
            r.value:SetText(e.value > 0 and Coins(e.value) or "-")
            r.tip = { e.name or ItemName(e.id), string.format(L[chests and "CRATE_ITEM_TIP_CHEST" or "CRATE_ITEM_TIP"],
                Thousands(e.k), Thousands(s.opened), Thousands(e.n), Coins(e.unit)) }
            if e.unit <= 0 then r.tip[#r.tip + 1] = L["CRATE_NO_PRICE"] end
            _G.GrindkeepErloesUI.ItemTip(r.tip, sum, e.id)
            r:Show()
        else
            r:Hide()
        end
    end
    local rest = #s.items - fits
    f.more:ClearAllPoints()
    f.more:SetPoint("BOTTOMLEFT", 10, 8 + (keep or 0))
    f.more:SetPoint("BOTTOMRIGHT", -10, 8 + (keep or 0))
    f.more:SetShown(rest > 0)
    if rest > 0 then f.more:SetText(string.format(L["CRATE_MORE"], Thousands(rest))) end
end

local function FillOffers(s)
    local offers, have, perDay = Crates.Offers(s.perReal)
    local cap = Crates.Cap()
    capRow.value:SetText(string.format(L["CRATE_CAP_FMT"], Thousands(have), Thousands(cap)))
    local near = have >= cap - Crates.CAP_WARN
    local share = cap > 0 and math.min(1, have / cap) or 0
    capRow.fill:SetColorTexture(unpack(have >= cap and RED or (near and YELLOW or Theme.Color("accent"))))
    -- Breite selbst rechnen: die Spur ist zwischen zwei Texten verankert
    local trackW = (tonumber(rightPanel:GetWidth()) or 0) - 20 - 20
        - (tonumber(capRow.label:GetStringWidth()) or 0) - (tonumber(capRow.value:GetStringWidth()) or 0)
    capRow.fill:SetWidth(math.max(1, trackW * share))
    capRow.fill:SetShown(share > 0)
    local tip = { L["CRATE_REALS"], string.format(L["CRATE_CAP_TIP"], Thousands(cap)) }
    if DB.GetSetting("realCapWarn") ~= false then
        tip[#tip + 1] = string.format(L["CRATE_CAP_TIP_WARN"], Thousands(cap - Crates.CAP_WARN))
    end
    if perDay then tip[#tip + 1] = string.format(L["CRATE_PERDAY_TIP"], OneDecimal(perDay), Crates.AVG_DAYS) end
    capRow.tip = tip

    for i, r in ipairs(offerRows) do
        local o = offers[i]
        if o then
            r.name:SetText(L[o.key])
            r.price:SetText(Thousands(o.price))
            r.worth:SetText(o.worth and Coins(o.worth) or "-")
            r.worth:SetTextColor(unpack(o.worth and YELLOW or Theme.Color("textDim")))
            if o.missing == 0 then
                r.missing:SetText(L["CRATE_ENOUGH"])
                r.missing:SetTextColor(unpack(GREEN))
            else
                local fmt
                if o.days == 1 then fmt = string.format(L["CRATE_MISSING_DAY"], Thousands(o.missing))
                elseif o.days then fmt = string.format(L["CRATE_MISSING_DAYS"], Thousands(o.missing), Thousands(o.days))
                else fmt = string.format(L["CRATE_MISSING"], Thousands(o.missing)) end
                r.missing:SetText(fmt)
                r.missing:SetTextColor(unpack(Theme.Color("text")))
            end
            local n = Thousands(o.price / Crates.PRICE)
            r.tip = { L[o.key], o.worth and string.format(L["CRATE_OFFER_TIP"], Thousands(o.price), n, Coins(o.worth))
                or string.format(L["CRATE_OFFER_TIP_NONE"], Thousands(o.price), n) }
            r:Show()
        else
            r:Hide()
        end
    end
    return #offers
end

-- top: Abstand vom oberen Rand des Panels
local function FillLast(b, s, top, chests)
    b.box:ClearAllPoints()
    b.box:SetPoint("BOTTOMRIGHT", b.panel, "BOTTOMRIGHT", -10, 6)
    b.box:SetPoint("TOPLEFT", b.panel, "TOPLEFT", 10, -top)
    local h = tonumber(b.panel:GetHeight()) or 0
    local fits = math.min(MAX_LAST, math.floor((h - top - 6 - 18) / ROW_H))
    -- niedriges Fenster: lieber weglassen als ueber den Rand zeichnen
    b.box:SetShown(fits >= 1 and #s.last > 0)
    b.title:SetText(L[chests and "CRATE_LAST_CHESTS" or "CRATE_LAST"])
    local units = {}
    for _, e in ipairs(s.items) do units[e.id] = e.unit end
    b.best:SetText(s.best and string.format(L[chests and "CRATE_BEST_CHEST" or "CRATE_BEST"], Coins(s.best.value)) or "")
    for i, r in ipairs(b.rows) do
        local e = s.last[i]
        if e and i <= fits then
            local best = s.best ~= nil and s.best.rec == e.rec
            local inside = Content(e.rec, units)
            r.when:SetText(When(e.t))
            r.what:SetText((e.rec.n or 1) > 1 and string.format(L["CRATE_LAST_COUNT"], Thousands(e.rec.n), inside) or inside)
            r.value:SetText(e.value > 0 and Coins(e.value) or "-")
            r.value:SetTextColor(unpack(best and YELLOW or Theme.Color("text")))
            r.hl:SetShown(best)
            r.tip = { When(e.t), inside }
            if (e.rec.n or 1) > 1 then r.tip[#r.tip + 1] = string.format(L["CRATE_LAST_SEVERAL"], Thousands(e.rec.n)) end
            if chests then
                r.tip[1] = (e.rec.name and (e.rec.name .. ", ") or "") .. Crates.ChestLabel(e.rec)
                table.insert(r.tip, 2, When(e.t))
            elseif e.rec.c then
                r.tip[1] = ItemName(e.rec.c)
                table.insert(r.tip, 2, When(e.t))
            end
            if scope == "all" and e.char then r.tip[#r.tip + 1] = e.char end
            r:Show()
        else
            r:Hide()
        end
    end
end

-- "Andere Kisten" und "Truhen": Gruppen links, Inhalt rechts
local function FillGroups()
    local chests = tab == "chests"
    local groups = chests and Crates.ChestGroups(period, scope) or Crates.Kinds(period, scope)
    local all = chests and Crates.Chests(period, scope) or Crates.Summary(period, scope, "other")
    local text = Theme.Color("text")

    -- Kacheln
    if chests then CardLabels("CRATE_CARD_CHESTS", "CRATE_CARD_PERCHEST", "CRATE_CARD_BESTCHEST", "CRATE_CARD_TOTAL")
    else CardLabels("CRATE_CARD_OPENED", "CRATE_CARD_PERCRATE", "CRATE_CARD_GAIN", "CRATE_CARD_TOTAL") end
    cards[1].value:SetText(Thousands(all.opened))
    cards[1].value:SetTextColor(unpack(text))
    cards[1].sub:SetText(string.format(L[chests and "CRATE_SUB_DUNGEONS" or "CRATE_SUB_KINDS"], Thousands(#groups)))
    cards[1].tip = { L[chests and "CRATE_CARD_CHESTS" or "CRATE_CARD_OPENED"], L[chests and "CRATE_TIP_CHESTS" or "CRATE_TIP_OTHER"] }
    cards[2].value:SetText(all.perCrate and Coins(all.perCrate) or "-")
    cards[2].value:SetTextColor(unpack(all.perCrate and YELLOW or text))
    cards[2].sub:SetText((not chests and all.best) and string.format(L["CRATE_SUB_BEST"], Coins(all.best.value)) or "")
    cards[2].tip = { L[chests and "CRATE_CARD_PERCHEST" or "CRATE_CARD_PERCRATE"], L["CRATE_TIP_VALUE"] }
    if chests then
        cards[3].value:SetText(all.best and Coins(all.best.value) or "-")
        cards[3].value:SetTextColor(unpack(all.best and YELLOW or text))
        cards[3].sub:SetText(all.best and Crates.ChestLabel(all.best.rec) or "")
        cards[3].tip = { L["CRATE_CARD_BESTCHEST"] }
        if all.best then cards[3].tip[2] = Crates.ChestLabel(all.best.rec) .. ", " .. When(all.best.t) end
    else
        local gain = all.value
        for _, g in ipairs(groups) do gain = gain - g.sell * g.opened end
        cards[3].value:SetText(all.opened > 0 and ((gain < 0 and "-" or "+") .. Coins(math.abs(gain))) or "-")
        cards[3].value:SetTextColor(unpack(all.opened == 0 and text or (gain < 0 and RED or GREEN)))
        cards[3].sub:SetText(L["CRATE_SUB_GAIN"])
        cards[3].tip = { L["CRATE_CARD_GAIN"], L["CRATE_TIP_GAIN"] }
    end
    cards[4].sub:SetText(L["CRATE_SUB_TOTAL"])
    cards[4].value:SetText(Coins(all.value))
    cards[4].value:SetTextColor(unpack(all.value > 0 and GREEN or text))
    cards[4].tip = { L["CRATE_CARD_TOTAL"], L["CRATE_TIP_VALUE"] }
    if chests then cards[4].tip[3] = L["CRATE_TIP_CHEST_VALUE"] end

    -- Gruppen
    groupTitle:SetText(L[chests and "CRATE_BY_DUNGEON" or "CRATE_BY_KIND"])
    groupHeads[1]:SetText(L[chests and "CRATE_COL_DUNGEON" or "CRATE_COL_KIND"])
    groupHeads[1]:ClearAllPoints()
    groupHeads[1]:SetPoint("LEFT", groupHead, "LEFT", chests and 0 or 26, 0)
    groupHeads[2]:SetText(L[chests and "CRATE_COL_VALUE" or "CRATE_COL_BETTER"])
    groupHeads[3]:SetText(L[chests and "CRATE_COL_AVG" or "CRATE_COL_SELL"])
    groupHeads[4]:SetText(L[chests and "CRATE_COL_CHESTS" or "CRATE_COL_AVG"])
    groupHeads[5]:SetText(chests and "" or L["CRATE_COL_COUNT"])
    local found
    for _, g in ipairs(groups) do if (g.id or g.label) == picked[tab] then found = g end end
    if not found then picked[tab] = nil end
    local h = tonumber(groupPanel:GetHeight()) or 0
    local fits = math.max(1, math.min(MAX_GROUPS, math.floor((h - 44 - 40) / ROW_H)))
    for i, r in ipairs(groupRows) do
        local g = groups[i]
        if g and i <= fits then
            r.key = g.id or g.label
            r.icon:SetShown(not chests)
            r.name:ClearAllPoints()
            r.name:SetPoint("LEFT", r, "LEFT", chests and 0 or 26, 0)
            r.name:SetPoint("RIGHT", r, "RIGHT", -(G1 + G2 + G3 + (chests and 0 or G4)), 0)
            r.hl:SetShown(picked[tab] == r.key)
            -- Truhen haben keinen Verkaufspreis: eine Spalte weniger
            local count, avg = r.cols[chests and 3 or 4], r.cols[chests and 2 or 3]
            count:SetText(Thousands(g.opened))
            count:SetTextColor(unpack(text))
            avg:SetText(Coins(g.perCrate))
            avg:SetTextColor(unpack(YELLOW))
            if chests then
                r.name:SetText(g.label)
                r.name:SetTextColor(unpack(text))
                r.cols[4]:SetText("")
                r.cols[1]:SetText(Coins(g.value))
                r.cols[1]:SetTextColor(unpack(text))
                r.tip = { g.label, string.format(L["CRATE_GROUP_TIP_CHEST"], Thousands(g.opened), Coins(g.perCrate)), L["CRATE_GROUP_CLICK"] }
            else
                local name = g.name or ItemName(g.id)
                r.icon:SetTexture(ItemIcon(g.id))
                -- "Abgefangene Kiste: Erz des Fachmanns": der hintere Teil unterscheidet
                r.name:SetText(name:match("^[^:]+: (.+)$") or name)
                r.name:SetTextColor(unpack(QualityColor(g.q)))
                r.cols[2]:SetText(g.sell > 0 and Coins(g.sell) or "-")
                r.cols[2]:SetTextColor(unpack(text))
                r.cols[1]:SetText(L[g.better and "CRATE_OPEN_IT" or "CRATE_SELL_IT"])
                r.cols[1]:SetTextColor(unpack(g.better and GREEN or YELLOW))
                r.tip = { name, string.format(L["CRATE_GROUP_TIP"], Thousands(g.opened), Coins(g.perCrate), g.sell > 0 and Coins(g.sell) or "-") }
                if g.opened < FEW then r.tip[#r.tip + 1] = L["CRATE_TIP_FEW"] end
                r.tip[#r.tip + 1] = L["CRATE_GROUP_CLICK"]
            end
            r:Show()
        else
            r:Hide()
        end
    end
    groupEmpty:SetShown(#groups == 0)
    groupEmpty:SetText(L[chests and "CRATE_EMPTY_CHESTS" or "CRATE_EMPTY_OTHER"])
    groupNote:SetText(L[chests and "CRATE_NOTE_CHESTS" or "CRATE_NOTE_OTHER"])
    groupNote:SetShown(#groups > 0)

    -- Inhalt
    local s = all
    if picked[tab] then
        s = chests and Crates.Chests(period, scope, picked[tab]) or Crates.Summary(period, scope, picked[tab])
    end
    content.title:SetText(found and string.format(L["CRATE_CONTENT_OF"], found.label or found.name or ItemName(found.id)) or L["CRATE_CONTENT_ALL"])
    local ph = tonumber(contentPanel:GetHeight()) or 0
    local lastH = 0
    if ph >= 230 and #s.last > 0 then lastH = 18 + math.min(ph >= 330 and 5 or 3, #s.last) * ROW_H + 10 end
    local sum = chests and Erloes.Chests(period, scope, picked[tab]) or Erloes.Crates(period, scope, picked[tab] or "other")
    strip:Fill(sum, "crates")
    FillFinds(content, s, lastH, chests, sum)
    content.empty:Hide()
    if lastH > 0 then FillLast(contentLast, s, ph - lastH - 2, chests) else contentLast.box:Hide() end
end

function Refresh()
    if not view:IsShown() then return end
    LayoutCards()
    LayoutPanels()
    periodSeg:SetActive(period)
    scopeSeg:SetActive(scope)
    H.FitBar(periodSeg, scopeSeg, scopeLabel)
    tabSeg:SetActive(tab)
    local mine = tab == "undermine"
    leftPanel:SetShown(mine)
    rightPanel:SetShown(mine)
    groupPanel:SetShown(not mine)
    contentPanel:SetShown(not mine)
    if not mine then FillGroups() return end
    local ok, s = pcall(Crates.Summary, period, scope)
    if not ok or type(s) ~= "table" then return end
    FillCards(s)
    local sum = Erloes.Crates(period, scope)
    strip:Fill(sum, "crates")
    FillFinds(finds, s, nil, nil, sum)
    finds.empty:SetShown(s.opened == 0)
    FillLast(last, s, 64 + FillOffers(s) * ROW_H + 10)
end

view:SetScript("OnShow", function() Refresh() end)
view:SetScript("OnSizeChanged", function() if view:IsShown() then Refresh() end end)
Theme.OnChange(function() if view:IsShown() then Refresh() end end)

KUI.RegisterCrates(view, { periodSeg, scopeSeg, scopeLabel }, function() Refresh() end)
Crates.OnChange(function() if view:IsVisible() then Refresh() end end)

_G.GrindkeepCratesUI = {
    LoadView = LoadView,
    Refresh = function() Refresh() end,
    -- Nur fuer Tests
    _Strip = strip,
    _Cards = cards, _ItemRows = itemRows, _OfferRows = offerRows, _LastRows = lastRows, _CapRow = capRow,
    _GroupRows = groupRows, _Content = content, _ContentLast = contentLast, _GroupEmpty = groupEmpty,
    _SetTab = function(k) tab = k end, _Pick = function(k) picked[tab] = k end,
    _SetPeriod = function(k) period = k end, _SetScope = function(k) scope = k end,
}
