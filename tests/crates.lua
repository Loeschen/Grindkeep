--[[
    Tests fuer die Kistenbilanz (seit 1.11.0): Crates.lua, CratesUI.lua und
    die Ergaenzungen in Kasse.lua und KasseUI.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/crates.lua forever
        lua5.1 tests/crates.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"

Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
C_Timer.NewTicker = C_Timer.NewTicker or function() return { Cancel = function() end } end

Stub.money = 1000000
_G.GetMoney = function() return Stub.money end
_G.GetRealZoneText = function() return Stub.zone or "Stratholme" end

Stub.items[8170] = { name = "Unverwüstliches Leder", quality = 1, type = "Handwerkswaren", class = 7, subclass = 6, sell = 100 }
Stub.items[8831] = { name = "Lila Lotus", quality = 1, type = "Handwerkswaren", class = 7, subclass = 9, sell = 300 }
Stub.items[14047] = { name = "Runenstoff", quality = 1, type = "Handwerkswaren", class = 7, subclass = 5, sell = 400 }
Stub.items[13444] = { name = "Erheblicher Manatrank", quality = 1, type = "Verbrauchbar", class = 0, subclass = 1, sell = 1000 }
C_Item.GetItemInfo = function(q)
    local id = tonumber(q) or tonumber(tostring(q):match("item:(%d+)"))
    local it = id and Stub.items[id]
    if not it then return nil end
    return it.name, Stub.Link(id), it.quality, 1, 1, it.type, "Unterart", 20, "", 134400, it.sell or 0
end

-- Waehrungen wie im Spiel: Lorenhallreal hat die ID 3469
Stub.currencies = {
    [3469] = { name = "Angelaufener Lorenhallreal", quantity = 19, iconFileID = 133799, maxQuantity = 165 },
}
_G.C_CurrencyInfo = {
    GetCurrencyInfo = function(id)
        local c = Stub.currencies[id]
        if not c then return nil end
        return { name = c.name, quantity = c.quantity, iconFileID = c.iconFileID, maxQuantity = c.maxQuantity or 0 }
    end,
    GetCurrencyListSize = function() return 1 end,
    GetCurrencyListInfo = function() return { name = "Angelaufener Lorenhallreal", isHeader = false, quantity = Stub.currencies[3469].quantity } end,
    GetCurrencyListLink = function() return "|cffffffff|Hcurrency:3469:0|h[x]|h|r" end,
    GetCurrencyIDFromLink = function(link) return tonumber(link:match("currency:(%d+)")) end,
    ExpandCurrencyList = function() end,
}

-- DungeonJournal: laufender Lauf mit Fluegel und Bossen
Stub.djRun = nil
_G.ForeverDungeonJournal_NS = { RunLog = {
    Current = function() return Stub.djRun end,
    IsInside = function() return Stub.djRun ~= nil end,
} }

Stub.items[272151] = { name = "Beschädigte Vorratskiste aus Undermine", quality = 2, type = "Plunder", class = 15, subclass = 0, sell = 0 }
Stub.items[13468] = { name = "Schwarzer Lotus", quality = 2, type = "Handwerkswaren", class = 7, subclass = 9, sell = 1000 }
Stub.items[13463] = { name = "Traumblatt", quality = 1, type = "Handwerkswaren", class = 7, subclass = 9, sell = 100 }
Stub.items[8846] = { name = "Gromsblut", quality = 1, type = "Handwerkswaren", class = 7, subclass = 9, sell = 200 }
Stub.items[20520] = { name = "Dunkle Rune", quality = 1, type = "Verbrauchbar", class = 0, subclass = 0, sell = 0 }
Stub.prices = { [13468] = 70000, [13463] = 4000 }
_G.Auctionator = { API = { v1 = { GetAuctionPriceByItemID = function(_, id) return Stub.prices[id] end } } }
_G.LOOT_ITEM_PUSHED_SELF = _G.LOOT_ITEM_PUSHED_SELF or "Ihr erhaltet den Gegenstand: %s."
_G.LOOT_ITEM_PUSHED_SELF_MULTIPLE = _G.LOOT_ITEM_PUSHED_SELF_MULTIPLE or "Ihr erhaltet den Gegenstand: %sx%d."
Stub.items[293714] = { name = "Beschädigte Vorratskiste aus Undermine", quality = 2, type = "Plunder", class = 15, subclass = 0, sell = 0 }
Stub.items[299999] = { name = "Beschädigte Vorratskiste aus Undermine", quality = 2, type = "Plunder", class = 15, subclass = 0, sell = 0 }
Stub.bags[0] = { { id = 293714, count = 20 }, { id = 8170, count = 5 } }
Stub.said = {}
local realPrint = print
_G.print = function(...) Stub.said[#Stub.said + 1] = table.concat({ ... }, " ") end
_G.GetLootSourceInfo = function() return Stub.source end

Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.RunTimers()

local Kasse = GrindkeepKasse
local Farm = GrindkeepFarm
local Week = GrindkeepWeek
local Crates = GrindkeepCrates
local CUI = GrindkeepCratesUI
local KUI = GrindkeepKasseUI
local DB = GrindkeepDatabase
local L = GrindkeepLocale

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [crates %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end

local function loot(id, n)
    local msg = (n and n > 1) and LOOT_ITEM_SELF_MULTIPLE:format(Stub.Link(id), n) or LOOT_ITEM_SELF:format(Stub.Link(id))
    Stub.Fire("CHAT_MSG_LOOT", msg)
end
local function reals(n)
    Stub.currencies[3469].quantity = Stub.currencies[3469].quantity + n
    Stub.Fire("CURRENCY_DISPLAY_UPDATE", 3469, Stub.currencies[3469].quantity, n)
end
local function char() return Kasse._CharData() end


local function wait(sec) Stub.clock = Stub.clock + sec end
local function pushed(id, n)
    Stub.Fire("CHAT_MSG_LOOT", (n and n > 1) and LOOT_ITEM_PUSHED_SELF_MULTIPLE:format(Stub.Link(id), n) or LOOT_ITEM_PUSHED_SELF:format(Stub.Link(id)))
end
local function use(slot) Crates._UsedSlot(0, slot or 1) end
local function gone(n)
    Stub.bags[0][1].count = Stub.bags[0][1].count - (n or 1)
    Stub.Fire("BAG_UPDATE_DELAYED")
end
local function list() return char().crates and char().crates.list or {} end
local function near(a, e, what) if math.abs(a - e) > 0.01 then error(("%s: erwartet %s, bekommen %s"):format(what, e, a), 2) end end
local function said(part)
    for _, s in ipairs(Stub.said) do if s:find(part, 1, true) then return true end end
    return false
end

test("Uhr laeuft im Test", function()
    local a = GetTime() wait(2) near(GetTime() - a, 2, "GetTime")
    eq(Crates.BagCount(), 20, "Kisten in der Tasche")
end)

test("Kiste mit Beutefenster: Inhalt gehoert zur Kiste", function()
    Stub.source = "Item-1-0-400"
    use()
    Stub.Fire("LOOT_READY") Stub.Fire("LOOT_OPENED")
    loot(13468) loot(13463, 3)
    Stub.Fire("LOOT_CLOSED")
    eq(#list(), 0, "vor der Taschenaenderung noch nicht gezaehlt")
    gone()
    eq(#list(), 1, "eine Kiste")
    eq(list()[1].items[13468], 1, "Lotus") eq(list()[1].items[13463], 3, "Traumblatt") eq(list()[1].n, 1, "n")
    wait(20)
end)

test("Kiste ohne Beutefenster: erst weg, dann Gegenstaende direkt in die Tasche", function()
    Stub.source = nil
    use() gone()
    pushed(8846, 4)
    eq(#list(), 2, "zweite Kiste") eq(list()[2].items[8846], 4, "Gromsblut")
    wait(20)
end)

test("Schnell geklickt: Summen stimmen, jede Kiste einzeln", function()
    use() loot(13463, 2)
    use() gone()
    loot(8846, 1) gone()
    eq(#list(), 4, "vier Kisten")
    eq(list()[3].items[13463], 2, "dritte") eq(list()[4].items[8846], 1, "vierte")
    wait(20)
end)

test("Klick ins Leere waehrend die Beute kommt: Fund geht nicht verloren", function()
    use() loot(13463, 1) use() gone() loot(13468, 1)
    eq(#list(), 5, "nur eine Kiste mehr")
    wait(12) Stub.RunTimers()
    eq(list()[5].items[13463], 1, "Traumblatt") eq(list()[5].items[13468], 1, "Lotus nachgetragen")
    wait(20)
end)

test("Beute von Gegnern zaehlt nicht zur Kiste", function()
    use() gone() loot(8846, 2)
    Stub.source = "Creature-0-1-2-3-4-5"
    Stub.Fire("LOOT_OPENED") loot(8170, 5) Stub.Fire("LOOT_CLOSED")
    Stub.source = nil
    eq(#list(), 6, "sechs") eq(list()[6].items[8170], nil, "Leder vom Gegner")
    wait(20)
    loot(8170, 5)
    eq(list()[6].items[8170], nil, "spaetere Beute")
end)

test("Anderer Beutel, Bank und Loeschen zaehlen nicht", function()
    use(2)
    Stub.source = "Item-1-0-500"
    Stub.Fire("LOOT_OPENED") loot(13468) Stub.Fire("LOOT_CLOSED")
    Stub.source = nil
    wait(20)
    gone(3) -- z. B. auf die Bank gelegt
    eq(#list(), 6, "unveraendert")
    Stub.bags[0][1].count = Stub.bags[0][1].count + 3
    Stub.Fire("BAG_UPDATE_DELAYED")
    eq(#list(), 6, "zurueckgeholt")
end)

test("Kiste per Makro (kein Klick in der Tasche)", function()
    Stub.source = "Item-1-0-400"
    Stub.Fire("LOOT_OPENED") loot(20520, 2) Stub.Fire("LOOT_CLOSED") gone()
    Stub.source = nil
    eq(#list(), 7, "sieben") eq(list()[7].items[20520], 2, "Rune")
    wait(20)
end)

test("Doppelklick auf dieselbe Kiste zaehlt einmal, Kauf zaehlt nicht", function()
    use() use() loot(13463, 1) gone()
    eq(#list(), 8, "acht")
    wait(20)
    Stub.bags[0][1].count = 30 Stub.Fire("BAG_UPDATE_DELAYED")
    eq(#list(), 8, "gekauft ist nicht geoeffnet")
end)

test("Alle Kisten mit diesem Namen werden erkannt", function()
    truthy(Crates.IsCrate(293714), "aktuelle Kiste") truthy(Crates.IsCrate(272151), "aeltere Nummer")
    truthy(not Crates.IsCrate(13468), "Lotus ist keine Kiste")
    truthy(Crates.IsCrate(299999), "neue Nummer, gleicher Name")
    eq(#Crates.ITEM_IDS, 3, "gemerkt")
end)

test("Meldungen mit Platzhaltern wie %1$s", function()
    local saved = _G.LOOT_ITEM_SELF_MULTIPLE
    Crates._Patterns(nil)
    _G.LOOT_ITEM_SELF_MULTIPLE = "Ihr erhaltet Beute: %1$sx%2$d."
    local id, n = Crates.ParseLoot("Ihr erhaltet Beute: " .. Stub.Link(13463) .. "x7.")
    eq(id, 13463, "Gegenstand") eq(n, 7, "Menge")
    _G.LOOT_ITEM_SELF_MULTIPLE = saved
    Crates._Patterns(nil)
end)

test("Auffangnetz: weder Klick noch Beutefenster erkannt", function()
    loot(13463, 2) gone() pushed(8846, 1)
    eq(#list(), 9, "gezaehlt") eq(list()[9].items[13463], 2, "Beute davor") eq(list()[9].items[8846], 1, "Beute danach")
    table.remove(list()) wait(20)
    loot(13463, 2) wait(5) gone()
    eq(#list(), 8, "alte Beute zaehlt nicht")
    wait(20)
    Stub.Fire("BANKFRAME_OPENED") loot(13463, 2) gone() Stub.Fire("BANKFRAME_CLOSED")
    eq(#list(), 8, "Bank zaehlt nicht")
    wait(20)
end)

test("Abgeschaltet: nichts wird gezaehlt", function()
    DB.SetSetting("kasseEnabled", false)
    use() loot(13463, 1) gone()
    eq(#list(), 8, "unveraendert")
    DB.SetSetting("kasseEnabled", true)
    wait(20)
end)

test("Auswertung: Wert, Schnitt, Chance, beste Kiste", function()
    local s = Crates.Summary("all", "me")
    eq(s.opened, 8, "geoeffnet") eq(s.spent, 40, "Reals")
    local by = {} for _, e in ipairs(s.items) do by[e.id] = e end
    eq(by[13468].n, 2, "Lotus Menge") eq(by[13468].k, 2, "Lotus in Kisten") near(by[13468].chance, 0.25, "Chance")
    eq(by[13468].unit, 66500, "Preis minus 5 %")
    eq(by[13463].n, 7, "Traumblatt") eq(by[13463].unit, 3800, "Preis")
    eq(by[8846].n, 7, "Gromsblut") eq(by[8846].unit, 200, "Haendlerpreis")
    eq(by[20520].unit, 0, "ohne Preis")
    near(s.value, 2 * 66500 + 7 * 3800 + 7 * 200, "Gesamtwert")
    near(s.perCrate, s.value / 8, "je Kiste") near(s.perReal, s.value / 40, "je Real")
    eq(s.best.value, 66500 + 3 * 3800, "beste Kiste")
    eq(s.items[1].id, 13468, "Wertvollstes zuerst")
    eq(s.last[1].rec, list()[8], "neueste zuerst")
end)

test("Zeitraum 7 und 30 Tage", function()
    list()[1].t = Stub.now - 10 * 86400
    list()[2].t = Stub.now - 40 * 86400
    eq(Crates.Summary("7", "me").opened, 6, "7 Tage")
    eq(Crates.Summary("30", "me").opened, 7, "30 Tage")
    eq(Crates.Summary("all", "all").opened, 8, "alles")
    list()[1].t, list()[2].t = Stub.now, Stub.now
end)

test("Alte Kisten werden zusammengefasst, Summen bleiben gleich", function()
    local before = Crates.Summary("all", "me")
    local keep = Crates.KEEP
    Crates.KEEP = 4
    use() loot(8846, 1) gone()
    eq(#list(), 4, "nur vier einzeln")
    local after = Crates.Summary("all", "me")
    eq(after.opened, 9, "neun")
    near(after.value, before.value + 200, "Wert")
    local lotus for _, e in ipairs(after.items) do if e.id == 13468 then lotus = e end end
    eq(lotus.k, 2, "Lotus in Kisten")
    Crates.KEEP = keep
    wait(20)
end)

test("Gold aus der Kiste", function()
    use() Stub.Fire("LOOT_OPENED")
    Stub.money = Stub.money + 5000 Stub.Fire("PLAYER_MONEY")
    gone() Stub.Fire("LOOT_CLOSED")
    eq(list()[#list()].gold, 5000, "Gold")
    wait(20)
end)

test("Angebote: fehlende Reals und Tage", function()
    eq(Crates.Have(), 19, "Reals") eq(Crates.Cap(), 165, "Obergrenze aus dem Spiel")
    eq(Crates.RealsPerDay(), nil, "noch kein Schnitt")
    reals(6)
    near(Crates.RealsPerDay(), 6, "erster Tag")
    char().days[Kasse.DayKeyAgo(2)] = { inn = {}, out = {}, cur = { [3469] = { g = 24, l = 100 } } }
    near(Crates.RealsPerDay(), 10, "30 Reals in 3 Tagen")
    local o = Crates.Offers(100)
    eq(#o, 4, "ohne Relikt fuer andere Klassen")
    eq(o[1].missing, 100, "Schmuckstueck") eq(o[1].days, 10, "Tage") eq(o[1].worth, 12500, "Gegenwert")
    eq(o[3].missing, 50, "Ring")
    eq(Crates.Offers(nil)[1].worth, nil, "ohne Kisten kein Gegenwert")
    local saved = _G.UnitClass
    _G.UnitClass = function() return "Druide", "DRUID" end
    eq(#(Crates.Offers(1)), 5, "Druide sieht Goetzen")
    _G.UnitClass = saved
end)

test("Warnung vor der Obergrenze: je Stufe einmal, abschaltbar", function()
    Stub.said = {}
    reals(120) eq(#Stub.said, 0, "145: noch still")
    reals(5) truthy(said("150"), "150 gemeldet")
    reals(5) eq(#Stub.said, 1, "nicht noch einmal")
    reals(10) eq(#Stub.said, 2, "voll gemeldet") truthy(said("165"), "165")
    reals(-100) reals(90) eq(#Stub.said, 3, "nach dem Ausgeben wieder")
    reals(-100)
    DB.SetSetting("realCapWarn", false)
    reals(100) eq(#Stub.said, 3, "abgeschaltet")
    DB.SetSetting("realCapWarn", true)
    reals(-136)
end)

test("Ansicht zeichnen ohne Fehler, auch schmal und niedrig", function()
    KUI.Frame:SetSize(1096, 440)
    KUI.Frame:Show()
    KUI.ShowCrates()
    eq(KUI.Mode(), "crates", "Modus")
    CUI.Refresh()
    eq(CUI._Cards[1].value:GetText(), "10", "geoeffnet")
    eq(CUI._ItemRows[1].name:GetText(), "Schwarzer Lotus", "erste Zeile")
    truthy(CUI._ItemRows[1].inn:GetText():find("10", 1, true), "von 10")
    truthy(CUI._OfferRows[1].name:IsShown() ~= false, "Angebote")
    truthy(CUI._LastRows[1]:IsShown() ~= nil, "letzte Kisten")
    for _, p in ipairs({ "7", "30", "all" }) do CUI._SetPeriod(p) CUI.Refresh() end
    CUI._SetScope("all") CUI.Refresh() CUI._SetScope("me")
    KUI.Frame:SetSize(640, 260) CUI.Refresh()
    KUI.ShowWeek() eq(KUI.Mode(), "week", "zurueck")
    KUI.ShowCrates()
    char().crates = nil
    CUI.Refresh()
    eq(CUI._Cards[2].value:GetText(), "-", "leer: kein Schnitt")
    KUI.ShowFarm()
end)

-- ---------- seit 1.13.0: andere Kisten und Truhen ----------
Stub.items[248696] = { name = "Abgefangene Kiste: Blühende Kräuter des Fachmanns", quality = 1, class = 15, subclass = 0, sell = 5000 }
Stub.items[5759] = { name = "Thoriumschließkassette", quality = 2, class = 15, subclass = 0, sell = 375 }
Stub.items[10620] = { name = "Thoriumerz", quality = 1, class = 7, subclass = 7, sell = 250 }
Stub.items[16699] = { name = "Gamaschen der Furcht", quality = 3, class = 4, subclass = 1, sell = 20000 }
local function boxes() local n = 0 for _, r in ipairs(list()) do if r.c then n = n + 1 end end return n end

test("Andere Kisten: eigene Sorte, zaehlen nicht zu Undermine", function()
    char().crates = nil
    wait(30)
    Stub.source = nil
    Stub.bags[1] = { { id = 248696, count = 3 }, { id = 5759, count = 1 } }
    local info = C_Container.GetContainerItemInfo
    C_Container.GetContainerItemInfo = function(b, s)
        local i = info(b, s)
        if i and (i.itemID == 248696 or i.itemID == 5759) then i.hasLoot = true end
        return i
    end
    for k = 1, 2 do
        Crates._UsedSlot(1, 1) pushed(13463, 2)
        Stub.bags[1][1].count = Stub.bags[1][1].count - 1
        Stub.Fire("BAG_UPDATE_DELAYED") wait(20)
        eq(boxes(), k, "Kisten")
    end
    -- verschlossen: Klick, aber die Kassette bleibt
    Crates._UsedSlot(1, 2) Stub.Fire("BAG_UPDATE_DELAYED") wait(20)
    eq(boxes(), 2, "verschlossene Kassette zaehlt nicht")
    -- beim Haendler verkauft
    Stub.Fire("MERCHANT_SHOW") Crates._UsedSlot(1, 1)
    Stub.bags[1][1].count = 0 Stub.Fire("BAG_UPDATE_DELAYED") Stub.Fire("MERCHANT_CLOSED") wait(20)
    eq(boxes(), 2, "verkauft zaehlt nicht")
    eq(Crates.Summary("all", "me").opened, 0, "Undermine unberuehrt")
    local s = Crates.Summary("all", "me", "other")
    eq(s.opened, 2, "andere") eq(s.items[1].n, 4, "Traumblatt")
    local k = Crates.Kinds("all", "me")
    eq(#k, 1, "eine Sorte") eq(k[1].opened, 2, "zwei") eq(k[1].sell, 5000, "Haendlerpreis") eq(k[1].better, true, "oeffnen lohnt")
    truthy(k[1].name:find("Kräuter", 1, true), "Name")
end)

test("Inhalt einer Kiste zaehlt nicht zur laufenden Farmrunde", function()
    Farm.Start()
    use() pushed(13463, 6) gone()
    eq(Farm.Current().items[13463], nil, "nicht in der Runde")
    eq(Crates.Summary("all", "me").opened, 1, "aber als Kiste")
    wait(20) pushed(13463, 1)
    eq(Farm.Current().items[13463].n, 1, "spaeter wieder")
    Farm.Stop()
end)

local CHEST = "GameObject-0-1-2-3-179564-0000ABC"
local function window(guid, ids, fn)
    Stub.source = guid
    _G.GetNumLootItems = function() return #ids end
    _G.GetLootSlotLink = function(i) return ids[i] and Stub.Link(ids[i]) end
    Stub.Fire("LOOT_READY") Stub.Fire("LOOT_OPENED") fn() Stub.Fire("LOOT_CLOSED")
    Stub.source = nil
end
local function chests() return char().crates.chests or {} end

test("Truhen in Dungeons", function()
    wait(30)
    window(CHEST, { 14047 }, function() loot(14047, 3) end)
    eq(#chests(), 0, "draussen nicht")
    local inst = _G.IsInInstance
    _G.IsInInstance = function() return true, "party" end
    Stub.zone = "Stratholme"
    wait(20)
    Stub.Fire("UNIT_SPELLCAST_SENT", "player", "Truhe der Malor", "x", 6478)
    window(CHEST, { 14047, 13444, 16699 }, function() loot(14047, 3) loot(8170, 2) loot(13444) end)
    eq(#chests(), 1, "eine Truhe")
    eq(chests()[1].items[14047], 3, "Runenstoff") eq(chests()[1].items[13444], 1, "Trank")
    eq(chests()[1].items[8170], nil, "Fremdes nicht") eq(chests()[1].name, "Truhe der Malor", "Name")
    eq(chests()[1].o, 179564, "Objekt")
    window(CHEST, { 16699 }, function() loot(16699) end)
    eq(#chests(), 1, "zweimal geoeffnet bleibt eine Truhe") eq(chests()[1].items[16699], 1, "Rest")
    wait(30)
    window("GameObject-0-1-2-3-176645-0000DEF", { 10620 }, function() loot(10620, 4) end)
    window("GameObject-0-1-2-3-176642-0000AAA", { 13463 }, function() loot(13463, 4) end)
    window("Creature-0-1-2-3-4-5", { 14047 }, function() loot(14047) end)
    eq(#chests(), 1, "Erz, Kraut und Gegner nicht")
    window("GameObject-0-1-2-3-1-0000FFF", { 14047 }, function() end)
    eq(#chests(), 1, "nichts bekommen: zaehlt nicht")
    local g = Crates.ChestGroups("all", "me")
    eq(#g, 1, "Gruppe")
    _G.IsInInstance = inst
end)

test("Truhen bekommen den Fluegel des Laufs", function()
    char().crates.chests[1].dj = 77
    Crates.OnWing(77, "Stratholme: Undead")
    eq(Crates.ChestLabel(chests()[1]), L["WEEK_WING_STRAT_UD"], "Fluegel")
end)

test("Reiter zeichnen: andere Kisten und Truhen, auch leer und schmal", function()
    KUI.Frame:SetSize(1096, 520) KUI.Frame:Show() KUI.ShowCrates()
    CUI._SetTab("other") CUI.Refresh()
    eq(CUI._Cards[1].value:GetText(), "2", "geoeffnet")
    truthy(CUI._GroupRows[1]:IsShown(), "Zeile") eq(CUI._GroupRows[1].cols[1]:GetText(), L["CRATE_OPEN_IT"], "Rat")
    CUI._GroupRows[1]._scripts.OnClick(CUI._GroupRows[1])
    truthy(CUI._Content.title:GetText():find("Kräuter", 1, true), "Auswahl")
    CUI._SetTab("chests") CUI.Refresh()
    eq(CUI._Cards[1].value:GetText(), "1", "Truhen")
    eq(CUI._GroupRows[1].name:GetText(), L["WEEK_WING_STRAT_UD"], "Dungeon")
    KUI.Frame:SetSize(640, 260) CUI.Refresh()
    char().crates = nil
    CUI.Refresh() truthy(CUI._GroupEmpty:IsShown(), "leer")
    CUI._SetTab("undermine") CUI.Refresh()
end)

test("Viele andere Kisten werden je Sorte zusammengefasst", function()
    local keep = Crates.KEEP
    Crates.KEEP = 2
    char().crates = { list = {}, }
    for i = 1, 5 do table.insert(char().crates.list, { t = time(), n = 1, gold = 0, items = { [13463] = 1 }, c = i % 2 == 0 and 248696 or nil }) end
    wait(30)
    Stub.bags[0][1].count = 5 Stub.Fire("BAG_UPDATE_DELAYED") use() pushed(13463, 1) gone()
    eq(#list(), 2, "zwei einzeln")
    eq(Crates.Summary("all", "me").opened, 4, "Undermine") eq(Crates.Summary("all", "me", "other").opened, 2, "andere")
    Crates.KEEP = keep
end)

test("Befehl /gkeep kisten", function()
    local fn = SlashCmdList["GRINDKEEP"]
    truthy(fn, "Befehl da")
    fn("kisten")
    eq(KUI.Mode(), "crates", "Ansicht offen")
end)

io.stdout:write(("[crates %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
