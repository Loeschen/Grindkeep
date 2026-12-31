--[[
    Tests fuer "Meine Kasse" (seit 1.6.0): Kasse.lua und KasseUI.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/kasse.lua forever
        lua5.1 tests/kasse.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"

Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
-- Im Spiel vorhanden; brauchen die lokalen Zusaetze (Gildenlog) beim Laden
C_Timer.NewTicker = C_Timer.NewTicker or function() return { Cancel = function() end } end

-- Geld und Waehrungen wie im Spiel
Stub.money = 1000000
_G.GetMoney = function() return Stub.money end
Stub.repairMode = false
_G.InRepairMode = function() return Stub.repairMode end

-- Waehrungsliste: Abschnitt "Spieler gegen Spieler" offen, Abschnitt
-- "Verschiedenes" eingeklappt (seine Eintraege sieht man nur aufgeklappt)
Stub.currencies = {
    [1792] = { name = "Ehre", quantity = 7593, iconFileID = 1455894 },
    [3000] = { name = "Angelaufener Lorenhallreal", quantity = 44, iconFileID = 133784, maxQuantity = 165 },
    [3001] = { name = "Händlergunst", quantity = 70, iconFileID = 133785 },
}
Stub.currencyList = {
    { header = true, name = "Spieler gegen Spieler", expanded = true, children = { 1792 } },
    { header = true, name = "Dungeon und Schlachtzug", expanded = true, children = { 3000 } },
    { header = true, name = "Verschiedenes", expanded = false, children = { 3001 } },
}
Stub.expandCalls = {}
local function flatList()
    local out = {}
    for hi, h in ipairs(Stub.currencyList) do
        out[#out + 1] = { header = h, hi = hi }
        if h.expanded then
            for _, id in ipairs(h.children) do out[#out + 1] = { id = id } end
        end
    end
    return out
end
_G.C_CurrencyInfo = {
    GetCurrencyInfo = function(id)
        local c = Stub.currencies[id]
        if not c then return nil end
        return { name = c.name, quantity = c.quantity, iconFileID = c.iconFileID, maxQuantity = c.maxQuantity or 0 }
    end,
    GetCurrencyListSize = function() return #flatList() end,
    GetCurrencyListInfo = function(i)
        local e = flatList()[i]
        if not e then return nil end
        if e.header then return { name = e.header.name, isHeader = true, isHeaderExpanded = e.header.expanded } end
        local c = Stub.currencies[e.id]
        return { name = c.name, isHeader = false, quantity = c.quantity }
    end,
    GetCurrencyListLink = function(i)
        local e = flatList()[i]
        if e and e.id then return "|cffffffff|Hcurrency:" .. e.id .. ":0|h[x]|h|r" end
        return nil
    end,
    GetCurrencyIDFromLink = function(link) return tonumber(link:match("currency:(%d+)")) end,
    ExpandCurrencyList = function(i, expand)
        local e = flatList()[i]
        table.insert(Stub.expandCalls, { i = i, expand = expand })
        if e and e.header then e.header.expanded = expand and true or false end
    end,
}

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.RunTimers()

local Kasse = GrindkeepKasse
local KUI = GrindkeepKasseUI
local DB = GrindkeepDatabase

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [kasse %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end

local function pay(delta)
    Stub.money = Stub.money + delta
    Stub.Fire("PLAYER_MONEY")
end
local function today() return Kasse.Summary("today", "me") end

test("Anmelden zaehlt nichts, nur Ausgangsstand", function()
    local s = today()
    eq(s.totalIn, 0, "Einnahmen")
    eq(s.totalOut, 0, "Ausgaben")
    eq(s.money, 1000000, "Kontostand")
end)

test("Beute bei offenem Beutefenster", function()
    Stub.Fire("LOOT_OPENED")
    pay(523)
    Stub.Fire("LOOT_CLOSED")
    eq(today().inn.loot, 523, "Beute")
end)

test("Gruppenbeute per Chatmeldung", function()
    Stub.Advance(10)
    Stub.Fire("CHAT_MSG_MONEY", "Euer Anteil an der Beute: 12 Silber")
    pay(1200)
    eq(today().inn.loot, 1723, "Beute")
end)

test("Gruppenbeute: Geld kommt vor der Meldung", function()
    _G.GOLD_AMOUNT, _G.SILVER_AMOUNT, _G.COPPER_AMOUNT = "%d Gold", "%d Silber", "%d Kupfer"
    eq(Kasse.ParseMoney("Euer Anteil an der Beute beträgt 1 Gold, 12 Silber, 5 Kupfer."), 11205, "gelesen")
    eq(Kasse.ParseMoney("Unsinn"), nil, "nichts zu lesen")
    Stub.Advance(10)
    local before, other = today().inn.loot, today().inn.other or 0
    pay(1205)
    eq((today().inn.other or 0) - other, 1205, "erst Sonstiges")
    Stub.Fire("CHAT_MSG_MONEY", "Euer Anteil an der Beute beträgt 12 Silber, 5 Kupfer.")
    eq(today().inn.loot - before, 1205, "umgebucht") eq(today().inn.other or 0, other, "Sonstiges wie vorher")
    Stub.Advance(10)
    pay(700)
    Stub.Fire("CHAT_MSG_MONEY", "Euer Anteil an der Beute beträgt 9 Silber.")
    eq((today().inn.other or 0) - other, 700, "anderer Betrag bleibt Sonstiges")
    -- Im Dungeon in der Gruppe auch ohne lesbare Meldung
    Stub.Advance(10)
    local inst, grp = _G.IsInInstance, _G.IsInGroup
    _G.IsInInstance = function() return true, "party" end
    _G.IsInGroup = function() return true end
    pay(333) Stub.Advance(5)
    eq(today().inn.loot - before, 1538, "Dungeon: Beute")
    -- Questbelohnung im Dungeon ist keine Beute
    local quest = today().inn.quest or 0
    pay(4400)
    Stub.Fire("QUEST_TURNED_IN", 1, 0, 4400) Stub.Advance(5)
    eq((today().inn.quest or 0) - quest, 4400, "Quest") eq(today().inn.loot - before, 1538, "Beute unveraendert")
    _G.IsInInstance, _G.IsInGroup = inst, grp
    Kasse.AddMoney(-1538, "x") Kasse.AddMoney(-1, "x")
    local d = Kasse._CharData().days[Kasse.DayKey()]
    d.inn.loot, d.inn.other, d.out.x = before, other > 0 and other or nil, nil
    d.inn.quest = quest > 0 and quest or nil
    Stub.Advance(10)
end)

test("Haendler: Verkauf, Kauf, Reparatur", function()
    Stub.Advance(10)
    Stub.Fire("MERCHANT_SHOW")
    pay(10000)
    pay(-300)
    Stub.repairMode = true
    pay(-2000)
    Stub.repairMode = false
    Kasse._Mark("repair") -- wie nach "Alles reparieren"
    pay(-500)
    Stub.Fire("MERCHANT_CLOSED")
    local s = today()
    eq(s.inn.merchant, 10000, "Verkauf")
    eq(s.out.merchant, 300, "Kauf")
    eq(s.out.repair, 2500, "Reparatur")
end)

test("Flug: Geld geht kurz nach dem Schliessen der Karte", function()
    Stub.Advance(10)
    Stub.Fire("TAXIMAP_OPENED")
    Stub.Fire("TAXIMAP_CLOSED")
    Stub.Advance(2)
    pay(-150)
    Stub.Advance(20)
    pay(-50)
    local s = today()
    eq(s.out.taxi, 150, "Flugmeister")
    eq(s.out.other, 50, "Sonstiges")
end)

test("Post: Auktionshaus-Erloes und normale Post getrennt", function()
    Stub.Fire("MAIL_SHOW")
    Kasse._Mark("mailAuction")
    pay(50000)
    pay(700) -- zweite Post ohne Rechnung
    pay(-30) -- Porto
    Stub.Fire("MAIL_CLOSED")
    local s = today()
    eq(s.inn.auction, 50000, "Auktionshaus")
    eq(s.inn.mail, 700, "Post")
    eq(s.out.mail, 30, "Porto")
end)

test("Interaktions-Manager (neuere Clients)", function()
    Stub.Advance(10)
    Enum.PlayerInteractionType.Merchant = 5
    Enum.PlayerInteractionType.Auctioneer = 21
    Stub.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)
    pay(-4000)
    Stub.Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 21)
    Stub.Advance(10)
    Stub.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5)
    pay(250)
    Stub.Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5)
    local s = today()
    eq(s.out.auction, 4000, "Auktionshaus Kaution")
    eq(s.inn.merchant, 10250, "Verkauf")
end)

test("Quest und Gildenbank", function()
    Stub.Advance(10)
    Stub.Fire("QUEST_TURNED_IN", 123, 100, 700)
    pay(700)
    Stub.Advance(10)
    Stub.Fire("GUILDBANKFRAME_OPENED")
    pay(-10000)
    pay(5000)
    Stub.Fire("GUILDBANKFRAME_CLOSED")
    local s = today()
    eq(s.inn.quest, 700, "Quest")
    eq(s.out.guildbank, 10000, "eingezahlt")
    eq(s.inn.guildbank, 5000, "entnommen")
end)

test("Handel geht vor allem anderen", function()
    Stub.Advance(10)
    Stub.Fire("LOOT_OPENED")
    Stub.Fire("TRADE_SHOW")
    pay(3000)
    Stub.Fire("TRADE_CLOSED")
    Stub.Fire("LOOT_CLOSED")
    eq(today().inn.trade, 3000, "Handel")
end)

test("Summen und Gewinn stimmen", function()
    local s = today()
    local inn, out = 0, 0
    for _, v in pairs(s.inn) do inn = inn + v end
    for _, v in pairs(s.out) do out = out + v end
    eq(s.totalIn, inn, "Summe Einnahmen")
    eq(s.totalOut, out, "Summe Ausgaben")
    eq(s.net, inn - out, "Gewinn")
    eq(s.money, Stub.money, "Kontostand")
end)

test("Ausgeschaltet: nichts wird gezaehlt, danach geht es sauber weiter", function()
    local before = today().totalIn
    DB.SetSetting("kasseEnabled", false)
    Stub.Advance(10)
    pay(99999)
    eq(today().totalIn, before, "nichts gezaehlt")
    DB.SetSetting("kasseEnabled", true)
    pay(1)
    eq(today().totalIn, before + 1, "nur der neue Betrag")
end)

test("Waehrungen: Ausgangsstand, eingeklappter Abschnitt wieder zu", function()
    local s = today()
    eq(s.cur[1792] and s.cur[1792].have, 7593, "Ehre Stand")
    eq(s.cur[3001] and s.cur[3001].have, 70, "Haendlergunst aus eingeklapptem Abschnitt")
    eq(s.cur[1792].g, 0, "nichts erhalten beim Anmelden")
    eq(Stub.currencyList[3].expanded, false, "Abschnitt wieder eingeklappt")
    eq(Kasse.CurrencyMeta(3000).max, 165, "Maximum gemerkt")
end)

test("Waehrungen: erhalten und ausgegeben pro Tag", function()
    Stub.currencies[1792].quantity = 7593 + 1240
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792, 8833, 1240)
    Stub.currencies[3000].quantity = 44 + 12
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 3000, 56, 12)
    Stub.currencies[3000].quantity = 50
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 3000, 50, -6)
    Stub.Fire("CURRENCY_DISPLAY_UPDATE") -- ohne Angaben: nichts doppelt
    local s = today()
    eq(s.cur[1792].g, 1240, "Ehre erhalten")
    eq(s.cur[3000].g, 12, "Lorenhallreal erhalten")
    eq(s.cur[3000].l, 6, "Lorenhallreal ausgegeben")
    eq(s.cur[3000].have, 50, "Lorenhallreal Stand")
