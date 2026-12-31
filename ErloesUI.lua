--[[
    Grindkeep - ErloesUI.lua (seit 1.15.0)

    Der Streifen mit den drei Zahlen aus Erloes.lua, gleich in Kisten,
    Farmen und Wochenbilanz: Marktpreis, erwarteter Erloes, wirklich
    erhalten, dazu wie viel noch nicht verkauft ist.
]]

local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local Auktion = _G.GrindkeepAuktion
local KUI = _G.GrindkeepKasseUI
if not (Theme and KUI and KUI._H) then return end
local H = KUI._H
local Text, Coins, Thousands = H.Text, H.Coins, H.Thousands

local UI = {}
_G.GrindkeepErloesUI = UI

UI.HEIGHT, UI.HERO_HEIGHT = 36, 52

-- Erste Fassung, die in die Breite passt; sonst die letzte
local function Fit(fs, width, ...)
    local n = select("#", ...)
    for i = 1, n do
        local s = select(i, ...)
        if s then
            fs:SetText(s)
            local w = tonumber(fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()) or tonumber(fs:GetStringWidth()) or 0
            if w <= width then return end
        end
    end
end

local function Percent(v) return math.floor((v or 0) * 100 + 0.5) end

-- Worauf der Abschlag beruht, eine Zeile fuer den Tooltip
function UI.DiscountLine()
    if not Auktion.Has() then return L["ERLOES_TIP_NO_AUCTIONATOR"] end
    local d = Auktion.Discount()
    if not d.known then return string.format(L["ERLOES_DISCOUNT_NONE"], d.n, Auktion.DAYS, d.need) end
    return string.format(L["ERLOES_DISCOUNT"], Percent(d.value), d.n, d.items, date("%d.%m.", d.from), date("%d.%m.", d.to))
end

