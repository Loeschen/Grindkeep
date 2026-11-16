--[[
    Grindkeep - WebExport.lua  (seit 1.4.0)

    Code fuer die Gilden-Webseite: Gildenbank-Vorgaenge, Bestand und
    Sammelliste in EINEM kopierbaren Text. Ein Offizier fuegt ihn auf der
    Webseite unter "Leitung -> Gildenbank" ein. Die Webseite erkennt beim
    naechsten Einfuegen selbst, was sie schon kennt, und legt nichts doppelt an.

    Format (Version 1), damit Addon und Webseite dasselbe verstehen:

      GKW1:<Base64 der Nutzlast>:<Adler-32 der Nutzlast, 8 Hex-Zeichen>

    Nutzlast: UTF-8-Text, Zeilen mit "\n", Felder mit Tabulator getrennt.
      H  1  Gilde  Realm  Exporteur  Exportzeit  Addon-Version  seit  Bankgold  Bankgold-Zeit  Interface
      T  Zeit  Spieler  Art(item|gold)  Aktion  Fach  Fachname  ItemID  Menge  Kupfer  Itemname
      S  ItemID  Itemname  Gesamt  Bank  Lager-Twinks  Mindestbestand
      C  ID  ItemID  Name/Text  Ziel  Vorhanden  Erledigt(0|1)  Notiz
      I  ItemID  Qualitaet (0 grau, 1 weiss, 2 gruen, 3 blau, 4 lila, 5 orange,
         6 Artefakt, 7 Erbstueck)   - seit 1.4.1, je Gegenstand einmal, nur
         wenn bekannt. Aeltere Webseiten ignorieren unbekannte Zeilenarten.
         Seit 1.4.2 optional dahinter classID und subclassID aus
         C_Item.GetItemInfoInstant (Gegenstandsklasse/-unterklasse fuer die
         Kategorien der Webseite). Fehlen beide, wenn das Spiel sie nicht kennt.
      F  Fach-Nr  Fachname  sichtbar(0|1)  belegt   - seit 1.5.0, je gekauftem Fach
      P  Fach-Nr  Platz(1-98)  ItemID  Menge         - seit 1.5.0, je belegtem Platz
         eines Fachs mit sichtbar=1. Platz = Platznummer des Spiels
         (GetGuildBankItemInfo(tab, slot)), im Raster spaltenweise: Spalte =
         (Platz-1) div 7, Zeile = (Platz-1) mod 7. Ohne gekauftes Fach oder
         mit Daten aus 1.4.2 keine F/P-Zeilen; ist kein Fach gelesen oder
         einsehbar, je gekauftem Fach F mit sichtbar=0. Zaehlen nicht in E. Bei einem Export mit
         frischem Einlesen hat ein Fach, dessen Inhalt nicht frisch gelesen
         und gespeichert wurde, sichtbar=0 (keine alten Plaetze). Der Fachname
         kommt bei offener Bank immer aktuell aus dem Spiel.
      E  AnzahlT  AnzahlS  AnzahlC
    Reihenfolge: H, T..., S..., C..., I..., F..., P..., E (E immer zuletzt).
    Zeiten: Unix-Sekunden (Serverzeit). Fehlende Zahlen: 0. Spielernamen roh,
    so wie das Bank-Log sie liefert (in WoW Forever mit Nachnamen).
    Tabulatoren, Zeilenumbrueche und alle anderen Steuerzeichen (unter 0x20
    und 0x7F) in Texten werden durch Leerzeichen ersetzt, WoW-Steuerzeichen
    (Farben, Links) entfernt. Jeder Gegenstand aus einer P-Zeile steht auch
    in einer S-Zeile.
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale

local WebExport = {}
_G.GrindkeepWebExport = WebExport

WebExport.FORMAT_VERSION = 1
local OVERLAP = 7 * 86400 -- "seit dem letzten Export" mit einer Woche Ueberlappung

local function Print(msg)
    print("|cff2ecc71[Grindkeep]|r " .. tostring(msg))
end

-- Text ohne WoW-Steuerzeichen und ohne Steuerzeichen (Tabulator, Zeilenumbruch ...)
local function Clean(text)
    if text == nil then return "" end
    text = tostring(text)
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    text = text:gsub("|H.-|h%[?(.-)%]?|h", "%1")
    text = text:gsub("|T.-|t", ""):gsub("|A.-|a", "")
    text = text:gsub("|", "/")
    -- Tabulator, Zeilenumbruch und alle anderen Steuerzeichen (unter 0x20
    -- und 0x7F) werden zu Leerzeichen (Zusicherung in docs/GKW1.md)
    text = text:gsub("%c", " ")
    return text
end

local function Num(v)
    v = tonumber(v)
    if not v then return "0" end
    return string.format("%d", math.floor(v + 0.5))
end

local function Line(fields)
    local out = {}
    for i, f in ipairs(fields) do out[i] = Clean(f) end
    return table.concat(out, "\t")
end

local function ItemNameOf(e)
    local n = e.itemName or (e.itemLink and e.itemLink:match("|h%[(.-)%]|h"))
    if not n and e.itemID then n = "Item " .. e.itemID end
    return n or ""
end

-- Seltenheit eines Gegenstands (0-7) oder nil. Erst die Spiel-API, dann die
-- Farbe im gespeicherten Link (alt: |cffa335ee, neu: |cnIQ4:).
local LINK_COLOR_QUALITY = {
    ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3,
    ["a335ee"] = 4, ["ff8000"] = 5, ["e6cc80"] = 6, ["00ccff"] = 7,
}
function WebExport.QualityOf(itemID, itemLink)
    itemID = tonumber(itemID)
    local q
    if itemID and itemID > 0 then
        if C_Item and C_Item.GetItemQualityByID then
            local ok, v = pcall(C_Item.GetItemQualityByID, itemID)
            if ok then q = v end
        end
        if q == nil and GetItemInfo then
            local ok, _, _, v = pcall(GetItemInfo, itemID)
            if ok then q = v end
        end
    end
    if q == nil and type(itemLink) == "string" then
        q = tonumber(itemLink:match("|cnIQ(%d):"))
        if q == nil then
            local hex = itemLink:match("|c%x%x(%x%x%x%x%x%x)")
            q = hex and LINK_COLOR_QUALITY[hex:lower()]
        end
    end
    q = tonumber(q)
    if q and q >= 0 and q <= 8 then return math.floor(q) end
    return nil
end

-- Gegenstandsklasse und -unterklasse (seit 1.4.2) oder nil. GetItemInfoInstant
-- braucht keine Serverabfrage. Neuere Clients: C_Item.GetItemInfoInstant,
-- aeltere: globales GetItemInfoInstant. Rueckgabe 6 und 7: classID, subClassID.
function WebExport.ClassOf(itemID)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 then return nil end
    local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not f then return nil end
    local ok, _, _, _, _, _, classID, subClassID = pcall(f, itemID)
    classID, subClassID = tonumber(classID), tonumber(subClassID)
    if not ok or not classID or not subClassID or classID < 0 or subClassID < 0 then return nil end
    return math.floor(classID), math.floor(subClassID)
end

-- Adler-32 (ohne Bit-Operationen, laeuft in jedem Lua)
function WebExport.Adler32(s)
    local a, b = 1, 0
    for i = 1, #s do
        a = (a + s:byte(i)) % 65521
        b = (b + a) % 65521
    end
    return string.format("%08x", b * 65536 + a)
end

-- Baut die Nutzlast. mode: nil = seit dem letzten Export, "alles"/"all" = alles,
-- Zahl = die letzten n Tage. result: Ergebnis des Frisch-Einlesens (siehe
-- Core.lua, CompleteRefresh) oder nil. Rueckgabe: payload, Zaehler,
-- Beschreibung, sinceTs
function WebExport.BuildPayload(mode, result)
    local g = DB.GetGuildData()
    if not g then return nil end
    local now = DB.Now()

    local sinceTs, label = 0, L["WEB_ALL"]
    local m = mode and tostring(mode):lower() or nil
    local days = m and tonumber(m)
    if days and days > 0 then
        sinceTs, label = now - days * 86400, string.format(L["WEB_DAYS"], days)
    elseif m == "alles" or m == "all" then
        sinceTs, label = 0, L["WEB_ALL"]
    elseif g.lastWebExportTs then
        sinceTs, label = math.max(0, g.lastWebExportTs - OVERLAP), L["WEB_SINCE_LAST"]
    end

    local guild = GetGuildInfo and GetGuildInfo("player") or ""
    local realm = GetNormalizedRealmName and GetNormalizedRealmName() or ""
    local me = UnitName and UnitName("player") or ""
    local version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("Grindkeep", "Version"))
        or (GetAddOnMetadata and GetAddOnMetadata("Grindkeep", "Version")) or "?"
    local interface = GetBuildInfo and select(4, GetBuildInfo()) or 0

    local lines = {}
    local seen, order = {}, {} -- Gegenstaende fuer die I-Zeilen (Seltenheit)
    local function Remember(itemID, itemLink)
        itemID = tonumber(itemID)
        if not itemID or itemID <= 0 then return end
        if not seen[itemID] then seen[itemID] = { link = itemLink }; table.insert(order, itemID)
        elseif itemLink and not seen[itemID].link then seen[itemID].link = itemLink end
    end
    table.insert(lines, Line({ "H", WebExport.FORMAT_VERSION, guild, realm, me, Num(now), version, Num(sinceTs),
        g.bankMoney and Num(g.bankMoney) or "", Num(g.bankMoneyAt), Num(interface) }))

    -- Vorgaenge (chronologisch)
    local nT = 0
    for _, tx in ipairs(g.transactions or {}) do
        if (tonumber(tx.ts) or 0) >= sinceTs and not (DB.IsGhostRecord and DB.IsGhostRecord(tx)) then
            local action = tx.action == "withdrawal" and "withdraw" or tx.action
            table.insert(lines, Line({ "T", Num(tx.ts), tx.player or "", tx.kind or "", action or "",
                Num(tx.tab), tx.tabName or "", Num(tx.itemID), Num(tx.count), Num(tx.amount),
                tx.kind == "item" and ItemNameOf(tx) or "" }))
            if tx.kind == "item" then Remember(tx.itemID, tx.itemLink) end
            nT = nT + 1
        end
    end

    -- Faecher und Plaetze (seit 1.5.0), schon hier gelesen: jeder Gegenstand
    -- auf einem Platz muss auch im Bestand (S) stehen, die Webseite nimmt
    -- Name und Symbol von dort.
    local layout = DB.GetBankLayout and DB.GetBankLayout()
    -- Faecher, deren Inhalt bei diesem Export nicht frisch gelesen und
    -- gespeichert wurde: sichtbar=0, keine alten Plaetze. Fachnamen bei
    -- offener Bank immer aktuell aus dem Spiel (GetGuildBankTabInfo ist keine
    -- Server-Abfrage), auch wenn der Inhalt von einem frueheren Lesen stammt.
    local stale = result and type(result.staleTabs) == "table" and result.staleTabs or {}
    local S = _G.GrindkeepScanner
    local live = S and S.LiveTabNames and S.LiveTabNames()
    for _, tab in ipairs(layout or {}) do
        if stale[tab.tab] then tab.visible = false end
        if live and type(live[tab.tab]) == "string" then tab.name = live[tab.tab] end
    end
    local slotTotals, slotOrder = {}, {}
    for _, tab in ipairs(layout or {}) do
        if tab.visible then
            for _, sl in ipairs(tab.slots) do
                if not slotTotals[sl.itemID] then table.insert(slotOrder, sl.itemID) end
                slotTotals[sl.itemID] = (slotTotals[sl.itemID] or 0) + sl.count
            end
        end
    end

    -- Bestand (Gildenbank + Lager-Twinks), dazu Mindestbestaende
    local mins = DB.GetMinimums and DB.GetMinimums() or {}
    local listed, nS = {}, 0
    for _, e in ipairs(DB.GetCombinedInventory and DB.GetCombinedInventory("all") or {}) do
        local min = mins[e.itemID] and mins[e.itemID].count or 0
        table.insert(lines, Line({ "S", Num(e.itemID), ItemNameOf(e), Num(e.count), Num(e.bankCount),
            Num(e.storageCount), Num(min) }))
        listed[e.itemID] = true
        Remember(e.itemID, e.itemLink)
        nS = nS + 1
    end
    -- Gegenstaende, die nur auf einem Platz stehen (Bestand und Plaetze aus
    -- verschiedenen Staenden): mit der Menge laut Plaetzen in den Bestand
    local inv = DB.GetInventory and DB.GetInventory()
    for _, itemID in ipairs(slotOrder) do
        if not listed[itemID] then
            local known = inv and inv.items and inv.items[itemID]
            local min = mins[itemID] and mins[itemID].count or 0
            local e = { itemID = itemID, itemName = known and known.itemName, itemLink = known and known.itemLink }
            if not e.itemName and C_Item and C_Item.GetItemInfo then
                local ok, n = pcall(C_Item.GetItemInfo, itemID)
                if ok and type(n) == "string" then e.itemName = n end
            end
            table.insert(lines, Line({ "S", Num(itemID), ItemNameOf(e), Num(slotTotals[itemID]), Num(slotTotals[itemID]),
                "0", Num(min) }))
            listed[itemID] = true
            Remember(itemID, e.itemLink)
            nS = nS + 1
        end
    end
    -- Mindestbestaende fuer Gegenstaende, von denen gar nichts da ist
    for itemID, mdata in pairs(mins) do
        if not listed[itemID] and type(mdata) == "table" then
            table.insert(lines, Line({ "S", Num(itemID), mdata.itemName or ("Item " .. tostring(itemID)), "0", "0", "0",
                Num(mdata.count) }))
            Remember(itemID, mdata.itemLink)
            nS = nS + 1
        end
    end

    -- Sammelliste (offen und erledigt)
    local nC = 0
    for _, e in ipairs(DB.GetCollectList and DB.GetCollectList(true) or {}) do
        table.insert(lines, Line({ "C", Num(e.id), Num(e.itemID), ItemNameOf(e), Num(e.target), Num(e.have),
            e.done and "1" or "0", e.note or "" }))
        Remember(e.itemID, e.itemLink)
        nC = nC + 1
    end

    -- Faecher und Plaetze (seit 1.5.0) fuer die Faecher-Ansicht der Webseite.
    -- Vor den I-Zeilen gesammelt, damit auch Gegenstaende, die nur auf einem
    -- Platz vorkommen, eine I-Zeile bekommen; geschrieben nach den I-Zeilen.
    local layoutLines = {}
    if layout then
        local pLines = {}
        for _, tab in ipairs(layout) do
            local used = tab.visible and #tab.slots or 0
            table.insert(layoutLines, Line({ "F", Num(tab.tab), tab.name or "", tab.visible and "1" or "0", Num(used) }))
            if tab.visible then
                for _, s in ipairs(tab.slots) do
                    table.insert(pLines, Line({ "P", Num(tab.tab), Num(s.slot), Num(s.itemID), Num(s.count) }))
                    local known = inv and inv.items and inv.items[s.itemID]
                    Remember(s.itemID, known and known.itemLink)
                end
            end
        end
        for _, l in ipairs(pLines) do table.insert(layoutLines, l) end
    end

    -- Seltenheit je Gegenstand (seit 1.4.1), damit die Webseite die Namen
    -- in der passenden Farbe zeigen kann; seit 1.4.2 dahinter Klasse und
    -- Unterklasse fuer die Kategorien. Ohne bekannte Seltenheit keine Zeile:
    -- ein leeres Feld laese die Webseite als 0 (grau).
    for _, itemID in ipairs(order) do
        local q = WebExport.QualityOf(itemID, seen[itemID].link)
        if q then
            local fields = { "I", Num(itemID), Num(q) }
            local classID, subClassID = WebExport.ClassOf(itemID)
            if classID then
                fields[4], fields[5] = Num(classID), Num(subClassID)
            end
            table.insert(lines, Line(fields))
        end
    end

    for _, l in ipairs(layoutLines) do table.insert(lines, l) end

    table.insert(lines, Line({ "E", Num(nT), Num(nS), Num(nC) }))
    return table.concat(lines, "\n"), { t = nT, s = nS, c = nC, f = layout and #layout or 0 }, label, sinceTs
end

function WebExport.BuildCode(mode, result)
    local payload, counts, label, sinceTs = WebExport.BuildPayload(mode, result)
    if not payload then return nil end
    local enc = _G.GrindkeepComm and _G.GrindkeepComm._Base64Encode
    if not enc then return nil end
    return "GKW1:" .. enc(payload) .. ":" .. WebExport.Adler32(payload), counts, label, sinceTs
end

-- Alter in Worten ("12 Minuten", "3 Stunden", "2 Tagen")
local function AgeText(sec)
    sec = tonumber(sec) or 0
    local min = math.floor(sec / 60)
    if min < 1 then return L["WEB_AGE_LESS_MINUTE"] end
    if min == 1 then return L["WEB_AGE_MINUTE"] end
    if min < 120 then return string.format(L["WEB_AGE_MINUTES"], min) end
    local hours = math.floor(min / 60)
    if hours < 48 then return string.format(L["WEB_AGE_HOURS"], hours) end
    return string.format(L["WEB_AGE_DAYS"], math.floor(hours / 24))
end
WebExport.AgeText = AgeText

-- Hinweis zum Datenstand des Codes (seit 1.5.0). result: Ergebnis des
-- Frisch-Einlesens oder nil (Bank war geschlossen). Rueckgabe: Text oder nil.
function WebExport.StatusNote(result)
    if result == nil then
        local S = _G.GrindkeepScanner
        local age = S and S.StoredAge and S.StoredAge()
        if not age then return L["WEB_STORED_NEVER"] end
        local note = string.format(L["WEB_STORED_AGE"], AgeText(age))
        local stale = S and S.StaleTabList and S.StaleTabList() or {}
        if #stale > 0 then note = note .. " " .. string.format(L["WEB_STORED_STALE"], table.concat(stale, ", ")) end
        return note
    end
    if result.complete and result.reason == "recent" then
        local age = tonumber(result.age) or 0
        if age < 1 then return L["WEB_FRESH_RECENT_NOW"] end
        if age < 2 then return L["WEB_FRESH_RECENT_ONE"] end
        return string.format(L["WEB_FRESH_RECENT"], age)
    end
    if result.complete then return L["WEB_FRESH_OK"] end
    local parts = table.concat(result.missing or {}, ", ")
    -- Nur Faecher ohne Einsicht (nicht einsehbar, dazugekommen, nicht gemeldet)
    if result.onlyTabs then return string.format(L["WEB_FRESH_TABS"], parts) end
    if result.reason == "closed" then return string.format(L["WEB_FRESH_CLOSED"], parts) end
    if result.reason == "failed" then return string.format(L["WEB_FRESH_FAILED"], parts) end
    return string.format(L["WEB_FRESH_TIMEOUT"], parts)
end

local function ShowNow(mode, result)
    local code, counts, label = WebExport.BuildCode(mode, result)
    if not code then
        Print(L["WEB_NO_GUILD"])
        return
    end
    local g = DB.GetGuildData()
    if g then g.lastWebExportTs = DB.Now() end
    if _G.GrindkeepComm and _G.GrindkeepComm.ShowTextWindow then
        _G.GrindkeepComm.ShowTextWindow(L["WEB_TITLE"], code)
    end
    Print(string.format(L["WEB_DONE"], counts.t, label, counts.s, counts.c))
    local note = WebExport.StatusNote(result)
    if note then Print(note) end
end

-- /gkeep webseite: bei offener Bank erst frisch einlesen (seit 1.5.0)
function WebExport.Show(mode)
    local S = _G.GrindkeepScanner
    if S and S.RefreshForExport and S.IsBankOpen and S.IsBankOpen() then
        local status, recent = S.RefreshForExport("chat", function(result) ShowNow(mode, result) end)
        if status == "recent" then
            ShowNow(mode, recent)
            return
        elseif status == "running" then
            Print(L["REFRESH_RUNNING"])
            return
        elseif status == "started" then
            return
        end
    end
    ShowNow(mode, nil)
end
