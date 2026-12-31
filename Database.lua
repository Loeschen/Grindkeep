--[[
    Grindkeep - Database.lua

    Persistenz- und Datenmodell-Schicht. Kennt nichts von Events oder der
    Gildenbank-API selbst (das macht Core.lua) - hier geht es nur darum,
    WIE Transaktionen gespeichert, aggregiert und wieder abgefragt werden.

    Welche Log-Eintraege neu sind, entscheidet Core.lua (Abgleich mit den
    gespeicherten Daten, siehe dort). Diese Schicht speichert, rechnet
    Summen und beantwortet Abfragen fuer die Fenster.

    Schema von GrindkeepDB (SavedVariables):

    GrindkeepDB = {
        guilds = {
            ["<Gildenname>[-<Realm>]"] = {

                -- Rohdaten, chronologisch alt -> neu angehaengt.
                transactions = {
                    {
                        id,                          -- fortlaufende interne ID (kein Content-Hash!)
                        ts, player,
                        kind = "gold" | "item",
                        action = "deposit" | "withdraw" | "move" | "repair" | ...,
                        tab, tabName,
                        amount,                       -- nur kind == "gold" (Kupfer)
                        itemID, itemLink, count,       -- nur kind == "item"
                        itemName, itemQuality, itemType, -- item, evtl. erst spaeter befuellt
                    },
                    ...
                },

                nextSeq = 0,               -- Zaehler fuer die naechste transactions-ID
                transactionsById = {},     -- [id] = Index in transactions, fuer O(1)-Zugriff

                -- Vorberechnete Summen je Charakter.
                playerSummary = {
                    ["<Name>"] = {
                        goldDeposited = 0, goldWithdrawn = 0,
                        itemDeposits = 0, itemWithdrawals = 0,
                        byCategory = { ["<itemType|?>"] = { deposits = 0, withdrawals = 0 } },
                        lastActivity = 0,
                    },
                },

                -- Zuletzt bekannte Fachnamen: [tabIndex] = "Name"
                tabNames = {},

                -- Was beim letzten bestaetigten Scan im Log eines Fachs
                -- bzw. im Geld-Log sichtbar war (chronologisch), mit den
                -- IDs der zugehoerigen gespeicherten Eintraege - Grundlage
                -- fuer den Abgleich in Core.lua.
                logBaseline = { ["item:<tab>" | "gold"] = { { key, ts, id }, ... } },

                -- Manuelle Main-/Twink-Zuordnung: ["Twink"] = "Hauptcharakter"
                -- (immer direkt auf den Hauptcharakter, nie auf einen Twink)
                alts = {},

                -- Items, die beim Scan noch unbekannt waren: [itemID] = { id1, id2, ... },
                -- werden nachtraeglich ueber GET_ITEM_INFO_RECEIVED (Core.lua) aufgefuellt.
                pendingItems = {},

                -- Raid-Loot (siehe Loot.lua): wer hat welches Item wann bekommen.
                -- Chronologisch alt -> neu angehaengt, genau wie transactions oben -
                -- gleiches Muster, eigene Tabelle, da inhaltlich unabhaengig von der
                -- Gildenbank (Loot kommt aus CHAT_MSG_LOOT bzw. Gilden-Broadcast,
                -- nicht aus der Gildenbank-API).
                loot = {
                    {
                        id,                          -- fortlaufende interne ID
                        ts, recipient,
                        itemID, itemLink, itemName, itemQuality,
                        count,
                        raidName,                     -- Zonenname zum Zeitpunkt der Vergabe (best effort)
                        lootMethod,                   -- "master" | "group" | "personalloot" | ... (best effort)
                        reportedBy,                   -- nur gesetzt, wenn per Gilden-Broadcast uebernommen
                    },
                    ...
                },
                lootNextSeq = 0,
                lootById = {},
            },
        },
    }
]]

-- WICHTIG: SavedVariables stehen beim Ausfuehren dieser Datei noch NICHT
-- zur Verfuegung - WoW laedt sie erst, nachdem alle Dateien des Addons
-- gelaufen sind, und meldet das dann mit ADDON_LOADED. Alles, was
-- gespeicherte Daten liest (Migration, Aufraeumen, Einstellungen fuer
-- Fenster/Minimap), passiert deshalb in Database.OnLoad() weiter unten,
-- das Core.lua beim ADDON_LOADED dieses Addons aufruft. Der Platzhalter
-- hier verhindert nur Fehler, falls vorher schon etwas darauf zugreift.
GrindkeepDB = GrindkeepDB or {}

local Texte = _G.GrindkeepTexte

local Database = {}
_G.GrindkeepDatabase = Database

-- ============================================================
-- Namen (seit 1.4.2, siehe Names.lua)
-- ============================================================
-- WoW Forever: Charaktere haben Vor- UND Nachnamen ("Krunolf Wackelzahn").
-- 1.3.1 bis 1.4.1 haben nur den Vornamen als Schluessel benutzt - dann
-- landeten "Anna Meier-Schulz" und "Anna Krause" in derselben Bilanz. Seit
-- 1.4.2 ist der Schluessel der volle Name; ein Realm-Anhang nur bei einem
-- verbundenen (nicht dem eigenen) Realm. Ein Bindestrich im Nachnamen ist
-- kein Realm. Auf Retail (Namen ohne Leerzeichen) aendert sich nichts.
local function FirstWord(n)
    n = (n or ""):gsub("^%s+", ""):gsub("%s+$", "")
    return (n:match("^(%S+)") or n)
end

function Database.NameKey(name)
    return _G.GrindkeepNames.Key(name)
end
local NameKey = Database.NameKey
Database.FirstWord = FirstWord

-- Einheitliche Uhr fuer alle gespeicherten Zeitpunkte: die Serverzeit.
-- Die Uhr des eigenen PCs kann falsch gehen oder springen (Zeitumstellung,
-- falsch gestellte Uhr) - dann wuerden Vorgaenge beim Abgleich nicht mehr
-- wiedererkannt oder Zeitangaben verschiedener Spieler passten nicht
-- zusammen.
function Database.Now()
    if GetServerTime then
        local ok, t = pcall(GetServerTime)
        if ok and type(t) == "number" and t > 0 then return t end
    end
    return time()
end

-- ============================================================
-- Gilden-Schluessel
-- ============================================================
-- GetGuildInfo liefert den Realm NUR, wenn die Gilde auf einem anderen
-- Realm als der eigene Charakter liegt. Fuer die eigene Heimat-Gilde
-- kommt nil zurueck - ohne Rueckfall wuerden zwei gleichnamige Gilden auf
-- verschiedenen Realms denselben Datentopf teilen. Deshalb faellt der
-- Schluessel auf den eigenen Realm zurueck. Liefert ein Client gar keinen
-- Realm (z.B. ein realmloses Spiel), bleibt es beim reinen Gildennamen.
local function NormalizeRealm(realm)
    if type(realm) ~= "string" then return nil end
    realm = realm:gsub("[%s%-]", "")
    if realm == "" then return nil end
    return realm
end

-- Rueckgabe: neuer Schluessel, Liste frueherer Schluessel derselben Gilde
local function GuildKeyParts()
    local name, _, _, rawRealm = GetGuildInfo("player")
    if not name then return nil end
    -- Realm ohne Leerzeichen/Bindestriche: GetGuildInfo liefert "Die Aldor",
    -- GetNormalizedRealmName "DieAldor" - beides soll derselbe Schluessel sein.
    local realm = NormalizeRealm(rawRealm) or NormalizeRealm(GetNormalizedRealmName and GetNormalizedRealmName())
    local key = realm and (name .. "-" .. realm) or name
    local legacy = { name }
    if type(rawRealm) == "string" and rawRealm ~= "" then
        table.insert(legacy, name .. "-" .. rawRealm)
    end
    return key, legacy
end

local function GuildKey()
    return (GuildKeyParts())
end
Database.GuildKey = GuildKey

local function EnsureGuildData(key)
    GrindkeepDB.guilds = GrindkeepDB.guilds or {}
    local g = GrindkeepDB.guilds[key]
    if not g then
        g = {
            transactions = {},
            nextSeq = 0,
            transactionsById = {},
            playerSummary = {},
            alts = {},
            tabNames = {},
            pendingItems = {},
            loot = {},
            lootNextSeq = 0,
            lootById = {},
            inventory = { items = {}, scannedAt = nil, tabs = {} },
            minimums = {},
        }
        GrindkeepDB.guilds[key] = g
    end
    -- Absicherung fuer Daten aus einer aelteren Version dieses Addons,
    -- die einzelne Felder noch nicht kannte (Migration light).
    g.transactions = g.transactions or {}
    g.nextSeq = g.nextSeq or 0
    g.transactionsById = g.transactionsById or {}
    g.playerSummary = g.playerSummary or {}
    g.tabNames = g.tabNames or {}
    g.logBaseline = g.logBaseline or {}
    g.alts = g.alts or {}
    g.pendingItems = g.pendingItems or {}
    g.loot = g.loot or {}
    g.lootNextSeq = g.lootNextSeq or 0
    g.lootById = g.lootById or {}
    -- Bestand (Inhalt der Faecher) und Mindestbestaende - seit v0.8.
    -- Bewusst getrennt von den Transaktionen: das Log sagt, wer etwas
    -- bewegt hat, der Bestand sagt, was JETZT drin liegt. Beides ist
    -- unabhaengig voneinander nutzbar.
    g.inventory = g.inventory or { items = {}, scannedAt = nil, tabs = {} }
    g.inventory.items = g.inventory.items or {}
    g.inventory.tabs = g.inventory.tabs or {}
    g.minimums = g.minimums or {}
    return g
end
Database.EnsureGuildData = EnsureGuildData

-- Daten eines alten Schluessels in den neuen uebernehmen. Vorgaenge, die
-- es in beiden gibt, werden nur einmal uebernommen (gleicher Abgleich wie
-- beim Import, siehe Core.lua).
local MergeGuildData -- unten definiert (braucht RebuildSummaries)

local function GetGuildData()
    local key, legacyKeys = GuildKeyParts()
    if not key then return nil end
    -- Uebernahme aus Versionen bis 0.9.x, die den Realm fuer die eigene
    -- Gilde weggelassen bzw. anders geschrieben haben.
    if GrindkeepDB.guilds then
        for _, legacyKey in ipairs(legacyKeys) do
            local old = legacyKey ~= key and GrindkeepDB.guilds[legacyKey]
            if old then
                if GrindkeepDB.guilds[key] == nil then
                    GrindkeepDB.guilds[key] = old
                else
                    MergeGuildData(EnsureGuildData(key), EnsureGuildData(legacyKey))
                end
                GrindkeepDB.guilds[legacyKey] = nil
            end
        end
    end
    return EnsureGuildData(key)
end
Database.GetGuildData = GetGuildData

-- ============================================================
-- Spieler-Summary
-- ============================================================
local function EnsurePlayerSummary(g, name)
    local s = g.playerSummary[name]
    if not s then
        s = {
            goldDeposited = 0,
            goldWithdrawn = 0,
            itemDeposits = 0,
            itemWithdrawals = 0,
            byCategory = {},
            lastActivity = 0,
            txCount = 0,
        }
        g.playerSummary[name] = s
    end
    return s
end
Database.EnsurePlayerSummary = EnsurePlayerSummary

-- Unbekannte Kategorie wird neutral als "?" gespeichert und erst bei der
-- Anzeige uebersetzt - sonst stuende in den Daten englischer Spieler
-- dauerhaft das deutsche Wort "Unbekannt".
Database.UNKNOWN_CATEGORY = "?"

local function BumpCategory(summary, category, action, count)
    category = category or Database.UNKNOWN_CATEGORY
    local cat = summary.byCategory[category]
    if not cat then
        cat = { deposits = 0, withdrawals = 0 }
        summary.byCategory[category] = cat
    end
    if action == "deposit" then
        cat.deposits = cat.deposits + count
    elseif action == "withdraw" then
        cat.withdrawals = cat.withdrawals + count
    end
