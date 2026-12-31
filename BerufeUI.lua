--[[
    Grindkeep - BerufeUI.lua (seit 1.14.0)

    Bereich "Berufe" im Hauptfenster (Daten: Berufe.lua), zwei Ansichten:
    - Rezepte: Lohnt sich das, Was fehlt mir mit Einkaufsliste, lange
      Abklingzeiten, dazu Platz fuer die besonderen Funktionen einzelner
      Berufe (Berufe.RegisterExtra; ohne Anmeldung unsichtbar)
    - Tagebuch: Hergestelltes mit Material, Wert und Gewinn, ungelernte
      Rezepte in Taschen und Bank
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local Farm = _G.GrindkeepFarm
local Berufe = _G.GrindkeepBerufe
local KUI = _G.GrindkeepKasseUI
local Kit = _G.GrindkeepCharUI
if not (Berufe and Kit and KUI and KUI._H) then return end
local H = KUI._H
local Label, GAP, PAD, Money = Kit.Label, Kit.GAP, Kit.PAD, Kit.Money
local GREEN, RED = Kit.GREEN, Kit.RED

local function Dim() return Theme.Color("textDim") end
local function QualityColor(q)
    local c = q and q ~= 1 and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c and c.r then return { c.r, c.g, c.b, 1 } end
    return Theme.Color("text")
end
local function ProfitColor(v) return v >= 0 and GREEN or RED end
-- "ca. 12g 30s", wenn nur ein Haendlerpreis bekannt ist
local function About(text, approx) return approx and string.format(L["BERUFE_ABOUT"], text) or text end

local view, period, scope, prof
local function LoadView() -- noch einmal bei ADDON_LOADED, siehe UI.ApplySavedSettings
    view = DB.GetSetting("berufeView") == "diary" and "diary" or "recipes"
    period = DB.GetSetting("berufePeriod")
    if period ~= "30" and period ~= "all" then period = "7" end
    scope = DB.GetSetting("berufeScope") == "me" and "me" or "all"
    prof = tostring(DB.GetSetting("berufeProf") or "all")
end
LoadView()
local selected, amount = nil, 1

local page
local LayoutRecipes, LayoutDiary -- Vorwaertsdeklaration

-- ============================================================
-- Leiste
-- ============================================================
local viewSeg, periodSeg, scopeSeg, profSeg, profCycle
local function Setter(key, apply)
    return function(value)
        apply(value)
        DB.SetSetting(key, value)
        page.offset = 0
        page:Refresh()
    end
end
local SetProf = Setter("berufeProf", function(v) prof = v end)

-- Die Berufe koennen sich aendern (Umschalten der Charaktere, neuer Beruf):
-- je Zusammensetzung einen eigenen Umschalter anlegen und wiederverwenden
local profSegs, profList = {}, {}
local function LayoutBar(width)
    viewSeg:SetActive(view)
    periodSeg:SetActive(period)
    periodSeg:SetShown(view == "diary")
    for _, s in pairs(profSegs) do s:Hide() end
    profCycle:Hide()
    local used = 2 + (tonumber(viewSeg:GetWidth()) or 0) + 14
    if view == "diary" then
        scopeSeg:Fit(width, used + (tonumber(periodSeg:GetWidth()) or 0))
        return
    end
    profList = { { key = "all", label = L["KASSE_ALL_SHORT"] } }
    local valid = prof == "all"
    for _, p in ipairs(Berufe.Professions(scope)) do
        profList[#profList + 1] = { key = tostring(p.line), label = p.name }
        if tostring(p.line) == prof then valid = true end
    end
    if not valid then prof = "all" end
    if #profList < 3 then prof = "all" scopeSeg:Fit(width, used) return end -- ein Beruf: nichts zu filtern
    local names = {}
    for _, p in ipairs(profList) do names[#names + 1] = p.key .. p.label end
    local id = table.concat(names, "/")
    if not profSegs[id] then
        profSegs[id] = H.MakeSegments(page.bar, profList, SetProf)
        profSegs[id]:SetPoint("LEFT", viewSeg, "RIGHT", 14, 0)
        if _G.GrindkeepStyle then _G.GrindkeepStyle.ApplyToFrame(profSegs[id]) end
    end
    profSeg = profSegs[id]
    local w = tonumber(profSeg:GetWidth()) or 0
    if used + w + 12 + 110 <= width then
        profSeg:Show()
        profSeg:SetActive(prof)
    else -- zu viele Berufe fuer die Leiste: ein Knopf, der sie der Reihe nach zeigt
        for _, p in ipairs(profList) do if p.key == prof then profCycle:SetLabel(p.label .. "  >") end end
        profCycle:Show()
        w = tonumber(profCycle:GetWidth()) or 0
    end
    scopeSeg:Fit(width, used + w)
end

page = Kit.Page("GrindkeepBerufeFrame", function(w, h)
    if view == "diary" then return LayoutDiary(w, h) end
    return LayoutRecipes(w, h)
end, LayoutBar)

viewSeg = H.MakeSegments(page.bar, { { key = "recipes", label = L["BERUFE_VIEW_RECIPES"] }, { key = "diary", label = L["BERUFE_VIEW_DIARY"] } },
    Setter("berufeView", function(v) view = v end))
viewSeg:SetPoint("LEFT", page.bar, "LEFT", 2, 0)
periodSeg = H.MakeSegments(page.bar, { { key = "7", label = L["UI_PERIOD_7"] }, { key = "30", label = L["UI_PERIOD_30"] }, { key = "all", label = L["UI_PERIOD_ALL"] } },
    Setter("berufePeriod", function(v) period = v end))
periodSeg:SetPoint("LEFT", viewSeg, "RIGHT", 14, 0)
scopeSeg = Kit.Scope(page.bar, function() return scope end, Setter("berufeScope", function(v) scope = v end))
profCycle = Kit.Button(page.bar, "", function()
    for i, p in ipairs(profList) do
        if p.key == prof then SetProf(profList[i % #profList + 1].key) return end
    end
end)
profCycle:SetPoint("LEFT", viewSeg, "RIGHT", 14, 0)

local recipes = CreateFrame("Frame", nil, page.canvas)
recipes:SetAllPoints(page.canvas)
local diary = CreateFrame("Frame", nil, page.canvas)
diary:SetAllPoints(page.canvas)
diary:Hide()

-- ============================================================
-- Lohnt sich das?
-- ============================================================
local worth = Kit.Panel(recipes, "BERUFE_WORTH")
local worthTable = Kit.Table(page, worth, {
    { key = "name", title = "BERUFE_COL_RECIPE", flex = 1, icon = true },
    { key = "prof", title = "BERUFE_COL_PROF", w = 86, pad = 6, from = 480 },
    { key = "cost", title = "BERUFE_COL_MATS", w = 70, align = "RIGHT", pad = 4 },
    { key = "value", title = "BERUFE_COL_SALE", w = 64, align = "RIGHT", pad = 4 },
    { key = "profit", title = "BERUFE_COL_PROFIT", w = 68, align = "RIGHT", pad = 4 },
    { key = "can", title = "BERUFE_COL_CAN", w = 50, align = "RIGHT", pad = 4 },
})
worthTable.onClick = function(e)
    if selected ~= e.id then selected, amount = e.id, 1 end
    page:Refresh()
end
worth.empty = Label(worth, "GameFontHighlightSmall", "textDim")
worth.empty:SetPoint("TOPLEFT", PAD, -34)
worth.empty:SetWordWrap(true)

local function FillWorth(list, rowH)
    local now = DB.Now()
    worthTable.head:SetShown(#list > 0)
    worth.empty:SetShown(#list == 0)
    worth.empty:SetWidth(worth.inner)
    worth.empty:SetText(L["BERUFE_NO_RECIPES"])
    worthTable:Fill(list, 28, 24, rowH, function(r, e)
        r:SetIcon(e.r.icon or (e.r.out and Berufe.ItemIcon(e.r.out)), nil)
        local q = e.r.out and select(2, Berufe.Item(e.r.out))
        H.SetDecor(r, 0, 0, q)
        if r.sel then r.sel:SetShown(e.id == selected) end
        -- Abklingzeit als kleines Schild hinter dem Namen
        if not r.tag then
            r.tag = CreateFrame("Frame", nil, r, "BackdropTemplate")
            r.tag:SetHeight(15)
            if r.tag.SetBackdrop then r.tag:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 }) end
            r.tag.text = Label(r.tag, "GameFontHighlightSmall", nil, "CENTER")
            r.tag.text:SetPoint("CENTER")
        end
        local cell = r.cells.name
        r:Set("name", e.name)
        local wait = e.cd and e.cd.ready and e.cd.ready - now
        r.tag:SetShown(wait ~= nil)
        if wait then
            local o = Kit.Orange()
            Kit.Fit(r.tag.text, cell.w - Kit.TextWidth(cell) - 18, Kit.TimeLeft(wait), Kit.TimeLeft(wait, true))
            r.tag.text:SetTextColor(unpack(wait <= 0 and GREEN or o))
            if r.tag.SetBackdropBorderColor then r.tag:SetBackdropBorderColor(unpack(wait <= 0 and GREEN or o)) end
            local tw = Kit.TextWidth(r.tag.text) + 10
            local room = math.max(30, cell.w - tw - 8)
            r.tag:SetWidth(tw)
            r.tag:ClearAllPoints()
            r.tag:SetPoint("LEFT", r, "LEFT", cell.x + math.min(room, Kit.TextWidth(cell)) + 8, 0)
            cell:SetWidth(room)
        end
        r:Set("prof", e.profName, Dim())
        r:Set("cost", e.cost and About(Money(e.cost), e.approx) or "?", not e.cost and Dim() or nil)
        r:Set("value", e.value and Money(e.value) or "?", not e.value and Dim() or nil)
        r:Set("profit", e.profit and Money(e.profit, true) or "?", e.profit and ProfitColor(e.profit) or Dim())
        r:Set("can", e.can and Kit.Number(e.can) or "-")
        local tip = { e.name, string.format(L["BERUFE_TIP_WHO"], Berufe.CharName(e.who.data), e.profName) }
        for _, m in ipairs(e.r.reag or {}) do
            local _, raw, vendor = Berufe.Price(m.id)
            tip[#tip + 1] = string.format("%d %s: %s", m.n, (Berufe.Item(m.id)), raw and About(Money(raw * m.n), vendor) or L["BERUFE_NO_PRICE"])
        end
        if e.approx then tip[#tip + 1] = L["BERUFE_TIP_APPROX"] end
        if e.unsure then tip[#tip + 1] = string.format(L["BERUFE_TIP_UNSURE"], (Berufe.Item(e.unsure))) end
        if not e.value then tip[#tip + 1] = L["BERUFE_TIP_NO_VALUE"]
        elseif e.vendor then tip[#tip + 1] = L["BERUFE_TIP_VENDOR"]
        else -- seit 1.15.0
            local d = _G.GrindkeepAuktion.Discount()
            if d.known then tip[#tip + 1] = string.format(L["BERUFE_TIP_DISCOUNT"], math.floor(d.value * 100 + 0.5)) end
            tip[#tip + 1] = _G.GrindkeepErloesUI.DiscountLine()
        end
        r.tip = tip
    end)
    worth:SetNote(worthTable:Hint() ~= "" and worthTable:Hint() or L["BERUFE_SORTED"])
    local cut = _G.GrindkeepAuktion.Discount()
    if Farm.HasAuctionator() and cut.known and cut.value > 0.005 then
        local p = math.floor(cut.value * 100 + 0.5)
        worth:SetFoot(string.format(L["BERUFE_WORTH_CUT"], p), string.format(L["BERUFE_WORTH_CUT_S"], p), L["BERUFE_WORTH_NOTE_XS"])
    elseif Farm.HasAuctionator() then worth:SetFoot(L["BERUFE_WORTH_NOTE"], L["BERUFE_WORTH_NOTE_S"], L["BERUFE_WORTH_NOTE_XS"])
    else worth:SetFoot(L["FARM_NO_AUCTIONATOR"]) end
end
worthTable.onScroll = function() worth:SetNote(worthTable:Hint()) end

-- ============================================================
-- Was fehlt mir? und Einkaufsliste
-- ============================================================
local miss = Kit.Panel(recipes, "BERUFE_MISSING")
miss.icon = miss:CreateTexture(nil, "ARTWORK")
miss.icon:SetSize(18, 18)
miss.icon:SetPoint("TOPLEFT", PAD, -32)
miss.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
miss.name = Label(miss, "GameFontHighlightSmall", "text")
miss.name:SetPoint("LEFT", miss.icon, "RIGHT", 8, 0)
local function SetAmount(n)
    amount = math.max(1, math.min(999, n))
    page:Refresh()
end
local function Step() return IsShiftKeyDown and IsShiftKeyDown() and 10 or 1 end
miss.plus = Kit.Button(miss, "+", function() SetAmount(amount + Step()) end)
miss.plus:SetPoint("TOPRIGHT", -PAD, -30)
miss.count = Label(miss, "GameFontHighlightSmall", "text", "CENTER")
miss.count:SetPoint("RIGHT", miss.plus, "LEFT", -4, 0)
miss.count:SetWidth(62)
miss.minus = Kit.Button(miss, "-", function() SetAmount(amount - Step()) end)
miss.minus:SetPoint("RIGHT", miss.count, "LEFT", -4, 0)
miss.hint = Label(miss, "GameFontHighlightSmall", "textDim")
miss.hint:SetPoint("TOPLEFT", PAD, -34)
miss.hint:SetWordWrap(true)
local missTable = Kit.Table(page, miss, {
    { key = "name", title = "BERUFE_COL_MAT", flex = 1 },
    { key = "need", title = "BERUFE_COL_NEED", w = 34, align = "RIGHT", pad = 2 },
    { key = "bag", title = "BERUFE_COL_BAG", w = 38, align = "RIGHT", pad = 2 },
    { key = "bank", title = "BERUFE_COL_BANK", w = 28, align = "RIGHT", pad = 2 },
    { key = "alts", title = "BERUFE_COL_ALTS", w = 37, align = "RIGHT", pad = 2 },
    { key = "guild", title = "BERUFE_COL_GUILD", w = 32, align = "RIGHT", pad = 2 },
    { key = "miss", title = "BERUFE_COL_MISS", w = 40, align = "RIGHT", pad = 2 },
})
-- Einkaufsliste: eigene Tafel ohne Rand innerhalb der Tafel
local shop = Kit.Panel(miss, "BERUFE_SHOP")
if shop.SetBackdrop then shop:SetBackdropColor(0, 0, 0, 0) shop:SetBackdropBorderColor(0, 0, 0, 0) end
Theme.OnChange(function() if shop.SetBackdropColor then shop:SetBackdropColor(0, 0, 0, 0) shop:SetBackdropBorderColor(0, 0, 0, 0) end end)
local shopTable = Kit.Table(page, shop, {
    { key = "name", flex = 1 },
    { key = "cost", w = 80, align = "RIGHT", pad = 4 },
})
shopTable.head:Hide()
shop.total = Label(shop, "GameFontHighlightSmall", "textDim")
local lastNeed
shop.add = Kit.Button(shop, L["BERUFE_ADD"], function() if selected then Berufe.AddPlan(selected, amount) page:Refresh() end end)
shop.copy = Kit.Button(shop, L["BERUFE_COPY"], function() if lastNeed then Kit.ShowCopy(page.frame, Berufe.ListText(lastNeed)) end end)
shop.clear = Kit.Button(shop, L["BERUFE_CLEAR"], function() Berufe.ClearPlans() page:Refresh() end)
-- An Auctionator (Entwurf, seit 1.15.0)
shop.send = Kit.Button(shop, L["MARKT_TO_AUCTIONATOR"], function() if lastNeed then _G.GrindkeepMarkt.ListFromNeed(lastNeed) end end)
shop.send:HookScript("OnEnter", function(self)
    local tip = _G.GrindkeepMarkt.ListTip()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(tip[1])
    GameTooltip:AddLine(tip[2], 1, 1, 1, true)
    GameTooltip:Show()
end)
shop.send:HookScript("OnLeave", function() GameTooltip:Hide() end)
shop.send:SetPoint("BOTTOMRIGHT", -PAD, 30)
shop.add:SetPoint("BOTTOMLEFT", PAD, 6)
shop.copy:SetPoint("LEFT", shop.add, "RIGHT", 6, 0)
shop.clear:SetPoint("LEFT", shop.copy, "RIGHT", 6, 0)

local function Zero(n) return n == 0 and Dim() or nil end
local function FillMissing(rowH)
    local r0 = selected and Berufe._Store().recipes[selected]
    miss.hint:SetShown(not r0)
    miss.hint:SetWidth(miss.inner)
    miss.hint:SetText(L["BERUFE_PICK"])
    for _, f in ipairs({ miss.icon, miss.name, miss.plus, miss.minus, miss.count, missTable.head }) do f:SetShown(r0 ~= nil) end
    local top, rowsN = 58, 0
    if r0 then
        miss.icon:SetTexture(r0.icon or (r0.out and Berufe.ItemIcon(r0.out)))
        miss.name:SetText(r0.name)
        miss.name:SetWidth(miss.inner - 26 - 132)
        miss.count:SetText(string.format(amount == 1 and L["BERUFE_TIMES1"] or L["BERUFE_TIMES"], amount))
    end
    local need = r0 and Berufe.Need({ [selected] = amount }) or { list = {}, cost = 0 }
    -- Mindestens 100 Pixel bleiben fuer die Einkaufsliste
    rowsN = math.max(1, math.min(#need.list, math.floor((miss.h - top - Kit.HEAD_H - 122) / rowH)))
    missTable:Fill(need.list, top, miss.h - top - Kit.HEAD_H - rowsN * rowH, rowH, function(r, m)
        r:Set("name", m.name, QualityColor(m.q))
        r:Set("need", Kit.Number(m.n))
        for _, k in ipairs({ "bag", "bank", "alts", "guild" }) do r:Set(k, Kit.Number(m.have[k]), Zero(m.have[k])) end
        r:Set("miss", m.missing > 0 and Kit.Number(m.missing) or L["BERUFE_NOTHING"], m.missing > 0 and Kit.Orange() or GREEN)
        r.tip = { m.name, string.format(L["BERUFE_TIP_HAVE"], Kit.Number(m.have.total)) }
        for i = 1, math.min(8, #m.have.who) do r.tip[#r.tip + 1] = m.have.who[i].name .. ": " .. Kit.Number(m.have.who[i].count) end
    end)
    miss:SetNote(missTable:Hint())

    -- Einkaufsliste: gespeicherte Vorhaben, sonst das gewaehlte Rezept
    local plans, count = Berufe.Plans(), 0
    for _ in pairs(plans) do count = count + 1 end
    if count > 0 then need = Berufe.Need(plans) end
    lastNeed = need
    local y = r0 and top + Kit.HEAD_H + rowsN * rowH + 2 or 62
    shop:SetShown(r0 ~= nil or count > 0)
    if not shop:IsShown() then miss:SetFoot("") return end
    local list = {}
    for _, m in ipairs(need.list) do if m.missing > 0 then list[#list + 1] = m end end
    shop:Place(0, y, miss.w, math.min(miss.h - y - 18, 28 + #list * 18 + 58))
    shop:SetNote(count > 0 and string.format(count == 1 and L["BERUFE_SHOP_N1"] or L["BERUFE_SHOP_N"], count) or L["BERUFE_SHOP_ONE"], "")
    shopTable:Fill(list, 28 - Kit.HEAD_H, 50, 18, function(r, m)
        local _, raw, vendor = Berufe.Price(m.id)
        r:Set("name", Kit.Number(m.missing) .. " " .. m.name)
        r:Set("cost", raw and About(Money(raw * m.missing), vendor) or "?", Dim())
    end)
    shop.total:ClearAllPoints()
    shop.total:SetPoint("BOTTOMLEFT", PAD, 34)
    shop.total:SetWidth(shop.inner)
    if #list == 0 then shop.total:SetText(L["BERUFE_SHOP_EMPTY"])
    else
        local more = #list > shopTable.fits and "  " .. string.format(L["BERUFE_SHOP_MORE"], #list) or ""
        shop.total:SetText(string.format(need.unknown and L["BERUFE_SHOP_COST_MIN"] or L["BERUFE_SHOP_COST"], Money(need.cost)) .. more)
    end
    local send = #list > 0 and _G.GrindkeepAuktion.Drafts()
    shop.send:SetShown(send)
    shop.total:SetWidth(shop.inner - (send and (tonumber(shop.send:GetWidth()) or 0) + 8 or 0))
    shop.add:SetShown(r0 ~= nil)
    shop.copy:ClearAllPoints()
    if r0 then shop.copy:SetPoint("LEFT", shop.add, "RIGHT", 6, 0) else shop.copy:SetPoint("BOTTOMLEFT", PAD, 6) end
    shop.copy:SetShown(#list > 0)
    shop.clear:SetShown(count > 0)
    shop.clear:ClearAllPoints()
    if #list > 0 then shop.clear:SetPoint("LEFT", shop.copy, "RIGHT", 6, 0) else shop.clear:SetPoint("LEFT", shop.add, "RIGHT", 6, 0) end
    miss:SetFoot(L["BERUFE_STAND_NOTE"], L["BERUFE_STAND_NOTE_S"])
end

-- ============================================================
-- Lange Abklingzeiten
-- ============================================================
local cds = Kit.Panel(recipes, "BERUFE_CDS")
local cdTable = Kit.Table(page, cds, {
    { key = "name", title = "BERUFE_COL_CD", flex = 1.2 },
    { key = "char", title = "BERUFE_COL_CHAR", flex = 1, pad = 6 },
    { key = "bar", bar = true, w = 80, pad = 8 },
    { key = "left", title = "BERUFE_COL_READY", w = 86, align = "RIGHT", pad = 6 },
})
local function FillCooldowns(rowH)
    local list = Berufe.Cooldowns()
    cdTable.head:SetShown(#list > 0)
    cdTable:Fill(list, 28, 24, rowH, function(r, e)
        local more = #e.more > 0 and string.format(" +%d", #e.more) or ""
        r:Set("name", e.name .. more)
        r:Set("char", Berufe.CharName(e.char.data) .. (e.prof and "  " .. Theme.Hex("textDim") .. e.prof .. "|r" or ""))
        r:Set("bar", e.share)
        local left = Kit.TimeLeft(e.left)
        r:Set("left", e.left > 0 and string.format(L["BERUFE_IN"], left) or left, e.left <= 0 and GREEN or nil)
        r.tip = { e.name }
        for _, n in ipairs(e.more) do r.tip[#r.tip + 1] = n end
        if #e.more > 0 then r.tip[#r.tip + 1] = L["BERUFE_CD_SHARED"] end
        if e.left > 0 then r.tip[#r.tip + 1] = string.format(L["BERUFE_CD_AT"], Kit.When(e.ready, true)) end
    end)
    local hint = cdTable:Hint()
    cds:SetNote(hint ~= "" and hint or L["BERUFE_CDS_ALL"])
    if #list == 0 then cds:SetFoot(L["BERUFE_CDS_NONE"], L["BERUFE_CDS_NONE_S"])
    elseif DB.GetSetting("berufeCdNotice") == false then cds:SetFoot(L["BERUFE_CDS_OFF"])
    else cds:SetFoot(L["BERUFE_CDS_NOTE"]) end
end

-- ============================================================
-- Platz fuer die besonderen Funktionen eines Berufs
-- ============================================================
-- Ohne angemeldete Funktion unsichtbar; "Was fehlt mir" fuellt den Platz.
local extra = Kit.Panel(recipes)
extra.body = CreateFrame("Frame", nil, extra)
extra.body:SetPoint("TOPLEFT", PAD, -28)
extra.body:SetPoint("BOTTOMRIGHT", -PAD, PAD)
extra:Hide()
local function CurrentExtra()
    local line = tonumber(prof)
    if not line and #profList == 2 then line = tonumber(profList[2].key) end -- nur ein Beruf: kein Filter noetig
    return line and Berufe.extras[line], line
end
local function FillExtra(e, line)
    for _, other in pairs(Berufe.extras) do if other.frame and other ~= e then other.frame:Hide() end end
    if not e.frame then
        e.frame = CreateFrame("Frame", nil, extra.body)
        e.frame:SetAllPoints(extra.body)
        local ok, refresh = pcall(e.build, e.frame)
        e.refresh = ok and refresh or nil
    end
    for _, p in ipairs(profList) do if p.key == tostring(line) then extra.title:SetText(e.title or p.label) end end
    e.frame:Show()
    if type(e.refresh) == "function" then pcall(e.refresh, e.frame) end
end

function LayoutRecipes(w, h)
    recipes:Show() diary:Hide()
    local dense = page.h < 520
    local rowH = dense and 20 or 23
    local list = Berufe.Recipes(scope, prof)
    local found = false
    for _, e in ipairs(list) do if e.id == selected then found = true end end
    if not found then selected, amount = list[1] and list[1].id or nil, 1 end
    local ex, line = CurrentExtra()
    local cdH = 28 + Kit.HEAD_H + (dense and 3 or 5) * rowH + 26
    local worthH = 28 + Kit.HEAD_H + 5 * rowH + 26
    local missH = 58 + Kit.HEAD_H + 3 * rowH + 28 + 3 * 18 + 50 + 20
    local lw = math.floor((w - GAP) * 0.56)
    local rw = w - GAP - lw
    local need = math.max(worthH + GAP + cdH, missH + (ex and cdH + GAP or 0))
    local H2 = math.max(h, need)
    worth:Place(0, 0, lw, H2 - cdH - GAP)
    cds:Place(0, H2 - cdH, lw, cdH)
    miss:Place(lw + GAP, 0, rw, ex and H2 - cdH - GAP or H2)
    if ex then extra:Place(lw + GAP, H2 - cdH, rw, cdH) end
    extra:SetShown(ex ~= nil)
    FillWorth(list, rowH)
    FillMissing(rowH)
    FillCooldowns(rowH)
    if ex then FillExtra(ex, line) end
    return need
end

-- ============================================================
-- Tagebuch
-- ============================================================
local cards = {}
for i = 1, 4 do cards[i] = Kit.Card(diary) end
local log = Kit.Panel(diary, "BERUFE_DIARY")
local logTable = Kit.Table(page, log, {
    { key = "when", title = "BERUFE_COL_WHEN", w = 82 },
    { key = "made", title = "BERUFE_COL_MADE", flex = 1, icon = true, pad = 6 },
    { key = "used", title = "BERUFE_COL_USED", flex = 1.1, pad = 8, from = 560 },
    { key = "cost", title = "BERUFE_COL_MATS", w = 76, align = "RIGHT", pad = 6 },
    { key = "value", title = "BERUFE_COL_VALUE", w = 70, align = "RIGHT", pad = 6 },
    { key = "profit", title = "BERUFE_COL_PROFIT", w = 74, align = "RIGHT", pad = 6 },
})
local function UsedText(e, sep)
    local list = {}
    for _, m in ipairs(e.r.reag or {}) do list[#list + 1] = Kit.Number(m.n * e.d.n) .. " " .. (Berufe.Item(m.id)) end
    return table.concat(list, sep or ", ")
end
local function FillLog(d, rowH)
    local open = d.open > 0 and string.format(d.open == 1 and L["BERUFE_OPEN1"] or L["BERUFE_OPEN"], d.open) or nil
    local known = #d.list > d.open
    cards[1]:Fill({ label = L["BERUFE_CARD_MADE"], value = string.format(L["BERUFE_PIECES"], Kit.Number(d.made)),
        sub = string.format(d.kinds == 1 and L["BERUFE_KINDS1"] or L["BERUFE_KINDS"], d.kinds) })
    cards[2]:Fill({ label = L["BERUFE_CARD_MATS"], value = known and Money(d.cost) or "-", sub = { open or L["BERUFE_CARD_MATS_SUB"], open or L["BERUFE_CARD_MATS_SUB_S"] } })
    cards[3]:Fill({ label = L["BERUFE_CARD_VALUE"], value = known and Money(d.value) or "-", sub = open or L["BERUFE_CARD_VALUE_SUB"] })
    cards[4]:Fill({ label = L["BERUFE_CARD_PROFIT"], value = known and Money(d.profit, true) or "-", color = known and ProfitColor(d.profit) or nil,
        sub = open or L["BERUFE_CARD_PROFIT_SUB"] })
    logTable:Fill(d.list, 28, 24, rowH, function(r, e)
        r:Set("when", Kit.When(e.d.t), Dim())
        r:SetIcon(e.r.icon or (e.r.out and Berufe.ItemIcon(e.r.out)), e.r.out and select(2, Berufe.Item(e.r.out)))
        r:Set("made", Kit.Number(e.d.made) .. " " .. e.r.name)
        r:Set("used", UsedText(e), Dim())
        r:Set("cost", e.d.cost and About(Money(e.d.cost), e.d.approx) or "?", not e.d.cost and Dim() or nil)
        r:Set("value", e.d.value and Money(e.d.value) or "?", not e.d.value and Dim() or nil)
        r:Set("profit", e.profit and Money(e.profit, true) or "?", e.profit and ProfitColor(e.profit) or Dim())
        r.tip = { e.r.name, Berufe.CharName(e.char.data) .. ", " .. Kit.When(e.d.t, true), string.format(L["BERUFE_TIP_USED"], UsedText(e)) }
        if e.d.guess then r.tip[#r.tip + 1] = L["BERUFE_TIP_GUESS"] end
        if e.d.approx then r.tip[#r.tip + 1] = L["BERUFE_TIP_APPROX"] end
        if e.d.unsure then r.tip[#r.tip + 1] = string.format(L["BERUFE_TIP_UNSURE"], (Berufe.Item(e.d.unsure))) end
    end)
    logTable.head:SetShown(#d.list > 0)
    log:SetNote(logTable:Hint())
    if #d.list == 0 then log:SetFoot(L["BERUFE_DIARY_NONE"], L["BERUFE_DIARY_NONE_S"]) else log:SetFoot(L["BERUFE_DIARY_NOTE"], L["BERUFE_DIARY_NOTE_S"]) end
end
logTable.onScroll = function() log:SetNote(logTable:Hint()) end

local books = Kit.Panel(diary, "BERUFE_BOOKS")
local bookTable = Kit.Table(page, books, {
    { key = "name", title = "BERUFE_COL_RECIPE", flex = 1.2, icon = true },
    { key = "where", title = "BERUFE_COL_WHERE", flex = 0.7, pad = 8 },
    { key = "who", title = "BERUFE_COL_WHO", flex = 1.1, align = "RIGHT", pad = 8 },
})
local function FillBooks(rowH)
    local list = Berufe.Books(scope)
    bookTable.head:SetShown(#list > 0)
    bookTable:Fill(list, 28, 24, rowH, function(r, b)
        r:SetIcon(Berufe.ItemIcon(b.id), b.q)
        r:Set("name", b.name)
        local first = b.places[1]
        local where = L[first.part == "bank" and "BERUFE_IN_BANK" or "BERUFE_IN_BAGS"]
        if not first.char.me then where = Berufe.CharName(first.char.data) .. ", " .. where end
        r:Set("where", where .. (#b.places > 1 and " +" .. (#b.places - 1) or ""), Dim())
        local w = b.who[1]
        local names, n = {}, 0
        for _, x in ipairs(b.who) do if x.state == b.state then n = n + 1 names[#names + 1] = Berufe.CharName(x.char.data) end end
        if b.state == "can" then
            r:Set("who", n == 1 and string.format(L["BERUFE_BOOK_CAN"], names[1]) or string.format(L["BERUFE_BOOK_CAN_N"], names[1], n - 1), GREEN)
        elseif b.state == "soon" then
            r:Set("who", string.format(L["BERUFE_BOOK_SOON"], Berufe.CharName(w.char.data), w.prof or "", w.rank, b.skill), Kit.Orange())
        elseif b.state == "known" then r:Set("who", string.format(L["BERUFE_BOOK_KNOWN"], table.concat(names, ", ")), Dim())
        else r:Set("who", L["BERUFE_BOOK_NOBODY"], Dim()) end
        r.tip = { b.name }
        if b.skill then r.tip[#r.tip + 1] = string.format(L["BERUFE_BOOK_SKILL"], b.skill) end
        for i = 1, math.min(8, #b.who) do
            local x = b.who[i]
            r.tip[#r.tip + 1] = string.format("%s: %s %d", Berufe.CharName(x.char.data), L["BERUFE_BOOK_ST_" .. x.state:upper()], x.rank)
            if x.state == "can" and x.char.data.knows[b.id] == nil then r.tip[#r.tip] = r.tip[#r.tip] .. " " .. L["BERUFE_BOOK_UNSURE"] end
        end
    end)
    local hint = bookTable:Hint()
    books:SetNote(hint ~= "" and hint or L["BERUFE_BOOKS_WHERE"])
    if #list == 0 then books:SetFoot(L["BERUFE_BOOKS_NONE"]) else books:SetFoot(L["BERUFE_BOOKS_NOTE"], L["BERUFE_BOOKS_NOTE_S"]) end
end
bookTable.onScroll = function() books:SetNote(bookTable:Hint()) end

function LayoutDiary(w, h)
    recipes:Hide() diary:Show()
    local dense = page.h < 520
    local rowH = dense and 20 or 23
    Kit.SpreadCards(cards, 0, w)
    local bookH = 28 + Kit.HEAD_H + (dense and 3 or 4) * rowH + 26
    local logH = 28 + Kit.HEAD_H + 5 * rowH + 26
    local y = Kit.CARD_H + GAP
    local need = y + logH + GAP + bookH
    logH = math.max(logH, h - y - GAP - bookH)
    log:Place(0, y, w, logH)
    books:Place(0, y + logH + GAP, w, bookH)
    FillLog(Berufe.Diary(scope, period), rowH)
    FillBooks(rowH)
    return need
end

Berufe.OnChange(page.Later)

_G.GrindkeepBerufeUI = {
    LoadView = LoadView,
    Frame = page.frame,
    Embed = page.Embed,
    Refresh = function() page:Refresh() end,
    SetBarShown = function(on) page:SetBarShown(on) end,
    -- Nur fuer Tests
    _Page = page, _Worth = worthTable, _Missing = missTable, _Shop = shopTable, _ShopPanel = shop, _Cooldowns = cdTable, _Log = logTable,
    _Books = bookTable, _Cards = cards, _Extra = extra, _Miss = miss,
    _SetView = Setter("berufeView", function(v) view = v end), _SetScope = Setter("berufeScope", function(v) scope = v end),
    _SetPeriod = Setter("berufePeriod", function(v) period = v end), _SetProf = SetProf,
    _Select = function(id, n) selected, amount = id, n or 1 page:Refresh() end,
    _Selected = function() return selected, amount, prof end,
}
