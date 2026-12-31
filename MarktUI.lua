--[[
    Grindkeep - MarktUI.lua (seit 1.15.0)

    - "Entzaubern oder verkaufen?" im Bereich Berufe bei Verzauberkunst
    - Ansicht "Auktionshaus" in "Meine Kasse" mit Verkaufsliste und
      Preisverlauf. Das ist ein Entwurf: sichtbar nur mit dem Schalter
      "Entwuerfe zeigen" in den Optionen.
]]

local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local KUI = _G.GrindkeepKasseUI
local Kit = _G.GrindkeepCharUI
local Berufe = _G.GrindkeepBerufe
local Auktion = _G.GrindkeepAuktion
local Markt = _G.GrindkeepMarkt
if not (Theme and KUI and KUI._H and Kit and Markt) then return end
local H = KUI._H
local GAP, PAD, Label, Money = Kit.GAP, Kit.PAD, Kit.Label, Kit.Money

local function Dim() return Theme.Color("textDim") end
local function QualityColor(q)
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c and c.r then return { c.r, c.g, c.b, 1 } end
    return Theme.Color("text")
end
local noPage = { Wheel = function() end } -- diese Tafeln stehen nicht auf einer verschiebbaren Seite

-- ============================================================
-- Entzaubern oder verkaufen? (Berufe, Verzauberkunst)
-- ============================================================
local WORD = { de = "DISENCHANT_DE", ah = "DISENCHANT_AH", vendor = "DISENCHANT_VENDOR" }
local dis
Berufe.RegisterExtra(333, function(frame)
    local panel = Kit.Panel(frame)
    if panel.SetBackdrop then panel:SetBackdropColor(0, 0, 0, 0) panel:SetBackdropBorderColor(0, 0, 0, 0) end
    local tab = Kit.Table(noPage, panel, {
        { key = "name", title = "DISENCHANT_ITEM", flex = 1, icon = true },
        { key = "sell", title = "DISENCHANT_SELL", w = 64, align = "RIGHT", pad = 4 },
        { key = "de", title = "DISENCHANT_VALUE", w = 66, align = "RIGHT", pad = 4 },
        { key = "better", title = "DISENCHANT_BETTER", w = 62, align = "RIGHT", pad = 4 },
    })
    local empty = Label(panel, "GameFontHighlightSmall", "textDim")
    empty:SetPoint("TOPLEFT", PAD, -4)
    empty:SetWordWrap(true)
    dis = { panel = panel, table = tab, empty = empty }
    return function(self)
        local w, h = tonumber(self:GetWidth()) or 0, tonumber(self:GetHeight()) or 0
        if w < 50 or h < 30 then return end
        if panel.SetBackdropColor then panel:SetBackdropColor(0, 0, 0, 0) panel:SetBackdropBorderColor(0, 0, 0, 0) end
        panel:Place(-PAD, 0, w + PAD * 2, h)
        local has = Auktion.Has("GetDisenchantPriceByItemLink")
        local list = has and Markt.Disenchant() or {}
        empty:SetShown(#list == 0)
        empty:SetWidth(panel.inner)
        empty:SetText(L[has and "DISENCHANT_EMPTY" or "DISENCHANT_NO_AUCTIONATOR"])
        tab.head:SetShown(#list > 0)
        tab:Fill(list, 0, 0, 20, function(r, e)
            r:SetIcon(Berufe.ItemIcon(e.id), e.q)
            r:Set("name", e.name, QualityColor(e.q))
            r:Set("sell", (e.sell and not e.noPrice) and Money(e.sell) or "?", (not e.sell or e.noPrice or e.better == "de") and Dim() or nil)
            r:Set("de", e.de and Money(e.de) or "?", e.better ~= "de" and Dim() or nil)
            r:Set("better", e.better and L[WORD[e.better]] or "?", e.better == "de" and Kit.Orange() or (e.better and Kit.GREEN or Dim()))
            local tip = { e.name, L["DISENCHANT_TIP"] }
            if e.bound then tip[#tip + 1] = L["DISENCHANT_TIP_BOUND"] end
            if not e.de then tip[#tip + 1] = L["DISENCHANT_TIP_MISSING"] end
            if e.noPrice then tip[#tip + 1] = L["DISENCHANT_TIP_NOPRICE"] end
            tip[#tip + 1] = _G.GrindkeepErloesUI.DiscountLine()
            r.tip = tip
        end)
    end
end, L["DISENCHANT_TITLE"])

-- ============================================================
-- Ansicht "Auktionshaus" (Entwurf)
-- ============================================================
local view = CreateFrame("Frame", nil, KUI.Frame)
view:SetAllPoints(KUI.Frame)
view:Hide()
local barText = H.Text(KUI.Bar, "GameFontHighlightSmall", "textDim")
barText:SetPoint("LEFT", KUI.Bar, "LEFT", 4, 0)
barText:SetText(L["MARKT_DRAFT"])

local Refresh
local picked -- { id, name }

local sell = Kit.Panel(view, "MARKT_SELL")
local sellTable = Kit.Table(noPage, sell, {
    { key = "name", title = "MARKT_COL_ITEM", flex = 1, icon = true },
    { key = "n", title = "MARKT_COL_N", w = 46, align = "RIGHT", pad = 4 },
    { key = "trend", title = "MARKT_COL_TREND", w = 62, align = "RIGHT", pad = 6 },
    { key = "where", title = "MARKT_COL_WHERE", w = 54, align = "RIGHT", pad = 6 },
    { key = "value", title = "MARKT_COL_EXPECTED", w = 78, align = "RIGHT", pad = 6 },
})
sellTable.onClick = function(e) picked = e Refresh() end
local sellEmpty = Label(sell, "GameFontHighlightSmall", "textDim")
sellEmpty:SetPoint("TOPLEFT", PAD, -34)
sellEmpty:SetWordWrap(true)
local total = Label(sell, "GameFontHighlight", "money")
total:SetPoint("BOTTOMLEFT", PAD, 24)

local STATE = {
    high = { "MARKT_HIGH", function() return Kit.Orange() end },
    low = { "MARKT_LOW", function() return Kit.GREEN end },
    normal = { "MARKT_NORMAL", Dim },
}

local function FillSell()
    local r = Markt.SellList()
    local found
    for _, e in ipairs(r.list) do if picked and e.id == picked.id and e.name == picked.name then found = e end end
    picked = found or r.list[1]
    sellEmpty:SetShown(#r.list == 0)
    sellEmpty:SetWidth(sell.inner)
    sellEmpty:SetText(L["MARKT_EMPTY"])
    sellTable.head:SetShown(#r.list > 0)
    sellTable:Fill(r.list, 28, 42, 22, function(row, e)
        row:SetIcon(Berufe.ItemIcon(e.id), e.q)
        row.sel:SetShown(e == picked)
        row:Set("name", e.name, QualityColor(e.q))
        row:Set("n", Kit.Number(e.n))
        local st = STATE[Auktion.Trend(e.id).state]
        row:Set("trend", st and L[st[1]] or "-", st and st[2]() or Dim())
        row:Set("where", L[e.where == "ah" and "MARKT_AH" or "MARKT_VENDOR"], Dim())
        row:Set("value", Money(e.value), Theme.Color("money"))
        local tip = { e.name }
        if e.price then tip[#tip + 1] = string.format(L["MARKT_TIP_AH"], Money(e.price), Money(Auktion.Expected(e.price, "ah"))) end
        if e.vendor then tip[#tip + 1] = string.format(L["MARKT_TIP_VENDOR"], Money(e.vendor)) end
        if e.price then tip[#tip + 1] = _G.GrindkeepErloesUI.DiscountLine() end
        tip[#tip + 1] = L["MARKT_TIP_CLICK"]
        row.tip = tip
    end)
    sell:SetNote(sellTable:Hint())
    total:SetShown(#r.list > 0)
    total:SetWidth(sell.inner)
    total:SetText(string.format(L["MARKT_TOTAL"], Money(r.total)))
    if not Auktion.Has() then sell:SetFoot(L["MARKT_NO_AUCTIONATOR"])
    elseif not r.recipes then sell:SetFoot(L["MARKT_NO_RECIPES"], L["MARKT_NO_RECIPES_S"])
    else sell:SetFoot(string.format(L["MARKT_LEFT_OUT"], r.bound, r.mats)) end
end
sellTable.onScroll = function() sell:SetNote(sellTable:Hint()) end

-- ---------- Preisverlauf ----------
local hist = Kit.Panel(view, "MARKT_HISTORY")
local histIcon = hist:CreateTexture(nil, "ARTWORK")
histIcon:SetSize(18, 18)
histIcon:SetPoint("TOPLEFT", PAD, -32)
histIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
local histName = Label(hist, "GameFontHighlight", "text")
histName:SetPoint("LEFT", histIcon, "RIGHT", 8, 0)
local verdict = Label(hist, "GameFontHighlight", "text")
verdict:SetPoint("TOPLEFT", PAD, -58)
local nowText = Label(hist, "GameFontHighlightSmall", "textDim")
nowText:SetPoint("TOPLEFT", PAD, -76)
local pick = Label(hist, "GameFontHighlightSmall", "textDim")
pick:SetPoint("TOPLEFT", PAD, -34)
pick:SetText(L["MARKT_PICK"])

local DAYS = Auktion.DAYS
local chart = CreateFrame("Frame", nil, hist)
chart:SetPoint("TOPLEFT", PAD, -98)
chart:SetPoint("BOTTOMRIGHT", -PAD, 26)
local base = chart:CreateTexture(nil, "ARTWORK")
base:SetHeight(1)
base:SetPoint("BOTTOMLEFT", 0, 16)
base:SetPoint("BOTTOMRIGHT", 0, 16)
Theme.Tint(base, "line")
local usual = chart:CreateTexture(nil, "OVERLAY")
usual:SetHeight(1)
usual:SetColorTexture(1, 1, 1, 0.45)
local usualText = Label(chart, "GameFontDisableSmall", "textDim", "CENTER")
usualText:SetPoint("BOTTOM", 0, 0)
usualText:SetText(L["MARKT_USUAL"])
local first = Label(chart, "GameFontDisableSmall", "textDim")
first:SetPoint("BOTTOMLEFT", 0, 0)
first:SetText(string.format(L["MARKT_DAYS_AGO"], DAYS - 1))
local today = Label(chart, "GameFontDisableSmall", "textDim", "RIGHT")
today:SetPoint("BOTTOMRIGHT", 0, 0)
today:SetText(L["KASSE_TODAY"])
local bars = {}
for i = 1, DAYS do
    local b = CreateFrame("Frame", nil, chart)
    b.fill = b:CreateTexture(nil, "ARTWORK")
    H.Tooltip(b, function(self) return self.tip end)
    bars[i] = b
end

local function FillHistory()
    local e = picked
    pick:SetShown(not e)
    for _, f in ipairs({ histIcon, histName, verdict, nowText, chart }) do f:SetShown(e ~= nil) end
    if not e then hist:SetFoot("") return end
    histIcon:SetTexture(Berufe.ItemIcon(e.id))
    histName:SetWidth(hist.inner - 26)
    histName:SetText(e.name)
    histName:SetTextColor(unpack(QualityColor(e.q)))
    local t = Auktion.Trend(e.id)
    verdict:SetWidth(hist.inner)
    nowText:SetWidth(hist.inner)
    local percent = t.diff and math.floor(math.abs(t.diff) * 100 + 0.5)
    local word, color
    if t.state == "high" then word, color = string.format(L["MARKT_IS_HIGH"], percent), Kit.Orange()
    elseif t.state == "low" then word, color = string.format(L["MARKT_IS_LOW"], percent), Kit.GREEN
    elseif t.state == "normal" then word = L["MARKT_IS_NORMAL"]
    elseif t.state == "few" then word, color = string.format(L["MARKT_IS_FEW"], t.days, Auktion.TREND_DAYS), Dim()
    else word, color = L["MARKT_IS_NONE"], Dim() end
    verdict:SetText(word)
    verdict:SetTextColor(unpack(color or Theme.Color("text")))
    if t.now and t.usual then nowText:SetText(string.format(L["MARKT_NOW"], Money(t.now), Money(t.usual)))
    else nowText:SetText(t.now and string.format(L["MARKT_NOW_ONLY"], Money(t.now)) or "") end
    if t.usual then hist:SetFoot(string.format(L["MARKT_BASIS"], t.days), string.format(L["MARKT_BASIS_S"], t.days)) else hist:SetFoot("") end

    -- Saeulen ab null, damit die Hoehen das Verhaeltnis zeigen
    local W, plotH = hist.inner, hist.h - 98 - 26 - 16 - 14
    local byAgo, most = {}, t.usual or 0
    for _, d in ipairs(t.list) do
        if d.ago < DAYS then
            byAgo[d.ago] = d
            most = math.max(most, (d.min + d.max) / 2)
        end
    end
    chart:SetShown(next(byAgo) ~= nil and plotH >= 30)
    if not chart:IsShown() then return end
    local slot = W / DAYS
    for i, b in ipairs(bars) do
        local d = byAgo[DAYS - i]
        b:SetShown(d ~= nil)
        if d then
            local mid = (d.min + d.max) / 2
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", (i - 1) * slot, 16)
            b:SetSize(slot, plotH)
            b.fill:ClearAllPoints()
            b.fill:SetPoint("BOTTOM", b, "BOTTOM", 0, 0)
            b.fill:SetSize(math.max(3, slot * 0.6), math.max(1, plotH * mid / most))
            local newest = d == t.list[#t.list]
            Theme.Gradient(b.fill, "VERTICAL", newest and Theme.Accent() or Theme.Color("barBottom"), Theme.Color(newest and "barNowTop" or "barTop"))
            b.tip = { d.ago == 0 and L["KASSE_TODAY"] or string.format(L["MARKT_DAYS_AGO"], d.ago),
                d.min == d.max and string.format(L["MARKT_BAR_TIP_ONE"], Money(d.max)) or string.format(L["MARKT_BAR_TIP"], Money(d.min), Money(d.max)) }
        end
    end
    usual:SetShown(t.usual ~= nil)
    usualText:SetShown(t.usual ~= nil)
    if t.usual then
        local y = 16 + plotH * t.usual / most
        usual:ClearAllPoints()
        usual:SetPoint("BOTTOMLEFT", 0, y)
        usual:SetPoint("BOTTOMRIGHT", 0, y)
    end
end

function Refresh()
    if not view:IsShown() then return end
    local w, h = tonumber(view:GetWidth()) or 0, tonumber(view:GetHeight()) or 0
    if w < 100 or h < 100 then return end
    local lw = math.floor((w - GAP) * 0.58)
    sell:Place(0, 0, lw, h)
    hist:Place(lw + GAP, 0, w - GAP - lw, h)
    FillSell()
    FillHistory()
end

view:SetScript("OnShow", function() Refresh() end)
view:SetScript("OnSizeChanged", function() Refresh() end)
Theme.OnChange(function() Refresh() end)
KUI.RegisterMarket(view, { barText }, function() Refresh() end)

local waiting = false
local events = CreateFrame("Frame")
pcall(events.RegisterEvent, events, "BAG_UPDATE_DELAYED")
events:SetScript("OnEvent", function()
    if waiting or not view:IsVisible() then return end
    waiting = true
    local function run() waiting = false Refresh() end
    if C_Timer and C_Timer.After then C_Timer.After(0.5, run) else run() end
end)

_G.GrindkeepMarktUI = {
    -- Schalter in den Optionen umgelegt
    Apply = function()
        if not Auktion.Drafts() and KUI.Mode() == "market" then KUI.SetMode("gold") end
        if _G.GrindkeepUI and _G.GrindkeepUI.LayoutHeaderButtons then _G.GrindkeepUI.LayoutHeaderButtons() end
        KUI.Refresh()
        if _G.GrindkeepBerufeUI then _G.GrindkeepBerufeUI.Refresh() end
        if _G.GrindkeepCollectUI then _G.GrindkeepCollectUI.Refresh() end
    end,
    Refresh = function() Refresh() end,
    -- Nur fuer Tests
    _Sell = sellTable, _SellPanel = sell, _Total = total, _Verdict = verdict, _Now = nowText, _Bars = bars, _Usual = usual, _Dis = function() return dis end,
    _Pick = function(e) picked = e Refresh() end,
}