end

-- ============================================================
-- Main-/Twink-Verwaltung (manuell)
-- ============================================================
-- Die Zuordnung ist immer genau eine Ebene tief: jeder Twink zeigt direkt
-- auf seinen Hauptcharakter, nie auf einen anderen Twink. Ketten (A -> B,
-- B -> C) oder Schleifen (A -> B, B -> A) wuerden sonst Gold doppelt
-- zaehlen oder Eintraege verschwinden lassen. Das gilt auch fuer
-- Zuordnungen, die per Gilden-Abgleich hereinkommen (Comm.lua ruft
-- ebenfalls SetAlt auf).
-- Offene Kurznamen in den Twink-Zuordnungen (seit 1.5.1, siehe
-- Database.ShortAltsOpen weiter unten). Gilt nur fuer diese Sitzung.
--   g:      Gildendaten, fuer die "open" gilt
--   open:   nil = unbekannt (neu pruefen), true/false
--   sig:    Stand der Quellen beim letzten Versuch (Vorgaenge, Loot, Gildenliste)
--   count:  Mitgliederzahl bei der letzten Pruefung (Gildenliste vollstaendig?)
--   waiting: Gildenliste noch nicht stabil, bald erneut pruefen (Core.lua)
--   reported: in dieser Sitzung schon im Chat genannte Aufloesungen
--   pendingReport: aufgeloest, aber noch nicht erfolgreich im Chat gemeldet
--   gapTries: Pruefungen mit Luecken in der Gildenliste seit dem letzten Ereignis
--   guildName, switched: Gildenname dieser Sitzung; true nach einem Wechsel
--   hinted: Hinweis im Chat schon gezeigt
--   runs:   Zahl der vollen Aufloese-Versuche (fuer die Tests)
--   changed: der letzte Versuch hat Zuordnungen geaendert
--   ready:   Database.OnLoad ist gelaufen
local altState = { g = nil, open = nil, sig = nil, count = nil, waiting = false, hinted = false, runs = 0,
    changed = false, ready = false, reported = {}, pendingReport = {}, gapTries = 0 }
Database.altState = altState

local function ResolveMain(alts, name)
    name = NameKey(name)
    local seen = {}
    local current = name
    while alts[current] and not seen[current] do
        seen[current] = true
        current = alts[current]
    end
    return current
end

-- Dauerhafte Merker "nicht eindeutig" (seit 1.5.1, g.unclearShortAlts:
-- Kurzname -> true; aeltere Versionen uebersehen das Feld). Ein Merker
-- verschwindet, sobald der Kurzname nicht mehr in den Zuordnungen steht
-- (bereinigt mit /gkeep alt, /gkeep unalt oder dem Menue).
local function PruneUnclear(g)
    if type(g.unclearShortAlts) ~= "table" then
        g.unclearShortAlts = nil
        return
    end
    local present = {}
    for alt, main in pairs(g.alts or {}) do present[alt] = true; present[main] = true end
    local any = false
    for name in pairs(g.unclearShortAlts) do
        if present[name] then any = true else g.unclearShortAlts[name] = nil end
    end
    if not any then g.unclearShortAlts = nil end
end

function Database.SetAlt(twinkName, mainName)
    local g = GetGuildData()
    if not g or type(twinkName) ~= "string" or type(mainName) ~= "string" then return false end
    twinkName, mainName = NameKey(twinkName), NameKey(mainName)
    if twinkName == "" or mainName == "" or twinkName == mainName then return false end

    local root = ResolveMain(g.alts, mainName)
    if root == twinkName then
        -- Der Hauptcharakter haengt selbst schon an diesem Twink - die
        -- Zuordnung wuerde eine Schleife bilden.
        return false
    end

    g.alts[twinkName] = root
    -- War der neue Twink bisher selbst Hauptcharakter, ziehen seine
    -- Twinks mit zum neuen Hauptcharakter um.
    for alt, main in pairs(g.alts) do
        if main == twinkName then g.alts[alt] = root end
    end
    -- Selbstverweise koennen aus aelteren Versionen stammen - aufraeumen.
    for alt, main in pairs(g.alts) do
        if alt == main then g.alts[alt] = nil end
    end
    altState.open = nil -- Kurznamen neu pruefen (Gilden-Abgleich mit 1.4.1)
    PruneUnclear(g)
    return true
end

function Database.ClearAlt(twinkName)
    local g = GetGuildData()
    twinkName = NameKey(twinkName)
    if not g or not twinkName or not g.alts[twinkName] then return false end
    g.alts[twinkName] = nil
    altState.open = nil
    PruneUnclear(g)
    return true
end

function Database.GetMain(name)
    local g = GetGuildData()
    if not g then return name end
    return ResolveMain(g.alts, name)
end

-- Repariert Zuordnungen aus Versionen bis 0.9.x, in denen Ketten und
-- Schleifen noch moeglich waren: danach zeigt jeder Twink direkt auf
-- seinen Hauptcharakter.
local function NormalizeAlts(g)
    -- seit 1.3.1: alle Namen auf den einheitlichen Schluessel bringen
    local keyed = {}
    for alt, main in pairs(g.alts) do
        local a, m = NameKey(alt), NameKey(main)
        if type(a) == "string" and type(m) == "string" and a ~= "" and m ~= "" and a ~= m then
            keyed[a] = m
        end
    end
    g.alts = keyed
    local fixed = {}
    for alt in pairs(g.alts) do
        local root = ResolveMain(g.alts, alt)
        if root ~= alt then fixed[alt] = root end
    end
    g.alts = fixed
    altState.open = nil
end
Database.NormalizeAlts = NormalizeAlts

-- ============================================================
-- Transaktion speichern
-- ============================================================
-- record: { ts, player, kind, action, tab, tabName, amount,
--           itemID, itemLink, count, itemName, itemQuality, itemType }
-- Core.lua hat zu diesem Zeitpunkt bereits entschieden, dass dieser
-- Eintrag neu ist (siehe dortige ComputeNewCount-Logik) - hier wird
-- ungeprueft gespeichert und eine fortlaufende interne ID vergeben.
-- Rueckgabe: die vergebene ID.
-- Rechnet einen einzelnen Eintrag in eine Summen-Tabelle ein. Wird fuer
-- die laufende Gesamtbilanz (playerSummary), fuer den kompletten
-- Neuaufbau (RebuildSummaries) und fuer die Zeitraum-Uebersicht benutzt,
-- damit alle drei garantiert gleich rechnen.
local function NewSummary()
    return {
        goldDeposited = 0, goldWithdrawn = 0,
        itemDeposits = 0, itemWithdrawals = 0,
        byCategory = {}, lastActivity = 0, txCount = 0,
    }
end

local function ApplyToSummary(summaryMap, record)
    local name = NameKey(record.player or "?")
    local summary = summaryMap[name]
    if not summary then
        summary = NewSummary()
        summaryMap[name] = summary
    end
    if record.ts and record.ts > summary.lastActivity then
        summary.lastActivity = record.ts
    end
    summary.txCount = (summary.txCount or 0) + 1

    if record.kind == "gold" then
        if record.action == "deposit" then
            summary.goldDeposited = summary.goldDeposited + (record.amount or 0)
        elseif record.action == "withdraw" or record.action == "withdrawal" then
            summary.goldWithdrawn = summary.goldWithdrawn + (record.amount or 0)
        end
        -- "repair" wird mitgeloggt, aber bewusst nicht als Ein-/Auszahlung gewertet.
    elseif record.kind == "item" then
        if record.action == "deposit" then
            summary.itemDeposits = summary.itemDeposits + (record.count or 0)
            BumpCategory(summary, record.itemType, "deposit", record.count or 0)
        elseif record.action == "withdraw" then
            summary.itemWithdrawals = summary.itemWithdrawals + (record.count or 0)
            BumpCategory(summary, record.itemType, "withdraw", record.count or 0)
        end
        -- "move" (Tab-zu-Tab) wird gespeichert, aber nicht in die Bilanz gerechnet.
    end
end

-- Baut Indizes und Gesamtsummen einer Gilde komplett aus den Rohdaten
-- neu auf. Noetig nach dem Aufraeumen alter Eintraege und beim Umstieg
-- von aelteren Versionen (andere Kategorie-Schluessel).
local function RebuildSummaries(g)
    g.playerSummary = {}
    g.transactionsById = {}
    for i, record in ipairs(g.transactions) do
        if record.id then g.transactionsById[record.id] = i end
        ApplyToSummary(g.playerSummary, record)
    end
    g.lootById = {}
    for i, entry in ipairs(g.loot) do
        if entry.id then g.lootById[entry.id] = i end
    end
end
Database.RebuildSummaries = RebuildSummaries

MergeGuildData = function(dst, src)
    local M = _G.GrindkeepMatcher
    local function mergeList(dstList, srcList, keyFn, tolFn)
        local visible = {}
        for i, rec in ipairs(srcList) do visible[i] = { key = (keyFn or M.RecordKey)(rec), ts = rec.ts or 0, rec = rec } end
        table.sort(visible, function(a, b) return a.ts > b.ts end)
        local newIdx = M and M.FindNewEntries(visible, dstList, Database.Now(), keyFn, tolFn) or {}
        for n = #newIdx, 1, -1 do table.insert(dstList, visible[newIdx[n]].rec) end
    end
    if M then
        mergeList(dst.transactions, src.transactions)
        mergeList(dst.loot, src.loot, M.LootKey, M.LootTolerance)
        -- IDs neu vergeben, damit sie eindeutig bleiben
        local seq = 0
        for _, rec in ipairs(dst.transactions) do seq = seq + 1; rec.id = seq end
        dst.nextSeq = seq
        seq = 0
        for _, e in ipairs(dst.loot) do seq = seq + 1; e.id = seq end
        dst.lootNextSeq = seq
        dst.pendingItems = {}
    end
    for alt, main in pairs(src.alts or {}) do
        local a = NameKey(alt)
        if dst.alts[a] == nil then dst.alts[a] = NameKey(main) end
    end
    NormalizeAlts(dst)
    for itemID, min in pairs(src.minimums or {}) do
        if dst.minimums[itemID] == nil then dst.minimums[itemID] = min end
    end
    RebuildSummaries(dst)
end


-- record: { ts, player, kind, action, tab, tabName, amount,
--           itemID, itemLink, count, itemName, itemQuality, itemType }
-- Core.lua hat zu diesem Zeitpunkt bereits entschieden, dass dieser
-- Eintrag neu ist - hier wird gespeichert und eine fortlaufende interne
-- ID vergeben. Rueckgabe: die vergebene ID.
function Database.AddTransaction(record)
    local g = GetGuildData()
    if not g or type(record) ~= "table" then return nil end
    if type(record.player) ~= "string" or record.player == "" then record.player = "?" end

    g.nextSeq = g.nextSeq + 1
    record.id = g.nextSeq
    table.insert(g.transactions, record)
    g.transactionsById[record.id] = #g.transactions

    ApplyToSummary(g.playerSummary, record)
    return record.id
end

-- Spielernamen eines Datensatzes nachtragen (der Scan hatte ihn als "?"
-- gespeichert, weil das Log den Namen noch nicht kannte).
function Database.SetTransactionPlayer(id, player)
    local g = GetGuildData()
    if not g or type(player) ~= "string" or player == "" or player == "?" then return false end
    local idx = g.transactionsById[id]
    local rec = idx and g.transactions[idx]
    if not rec then return false end
    rec.player = player
    RebuildSummaries(g)
    return true
end

-- Datensaetze entfernen. ids: { [id] = true }. Rueckgabe: Anzahl entfernt.
function Database.RemoveTransactions(ids)
    local g = GetGuildData()
    if not g or type(ids) ~= "table" or next(ids) == nil then return 0 end
    local kept, removed = {}, 0
    for _, rec in ipairs(g.transactions) do
        if rec.id and ids[rec.id] then removed = removed + 1 else table.insert(kept, rec) end
    end
    if removed > 0 then
        g.transactions = kept
        RebuildSummaries(g)
    end
    return removed