end)

test("Waehrungen: ganz neue Waehrung zaehlt ab der ersten Menge", function()
    Stub.currencies[3002] = { name = "Neue Marke", quantity = 5, iconFileID = 1 }
    table.insert(Stub.currencyList[2].children, 3002)
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 3002, 5, 5)
    local s = today()
    eq(s.cur[3002] and s.cur[3002].g, 5, "neue Waehrung")
end)

test("Gestern und 7 Tage", function()
    local real = Stub.now
    Stub.now = real - 86400
    Stub.Advance(10)
    Stub.Fire("LOOT_OPENED")
    pay(777)
    Stub.Fire("LOOT_CLOSED")
    Stub.now = real
    local y = Kasse.Summary("yesterday", "me")
    eq(y.inn.loot, 777, "gestern Beute")
    eq(y.totalOut, 0, "gestern keine Ausgaben")
    local w = Kasse.Summary(7, "me")
    eq(w.totalIn, today().totalIn + 777, "7 Tage")
    local d = Kasse.Daily(7, "me")
    eq(#d, 7, "sieben Tage")
    eq(d[7].today, true, "letzter Eintrag ist heute")
    eq(d[6].net, 777, "gestern Gewinn")
    eq(d[7].net, today().net, "heute Gewinn")
end)

test("Alle Charaktere", function()
    local key = next(GrindkeepKasseDB.chars)
    truthy(key, "eigener Charakter gespeichert")
    GrindkeepKasseDB.chars["Zweitchar-Testrealm"] = {
        name = "Zweitchar", money = 5000, cur = { [1792] = 10 },
        days = { [Kasse.DayKeyAgo(0)] = { inn = { loot = 100 }, out = { repair = 40 }, cur = { [1792] = { g = 10, l = 0 } } } },
    }
    local me, all = today(), Kasse.Summary("today", "all")
    eq(all.chars, 2, "zwei Charaktere")
    eq(all.totalIn, me.totalIn + 100, "Einnahmen alle")
    eq(all.totalOut, me.totalOut + 40, "Ausgaben alle")
    eq(all.money, me.money + 5000, "Kontostand alle")
    eq(all.cur[1792].g, me.cur[1792].g + 10, "Ehre alle")
end)

test("Alte Tage werden beim Anmelden entfernt", function()
    local c = GrindkeepKasseDB.chars[next(GrindkeepKasseDB.chars)]
    for k, v in pairs(GrindkeepKasseDB.chars) do if k ~= "Zweitchar-Testrealm" then c = v end end
    c.days["2020-01-01"] = { inn = { loot = 1 }, out = {}, cur = {} }
    Stub.Fire("PLAYER_ENTERING_WORLD", false, true)
    Stub.RunTimers()
    eq(c.days["2020-01-01"], nil, "alter Tag")
    truthy(c.days[Kasse.DayKeyAgo(0)], "heute bleibt")
end)

test("Nach /reload wird nichts doppelt gezaehlt", function()
    local before = today()
    Stub.Fire("PLAYER_ENTERING_WORLD", false, true)
    Stub.RunTimers()
    Stub.Fire("PLAYER_MONEY")
    local after = today()
    eq(after.totalIn, before.totalIn, "Einnahmen")
    eq(after.cur[1792].g, before.cur[1792].g, "Ehre")
end)

test("Muenzen-Anzeige", function()
    local function plain(s) return (s:gsub("|TInterface\\MoneyFrame\\UI%-GoldIcon[^|]*|t", "g")
        :gsub("|TInterface\\MoneyFrame\\UI%-SilverIcon[^|]*|t", "s")
        :gsub("|TInterface\\MoneyFrame\\UI%-CopperIcon[^|]*|t", "c")) end
    eq(plain(KUI._Coins(523012, true)), "52g 30s 12c", "voll")
    eq(plain(KUI._Coins(523012)), "52g 30s", "kurz")
    eq(plain(KUI._Coins(520000, true)), "52g 00s 00c", "voll gerade")
    eq(plain(KUI._Coins(4500, true)), "45s 00c", "voll Silber")
    eq(plain(KUI._Coins(0, true)), "0c", "voll null")
    eq(plain(KUI._Coins(4512)), "45s 12c", "unter 1 Gold")
    eq(plain(KUI._Coins(0)), "0c", "null")
    eq(plain(KUI._Coins(12345678901)), "1234567g 89s", "gross")
    eq(KUI._ShortCoins(340000), "+34g", "Saeule")
    eq(KUI._ShortCoins(-80000), "-8g", "Saeule negativ")
    eq(KUI._ShortCoins(5000), "+50s", "Saeule Silber")
end)

test("Reiter im Hauptfenster", function()
    GrindkeepUI.ShowTab("kasse")
    eq(GrindkeepUI.ActiveTab(), "kasse", "aktiver Reiter")
    truthy(GrindkeepKasseFrame:IsShown(), "Seite sichtbar")
    local cards = KUI._Cards
    truthy(cards[1].value:GetText():find("^%+"), "Einnahmen mit +")
    truthy(cards[2].value:GetText():find("^%-"), "Ausgaben mit -")
    truthy(KUI._InRows[1]:IsShown(), "eine Herkunft sichtbar")
    truthy(KUI._CurRows[1]:IsShown(), "eine Waehrung sichtbar")
    local shownBars = 0
    for _, b in ipairs(KUI._Bars) do if b:IsShown() then shownBars = shownBars + 1 end end
    eq(shownBars, 7, "Saeulen (Heute -> 7 Tage)")
    KUI._SetRange("30")
    KUI.Refresh()
    shownBars = 0
    for _, b in ipairs(KUI._Bars) do if b:IsShown() then shownBars = shownBars + 1 end end
    eq(shownBars, 30, "Saeulen 30 Tage")
    KUI._SetRange("today")
    KUI._SetScope("all")
    KUI.Refresh()
    KUI._SetScope("me")
end)

test("Ausgeschaltet: Reiter weg", function()
    DB.SetSetting("kasseEnabled", false)
    GrindkeepUI.LayoutHeaderButtons()
    GrindkeepUI.ShowTab("kasse")
    eq(GrindkeepUI.ActiveTab(), "overview", "faellt auf Uebersicht zurueck")
    DB.SetSetting("kasseEnabled", true)
    GrindkeepUI.LayoutHeaderButtons()
end)

test("Befehl /gkeep kasse", function()
    GrindkeepUI.ShowTab("overview")
    SlashCmdList.GRINDKEEP("kasse")
    eq(GrindkeepUI.ActiveTab(), "kasse", "Reiter")
end)

test("Kasse bleibt privat: nicht im Webseiten-Export", function()
    for _, file in ipairs({ "WebExport.lua", "Export.lua", "Comm.lua" }) do
        local f = assert(io.open(file))
        local src = f:read("*a")
        f:close()
        truthy(not src:find("GrindkeepKasse", 1, true), file .. " liest die Kasse nicht")
    end
end)

test("Aufklappen loest Ereignis aus: keine Schleife, nichts doppelt", function()
    local orig = C_CurrencyInfo.ExpandCurrencyList
    local fired = 0
    C_CurrencyInfo.ExpandCurrencyList = function(i, e)
        orig(i, e)
        fired = fired + 1
        if fired < 50 then Stub.Fire("CURRENCY_DISPLAY_UPDATE") end
    end
    local before = today().cur[3001].g
    Kasse.ScanCurrencies(nil, nil, true)
    C_CurrencyInfo.ExpandCurrencyList = orig
    truthy(fired >= 2 and fired < 50, "auf- und zugeklappt, ohne Schleife (" .. fired .. ")")
    eq(today().cur[3001].g, before, "nichts doppelt")
    eq(Stub.currencyList[3].expanded, false, "wieder eingeklappt")
end)

test("Fenster mit eingeklappter Hoehe (60) wird beim Oeffnen wieder gross", function()
    local f = GrindkeepUI.Frame
    local h, w = 60, 820
    f.GetHeight = function() return h end
    f.SetHeight = function(_, v) h = v end
    f.GetWidth = function() return w end
    f.SetWidth = function(_, v) w = v end
    f:Hide()
    f:Show()
    truthy(h >= 400, "Hoehe nach dem Oeffnen " .. h)
    -- eine zu kleine Hoehe wird nie gespeichert
    h = 60
    DB.SetSetting("windowHeight", 540)
    f._scripts.OnMouseUp(f, "LeftButton")
    eq(DB.GetSetting("windowHeight"), 540, "gespeicherte Hoehe")
    f.GetHeight, f.SetHeight, f.GetWidth, f.SetWidth = nil, nil, nil, nil
end)

test("Ohne Waehrungs-API kein Fehler", function()
    local saved = _G.C_CurrencyInfo
    _G.C_CurrencyInfo = nil
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 1792, 1, 1)
    Kasse.ScanCurrencies()
    _G.C_CurrencyInfo = saved
end)

io.stdout:write(("[kasse %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