-- Zeilen fuer einen einzelnen Gegenstand an einen Tooltip haengen
function UI.ItemTip(tip, s, id, soldKey)
    local e = s and s.byId[id]
    if not e then return end
    if e.market > 0 and not soldKey then
        tip[#tip + 1] = string.format(L["ERLOES_ROW_MARKET"], Coins(e.market, true), Coins(e.expected, true))
    end
    if not s.chests then
        tip[#tip + 1] = string.format(L[soldKey or "ERLOES_ROW_SOLD"], Thousands(e.soldN), Thousands(e.n), Coins(e.got, true))
    end
end

function UI.Strip(parent)
    local strip = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    Theme.Skin(strip, "panel")
    strip:SetHeight(UI.HEIGHT)
    strip.cols = {}
    for i = 1, 4 do
        local c = CreateFrame("Frame", nil, strip)
        c.label = Text(c, "GameFontDisableSmall", "textDim")
        c.value = Text(c, "GameFontHighlight", "text")
        c.sub = Text(c, "GameFontDisableSmall", "textDim")
        for _, fs in ipairs({ c.label, c.value, c.sub }) do
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
        end
        c.label:SetPoint("TOPLEFT", 10, -5)
        c.value:SetPoint("TOPLEFT", 10, -18)
        c.sub:SetPoint("TOPLEFT", 10, -35)
        if i > 1 then
            c.line = c:CreateTexture(nil, "ARTWORK")
            c.line:SetWidth(1)
            c.line:SetPoint("TOPLEFT", 0, -7)
            c.line:SetPoint("BOTTOMLEFT", 0, 7)
            c.line:SetColorTexture(1, 1, 1, 0.08)
        end
        H.Tooltip(c, function(self) return self.tip end)
        strip.cols[i] = c
    end
    strip.cols[1].label:SetText(L["ERLOES_MARKET"])
    strip.cols[2].label:SetText(L["ERLOES_EXPECTED"])
    strip.cols[3].label:SetText(L["ERLOES_GOT"])
    strip.cols[4].label:SetText(L["ERLOES_OPEN"])

    function strip:SetHero(on)
        self.hero = on
        self:SetHeight(on and UI.HERO_HEIGHT or UI.HEIGHT)
        for _, c in ipairs(self.cols) do c.sub:SetShown(on) end
    end

    -- kind: "crates", "run", "now", "week"; rest = Beute der Woche ohne Kiste oder Runde
    function strip:Fill(s, kind, rest)
        local width = tonumber(self:GetWidth()) or 0
        local cw = width / 4
        for i, c in ipairs(self.cols) do
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", self, "TOPLEFT", (i - 1) * cw, 0)
            c:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", (i - 1) * cw, 0)
            c:SetWidth(math.max(1, cw))
            for _, fs in ipairs({ c.label, c.value, c.sub }) do fs:SetWidth(math.max(1, cw - 16)) end
        end
        local room = math.max(1, cw - 16)
        local market, expected, got, open = unpack(self.cols)
        local text, dim = Theme.Color("text"), Theme.Color("textDim")
        local has = Auktion.Has()
        local d = Auktion.Discount()

        -- Marktpreis, dazu das Alter der Preise oder der Hinweis auf Auctionator
        local age = has and s.n > 0 and Auktion.ScanAge(s.ids) or nil
        self.age = age
        local old = age and age >= Auktion.OLD_DAYS
        if not has then Fit(market.label, room, L["ERLOES_VENDOR"], L["ERLOES_NO_AUCTIONATOR_S"])
        elseif old and age >= Auktion.UNKNOWN_AGE then Fit(market.label, room, L["ERLOES_MARKET_OLD"], L["ERLOES_MARKET_OLD_S"])
        elseif old then Fit(market.label, room, string.format(L["ERLOES_MARKET_AGE"], age), string.format(L["ERLOES_MARKET_AGE_S"], age))
        else market.label:SetText(L["ERLOES_MARKET"]) end
        market.label:SetTextColor(unpack((old or not has) and Theme.Color("money") or dim))
        market.value:SetText(s.market > 0 and Coins(s.market) or "-")
        local when = L["ERLOES_SUB_" .. kind:upper()]
        if s.late > 0 and s.n > 0 then
            Fit(market.sub, room, string.format(L["ERLOES_SUB_LATE"], Thousands(s.late), Thousands(s.n)), L["ERLOES_SUB_LATE_S"])
        else Fit(market.sub, room, when, "") end
        local tip = { L[has and "ERLOES_MARKET" or "ERLOES_VENDOR_S"] }
        if has then tip[2] = L["ERLOES_TIP_" .. kind:upper()] else tip[2] = L["ERLOES_TIP_NO_AUCTIONATOR"] end
        if s.late > 0 then tip[#tip + 1] = string.format(L["ERLOES_TIP_LATE"], Thousands(s.late)) end
        if has and s.vendor > 0 then tip[#tip + 1] = string.format(L["ERLOES_TIP_VENDOR"], Thousands(s.vendor)) end
        if s.noPrice > 0 then tip[#tip + 1] = string.format(L["ERLOES_TIP_NOPRICE"], Thousands(s.noPrice)) end
        if (rest or 0) > 0 then tip[#tip + 1] = string.format(L["ERLOES_TIP_WEEK_REST"], Thousands(rest)) end
        if old then
            tip[#tip + 1] = age >= Auktion.UNKNOWN_AGE and L["ERLOES_TIP_AGE_OLD"] or string.format(L["ERLOES_TIP_AGE"], age)
        end
        tip[#tip + 1] = L["ERLOES_TIP_GOLD"]
        market.tip = tip

        -- Erwartet
        expected.value:SetText(s.expected > 0 and Coins(s.expected) or "-")
        if not has then Fit(expected.sub, room, L["ERLOES_SUB_NONE"], "")
        elseif d.known then Fit(expected.sub, room, string.format(L["ERLOES_SUB_CUT"], Percent(d.value)), string.format(L["ERLOES_SUB_CUT_S"], Percent(d.value)))
        else Fit(expected.sub, room, L["ERLOES_SUB_NOCUT"], L["ERLOES_SUB_NOCUT_S"]) end
        expected.tip = has and { L["ERLOES_EXPECTED"], L["ERLOES_TIP_EXPECTED"], UI.DiscountLine() } or { L["ERLOES_EXPECTED"], L["ERLOES_TIP_NO_AUCTIONATOR"] }

        -- Erhalten und offen
        if s.chests then
            got.value:SetText("-")
            got.value:SetTextColor(unpack(dim))
            Fit(got.sub, room, L["ERLOES_SUB_FARM"], "")
            got.tip = { L["ERLOES_GOT"], L["ERLOES_TIP_CHESTS"] }
            Fit(open.value, room, L["ERLOES_SEE_FARM"], "-")
            Fit(open.sub, room, L["ERLOES_SUB_FARM"], "")
            open.tip = { L["ERLOES_OPEN"], L["ERLOES_TIP_CHESTS"] }
            return
        end
        got.value:SetText(s.got > 0 and Coins(s.got) or "-")
        got.value:SetTextColor(unpack(s.got > 0 and H.GREEN or dim))
        if s.soldN > 0 then Fit(got.sub, room, string.format(L["ERLOES_SUB_GOT"], Coins(s.soldExpected)), "")
        else Fit(got.sub, room, L["ERLOES_SUB_NOTHING"], "") end
        tip = { L["ERLOES_GOT"], L["ERLOES_TIP_GOT"] }
        if s.soldN > 0 then tip[#tip + 1] = string.format(L["ERLOES_TIP_GOT_N"], Thousands(s.soldN), Coins(s.soldExpected, true)) end
        if s.fee > 0 then tip[#tip + 1] = string.format(L["ERLOES_TIP_FEE"], Coins(s.fee, true)) end
        if s.rawGot > 0 then tip[#tip + 1] = string.format(L["ERLOES_TIP_RAW"], Coins(s.rawGot, true)) end
        tip[#tip + 1] = L["ERLOES_TIP_ORDER"]
        got.tip = tip

        open.value:SetTextColor(unpack(text))
        if s.n == 0 then
            open.value:SetText("-")
            open.sub:SetText("")
        elseif s.openN <= 0 then
            open.value:SetText(L["ERLOES_ALL_SOLD"])
            open.sub:SetText("")
        else
            Fit(open.value, room, string.format(L["ERLOES_OPEN_N"], Thousands(s.openN), Thousands(s.n)))
            Fit(open.sub, room, string.format(L["ERLOES_SUB_OPEN"], Coins(s.openExpected)), "")
        end
        open.tip = { L["ERLOES_OPEN"] }
        if s.n > 0 and s.openN > 0 then
            open.tip[2] = string.format(L["ERLOES_SUB_OPEN"], Coins(s.openExpected, true))
            open.tip[3] = L["ERLOES_TIP_OPEN"]
        end
    end
    return strip
end