end

-- Alle gespeicherten Eintraege eines Scan-Ziels (ein Fach oder das
-- Geld-Log) ab einem Zeitpunkt - Grundlage fuer den Abgleich in Core.lua.
function Database.GetTransactionsForTarget(kind, tab, sinceTs)
    local g = GetGuildData()
    if not g then return {} end
    local out = {}
    for _, tx in ipairs(g.transactions) do
        if tx.kind == kind and (kind ~= "item" or tx.tab == tab)
            and (tx.ts or 0) >= (sinceTs or 0) then
            table.insert(out, tx)
        end
    end
    return out
end

-- ============================================================
-- Nachtraegliche Item-Anreicherung (async Item-Cache, siehe Core.lua)
-- ============================================================
function Database.QueueItemLookup(itemID, id)
    local g = GetGuildData()
    if not g or not itemID or not id then return end
    g.pendingItems[itemID] = g.pendingItems[itemID] or {}
    table.insert(g.pendingItems[itemID], id)
end

function Database.EnrichItem(itemID, itemName, itemLink, itemQuality, itemType)
    local g = GetGuildData()
    if not g then return end
    local ids = g.pendingItems[itemID]
    if not ids then return end

    for _, id in ipairs(ids) do
        local idx = g.transactionsById[id]
        local record = idx and g.transactions[idx]
        if record and not record.itemName then
            record.itemName = itemName
            record.itemLink = record.itemLink or itemLink
            record.itemQuality = itemQuality
            record.itemType = itemType

            if record.action == "deposit" or record.action == "withdraw" then
                local summary = g.playerSummary[NameKey(record.player)]
                if summary then
                    local unknown = summary.byCategory[Database.UNKNOWN_CATEGORY]
                    if unknown then
                        if record.action == "deposit" then
                            unknown.deposits = math.max(0, unknown.deposits - (record.count or 0))
                        else
                            unknown.withdrawals = math.max(0, unknown.withdrawals - (record.count or 0))
                        end
                    end
                    BumpCategory(summary, itemType, record.action, record.count or 0)
                end
            end
        end
    end

    g.pendingItems[itemID] = nil
end

-- ============================================================
-- Getter-API fuers UI
-- ============================================================
-- Summen je Charakter fuer einen Zeitraum (sinceTs = nil: alles). Fuer
-- "alles" gibt es die laufend gepflegte Gesamtbilanz, fuer einen
-- Zeitraum wird aus den Rohdaten gerechnet - mit derselben Logik.
local function ComputeSummaries(g, sinceTs)
    if not sinceTs then return g.playerSummary end
    local map = {}
    for _, record in ipairs(g.transactions) do
        if (record.ts or 0) >= sinceTs then
            ApplyToSummary(map, record)
        end
    end
    return map
end
Database.ComputeSummaries = ComputeSummaries

local function AggregatedSummary(g, name, summaryMap)
    summaryMap = summaryMap or g.playerSummary
    local main = ResolveMain(g.alts, name)
    local members = { main }
    for twink, m in pairs(g.alts) do
        if m == main and twink ~= main then table.insert(members, twink) end
    end

    local agg = NewSummary()
    for _, member in ipairs(members) do
        local s = summaryMap[member]
        if s then
            agg.goldDeposited = agg.goldDeposited + s.goldDeposited
            agg.goldWithdrawn = agg.goldWithdrawn + s.goldWithdrawn
            agg.itemDeposits = agg.itemDeposits + s.itemDeposits
            agg.itemWithdrawals = agg.itemWithdrawals + s.itemWithdrawals
            if s.lastActivity > agg.lastActivity then agg.lastActivity = s.lastActivity end
            agg.txCount = agg.txCount + (s.txCount or 0)
            for cat, v in pairs(s.byCategory) do
                local c = agg.byCategory[cat] or { deposits = 0, withdrawals = 0 }
                c.deposits = c.deposits + v.deposits
                c.withdrawals = c.withdrawals + v.withdrawals
                agg.byCategory[cat] = c
            end
        end
    end
    return agg
end
Database.AggregatedSummary = AggregatedSummary

-- Grindkeep:GetPlayerList(sortBy, sinceTs)
-- sortBy: "net" (Standard), "deposits", "activity", "name"
-- sinceTs: nur Vorgaenge ab diesem Zeitpunkt (nil = gesamter Verlauf)
function Database.GetPlayerList(sortBy, sinceTs)
    local g = GetGuildData()
    if not g then return {} end
    sortBy = sortBy or "net"
    local summaryMap = ComputeSummaries(g, sinceTs)

    local roots = {}
    for name in pairs(summaryMap) do
        roots[ResolveMain(g.alts, name)] = true
    end
    if not sinceTs then
        -- Gesamtansicht: Hauptcharaktere auch dann zeigen, wenn nur ihre
        -- Twinks etwas in der Bank bewegt haben.
        for _, main in pairs(g.alts) do roots[main] = true end
    end

    local list = {}
    for name in pairs(roots) do
        local summary = AggregatedSummary(g, name, summaryMap)
        table.insert(list, { name = name, net = summary.goldDeposited - summary.goldWithdrawn, summary = summary })
    end

    table.sort(list, function(a, b)
        if sortBy == "deposits" then
            if a.summary.goldDeposited ~= b.summary.goldDeposited then
                return a.summary.goldDeposited > b.summary.goldDeposited
            end
        elseif sortBy == "activity" then
            if a.summary.lastActivity ~= b.summary.lastActivity then
                return a.summary.lastActivity > b.summary.lastActivity
            end
        elseif sortBy ~= "name" then
            if a.net ~= b.net then return a.net > b.net end
        end
        return a.name < b.name
    end)

    return list
end

-- Grindkeep:GetPlayerDetails(playerName, sinceTs)
function Database.GetPlayerDetails(playerName, sinceTs)
    local g = GetGuildData()
    if not g or not playerName then return nil end
    playerName = NameKey(playerName)
    local summaryMap = ComputeSummaries(g, sinceTs)

    local twinks = {}
    for twink, main in pairs(g.alts) do
        if main == playerName then table.insert(twinks, twink) end
    end
    table.sort(twinks)

    return {
        name = playerName,
        isTwinkOf = g.alts[playerName],
        twinks = twinks,
        own = summaryMap[playerName],
        aggregated = AggregatedSummary(g, playerName, summaryMap),
    }
end

-- Summen ueber die ganze Gilde fuer die Uebersicht (sinceTs = nil: alles).
function Database.GetGuildTotals(sinceTs)
    local totals = { goldIn = 0, goldOut = 0, itemsIn = 0, itemsOut = 0, txCount = 0, players = 0, lastActivity = 0 }
    local g = GetGuildData()
    if not g then return totals end
    for _, s in pairs(ComputeSummaries(g, sinceTs)) do
        totals.goldIn = totals.goldIn + (s.goldDeposited or 0)
        totals.goldOut = totals.goldOut + (s.goldWithdrawn or 0)
        totals.itemsIn = totals.itemsIn + (s.itemDeposits or 0)
        totals.itemsOut = totals.itemsOut + (s.itemWithdrawals or 0)
        totals.txCount = totals.txCount + (s.txCount or 0)
        if (s.txCount or 0) > 0 then totals.players = totals.players + 1 end
        if (s.lastActivity or 0) > totals.lastActivity then totals.lastActivity = s.lastActivity end
    end
    return totals
end

-- Anzahl aller gespeicherten Vorgaenge (unabhaengig vom Zeitraum)
function Database.CountTransactions()
    local g = GetGuildData()
    return g and #g.transactions or 0
end

-- Wann wurde das Bank-Log zuletzt vollstaendig gelesen, und wie viele
-- Faecher waren dabei einsehbar? Fuer die Statuszeile und den Hinweis,
-- warum noch nichts angezeigt wird.
function Database.SetLastLogScan(itemTabs)
    local g = GetGuildData()
    if not g then return end
    g.lastLogScan = { at = Database.Now(), tabs = itemTabs or 0 }
end

function Database.GetLastLogScan()
    local g = GetGuildData()
    return g and g.lastLogScan or nil
end

-- Suche ueber alle Vorgaenge (neueste zuerst).
-- filter = {
--   text   = Teilstring in Spieler-, Item- oder Fachname (ohne Gross/klein),
--   itemID = exakte Item-ID (z.B. aus einem eingefuegten Itemlink),
--   kind   = "gold" | "item" | nil,
--   action = "deposit" | "withdraw" | "move" | "repair" | ... | nil,
--   player = Charakter; schliesst dessen Twinks mit ein,
--   sinceTs = nur ab diesem Zeitpunkt,
--   limit  = hoechstens so viele Treffer (Standard 500),
-- }
function Database.SearchTransactions(filter)
    local g = GetGuildData()
    if not g then return {} end
    filter = filter or {}
    local text = filter.text and filter.text ~= "" and Texte.Lower(filter.text) or nil
    local limit = filter.limit or 500

    local players
    if filter.player then
        players = {}
        local main = ResolveMain(g.alts, filter.player)
        players[main] = true
        for twink, m in pairs(g.alts) do
            if m == main then players[twink] = true end
        end
    end

    local out = {}
    -- Rueckwaerts laufen: die Daten sind grob chronologisch angehaengt,
    -- so kommen die neuesten Treffer zuerst und das Limit greift sinnvoll.
    for i = #g.transactions, 1, -1 do
        local tx = g.transactions[i]
        local ok = true
        if filter.kind and tx.kind ~= filter.kind then ok = false end
        if ok and filter.action then
            local action = tx.action == "withdrawal" and "withdraw" or tx.action
            if action ~= filter.action then ok = false end
        end
        if ok and filter.sinceTs and (tx.ts or 0) < filter.sinceTs then ok = false end
        if ok and players and not players[NameKey(tx.player or "?")] then ok = false end
        if ok and filter.itemID and tx.itemID ~= filter.itemID then ok = false end
        if ok and text then
            local hay = Texte.Lower((tx.player or "") .. "\1" .. (tx.itemName or "") .. "\1" .. (tx.tabName or ""))
            if not hay:find(text, 1, true) then ok = false end
        end
        if ok then
            table.insert(out, tx)
            if #out >= limit then break end
        end
    end

    table.sort(out, function(a, b)
        if (a.ts or 0) ~= (b.ts or 0) then return (a.ts or 0) > (b.ts or 0) end
        return (a.id or 0) > (b.id or 0)
    end)
    return out
end

-- Grindkeep:GetPlayerTransactions(playerName, categoryFilter, timeRange)
function Database.GetPlayerTransactions(playerName, categoryFilter, timeRange)
    local g = GetGuildData()
    if not g or not playerName then return {} end
    playerName = NameKey(playerName)

    local fromTs, toTs
    if type(timeRange) == "number" then
        fromTs = Database.Now() - timeRange
    elseif type(timeRange) == "table" then
        fromTs = timeRange.from
        toTs = timeRange.to
    end

    local out = {}
    for _, tx in ipairs(g.transactions) do
        if NameKey(tx.player) == playerName then
            local matchesCategory =
                (not categoryFilter or categoryFilter == "all")
                or (categoryFilter == "gold" and tx.kind == "gold")
                or (categoryFilter == "item" and tx.kind == "item")
                or (tx.itemType == categoryFilter)
            local matchesTime =
                (not fromTs or (tx.ts or 0) >= fromTs) and
                (not toTs or (tx.ts or 0) <= toTs)

            if matchesCategory and matchesTime then
                table.insert(out, tx)
            end
        end
    end

    table.sort(out, function(a, b) return (a.ts or 0) > (b.ts or 0) end)
    return out
end

-- ============================================================
-- Loot-Tracking (Raid-Beute: wer hat welches Item bekommen)
-- ============================================================
-- record: { ts, itemID, itemLink, itemName, itemQuality, count,
--           recipient, raidName, lootMethod, reportedBy }
-- Wie bei AddTransaction: der Aufrufer (Loot.lua) hat Dedup bereits
-- ueber einen kurzlebigen Fingerprint-Cache entschieden, dass dieser
-- Eintrag neu ist - hier wird ungeprueft gespeichert und eine
-- fortlaufende interne ID vergeben.
function Database.AddLoot(record)
    local g = GetGuildData()
    if not g or type(record) ~= "table" then return nil end

    g.lootNextSeq = g.lootNextSeq + 1
    record.id = g.lootNextSeq
    table.insert(g.loot, record)
    g.lootById[record.id] = #g.loot
    return record.id
end

-- Grindkeep:GetLootForItem(itemID, itemLinkFallback) - alle bekannten
-- Vergaben eines Items, neueste zuerst. itemLinkFallback greift nur,
-- wenn itemID nicht ermittelt werden konnte (sehr seltene, dem Client
-- unbekannte Items).
function Database.GetLootForItem(itemID, itemLinkFallback)
    local g = GetGuildData()
    if not g then return {} end

    local out = {}
    for _, entry in ipairs(g.loot) do
        local matches
        if itemID and entry.itemID then
            matches = entry.itemID == itemID
        else
            matches = itemLinkFallback ~= nil and entry.itemLink == itemLinkFallback
        end
        if matches then table.insert(out, entry) end
    end
    table.sort(out, function(a, b) return (a.ts or 0) > (b.ts or 0) end)
    return out
end

-- Grindkeep:SearchLoot(query) - einfache, case-insensitive Teilstring-
-- Suche ueber Item- und Empfaengername (fuer /gkeep loot check und das
-- Such-Fenster in Loot.lua).
function Database.SearchLoot(query)
    local g = GetGuildData()
    if not g or not query or query == "" then return {} end
    query = Texte.Lower(query)

    local out = {}
    for _, entry in ipairs(g.loot) do
        local name = Texte.Lower(entry.itemName or (entry.itemLink and entry.itemLink:match("%[(.-)%]")) or "")
        local recipient = Texte.Lower(entry.recipient or "")
        if name:find(query, 1, true) or recipient:find(query, 1, true) then
            table.insert(out, entry)
        end
    end
    table.sort(out, function(a, b) return (a.ts or 0) > (b.ts or 0) end)
    return out
end

-- Grindkeep:GetRecentLoot(limit) - die letzten `limit` Eintraege,
-- neueste zuerst (Standardansicht, wenn noch keine Suche eingegeben ist).
function Database.GetRecentLoot(limit)
    local g = GetGuildData()
    if not g then return {} end
    limit = limit or 50

    local out = {}
    for i = #g.loot, 1, -1 do
        table.insert(out, g.loot[i])
        if #out >= limit then break end
    end
    return out
end

-- Grindkeep:GetLootPlayerStats(sortBy) - aggregiert die komplette Loot-
-- Historie je Empfaenger (Gesamtstueckzahl, Anzahl Vergabe-Ereignisse,
-- letzte Aktivitaet). Fuer die Statistik-Ansicht im Loot-Fenster
-- (Loot.lua) - beantwortet "wer hat zuletzt/insgesamt am meisten
-- bekommen", was bei Verteilungsentscheidungen (Loot-Rat/Prio-Liste)
-- hilft, ohne die komplette Rohliste durchscrollen zu muessen.
-- sortBy: "count" (Standard, Gesamtstueckzahl), "entries" (Anzahl
-- Vergaben), "activity" (letzte Vergabe), "name".
function Database.GetLootPlayerStats(sortBy)
    local g = GetGuildData()
    if not g then return {} end
    sortBy = sortBy or "count"

    local stats = {}
    for _, entry in ipairs(g.loot) do
        local name = NameKey(entry.recipient or "?")
        local s = stats[name]
        if not s then
            s = { name = name, totalCount = 0, entries = 0, lastTs = 0 }
            stats[name] = s
        end
        s.totalCount = s.totalCount + (entry.count or 1)
        s.entries = s.entries + 1
        if (entry.ts or 0) > s.lastTs then s.lastTs = entry.ts or 0 end
    end

    local list = {}
    for _, s in pairs(stats) do table.insert(list, s) end

    table.sort(list, function(a, b)
        if sortBy == "entries" then
            return a.entries > b.entries
        elseif sortBy == "name" then
            return a.name < b.name
        elseif sortBy == "activity" then
            return a.lastTs > b.lastTs
        else
            return a.totalCount > b.totalCount
        end
    end)

    return list
end

-- ============================================================
-- Bestand (was liegt JETZT in den Faechern) - seit v0.8
--
-- Anders als die Transaktionen ist der Bestand kein fortgeschriebenes
-- Protokoll, sondern immer eine vollstaendige Momentaufnahme: beim Scan
-- wird der alte Stand komplett ersetzt. Das ist Absicht - ein Item, das
-- nicht mehr in der Bank liegt, soll auch nicht mehr im Bestand stehen,
-- und ein Zusammenrechnen alter und neuer Staende wuerde nur falsche
-- Zahlen erzeugen.
-- ============================================================
-- Seit 1.5.0 zusaetzlich (fuer die Faecher-Ansicht der Webseite):
--   layout = { tabCount = <gekaufte Faecher>, names = { [tab] = "Name" },
--              read = { [tab] = true }, slots = { [tab] = { [platz] = { itemID, menge } } } }
-- read/slots nur fuer Faecher, die bei diesem Einlesen VOLLSTAENDIG gelesen
-- wurden. Ohne layout (aeltere Aufrufe) gibt es danach keine Platzdaten.
function Database.SetInventorySnapshot(items, tabsInfo, layout)
    local g = GetGuildData()
    if not g then return false end

    local fresh = {}
    for itemID, entry in pairs(items or {}) do
        fresh[itemID] = {
            itemID = itemID,
            count = entry.count or 0,
            itemName = entry.itemName,
            itemLink = entry.itemLink,
            itemQuality = entry.itemQuality,
            tabs = entry.tabs, -- in welchen Faechern liegt es (Anzeige)
        }
    end

    g.inventory.items = fresh
    g.inventory.tabs = tabsInfo or {}
    g.inventory.scannedAt = Database.Now()
    if type(layout) == "table" then
        g.inventory.tabCount = tonumber(layout.tabCount) or 0
        g.inventory.tabNamesAll = layout.names or {}
        g.inventory.tabRead = layout.read or {}
        g.inventory.slots = layout.slots or {}
        -- Kennzeichen (seit 1.5.1): diese Plaetze gehoeren zu genau diesem
        -- Bestand. Eine aeltere Version (1.4.x) setzt beim Speichern nur
        -- items, tabs und scannedAt; danach passt layoutAt nicht mehr zu
        -- scannedAt, und die alten Plaetze gelten als nicht vorhanden.
        g.inventory.layoutAt = g.inventory.scannedAt
    else
        g.inventory.tabCount, g.inventory.tabNamesAll, g.inventory.tabRead, g.inventory.slots = nil, nil, nil, nil
        g.inventory.layoutAt = nil
    end
    return true
end

-- Passen die gespeicherten Plaetze zum Bestand (seit 1.5.1, fuer Daten aus
-- 1.5.0 ohne layoutAt)? 1.5.x speichert Plaetze und Mengen eines gelesenen
-- Fachs im selben Schritt aus derselben Lesung: je Gegenstand ist die Summe
-- der Plaetze gleich der Menge in diesem Fach (items[id].tabs[fach]). Hat
-- eine aeltere Version danach einen anderen Inhalt gespeichert, stimmt das
-- nicht mehr.
local function LayoutMatchesItems(inv)
    local items = type(inv.items) == "table" and inv.items or {}
    for tab, slots in pairs(inv.slots) do
        if inv.tabRead[tab] == true and type(slots) == "table" then
            local sums = {}
            for _, s in pairs(slots) do
                local id = type(s) == "table" and tonumber(s[1]) or nil
                local n = type(s) == "table" and tonumber(s[2]) or nil
                if id and n then sums[id] = (sums[id] or 0) + n end
            end
            for id, n in pairs(sums) do
                local e = items[id]
                if type(e) ~= "table" or type(e.tabs) ~= "table" or tonumber(e.tabs[tab]) ~= n then return false end
            end
            for id, e in pairs(items) do
                if type(e) == "table" and type(e.tabs) == "table" and (tonumber(e.tabs[tab]) or 0) > 0
                    and not sums[tonumber(id) or id] then
                    return false
                end
            end
        end
    end
    return true
end
Database.LayoutMatchesItems = LayoutMatchesItems

-- Faecher und Plaetze fuer den Webseiten-Export (seit 1.5.0). Rueckgabe:
-- Liste { tab, name, visible, slots = { { slot, itemID, count }, ... } } je
-- gekauftem Fach (auch wenn keines gelesen oder einsehbar ist: dann alle mit
-- visible=false), oder nil ohne gekauftes Fach und bei gespeicherten Daten
-- aus aelteren Versionen (1.4.2, ohne Plaetze).
function Database.GetBankLayout()
    local g = GetGuildData()
    local inv = g and g.inventory
    if not inv or type(inv.tabRead) ~= "table" or type(inv.slots) ~= "table" then return nil end
    -- Bestand neuer als die Plaetze: eine andere Version (1.4.x oder 1.5.0)
    -- hat zwischendurch die Bank gelesen (seit 1.5.1, siehe
    -- SetInventorySnapshot), oder die Daten stammen aus 1.5.0 und haben noch
    -- kein layoutAt. Dann gelten die Plaetze nur, wenn sie zu jedem gelesenen
    -- Fach weiter zum Bestand passen (LayoutMatchesItems); sonst wie bei
    -- Daten aus 1.4.2: keine Faecher und Plaetze, bis 1.5.1 die Bank wieder
    -- liest.
    if inv.layoutAt == nil or inv.layoutAt ~= inv.scannedAt then
        if not LayoutMatchesItems(inv) then return nil end
    end
    local n = tonumber(inv.tabCount) or 0
    local list, anyRead = {}, false
    for tab = 1, n do
        -- Ein Fach, das ein Export als nicht frisch gemeldet hat, bleibt ohne
        -- Plaetze, bis es wieder frisch gelesen ist (tabStale, seit 1.5.0)
        local stale = type(inv.tabStale) == "table" and inv.tabStale[tab] ~= nil
        local visible = inv.tabRead[tab] == true and type(inv.slots[tab]) == "table" and not stale
        local names = type(inv.tabNamesAll) == "table" and inv.tabNamesAll or {}
        local entry = { tab = tab, name = names[tab] or "", visible = visible, slots = {} }
        if inv.tabRead[tab] == true then anyRead = true end
        if visible then
            for slot, s in pairs(inv.slots[tab]) do
                local itemID = type(s) == "table" and tonumber(s[1]) or nil
                local count = type(s) == "table" and tonumber(s[2]) or nil
                slot = tonumber(slot)
                if slot and slot >= 1 and slot <= 98 and itemID and itemID > 0 and count and count >= 1 then
                    table.insert(entry.slots, { slot = slot, itemID = itemID, count = count })
                end
            end
            table.sort(entry.slots, function(a, b) return a.slot < b.slot end)
        end
        table.insert(list, entry)
    end
    -- Ohne gelesenes Fach trotzdem je gekauftem Fach eine Zeile (sichtbar=0),
    -- sofern die Daten schon aus 1.5.0 stammen (tabCount gesetzt); nil nur
    -- fuer Daten ohne Faecher-Angaben (1.4.2) oder ohne gekauftes Fach
    if not anyRead and n == 0 then return nil end
    return list
end

-- Bankgold-Verlauf (seit 1.10.0): pro Tag der zuletzt gesehene Kontostand,
-- damit die Statistik spaeter nicht mehr rueckwaerts rechnen muss.
-- g.bankMoneyHist["YYYY-MM-DD"] = { m = Kupfer, at = Zeitpunkt }; hoechstens 400 Tage.
local BANK_HIST_MAX = 400
function Database.RecordBankMoney(money, at)
    local g = GetGuildData()
    money = tonumber(money)
    if not g or not money then return false end
    at = at or Database.Now()
    g.bankMoneyHist = g.bankMoneyHist or {}
    g.bankMoneyHist[date("%Y-%m-%d", at)] = { m = money, at = at }
    local keys = {}
    for k in pairs(g.bankMoneyHist) do keys[#keys + 1] = k end
    if #keys > BANK_HIST_MAX then
        table.sort(keys)
        for i = 1, #keys - BANK_HIST_MAX do g.bankMoneyHist[keys[i]] = nil end
    end
    return true
end

function Database.GetInventory()
    local g = GetGuildData()
    if not g then return nil end
    return g.inventory
end

function Database.GetInventoryCount(itemID)
    local g = GetGuildData()
    if not g or not itemID then return 0 end
    local entry = g.inventory.items[itemID]
    return entry and entry.count or 0
end

-- Sortierte Liste fuer die Anzeige. sortBy: "count" (Standard) | "name"
function Database.GetInventoryList(sortBy)
    local g = GetGuildData()
    if not g then return {} end

    local list = {}
    for _, entry in pairs(g.inventory.items) do
        table.insert(list, entry)
    end

    table.sort(list, function(a, b)
        if sortBy == "name" then
            return (a.itemName or "") < (b.itemName or "")
        end
        if a.count == b.count then
            return (a.itemName or "") < (b.itemName or "")
        end
        return a.count > b.count
    end)

    return list
end

-- ============================================================
-- Mindestbestaende und Fehlliste - seit v0.8
--
-- Pro Item wird eine Wunschmenge hinterlegt; die Fehlliste rechnet
-- daraus aus, was nachgelegt werden muss. Gespeichert wird zusaetzlich
-- der Itemname, damit die Liste auch dann lesbar bleibt, wenn der
-- Client das Item gerade nicht aufloesen kann.
-- ============================================================
function Database.SetMinimum(itemID, count, itemName, itemLink)
    local g = GetGuildData()
    if not g or not itemID then return false end
    count = tonumber(count)
    if not count or count < 0 then return false end

    if count == 0 then
        g.minimums[itemID] = nil
        return true
    end

    g.minimums[itemID] = {
        itemID = itemID,
        count = math.floor(count),
        itemName = itemName or (g.minimums[itemID] and g.minimums[itemID].itemName),
        itemLink = itemLink or (g.minimums[itemID] and g.minimums[itemID].itemLink),
    }
    return true
end

function Database.RemoveMinimum(itemID)
    local g = GetGuildData()
    if not g or not itemID then return false end
    if not g.minimums[itemID] then return false end
    g.minimums[itemID] = nil
    return true
end

function Database.GetMinimums()
    local g = GetGuildData()
    if not g then return {} end
    return g.minimums
end

-- Liefert je hinterlegtem Mindestbestand: Soll, Ist und Fehlmenge.
-- onlyMissing = true blendet alles aus, was bereits ausreichend da ist.
function Database.GetStockList(onlyMissing)
    local g = GetGuildData()
    if not g then return {} end

    local list = {}
    for itemID, min in pairs(g.minimums) do
        -- Gildenbank UND Lager-Twinks zaehlen (seit 1.3): ohne eigene Bank
        -- lagern viele Gilden bei Twinks, und auch danach liegt oft etwas dort.
        local haveBank = Database.GetInventoryCount(itemID)
        local haveStorage = Database.GetStorageCount and Database.GetStorageCount(itemID) or 0
        local have = haveBank + haveStorage
        local missing = min.count - have
        if missing < 0 then missing = 0 end

        if not onlyMissing or missing > 0 then
            local invEntry = g.inventory.items[itemID]
            table.insert(list, {
                itemID = itemID,
                itemName = (invEntry and invEntry.itemName) or min.itemName,
                itemLink = (invEntry and invEntry.itemLink) or min.itemLink,
                itemQuality = invEntry and invEntry.itemQuality,
                required = min.count,
                have = have,
                haveBank = haveBank,
                haveStorage = haveStorage,
                missing = missing,
            })
        end
    end

    -- Groesste Luecke zuerst - danach alphabetisch, damit die Reihenfolge
    -- bei gleichem Fehlstand stabil bleibt.
    table.sort(list, function(a, b)
        if a.missing == b.missing then
            return (a.itemName or "") < (b.itemName or "")
        end
        return a.missing > b.missing
    end)

    return list
end

-- ============================================================
-- Lager-Twinks (seit 1.3)
--
-- Charaktere des eigenen Accounts, die als Lager dienen (typisch vor dem
-- Kauf eines Bankfachs). Grindkeep liest deren Taschen und Bank selbst
-- aus (Storage.lua). Gespeichert ACCOUNT-weit, nicht je Gilde: ein
-- Lager-Twink gehoert dem Spieler, und alle Charaktere teilen dieselben
-- gespeicherten Daten. Wie beim Bestand ist jede Erfassung eine
-- vollstaendige Momentaufnahme - Taschen und Bank getrennt, weil die
-- Bank nur lesbar ist, solange sie geoeffnet ist.
-- ============================================================
local function StorageRoot()
    GrindkeepDB.storage = GrindkeepDB.storage or {}
    return GrindkeepDB.storage
end

-- "Name-Realm" des eingeloggten Charakters
function Database.CharKey()
    local name = UnitName and UnitName("player")
    if not name then return nil end
    local realm = NormalizeRealm(GetNormalizedRealmName and GetNormalizedRealmName())
    return realm and (name .. "-" .. realm) or name
end

local function CopyItems(items)
    local out = {}
    for itemID, e in pairs(items or {}) do
        if type(itemID) == "number" and (e.count or 0) > 0 then
            out[itemID] = {
                count = math.floor(e.count),
                itemName = e.itemName,
                itemLink = e.itemLink,
                itemQuality = e.itemQuality,
            }
        end
    end
    return out
end

function Database.IsStorageChar(key)
    local c = key and StorageRoot()[key]
    return c ~= nil and c.enabled == true
end

function Database.SetStorageChar(key, enabled)
    if not key then return false end
    local root = StorageRoot()
    if enabled then
        local c = root[key] or { bags = {}, bank = {} }
        c.enabled = true
        -- Realm nur abtrennen, wenn es wirklich einer ist (Nachnamen koennen
        -- Bindestriche enthalten, siehe Names.lua)
        c.name = c.name or _G.GrindkeepNames.Base(key)
        root[key] = c
    elseif root[key] then
        root[key].enabled = false
    end
    return true
end

-- Ganz entfernen (samt Daten), z.B. fuer einen geloeschten Charakter
function Database.RemoveStorageChar(key)
    local root = StorageRoot()
    if not key or not root[key] then return false end
    root[key] = nil
    return true
end

-- part: "bags" oder "bank"
function Database.SetStorageSnapshot(key, part, items)
    if part ~= "bags" and part ~= "bank" then return false end
    local c = key and StorageRoot()[key]
    if not c or not c.enabled then return false end
    c[part] = CopyItems(items)
    c[part .. "At"] = Database.Now()
    -- Zu welcher Gilde / welchem Realm gehoert der Twink? Damit zaehlt er
    -- nur dort mit und nicht bei Charakteren anderer Gilden des Accounts.
    c.guildKey = GuildKey()
    c.realm = NormalizeRealm(GetNormalizedRealmName and GetNormalizedRealmName())
    return true
end

-- Gehoert ein Lager-Twink zur Gilde des eingeloggten Charakters? Twinks
-- ohne Gilde zaehlen fuer alle Charaktere desselben Realms.
local function BelongsHere(c)
    local myGuild = GuildKey()
    local myRealm = NormalizeRealm(GetNormalizedRealmName and GetNormalizedRealmName())
    if c.guildKey then return c.guildKey == myGuild end
    if c.realm and myRealm then return c.realm == myRealm end
    return true
end

local function EnabledStorage()
    local list = {}
    for key, c in pairs(StorageRoot()) do
        if c.enabled and BelongsHere(c) then table.insert(list, { key = key, data = c }) end
    end
    table.sort(list, function(a, b) return a.key < b.key end)
    return list
end

-- Uebersicht der Lager-Twinks fuer die Anzeige
function Database.GetStorageChars(includeAll)
    local out = {}
    local source = EnabledStorage()
    if includeAll then
        source = {}
        for key, c in pairs(StorageRoot()) do table.insert(source, { key = key, data = c }) end
        table.sort(source, function(a, b) return a.key < b.key end)
    end
    for _, e in ipairs(source) do
        local kinds = 0
        for _ in pairs(e.data.bags or {}) do kinds = kinds + 1 end
        for _ in pairs(e.data.bank or {}) do kinds = kinds + 1 end
        table.insert(out, {
            key = e.key,
            name = e.data.name or e.key,
            bagsAt = e.data.bagsAt,
            bankAt = e.data.bankAt,
            itemKinds = kinds,
        })
    end
    return out
end

-- Menge eines Gegenstands auf allen Lager-Twinks; zweiter Wert: je Twink
function Database.GetStorageCount(itemID)
    if not itemID then return 0, {} end
    local total, sources = 0, {}
    for _, e in ipairs(EnabledStorage()) do
        local n = 0
        local b = e.data.bags and e.data.bags[itemID]
        local k = e.data.bank and e.data.bank[itemID]
        if b then n = n + (b.count or 0) end
        if k then n = n + (k.count or 0) end
        if n > 0 then
            total = total + n
            table.insert(sources, { name = e.data.name or e.key, count = n, bank = k and k.count or 0 })
        end
    end
    return total, sources
end

-- Gildenbank + Lager-Twinks
function Database.GetTotalCount(itemID)
    local bank = Database.GetInventoryCount(itemID)
    local storage, sources = Database.GetStorageCount(itemID)
    return bank + storage, bank, storage, sources
end

-- Zusammengefasster Bestand. source: "all" (Standard) | "bank" | "storage"
function Database.GetCombinedInventory(source)
    source = source or "all"
    local byId = {}
    local function Add(itemID, e, bankCount, storageCount, sourceName)
        local row = byId[itemID]
        if not row then
            row = { itemID = itemID, count = 0, bankCount = 0, storageCount = 0, sources = {} }
            byId[itemID] = row
        end
        row.itemName = row.itemName or e.itemName
        row.itemLink = row.itemLink or e.itemLink
        row.itemQuality = row.itemQuality or e.itemQuality
        row.count = row.count + bankCount + storageCount
        row.bankCount = row.bankCount + bankCount
        row.storageCount = row.storageCount + storageCount
        if sourceName then
            local found
            for _, s in ipairs(row.sources) do
                if s.name == sourceName then s.count = s.count + bankCount + storageCount; found = true end
            end
            if not found then table.insert(row.sources, { name = sourceName, count = bankCount + storageCount }) end
        end
    end

    if source ~= "storage" then
        local g = GetGuildData()
        if g then
            for itemID, e in pairs(g.inventory.items) do
                if (e.count or 0) > 0 then Add(itemID, e, e.count, 0, "@bank") end
            end
        end
    end
    if source ~= "bank" then
        for _, st in ipairs(EnabledStorage()) do
            local name = st.data.name or st.key
            for _, part in ipairs({ "bags", "bank" }) do
                for itemID, e in pairs(st.data[part] or {}) do
                    Add(itemID, e, 0, e.count or 0, name)
                end
            end
        end
    end

    local list = {}
    for _, row in pairs(byId) do table.insert(list, row) end
    table.sort(list, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return (a.itemName or "") < (b.itemName or "")
    end)
    return list
end

-- ============================================================
-- Sammelliste (seit 1.3)
--
-- Was die Gilde gerade sammelt: "100x Friedensblume fuer den Raid".
-- Mit Gegenstand zaehlt Grindkeep den Stand selbst (Gildenbank +
-- Lager-Twinks); ohne Gegenstand (freier Text, z.B. "Gold fuer Fach 2")
-- wird der Stand von Hand gesetzt. Je Gilde gespeichert.
-- ============================================================
local COLLECT_TEXT_MAX = 80
local COLLECT_NOTE_MAX = 100
local COLLECT_TARGET_MAX = 1000000

local function CollectData(g)
    g.collect = g.collect or { entries = {}, nextId = 0 }
    g.collect.entries = g.collect.entries or {}
    g.collect.nextId = g.collect.nextId or 0
    return g.collect
end

-- Auf hoechstens maxLen Bytes kuerzen, ohne ein Umlaut-Zeichen (UTF-8,
-- mehrere Bytes) mittendrin zu zerschneiden.
local function Utf8Cut(text, maxLen)
    if #text <= maxLen then return text end
    local cut = maxLen
    while cut > 0 do
        local b = text:byte(cut + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end
        cut = cut - 1
    end
    return text:sub(1, cut)
end
Database.Utf8Cut = Utf8Cut

local function CleanText(text, maxLen)
    if type(text) ~= "string" then return nil end
    text = text:gsub("[\r\n\t]", " ")
    -- Symbole (Qualitaetsstufen, Texturen) und Farben entfernen, dann alle
    -- uebrigen "|" entschaerfen - es sind WoW-Steuerzeichen
    text = text:gsub("|A.-|a", ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    text = text:gsub("|", "/"):gsub("^%s+", ""):gsub("%s+$", "")
    return Utf8Cut(text, maxLen)
end

local function ValidTarget(n)
    n = tonumber(n)
    if not n then return nil end
    n = math.floor(n)
    if n < 1 or n > COLLECT_TARGET_MAX then return nil end
    return n
end

-- fields: itemID?, itemName, itemLink?, target, note?
function Database.AddCollectEntry(fields)
    local g = GetGuildData()
    if not g or type(fields) ~= "table" then return nil end
    local target = ValidTarget(fields.target)
    if not target then return nil end
    local itemID = tonumber(fields.itemID)
    local name = CleanText(fields.itemName, COLLECT_TEXT_MAX)
    if not itemID and (not name or name == "") then return nil end
    local c = CollectData(g)
    c.nextId = c.nextId + 1
    local entry = {
        id = c.nextId,
        itemID = itemID,
        itemName = name ~= "" and name or nil,
        itemLink = itemID and type(fields.itemLink) == "string" and fields.itemLink or nil,
        target = target,
        note = CleanText(fields.note, COLLECT_NOTE_MAX),
        manualHave = 0,
        done = false,
        createdAt = Database.Now(),
        createdBy = UnitName and UnitName("player") or nil,
    }
    if entry.note == "" then entry.note = nil end
    table.insert(c.entries, entry)
    return entry.id
end

local function FindCollect(id)
    local g = GetGuildData()
    if not g then return nil end
    for i, e in ipairs(CollectData(g).entries) do
        if e.id == id then return e, i, g end
    end
    return nil
end

-- fields: target?, note?, done?, manualHave?
function Database.UpdateCollectEntry(id, fields)
    local e = FindCollect(id)
    if not e or type(fields) ~= "table" then return false end
    if fields.target ~= nil then
        local t = ValidTarget(fields.target)
        if not t then return false end
        e.target = t
    end
    if fields.manualHave ~= nil then
        local n = tonumber(fields.manualHave)
        if not n or n < 0 then return false end
        e.manualHave = math.min(math.floor(n), COLLECT_TARGET_MAX)
    end
    if fields.note ~= nil then
        local note = CleanText(fields.note, COLLECT_NOTE_MAX)
        e.note = (note and note ~= "") and note or nil
    end
    if fields.done ~= nil then
        e.done = fields.done and true or false
        e.doneAt = e.done and Database.Now() or nil
    end
    return true
end

function Database.RemoveCollectEntry(id)
    local e, i, g = FindCollect(id)
    if not e then return false end
    table.remove(CollectData(g).entries, i)
    return true
end

-- Liste mit berechnetem Stand. includeDone: erledigte mit anzeigen.
function Database.GetCollectList(includeDone)
    local g = GetGuildData()
    if not g then return {} end
    local out = {}
    for _, e in ipairs(CollectData(g).entries) do
        if includeDone or not e.done then
            local have, bank, storage, sources
            if e.itemID then
                have, bank, storage, sources = Database.GetTotalCount(e.itemID)
                local inv = g.inventory.items[e.itemID]
                if not e.itemName and inv and inv.itemName then e.itemName = inv.itemName end
                if not e.itemLink and inv and inv.itemLink then e.itemLink = inv.itemLink end
            else
                have = e.manualHave or 0
            end
            local missing = math.max(0, e.target - have)
            table.insert(out, {
                id = e.id, itemID = e.itemID, itemName = e.itemName, itemLink = e.itemLink,
                target = e.target, note = e.note, done = e.done, createdAt = e.createdAt,
                createdBy = e.createdBy, manual = e.itemID == nil,
                have = have, haveBank = bank or 0, haveStorage = storage or 0, sources = sources or {},
                missing = missing, reached = missing == 0,
                progress = math.min(1, have / e.target),
            })
        end
    end
    -- Offene vor erledigten, sonst in der Reihenfolge des Anlegens
    table.sort(out, function(a, b)
        local ad, bd = a.done and 1 or 0, b.done and 1 or 0
        if ad ~= bd then return ad < bd end
        return (a.id or 0) < (b.id or 0)
    end)
    return out
end

Database.COLLECT_TEXT_MAX = COLLECT_TEXT_MAX
Database.COLLECT_NOTE_MAX = COLLECT_NOTE_MAX

-- ============================================================
-- Aufbewahrungsdauer
--
-- Transaktionen und Loot werden sonst endlos angehaengt. Nach Monaten
-- waechst die Datei, das Einloggen dauert laenger und ein Export kann
-- das Spiel kurz einfrieren. Eintraege, die aelter als die eingestellte
-- Aufbewahrungsdauer sind, werden deshalb beim Einloggen entfernt
-- (0 Tage = nie loeschen). Bestand und Mindestbestaende sind davon nicht
-- betroffen, sie sind immer nur eine Momentaufnahme.
-- ============================================================
local function PruneGuild(g, cutoff)
    local removed = 0

    local keptTx = {}
    for _, tx in ipairs(g.transactions) do
        if (tx.ts or 0) >= cutoff then
            table.insert(keptTx, tx)
        else
            removed = removed + 1
        end
    end

    local keptLoot = {}
    for _, entry in ipairs(g.loot) do
        if (entry.ts or 0) >= cutoff then
            table.insert(keptLoot, entry)
        else
            removed = removed + 1
        end
    end

    if removed > 0 then
        g.transactions = keptTx
        g.loot = keptLoot
        RebuildSummaries(g)
        -- Wartelisten fuer Item-Infos auf noch vorhandene Eintraege kuerzen
        for itemID, ids in pairs(g.pendingItems) do
            local keep = {}
            for _, id in ipairs(ids) do
                if g.transactionsById[id] then table.insert(keep, id) end
            end
            g.pendingItems[itemID] = (#keep > 0) and keep or nil
        end
    end
    return removed
end

function Database.PruneOldEntries(days, nowTs)
    days = tonumber(days) or 0
    if days <= 0 or not GrindkeepDB.guilds then return 0 end
    local cutoff = (nowTs or Database.Now()) - days * 86400
    local total = 0
    for key in pairs(GrindkeepDB.guilds) do
        total = total + PruneGuild(EnsureGuildData(key), cutoff)
    end
    return total
end

-- ============================================================
-- Start: wird von Core.lua beim ADDON_LOADED dieses Addons aufgerufen,
-- also sobald die gespeicherten Daten wirklich geladen sind.
-- ============================================================
local SCHEMA_VERSION = 6 -- 3: Vorgangszaehler je Spieler (txCount); 4: einheitliche Namen (Vorname, Forever); 5: Geister-Eintraege entfernen; 6: volle Namen (Nachnamen bleiben)

-- Twink-Zuordnungen mit Kurznamen aus 1.4.1 (seit 1.5.1, ersetzt die
-- Umstellung beim Laden aus 1.4.2/1.5.0): 1.4.1 hat Twink und Main unter
-- seinem Schluessel gespeichert (Key141: Vorname, bei einem Bindestrich-
-- Anhang "Vorname-Anhang", also "Anna-Schulz" fuer "Anna Meier-Schulz").
-- Regeln:
--   - Beim Laden wird nichts aufgeloest (Database.OnLoad). Aufgeloest wird
--     nur ueber ResolveShortAlts, nur fuer die Gilde, in der der Charakter
--     gerade ist, und nur mit deren Gildenliste.
--   - Ein Kurzname passt NUR zu einem vollen Namen, fuer den 1.4.1 genau
--     diesen Schluessel gebildet haette (Key141(voller Name) == Kurzname).
--     "Anna" passt zu "Anna Krause", nicht zu "Anna Meier-Schulz".
--   - Quellen: Bankvorgaenge, Loot, volle Namen in den Zuordnungen und die
--     Gildenliste. Aufgeloest wird nur bei genau EINEM passenden vollen
--     Namen - nie geraten.
--   - Zielen ein Kurzname und eine vorhandene volle Zuordnung (oder zwei
--     Kurznamen) auf denselben vollen Namen, wird nur zusammengelegt, wenn
--     sie denselben Main haben. Sonst bleibt der Kurzname stehen und gilt
--     als nicht eindeutig - nichts wird still geloescht.
-- Als Kurzname gilt jeder Name ohne Leerzeichen.
local function IsShortName(n)
    return type(n) == "string" and n ~= "" and n ~= "?" and not n:find(" ", 1, true)
end
Database.IsShortName = IsShortName

-- Eigener Realm genau wie in 1.4.1 (dort OwnRealm in Database.lua)
local function OwnRealm141()
    local r = GetNormalizedRealmName and GetNormalizedRealmName() or nil
    if type(r) ~= "string" or r == "" then return nil end
    return (r:gsub("[%s%-]", ""))
end

-- Schluessel, wie ihn 1.4.1 (Database.NameKey dort) gebildet hat: Vorname,
-- dazu "-<Anhang>" nach dem letzten Bindestrich, wenn der Anhang nicht der
-- eigene Realm ist. Zeile fuer Zeile wie dort.
local function Key141(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" or name == "?" then return nil end
    local base, realm = name:match("^(.-)%-([^%-]+)$")
    if not base or base == "" then base, realm = name, nil end
    base = FirstWord(base)
    if realm then
        realm = realm:gsub("%s", "")
        local own = OwnRealm141()
        if realm ~= "" and realm ~= own then return base .. "-" .. realm end
    end
    return base
end
Database.Key141 = Key141

-- g: Gildendaten, roster: Liste der Namen aus der Gildenliste DIESER Gilde
-- (oder nil). Rueckgabe: Einstufung der Kurznamen (Name -> "ambiguous"
-- oder "missing"; aufgeloeste fehlen), ob sich etwas geaendert hat, ob es
-- ueberhaupt volle Namen gibt.
-- block: Kurznamen, die dieser Versuch nicht aufloesen darf (wie "nicht
-- eindeutig"). Vierte Rueckgabe: Kurzname -> { full = voller Name, alt =
-- als Twink aufgeloest } fuer alles, was aufgeloest wurde.
local function ExpandShortAltNames(g, roster, block)
    local byKey = {}
    local anyFull = false
    local function seen(name)
        local key = NameKey(name)
        if type(key) ~= "string" or key == "" or key == "?" then return end
        if not key:find(" ", 1, true) then return end -- nur volle Namen
        anyFull = true
        -- wie 1.4.1 den Namen aus dieser Quelle gefuehrt hat (roh und als
        -- Schluessel; beides ergibt fast immer dasselbe)
        for _, k in ipairs({ Key141(name) or "", Key141(key) or "" }) do
            if k ~= "" then
                byKey[k] = byKey[k] or {}
                byKey[k][key] = true
            end
        end
    end
    for _, tx in ipairs(g.transactions or {}) do seen(tx.player) end
    for _, e in ipairs(g.loot or {}) do seen(e.recipient) end
    for _, n in ipairs(roster or {}) do seen(n) end
    for alt, main in pairs(g.alts or {}) do seen(alt); seen(main) end

    local class = {}
    local unclear = type(g.unclearShortAlts) == "table" and g.unclearShortAlts or {}
    -- Rueckgabe: der eine passende volle Name oder nil. Einmal als nicht
    -- eindeutig eingestuft bleibt nicht eindeutig (Handarbeit), auch wenn
    -- spaeter nur noch ein Kandidat da ist.
    local resmap = {}
    local function lookup(name)
        if not IsShortName(name) then return nil end
        if unclear[name] or (block and block[name]) then
            class[name] = "ambiguous"
            return nil
        end
        local only, n = nil, 0
        for full in pairs(byKey[name] or {}) do only, n = full, n + 1 end
        if n == 1 then
            resmap[name] = resmap[name] or { full = only }
            return only
        end
        class[name] = (n == 0) and "missing" or "ambiguous"
        return nil
    end
    local function expand(name) return lookup(name) or name end

    local changed = false
    local fixed, groups, order = {}, {}, {}
    for alt, main in pairs(g.alts or {}) do
        local m = expand(main)
        if m ~= main then changed = true end
        local full = lookup(alt)
        if full then
            resmap[alt].alt = true
            if not groups[full] then
                groups[full] = {}
                table.insert(order, full)
            end
            table.insert(groups[full], { short = alt, main = m })
        else
            fixed[alt] = m
        end
    end
    -- Derselbe Main? Auch ueber eine Kette in den uebrigen Zuordnungen.
    local function sameMain(a, b)
        return a == b or ResolveMain(fixed, a) == ResolveMain(fixed, b)
    end
    table.sort(order)
    for _, full in ipairs(order) do
        local list = groups[full]
        table.sort(list, function(x, y) return x.short < y.short end)
        local target = fixed[full]
        local agree = true
        if target == nil then target = list[1].main end
        for _, e in ipairs(list) do
            if not sameMain(e.main, target) then agree = false end
        end
        if agree then
            -- alle sagen dasselbe: unter dem vollen Namen zusammenlegen
            if fixed[full] == nil then fixed[full] = target end
            changed = true
        else
            -- widersprechende Aussagen: Kurznamen bleiben, Hinweis
            for _, e in ipairs(list) do
                fixed[e.short] = e.main
                class[e.short] = "ambiguous"
            end
        end
    end
    g.alts = fixed
    -- Nicht eindeutige Kurznamen dauerhaft merken (nur solche, die stehen)
    for name, c in pairs(class) do
        if c == "ambiguous" then
            g.unclearShortAlts = g.unclearShortAlts or {}
            g.unclearShortAlts[name] = true
        end
    end
    if g.unclearShortAlts then PruneUnclear(g) end
    return class, changed, anyFull, resmap
end
Database.ExpandShortAltNames = ExpandShortAltNames

local function HasShortAlts(g)
    for alt, main in pairs(g.alts or {}) do
        if IsShortName(alt) or IsShortName(main) then return true end
    end
    return false
end

-- Stehen in den Twink-Zuordnungen der aktuellen Gilde noch Kurznamen
-- (seit 1.5.1)? Billig: das Ergebnis gilt bis zur naechsten Aenderung der
-- Zuordnungen (SetAlt, ClearAlt, NormalizeAlts) oder bis zum Gildenwechsel;
-- die Gildenliste wird dafuer nicht gelesen.
-- Gildenwechsel: Grindkeep merkt sich je Sitzung den Gildennamen (ohne
-- Realm), fuer den es aufloest. Aendert er sich in derselben Sitzung (auch
-- ueber "keine Gilde"), loest es in dieser Sitzung nichts mehr auf: die
-- Gildenliste im Spiel kann noch die der alten Gilde sein. Nach dem
-- naechsten Einloggen oder /reload laeuft es normal.
function Database.ShortAltsOpen()
    if not altState.ready then return false end -- vor Database.OnLoad
    if altState.switched then return false end
    local name = GetGuildInfo and GetGuildInfo("player")
    if type(name) == "string" and name ~= "" then
        if altState.guildName == nil then
            altState.guildName = name
        elseif altState.guildName ~= name then
            altState.switched, altState.open, altState.waiting = true, false, false
            return false
        end
    end
    local g = GetGuildData()
    if not g then return false end
    if altState.g ~= g or altState.open == nil then
        -- andere Tabelle derselben Gilde (etwa: Realm kam spaeter dazu)
        if altState.g ~= g then altState.sig, altState.count = nil, nil end
        altState.g = g
        altState.open = HasShortAlts(g)
    end
    return altState.open
end

-- Hoechstens so viele Pruefungen ueber den Timer, wenn die Gildenliste
-- Luecken hat (danach erst wieder beim naechsten Ereignis)
local ALT_GAP_TRIES = 5
Database.ALT_GAP_TRIES = ALT_GAP_TRIES

-- Nach einem Durchgang: verschwundene Zuordnungen ohne gleichwertigen
-- vollen Eintrag? Rueckgabe: nil (alles gut) oder Menge der betroffenen
-- Namen (Schluessel, Mains, aufgeloeste volle Namen).
local function LostByResolve(before, now, resmap)
    local affected, lost = {}, false
    for k, v in pairs(before) do
        if now[k] == nil then
            local r = resmap[k]
            local m = resmap[v] and resmap[v].full or v
            local ok = r and now[r.full] ~= nil and ResolveMain(now, r.full) == ResolveMain(now, m)
            if not ok then
                lost = true
                affected[k], affected[v] = true, true
                if r then affected[r.full] = true end
                affected[m] = true
            end
        end
    end
    return lost and affected or nil
end

-- Aufgeloeste, noch nicht gemeldete Zuordnungen, die noch so dastehen
-- (sortiert). Core.lua gibt sie aus, auch spaeter beim naechsten Ereignis,
-- falls eine Chat-Zeile gescheitert ist.
function Database.PendingAltReports()
    local list = {}
    if next(altState.pendingReport) == nil then return list end
    local g = altState.g
    for id, e in pairs(altState.pendingReport) do
        if g and g.alts and g.alts[e[1]] == e[2] then
            table.insert(list, e)
        else
            altState.pendingReport[id] = nil
        end
    end
    table.sort(list, function(x, y) return x[1] < y[1] end)
    return list
end

-- Zuordnungen als im Chat gemeldet markieren (Core.lua, nach fehlerfreier
-- Ausgabe der Zeile)
function Database.MarkAltsReported(list)
    for _, e in ipairs(list or {}) do
        local id = e[1] .. "\n" .. e[2]
        altState.reported[id] = true
        altState.pendingReport[id] = nil
    end
end

-- Kurznamen aufloesen (seit 1.5.1; Core.lua ruft das entprellt nach
-- GUILD_ROSTER_UPDATE auf). Unabhaengig von schemaVersion: auch Daten, die
-- 1.5.0 schon umgestellt hat. Erst wenn die Gildenliste vollstaendig wirkt:
--   - Mitgliederzahl > 0 und bei zwei aufeinanderfolgenden Pruefungen gleich,
--   - jeder Eintrag 1 bis Mitgliederzahl liefert einen Namen,
-- Sonst altState.waiting = true: Core.lua prueft nach kurzer Zeit erneut
-- (bei Luecken hoechstens ALT_GAP_TRIES Mal, dann beim naechsten Ereignis).
-- Nach einem Gildenwechsel in dieser Sitzung: gar nicht (ShortAltsOpen).
-- Ein neuer Versuch nur, wenn sich Vorgaenge, Loot oder Gildenliste
-- seitdem geaendert haben. Rueckgabe:
--   1., 2. nicht eindeutige und nicht gefundene Kurznamen nach diesem
--          Versuch (Endstand), nur beim ersten Hinweis dieser Sitzung und
--          Gilde, sonst leer;
--   3.     Liste der Zuordnungen, die dieser Versuch selbst von einem
--          Kurznamen auf volle Namen umgestellt hat ("Twink", "Main"), bis
--          sie gemeldet ist (MarkAltsReported). Nichts davon geschieht still.
-- Ohne Versuch: nil.
function Database.ResolveShortAlts()
    altState.waiting = false
    if not Database.ShortAltsOpen() then return nil end
    local g = altState.g
    local members = (IsInGuild and IsInGuild() and GetNumGuildMembers and GetNumGuildMembers()) or 0
    if members <= 0 then
        -- Gildenliste noch leer: naechstes Ereignis abwarten
        altState.count = nil
        return nil
    end
    if altState.count ~= members then
        -- Gildenliste kommt vielleicht noch in Teilen: erst bei gleicher Zahl
        altState.count = members
        altState.waiting = true
        return nil
    end
    local sig = #(g.transactions or {}) .. ":" .. #(g.loot or {}) .. ":" .. members
    if altState.sig == sig then return nil end
    -- Gildenliste lesen; Luecken: noch nicht vollstaendig, sig bleibt offen
    -- (neuer Versuch auch bei gleicher Zahl)
    local roster, gap = {}, false
    for i = 1, members do
        local n = GetGuildRosterInfo and GetGuildRosterInfo(i)
        if type(n) == "string" and n ~= "" then
            roster[#roster + 1] = n
        else
            gap = true
        end
    end
    if gap then
        -- hoechstens ALT_GAP_TRIES Pruefungen ueber den Timer, danach erst
        -- wieder beim naechsten Gildenlisten-Ereignis (Core.lua setzt
        -- gapTries dann zurueck)
        altState.gapTries = (altState.gapTries or 0) + 1
        altState.waiting = altState.gapTries < ALT_GAP_TRIES
        return nil
    end
    altState.gapTries = 0
    altState.sig = sig
    altState.runs = altState.runs + 1
    local before = {}
    for alt, main in pairs(g.alts or {}) do before[alt] = main end
    -- Ein Durchgang entfernt nie eine Zuordnung, ausser sie wird mit einer
    -- gleichen (derselbe Twink, derselbe Main) zusammengelegt. Wuerde eine
    -- Aufloesung einen Kreis bilden oder sonst Eintraege streichen
    -- (NormalizeAlts), bleibt der Kurzname stehen und gilt als nicht
    -- eindeutig; dann neu mit diesem Kurznamen gesperrt.
    local block = {}
    local class, changed, anyFull, resmap
    for _ = 1, 20 do
        g.alts = {}
        for alt, main in pairs(before) do g.alts[alt] = main end
        class, changed, anyFull, resmap = ExpandShortAltNames(g, roster, block)
        if changed then NormalizeAlts(g) end
        local affected = LostByResolve(before, g.alts, resmap)
        if not affected then break end
        local culprits = {}
        -- erst die betroffenen Kurznamen (Twink- und Main-Seite), sonst alle
        for pass = 1, 2 do
            for name, r in pairs(resmap) do
                if not block[name] and (pass == 2 or affected[name] or affected[r.full]) then
                    culprits[#culprits + 1] = name
                end
            end
            if #culprits > 0 then break end
        end
        if #culprits == 0 then
            -- nichts mehr zu sperren: Zuordnungen unveraendert lassen
            g.alts = before
            changed = false
            break
        end
        for _, name in ipairs(culprits) do block[name] = true end
    end
    altState.changed = changed
    if changed then
        -- wie bei der Umstellung: Uebersicht neu aufbauen
        RebuildSummaries(g)
    end
    if not anyFull then
        -- Nirgends ein voller Name (Retail): Namen ohne Leerzeichen sind dort
        -- normal, nichts offen, kein Hinweis
        altState.open = false
        return nil
    end
    altState.g = g
    altState.open = HasShortAlts(g)
    -- Jede selbst vorgenommene Umstellung (neu oder geaendert gegenueber
    -- vorher), einmal je Sitzung; als gemeldet gilt sie erst, wenn Core.lua
    -- die Chat-Zeile ohne Fehler ausgegeben hat (MarkAltsReported)
    for alt, main in pairs(g.alts) do
        if before[alt] ~= main then
            local id = alt .. "\n" .. main
            if not altState.reported[id] then altState.pendingReport[id] = { alt, main } end
        end
    end
    local resolved = Database.PendingAltReports()
    -- Endstand: nur Kurznamen, die nach diesem Versuch noch dastehen
    local ambiguous, missing, done = {}, {}, {}
    local function note(name)
        if not IsShortName(name) or done[name] then return end
        done[name] = true
        if class[name] == "ambiguous" then
            table.insert(ambiguous, name)
        else
            table.insert(missing, name)
        end
    end
    for alt, main in pairs(g.alts) do note(alt); note(main) end
    table.sort(ambiguous)
    table.sort(missing)
    if altState.hinted or (#ambiguous == 0 and #missing == 0) then
        ambiguous, missing = {}, {}
    else
        altState.hinted = true
    end
    return ambiguous, missing, resolved
end

-- Spieleruebersicht mit Kurznamen NEBEN vollen Namen (seit 1.5.1): nach
-- einem Besuch mit 1.4.1 stehen dort "Brakk" und "Brakk Felsbrecher"
-- nebeneinander. Gesucht wird genau dieses Muster (Kurzname = 1.4.1-
-- Schluessel eines vorhandenen vollen Namens); dann wird die Uebersicht aus
-- den Vorgaengen neu aufgebaut, die den vollen Namen tragen.
local function SummaryHasShortNextToFull(g)
    if type(g.playerSummary) ~= "table" then return false end
    local shortOfFull = {}
    for name in pairs(g.playerSummary) do
        if type(name) == "string" and name:find(" ", 1, true) then
            local k = Key141(name)
            if k then shortOfFull[k] = true end
        end
    end
    for name in pairs(g.playerSummary) do
        if IsShortName(name) and shortOfFull[name] then return true end
    end
    return false
end
Database.SummaryHasShortNextToFull = SummaryHasShortNextToFull

-- Geister-Eintraege aus leeren Log-Faechern (Platzhalter des Servers, siehe
-- IsUsableEntry in Core.lua): kein Spieler UND kein echter Inhalt, oder eine
-- Zeit vor dem Jahr 2000. Solche Eintraege sind nie echte Vorgaenge.
local function IsGhostRecord(rec)
    if type(rec) ~= "table" then return true end
    if (tonumber(rec.ts) or 0) < 946684800 then return true end
    local p = rec.player
    local noPlayer = (p == nil or p == "" or p == "?" or p == "Unbekannt")
    if not noPlayer then return false end
    if rec.kind == "gold" then return (tonumber(rec.amount) or 0) <= 0 end
    return (tonumber(rec.itemID) or 0) <= 0 or (tonumber(rec.count) or 0) <= 0
end
Database.IsGhostRecord = IsGhostRecord

-- Entfernt Geister-Eintraege einer Gilde. Rueckgabe: Anzahl entfernt.
function Database.PurgeGhostRecords(g)
    if not g or type(g.transactions) ~= "table" then return 0 end
    local kept, removed = {}, 0
    for _, rec in ipairs(g.transactions) do
        if IsGhostRecord(rec) then removed = removed + 1 else table.insert(kept, rec) end
    end
    if removed > 0 then
        g.transactions = kept
        -- Vergleichsstand der Logs verwerfen: er enthielt die Platzhalter.
        -- Der naechste Scan gleicht dann ueber Inhalt und Zeit ab (wie beim
        -- ersten Scan) und legt nichts doppelt an.
        g.logBaseline = {}
    end
    return removed
end

function Database.OnLoad()
    GrindkeepDB = GrindkeepDB or {}
    GrindkeepDB.guilds = GrindkeepDB.guilds or {}
    GrindkeepDB.storage = GrindkeepDB.storage or {}

    -- Klassisch, Modern, Minimal und Glas gibt es seit 1.14.0 nicht mehr.
    -- Gelesen wird der Wert nicht mehr; er steht richtig, falls jemand
    -- wieder eine aeltere Version benutzt.
    if type(GrindkeepDB.settings) == "table" and GrindkeepDB.settings.theme then
        GrindkeepDB.settings.theme = "glut"
    end

    -- Uebernahme vom Vorgaenger "GrindLedger" (identisches Schema) -
    -- greift nur, wenn dessen Daten ebenfalls geladen sind.
    if not GrindkeepDB.migratedFromGrindLedger
        and type(GrindLedgerDB) == "table" and type(GrindLedgerDB.guilds) == "table" then
        for key, guildData in pairs(GrindLedgerDB.guilds) do
            if GrindkeepDB.guilds[key] == nil then
                GrindkeepDB.guilds[key] = guildData
            end
        end
        GrindkeepDB.migratedFromGrindLedger = true
    end

    -- Umstieg von Versionen bis 0.9.x: Twink-Ketten entwirren, Summen mit
    -- dem neuen, sprachneutralen Kategorie-Schluessel neu aufbauen, alte
    -- Abgleich-Listen des frueheren Scan-Verfahrens entfernen.
    if (GrindkeepDB.schemaVersion or 1) < SCHEMA_VERSION then
        -- Kurznamen in den Twink-Zuordnungen (1.4.1) werden hier bewusst
        -- NICHT aufgeloest (seit 1.5.1): die Gildenliste ist beim Laden meist
        -- leer und gehoert nur zur Gilde des eingeloggten Charakters. Das
        -- erledigt ResolveShortAlts, sobald die Gildenliste vollstaendig ist.
        for key in pairs(GrindkeepDB.guilds) do
            local g = EnsureGuildData(key)
            NormalizeAlts(g)
            Database.PurgeGhostRecords(g)
            RebuildSummaries(g)
            g.scanState = nil
        end
        GrindkeepDB.schemaVersion = SCHEMA_VERSION
    end

    -- Nach einem Besuch mit 1.4.1 (seit 1.5.1): Kurznamen neben vollen
    -- Namen in der Spieleruebersicht -> neu aufbauen
    for key in pairs(GrindkeepDB.guilds) do
        local g = EnsureGuildData(key)
        if SummaryHasShortNextToFull(g) then RebuildSummaries(g) end
    end
    -- Kurznamen in den Twink-Zuordnungen in dieser Sitzung neu pruefen
    altState.g, altState.open, altState.sig, altState.count, altState.waiting = nil, nil, nil, nil, false
    altState.reported, altState.pendingReport, altState.gapTries = {}, {}, 0
    altState.guildName, altState.switched = nil, false
    altState.ready = true

    if GrindkeepDB.pruneFromNextLogin then
        return Database.PruneOldEntries(Database.GetSetting("retentionDays"))
    end
    -- Erster Start mit Aufbewahrungsdauer: erst ab dem naechsten Login
    -- aufraeumen, damit niemand beim Update ungefragt Verlauf verliert.
    GrindkeepDB.pruneFromNextLogin = true
    return 0
end

function Database.ResetGuildData()
    local key = GuildKey()
    if key and GrindkeepDB.guilds then
        GrindkeepDB.guilds[key] = nil
    end
end

-- ============================================================
-- Account-weite Einstellungen (Optionsfenster, siehe Options.lua) -
-- bewusst getrennt von den Gildendaten oben unter einem eigenen
-- "settings"-Schluessel, damit beides klar auseinandergehalten wird.
-- ============================================================
Database.SettingDefaults = {
    autoScanOnOpen   = true, -- Gildenbank oeffnen loest automatisch einen Scan aus
    autoStockScan    = true, -- nach dem Log-Scan zusaetzlich den Bestand der Faecher einlesen
    showMinimapButton = true, -- eigener Knopf an der Minimap
    minimapAngle     = 215,  -- Position des Minimap-Knopfs (Grad auf dem Kreis)
    showBankTabButton = true, -- eigener Reiter im Gildenbank-Fenster neben "Info"
    fontChoice       = "default", -- Schriftart der Fenster (siehe Style.lua)
    fontScale        = 1,    -- Schriftgroesse als Faktor auf die Originalgroessen
    windowOpacity    = 1,    -- Fenster-Transparenz (1 = undurchsichtig)
    theme            = "glut",  -- einziges Design seit 1.14.0 (siehe Database.OnLoad)
    accent           = "theme", -- Akzentfarbe: "theme" = das Orange von Glut
    scanChatMessages = true, -- "Scan gestartet/abgeschlossen" im Chat anzeigen
    syncEnabled      = true, -- Twink-Zuordnungen automatisch mit der Gilde abgleichen
    syncTrustedRank  = 2,    -- Rang-Index (0 = hoechster Rang), bis zu dem Zuordnungen automatisch vertraut wird
    lootTrackingEnabled = false, -- Loot in Schlachtzuegen automatisch mitschreiben (CHAT_MSG_LOOT) - bewusst erst nach Einschalten aktiv
    lootSyncEnabled      = true, -- Loot-Eintraege mit der Gilde abgleichen (nur wirksam, wenn die Erfassung an ist; gleiche Vertrauensgrenze wie syncTrustedRank)
    lootMinQuality       = 3,    -- Mindest-Item-Qualitaet fuer die Erfassung (0=grau, 1=weiss, 2=gruen, 3=blau, 4=lila, 5=orange)
    lootRaidOnly         = true, -- nur in Schlachtzuegen erfassen, nicht in 5er-Gruppen
    retentionDays        = 365,  -- Eintraege aelter als so viele Tage beim Einloggen entfernen (0 = nie)
    kasseEnabled         = true, -- "Meine Kasse" (seit 1.6.0): eigenes Gold und Waehrungen pro Tag mitschreiben
    kasseRange           = "today", -- zuletzt gewaehlter Zeitraum im Reiter "Meine Kasse"
    kasseScope           = "me",    -- "me" = dieser Charakter, "all" = alle Charaktere
    kasseMode            = "gold",  -- Ansicht in "Meine Kasse": "gold", "farm" (seit 1.7.0) "week" (seit 1.9.0) oder "crates" (seit 1.11.0)
    weekPeriod           = "week",  -- Wochenbilanz: "week" (letzte 7 Tage), "last" (7 Tage davor), "4w" (28 Tage) (seit 1.9.0)
    weekScope            = "me",    -- Wochenbilanz: "me" oder "all" (seit 1.9.0)
    weekFilter           = "all",   -- Wochenbilanz, Gesammelt: "all", "skin", "herb", "cloth", "other" (seit 1.9.0)
    realGoal             = 110,     -- Wochenziel Lorenhallreals (seit 1.9.0)
    cratesPeriod         = "all",   -- Kisten: "7", "30" oder "all" (seit 1.11.0)
    cratesScope          = "me",    -- Kisten: "me" oder "all" (seit 1.11.0)
    realCapWarn          = true,    -- Chatmeldung kurz vor der Obergrenze der Lorenhallreals (seit 1.11.0)
    statsPeriod          = "4w",    -- Reiter Statistik: "4w", "12w" oder "all" (seit 1.10.0)
    statsBoard           = "gold",  -- Reiter Statistik, Bestenliste: "gold", "items" oder "net" (seit 1.10.0)
    auctionDrafts        = false,   -- Entwuerfe Preisverlauf, Verkaufsliste, Einkaufsliste (seit 1.15.0)
    farmBarShown         = true,    -- kleine Leiste waehrend einer Farmrunde
    farmDungeonAuto      = true,    -- Dungeonlaeufe mit DungeonJournal automatisch als Farmrunde (seit 1.8.0)
}

function Database.GetSetting(key)
    GrindkeepDB.settings = GrindkeepDB.settings or {}
    local value = GrindkeepDB.settings[key]
    if value == nil then return Database.SettingDefaults[key] end
    return value
end

function Database.SetSetting(key, value)
    GrindkeepDB.settings = GrindkeepDB.settings or {}
    GrindkeepDB.settings[key] = value
end
