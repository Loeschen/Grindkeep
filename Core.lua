--[[
    Grindkeep - Core.lua

    Verbindet die Blizzard-Gildenbank-API mit dem Datenmodell aus
    Database.lua: Event-Handling, Scan-Ablaufsteuerung und der
    asynchrone Item-Info-Cache.

    Aenderungen gegenueber der vorherigen Fassung (siehe Anforderungen):

    1) State-Machine statt fixem Timer:
       Es gibt KEIN C_Timer.After(0.6) mehr zwischen den Abfragen. Der
       Ablauf ist rein event-getrieben: QueryGuildBankLog(tab) ->
       warten auf GUILDBANKLOG_UPDATE -> erst dann auslesen -> naechster
       Tab. Nur falls der Server das Event gar nicht sendet (Absicherung
       gegen Verlust/Verschlucken), greift pro Tab ein Fallback-Timeout
       (TIMEOUT_SECONDS, seit 1.5.0 6 s plus Nachfenster), der den aktuellen Schritt trotzdem
       verarbeitet, statt den Scan haengen zu lassen. Bei einer
       langsamen, aber grundsaetzlich funktionierenden Antwort (z.B. zu
       Raidzeiten) wartet die State-Machine dagegen so lange wie noetig
       auf das echte Event, statt verfrueht mit veralteten Daten zu lesen.

    2) Abgleich (seit 1.0):
       Blizzards Log hat keine Transaktions-IDs und nennt die Zeit nur
       relativ ("vor 3 Stunden"). Jeder sichtbare Eintrag bekommt deshalb
       einen Inhalts-Schluessel (Aktion, Spieler, Item/Betrag, Menge) und
       einen ungefaehren absoluten Zeitpunkt. Neue Eintraege werden in
       zwei Stufen erkannt (siehe ReconcileLog):
       a) Vergleich mit dem letzten bestaetigten Scan desselben Logs: das
          Ende des alten Stands muss mit dem Anfang des neuen
          uebereinstimmen, was danach kommt, ist neu.
       b) Alles, was a) nicht erklaert, wird gegen die gespeicherten Daten
          geprueft (gleicher Inhalt, passende Zeit, jeder gespeicherte
          Eintrag nur einmal) - so entsteht auch nach einem Import, beim
          allerersten Scan oder nach einem Timeout nichts doppelt.
       Ein leerer oder veralteter Lesevorgang veraendert den
       Vergleichsstand nicht. Die fruehere Variante verglich reine
       Textlisten inklusive Zeitangabe; dabei wurde das Geld-Log nach einer
       vollen Stunde doppelt gespeichert und nach einem leeren
       Lesevorgang gingen Eintraege verloren.
       Grenze ohne IDs: Faellt ein Vorgang heraus und kommt in derselben
       Stunde ein exakt gleicher hinzu, sieht das Log vorher und nachher
       gleich aus - das ist nicht unterscheidbar.

    - Async Item-Cache bleibt unveraendert: GetItemInfo() liefert fuer
      dem Client unbekannte Items zunaechst nil. Solche Eintraege werden
      ohne Item-Name/-Typ gespeichert und ihre interne ID in
      Database.pendingItems[itemID] vermerkt; trifft
      GET_ITEM_INFO_RECEIVED ein, werden alle wartenden Eintraege
      nachtraeglich angereichert (Database.EnrichItem).
]]

local DB = _G.GrindkeepDatabase
local Texte = _G.GrindkeepTexte
local L = _G.GrindkeepLocale
local MAX_LOG = MAX_GUILDBANK_TRANSACTIONS or 25
-- Seit 1.5.0 (siehe "Einlesen der Gildenbank" weiter unten). Die naechste
-- Abfrage geht erst hinaus, wenn die vorige beantwortet ist (plus
-- SETTLE_SECONDS Ruhe) oder ihr langes Limit samt Nachfenster vorbei ist.
local TIMEOUT_SECONDS = 6.0  -- je Abfrage: so lange hoechstens auf die Antwort warten (langes Limit)
local LATE_WINDOW = 1.0      -- danach so lange: eine Antwort gehoert noch zu DIESER Abfrage
local SETTLE_SECONDS = 0.3   -- nach einer Antwort so lange Ruhe abwarten, erst dann lesen
local MAX_MISSES = 2         -- so viele Abfragen in Folge ohne Antwort: Einlesen abbrechen
local MISS_BUDGET = TIMEOUT_SECONDS + LATE_WINDOW    -- Zeitbedarf einer Abfrage ohne Antwort
local STEP_BUDGET = MISS_BUDGET + SETTLE_SECONDS     -- Zeitbedarf einer Abfrage hoechstens (auch Antwort im Nachfenster)
local REFRESH_BASE = 2.5     -- Webseiten-Export: Gesamtlimit = REFRESH_BASE + RECONCILE_BUDGET + Abfragen x STEP_BUDGET
local RECONCILE_BUDGET = STEP_BUDGET -- Warten vor dem letzten Abgleich (Grenze ab der letzten Abfrage, siehe QuietReady)
local DEBOUNCE_SECONDS = 1.5 -- Nachlesen so lange nach dem LETZTEN Ein-/Auszahlungs-Ereignis
local FRESH_REUSE_SECONDS = 10 -- so lange gilt ein frisches Einlesen fuer einen weiteren Export
local LATE_FORGET_SECONDS = 10 -- so lange wird die Antwort einer Abfrage ausserhalb eines Laufs erwartet
local MONEY_POLL_SECONDS = 1.0 -- Kontostand bei offener Bank so oft aus dem Client lesen (ohne Abfrage)
local PROGRESS_SECONDS = 3.0 -- Fortschritt im Chat hoechstens so oft (nur bei laengerem Einlesen)
local PROBE_WINDOW = 3.0     -- /gkeep bankprobe: so lange je Abfrage Ereignisse zaehlen
local PROBE_WAIT_MAX = 30    -- /gkeep bankprobe: so lange hoechstens auf ein laufendes Einlesen warten

local function Print(msg)
    print("|cff2ecc71[Grindkeep]|r " .. tostring(msg))
end

-- ============================================================
-- Zeitstempel-Naeherung
-- ============================================================
-- GetGuildBankTransaction/-MoneyTransaction liefern nur eine relative
-- "vor X Jahren/Monaten/Tagen/Stunden"-Angabe, keine absolute Zeit.
-- Fuer Sortierung/Anzeige reicht eine grobe Umrechnung auf einen
-- Unix-Timestamp; exakt auf die Minute ist das nicht.
local function ApproxTimestamp(years, months, days, hours)
    return DB.Now()
        - (years or 0) * 31536000
        - (months or 0) * 2592000
        - (days or 0) * 86400
        - (hours or 0) * 3600
end

-- ============================================================
-- Inhalts-Fingerprint (fuer den Positionsvergleich, siehe unten -
-- KEIN globaler Dedup-Schluessel mehr, siehe Database.lua)
-- ============================================================
local function Fingerprint(...)
    local parts = {}
    for _, v in ipairs({ ... }) do
        table.insert(parts, tostring(v))
    end
    return table.concat(parts, "|")
end

local function ItemIdFromLink(itemLink)
    if not itemLink then return nil end
    local id = itemLink:match("item:(%d+)")
    return id and tonumber(id)
end

-- ============================================================
-- Gueltigkeitspruefung eines Log-Eintrags
--
-- HINTERGRUND (Live-Fund Retail, 21.09.2026): Beim Scan einer Gilde mit
-- mehreren Faechern, in denen seit Monaten nichts passiert ist (Log also
-- leer), lieferte GetGuildBankTransaction KEIN nil als Typ, sondern
-- Eintraege ganz ohne Inhalt - kein Spielername, kein Item, keine
-- Zeitangabe. Die Schleife lief deshalb nicht wie vorgesehen aus,
-- sondern erzeugte Geister-Eintraege ("Unbekannt", -0x, absurde
-- Zeitangaben wie "vor 20717 Tagen" = Zeitstempel 0) fuer Fach 4-6.
--
-- Die genaue Ursache ist NICHT bestaetigt - plausibel ist, dass der
-- Server das Log dieser Faecher noch gar nicht geliefert hatte und der
-- Client solange Platzhalter zurueckgibt. Unabhaengig davon gilt die
-- Regel unten, deshalb wird hier nicht weiter spekuliert.
--
-- Ein echter Gildenbank-Eintrag hat IMMER einen Spielernamen (das Log
-- haelt fest, wer etwas getan hat). Ein Eintrag ganz ohne Namen UND
-- ohne Item ist also nie ein echter Vorgang, sondern Muell - der wird
-- hier verworfen, statt ihn in die Datenbank zu schreiben.
-- ============================================================
-- Nachtrag 1.3.1 (Live-Fund Retail, 30.09.2026): Die Platzhalter haben
-- teils doch einen "Itemlink" (ohne gueltige Item-ID, Menge 0, rotes
-- Fragezeichen) und eine Zeitangabe um 1970 ("vor 20725 Tagen"). Deshalb
-- zaehlt ohne Spielernamen nur ein Eintrag mit echter Item-ID UND Menge,
-- und Zeitangaben von mehr als 30 Jahren sind nie echt.
local function IsUsableEntry(name, itemLink, count, years)
    if tonumber(years) and tonumber(years) > 30 then return false end
    if name and name ~= "" then return true end
    local id = ItemIdFromLink(itemLink)
    if id and id > 0 and (tonumber(count) or 0) > 0 then return true end
    return false
end

-- ============================================================
-- Kompatibilitaets-Wrapper: der In-Game-Test hat gezeigt, dass der
-- alte globale GetItemInfo() in WoW Forever nicht mehr existiert
-- ("attempt to call a nil value") - nur noch die namespaced Variante
-- C_Item.GetItemInfo() ist vorhanden. Ueber diesen Wrapper laeuft
-- beides defensiv, falls sich das nochmal aendert.
-- ============================================================
local function GetItemInfoCompat(itemID)
    if C_Item and C_Item.GetItemInfo then
        return C_Item.GetItemInfo(itemID)
    elseif GetItemInfo then
        return GetItemInfo(itemID)
    end
    return nil
end

-- ============================================================
-- Abgleich sichtbarer Log-Eintraege mit den gespeicherten Daten
-- ============================================================

-- Wie weit darf die errechnete Zeit eines Eintrags zwischen zwei Scans
-- auseinanderliegen? Die Stundenangabe ist abgerundet (bis zu 1 Stunde
-- Unterschied). Monate und Jahre rechnet Grindkeep nur naeherungsweise um
-- (30 bzw. 365 Tage) - wie der Server sie zaehlt, ist nicht bekannt.
-- Deshalb waechst die Toleranz bei alten Eintraegen mit ihrem Alter.
local function TimeTolerance(ageSeconds)
    ageSeconds = ageSeconds or 0
    if ageSeconds >= 28 * 86400 then
        return math.max(3 * 86400, math.floor(ageSeconds * 0.1))
    end
    return 5400
end

local function KeyName(name)
    if name == nil or name == "" or name == "?" or name == "Unbekannt" then return "" end
    return name
end

local function ItemKeyOf(itemID, itemLink)
    if itemID then return "i" .. itemID end
    return itemLink or ""
end

-- Inhalts-Schluessel eines Vorgangs - bewusst OHNE Zeitangabe.
local function EntryKey(kind, action, player, itemKey, count, amount)
    if action == "withdrawal" then action = "withdraw" end
    -- Live-Fund Forever (10.11.2026): derselbe Geld-Eintrag kam in einem
    -- Scan als "repair", in einem spaeteren als "withdraw" (im Spiel steht
    -- "entnahm"). Fuer den Abgleich gelten beide deshalb als dasselbe.
    if kind == "gold" and action == "repair" then action = "withdraw" end
    if kind == "gold" then
        return table.concat({ "g", tostring(action), KeyName(player), tostring(amount or 0) }, "\031")
    end
    return table.concat({ "i", tostring(action), KeyName(player), itemKey or "", tostring(count or 0) }, "\031")
end

local function RecordKey(rec)
    return EntryKey(rec.kind, rec.action, rec.player, ItemKeyOf(rec.itemID, rec.itemLink), rec.count, rec.amount)
end

-- Schluessel ohne Spielernamen. Live-Fund Forever (10.11.2026): Das Log
-- liefert den Namen manchmal noch nicht (Name nicht im Cache), derselbe
-- Eintrag kam dann einmal als "?" und spaeter mit Namen - und wurde
-- doppelt gespeichert. Zweite Rueckgabe: true, wenn der Name fehlt.
local function LooseKey(key)
    local parts = {}
    for f in (key .. "\031"):gmatch("(.-)\031") do parts[#parts + 1] = f end
    local unknown = parts[3] == ""
    parts[3] = ""
    return table.concat(parts, "\031"), unknown
end

-- Zuordnung ueber Inhalt und Zeit (fuer Faelle ohne Vorwissen: erster
-- Scan, Import, Timeout). visible: Eintraege mit .key/.ts, beliebige
-- Reihenfolge. stored: gespeicherte Eintraege. Jeder gespeicherte Eintrag
-- wird hoechstens einmal zugeordnet, und zwar dem zeitlich naechsten -
-- mehrere gleiche Vorgaenge in derselben Stunde bleiben so einzeln.
-- Rueckgabe: Indizes (in visible) der Eintraege ohne Partner = neu.
-- keyFn/tolFn sind optional (Standard: Gildenbank).
local function FindNewEntries(visible, stored, now, keyFn, tolFn, skipIds)
    local looseMatch = (keyFn == nil) -- nur mit dem Standard-Schluessel (Gildenbank)
    keyFn = keyFn or RecordKey
    tolFn = tolFn or TimeTolerance
    local newIdx = {}
    if #visible == 0 then return newIdx end

    local byKey = {}
    for _, rec in ipairs(stored) do
        if not (skipIds and rec.id and skipIds[rec.id]) then
            local k = keyFn(rec)
            byKey[k] = byKey[k] or {}
            table.insert(byKey[k], { ts = rec.ts or 0, id = rec.id, used = false, key = k })
        end
    end

    -- Aelteste zuerst zuordnen: bei gleichen Vorgaengen derselben Stunde
    -- bleiben so die neuesten uebrig - genau die sind neu.
    local order = {}
    for i = 1, #visible do order[i] = i end
    table.sort(order, function(a, b)
        if visible[a].ts ~= visible[b].ts then return visible[a].ts < visible[b].ts end
        return a < b
    end)

    local isNew = {}
    for _, i in ipairs(order) do
        local e = visible[i]
        local tol = tolFn(now - e.ts)
        local best, bestDiff
        for _, cand in ipairs(byKey[e.key] or {}) do
            if not cand.used then
                local diff = math.abs(cand.ts - e.ts)
                if diff <= tol and (not bestDiff or diff < bestDiff) then
                    best, bestDiff = cand, diff
                end
            end
        end
        if best then
            best.used = true
            e.matchedId = best.id
        else
            isNew[i] = true
        end
    end

    -- Zweiter Durchgang: Eintraege ohne Partner, bei denen auf einer Seite
    -- der Spielername fehlt ("?"), ueber Inhalt und Zeit ohne Namen
    -- zuordnen. Hat der sichtbare Eintrag den Namen, der gespeicherte aber
    -- nicht, wird der Name nachgetragen (e.fillName = ID des Datensatzes).
    if looseMatch then
        local byLoose = {}
        for _, list in pairs(byKey) do
            for _, cand in ipairs(list) do
                local lk, unknown = LooseKey(cand.key)
                cand.unknown = unknown
                byLoose[lk] = byLoose[lk] or {}
                table.insert(byLoose[lk], cand)
            end
        end
        for _, i in ipairs(order) do
            if isNew[i] then
                local e = visible[i]
                local lk, unknownE = LooseKey(e.key)
                local tol = tolFn(now - e.ts)
                local best, bestDiff
                for _, cand in ipairs(byLoose[lk] or {}) do
                    if not cand.used and (unknownE or cand.unknown) then
                        local diff = math.abs(cand.ts - e.ts)
                        if diff <= tol and (not bestDiff or diff < bestDiff) then
                            best, bestDiff = cand, diff
                        end
                    end
                end
                if best then
                    best.used = true
                    e.matchedId = best.id
                    if best.unknown and not unknownE then e.fillName = best.id end
                    isNew[i] = nil
                end
            end
        end
    end

    for i = 1, #visible do
        if isNew[i] then table.insert(newIdx, i) end
    end
    return newIdx
end

-- Doppelte aus frueheren Scans entfernen (Live-Fund Forever, 10.11.2026).
-- Das aktuelle Log ist die Wahrheit fuer seinen Zeitraum: Ein gespeicherter
-- Datensatz in diesem Zeitraum, dem kein sichtbarer Eintrag zugeordnet ist,
-- ist ein Doppelter, wenn ein sichtbarer Eintrag mit gleichem Inhalt in der
-- Naehe schon einem ANDEREN Datensatz zugeordnet ist UND
--  - beim ungenutzten Datensatz der Name fehlt ("?"), oder
--  - die beiden sich nur in "repair"/"withdraw" unterscheiden.
-- Echte gleiche Vorgaenge mit Namen bleiben unangetastet. Bei
-- "repair"/"withdraw" gilt danach, was das Log jetzt sagt.
-- vis: alle sichtbaren Eintraege mit .id/.ts/.record; stored: alle
-- gespeicherten Datensaetze des Ziels ab kurz vor dem aeltesten Eintrag.
local function FindLogDuplicates(vis, stored, now)
    local remove, count = {}, 0
    local oldest
    for _, e in ipairs(vis) do if not oldest or e.ts < oldest then oldest = e.ts end end
    if not oldest then return remove, 0 end
    local byId, matched = {}, {}
    for _, rec in ipairs(stored) do if rec.id then byId[rec.id] = rec end end
    for _, e in ipairs(vis) do if e.id then matched[e.id] = true end end
    for _, rec in ipairs(stored) do
        if rec.id and not matched[rec.id] and (rec.ts or 0) >= oldest - TimeTolerance(now - oldest) then
            local key = RecordKey(rec)
            local lk, unknown = LooseKey(key)
            for _, e in ipairs(vis) do
                local twin = e.id and byId[e.id]
                if twin and twin ~= rec and not remove[twin.id]
                    and math.abs((rec.ts or 0) - e.ts) <= TimeTolerance(now - e.ts) then
                    local tKey = RecordKey(twin)
                    local dupName = unknown and LooseKey(tKey) == lk
                    local dupRepair = tKey == key and rec.kind == "gold" and rec.action ~= twin.action
                        and (rec.action == "repair" or twin.action == "repair")
                    if dupName or dupRepair then
                        remove[rec.id] = true
                        count = count + 1
                        local now_ = e.record and e.record.action
                        if dupRepair and now_ and twin.action ~= now_ then twin.action = now_ end
                        break
                    end
                end
            end
        end
    end
    return remove, count
end

-- Abgleich zweier aufeinanderfolgender Scans desselben Logs. Das Log ist
-- ein Fenster ueber die letzten Vorgaenge: Seit dem letzten Scan faellt
-- vorne (alt) etwas heraus und hinten (neu) kommt etwas dazu. Gesucht ist
-- also die groesste Ueberlappung "Ende des letzten Scans = Anfang des
-- jetzigen". Anders als ein reiner Inhaltsvergleich erkennt das auch
-- einen neuen Vorgang, der einem gerade herausgefallenen gleicht.
-- base, vis: chronologisch (alt -> neu). Rueckgabe: Laenge der Ueberlappung.
local function AlignWithBaseline(base, vis, now)
    local maxK = math.min(#base, #vis)
    for k = maxK, 1, -1 do
        local offset = #base - k
        local ok = true
        for i = 1, k do
            local b, v = base[offset + i], vis[i]
            if b.key ~= v.key or math.abs((b.ts or 0) - v.ts) > TimeTolerance(now - v.ts) then
                ok = false
                break
            end
        end
        if ok then return k end
    end
    return 0
end

-- Fuer Comm.lua (Import/Loot), Database.lua (Zusammenfuehren) und Tests.
_G.GrindkeepMatcher = {
    FindNewEntries = FindNewEntries,
    FindLogDuplicates = FindLogDuplicates,
    LooseKey = LooseKey,
    AlignWithBaseline = AlignWithBaseline,
    EntryKey = EntryKey,
    RecordKey = RecordKey,
    TimeTolerance = TimeTolerance,
}

-- ------------------------------------------------------------
-- Reihenfolge des Logs
--
-- Ob Index 1 der neueste oder der aelteste Eintrag ist, ist nicht
-- dokumentiert. Grindkeep leitet es ab und merkt es sich:
--  - aus den Zeitangaben, sobald ein Log mehr als eine Stunde umfasst,
--  - sonst aus dem Vergleich mit dem letzten Scan: nur in der richtigen
--    Richtung passen alter und neuer Stand ueber viele Eintraege zusammen.
-- Solange es unbekannt ist, wird beim Vergleich mit dem letzten Scan
-- einfach beides versucht.
-- Innerhalb derselben Stunde bleibt es bei der Reihenfolge des Spiels -
-- die ist von Scan zu Scan stabil.
-- ------------------------------------------------------------
local function LearnOrderFromTimes(list)
    if #list < 2 then return end
    local first, last = list[1].ts, list[#list].ts
    if first > last + 3600 then
        GrindkeepDB.logNewestFirst = true
    elseif last > first + 3600 then
        GrindkeepDB.logNewestFirst = false
    end
end

local function Chrono(list, newestFirst)
    if not newestFirst then return list end
    local out = {}
    for i = #list, 1, -1 do table.insert(out, list[i]) end
    return out
end

-- Ein Log (Fach oder Geld) mit den gespeicherten Daten abgleichen und die
-- neuen Vorgaenge speichern.
-- raw: gelesene Eintraege in der Reihenfolge des Spiels, jeweils mit .key,
--      .ts und .record (fertiger Datensatz fuer die Datenbank)
-- confirmed: true, wenn der Server das Log gerade frisch geliefert hat
--      (false nach einem Timeout - dann kann es ein veralteter Stand sein)
local function ReconcileLog(targetKey, kind, tab, raw, confirmed)
    local g = DB.GetGuildData()
    if not g then return 0 end
    local now = DB.Now()

    -- Eintraege jenseits der Aufbewahrungsdauer gar nicht erst beachten,
    -- sonst wuerden sie nach dem Aufraeumen beim naechsten Scan wieder
    -- als neu gespeichert.
    local retention = tonumber(DB.GetSetting("retentionDays")) or 0
    local cutoff = retention > 0 and (now - retention * 86400) or nil
    local visRaw = {}
    for _, e in ipairs(raw) do
        if not cutoff or e.ts >= cutoff then table.insert(visRaw, e) end
    end
    if #visRaw == 0 then return 0 end -- leerer Lesevorgang: nichts aendern

    LearnOrderFromTimes(visRaw)
    local baseRaw = g.logBaseline[targetKey] or {}

    -- Vergleich mit dem letzten Scan, in der bekannten Richtung oder -
    -- solange unbekannt - in beiden, die mit der groesseren Ueberlappung zaehlt.
    local k, newestFirst = 0, GrindkeepDB.logNewestFirst
    if confirmed and #baseRaw > 0 then
        local directions = (newestFirst == nil) and { true, false } or { newestFirst }
        local best, bestDir, other = -1, nil, 0
        for _, dir in ipairs(directions) do
            local kd = AlignWithBaseline(Chrono(baseRaw, dir), Chrono(visRaw, dir), now)
            if kd > best then
                other = math.max(other, best)
                best, bestDir = kd, dir
            else
                other = math.max(other, kd)
            end
        end
        if newestFirst == nil and best >= 3 and other * 2 < best then
            GrindkeepDB.logNewestFirst = bestDir -- eindeutig: merken
        end
        -- Solange die Richtung unbekannt ist, nur eine klar ueberzeugende
        -- Ueberlappung verwenden - eine zufaellige kurze wuerde sonst alles
        -- andere als "neu" gelten lassen.
        if newestFirst ~= nil or (best >= 2 and other * 2 < best) then
            k, newestFirst = best, bestDir
        end
    end
    if newestFirst == nil then newestFirst = false end

    local vis = Chrono(visRaw, newestFirst)
    local base = Chrono(baseRaw, newestFirst)
    for i = 1, k do vis[i].id = base[#base - k + i].id end

    -- Was die Ueberlappung nicht erklaert, wird zusaetzlich gegen die
    -- gespeicherten Daten geprueft (z.B. per Import schon vorhanden, oder
    -- es gibt noch keinen Vergleichsstand). Bei vorhandener Ueberlappung
    -- zaehlen dabei nur Eintraege, die NICHT schon zum letzten Stand
    -- gehoerten - die sind ja bereits zugeordnet.
    local candidates = {}
    for i = k + 1, #vis do table.insert(candidates, vis[i]) end
    local skipIds
    if k > 0 then
        skipIds = {}
        for _, b in ipairs(base) do if b.id then skipIds[b.id] = true end end
    end
    local oldest = vis[1].ts
    for _, e in ipairs(vis) do if e.ts < oldest then oldest = e.ts end end
    local stored = DB.GetTransactionsForTarget(kind, tab, oldest - TimeTolerance(now - oldest))
    local newIdx = FindNewEntries(candidates, stored, now, nil, nil, skipIds)

    local isNew = {}
    for _, i in ipairs(newIdx) do isNew[i] = true end

    -- Chronologisch speichern (alt -> neu): nach Zeit, bei gleicher Zeit
    -- in Log-Reihenfolge.
    local order = {}
    for i = 1, #candidates do order[i] = i end
    table.sort(order, function(a, b)
        if candidates[a].ts ~= candidates[b].ts then return candidates[a].ts < candidates[b].ts end
        return a < b
    end)

    local added = 0
    for _, i in ipairs(order) do
        local e = candidates[i]
        if isNew[i] then
            local id = DB.AddTransaction(e.record)
            e.id = id
            if e.afterAdd then e.afterAdd(id) end
            added = added + 1
        else
            e.id = e.matchedId
        end
    end

    -- Fehlende Namen nachtragen ("?" aus einem frueheren Scan)
    for _, e in ipairs(candidates) do
        if e.fillName and e.record and e.record.player and DB.SetTransactionPlayer then
            DB.SetTransactionPlayer(e.fillName, e.record.player)
        end
    end

    -- Doppelte aus frueheren Scans entfernen - nur bei frischer Serverantwort
    if confirmed and DB.RemoveTransactions then
        local fresh = DB.GetTransactionsForTarget(kind, tab, oldest - TimeTolerance(now - oldest))
        local remove, count = FindLogDuplicates(vis, fresh, now)
        if count > 0 then DB.RemoveTransactions(remove) end
    end

    -- Neuen Vergleichsstand nur aus einer frischen Serverantwort ableiten
    -- (in der Reihenfolge des Spiels gespeichert).
    if confirmed then
        local newBase = {}
        for _, e in ipairs(visRaw) do
            table.insert(newBase, { key = e.key, ts = e.ts, id = e.id })
        end
        g.logBaseline[targetKey] = newBase
    end
    return added
end

-- Logs, in denen beim letzten Lesen noch Namen fehlten ("?"). Sie werden
-- bei geoeffneter Bank kurz danach noch einmal gelesen (siehe RetryNames),
-- dann sind die Namen meist geladen und werden nachgetragen.
local namesPending = {}

local function NotePendingNames(targetKey, target, raw)
    local unknown = false
    for _, e in ipairs(raw) do
        if select(2, LooseKey(e.key)) then unknown = true break end
    end
    namesPending[targetKey] = unknown and target or nil
end

-- ============================================================
-- Ein Tab: Item-Transaktionen einlesen
-- ============================================================
local function ProcessItemTab(tabIndex, confirmed)
    local g = DB.GetGuildData()
    if not g then return 0 end

    local tabName = GetGuildBankTabInfo and select(1, GetGuildBankTabInfo(tabIndex))
    if tabName and tabName ~= "" then g.tabNames[tabIndex] = tabName end
    tabName = g.tabNames[tabIndex]

    local raw = {}
    for i = 1, MAX_LOG do
        local ok, type_, name, itemLink, count, _, _, year, month, day, hour =
            pcall(GetGuildBankTransaction, tabIndex, i)

        if not ok then
            Print(string.format(L["CORE_ERR_TAB"], tabIndex, i, tostring(type_)))
            break
        end
        if type_ == nil then break end

        -- Platzhalter ohne Spieler und ohne Item gar nicht erst beachten
        -- (siehe IsUsableEntry oben).
        if IsUsableEntry(name, itemLink, count, year) then
            local itemID = ItemIdFromLink(itemLink)
            local ts = ApproxTimestamp(year, month, day, hour)
            local record = {
                ts = ts, player = name, kind = "item", action = type_,
                tab = tabIndex, tabName = tabName,
                itemLink = itemLink, itemID = itemID, count = count or 0,
            }
            local resolved = false
            if itemID then
                local itemName, _, itemQuality, _, _, itemType = GetItemInfoCompat(itemID)
                if itemName then
                    record.itemName, record.itemQuality, record.itemType = itemName, itemQuality, itemType
                    resolved = true
                end
            end
            table.insert(raw, {
                key = EntryKey("item", type_, name, ItemKeyOf(itemID, itemLink), count, nil),
                ts = ts,
                record = record,
                afterAdd = (itemID and not resolved) and function(id) DB.QueueItemLookup(itemID, id) end or nil,
            })
        end
    end

    if confirmed then NotePendingNames("item:" .. tabIndex, { kind = "item", tab = tabIndex }, raw) end
    return ReconcileLog("item:" .. tabIndex, "item", tabIndex, raw, confirmed)
end

-- ============================================================
-- Geld-Log einlesen
-- ============================================================
local function ProcessMoneyLog(confirmed)
    local raw = {}
    for i = 1, MAX_LOG do
        local ok, type_, name, amount, years, months, days, hours =
            pcall(GetGuildBankMoneyTransaction, i)

        if not ok then
            Print(string.format(L["CORE_ERR_MONEYLOG"], i, tostring(type_)))
            break
        end
        if type_ == nil then break end

        -- Ein Geld-Eintrag ohne Spielernamen und ohne Betrag ist kein
        -- echter Vorgang.
        if IsUsableEntry(name, nil, nil, years)
            or (amount and amount > 0 and not (tonumber(years) and tonumber(years) > 30)) then
            local ts = ApproxTimestamp(years, months, days, hours)
            table.insert(raw, {
                key = EntryKey("gold", type_, name, nil, nil, amount),
                ts = ts,
                record = { ts = ts, player = name, kind = "gold", action = type_, amount = amount or 0 },
            })
        end
    end

    if confirmed then NotePendingNames("gold", { kind = "money" }, raw) end
    return ReconcileLog("gold", "gold", nil, raw, confirmed)
end

-- ============================================================
-- Einlesen der Gildenbank (seit 1.5.0 neu aufgebaut)
--
-- Live-Fund 15.11.2026: Nach dem Oeffnen der Gildenbank 1 Gold und 20
-- Seidenstoff eingezahlt, sofort den Webseiten-Code erzeugt - beides
-- fehlte (gelesen wurde nur einmal beim Oeffnen). Die erste Fassung von
-- 1.5.0 las danach bei jedem Bank-Ereignis alles neu ein und verwarf
-- Ereignisse waehrend und bis 1 s nach dem eigenen Einlesen. Die Pruefung
-- fand drei Schwaechen: eine Einzahlung in diesem Fenster ging verloren,
-- bei langsamem Server oder doppelten Ereignissen schaukelte sich das
-- Nachlesen endlos auf, und eine fremde Antwort konnte als Antwort des
-- naechsten Fachs gelten ("frisch", obwohl alt). Deshalb gilt jetzt:
--
-- 1) Ein Lauf ist eine Liste von Abfragen, streng nacheinander: Inhalt
--    eines Fachs (QueryGuildBankTab -> GUILDBANKBAGSLOTS_CHANGED), Log
--    eines Fachs oder Geld-Log (QueryGuildBankLog -> GUILDBANKLOG_UPDATE).
--    Die Ereignisse nennen kein Fach. Deshalb wird nach der ersten Antwort
--    SETTLE_SECONDS lang Ruhe abgewartet (weitere Ereignisse derselben Art
--    verlaengern das) und erst dann gelesen und weitergegangen - im
--    Normalfall also sofort nach der Antwort. Nur wenn nichts kommt, greift
--    das lange Limit TIMEOUT_SECONDS; eine Antwort im kurzen Nachfenster
--    LATE_WINDOW danach gehoert noch zu dieser Abfrage (es ist ja keine
--    andere unterwegs). Kommt auch dann nichts, gilt die Abfrage als ohne
--    Antwort, und alles Spaetere gehoert zur naechsten Abfrage - eine
--    verlorene Antwort verschiebt die uebrigen nicht (Pruefung 1.5.0: frueher
--    schluckte die erwartete Spaetantwort die Antwort der naechsten Abfrage,
--    und so weiter bis zum Ende). Bei Antwortzeiten bis TIMEOUT_SECONDS
--    ueberlappen sich Abfragen nie. Nach MAX_MISSES Abfragen in Folge ohne
--    Antwort bricht das Einlesen ab (der Server antwortet nicht).
--    Beim Webseiten-Export werden am Ende alle Abfragen, die nicht frisch
--    beantwortet wurden, EINMAL wiederholt (wieder nacheinander, mit
--    denselben Regeln). Der Inhalt eines Fachs wird gespeichert, sobald seine
--    Antwort gelesen ist (nicht erst am Ende des Laufs).
-- 2) Am Ende jedes Laufs, nach einer Ruhezeit: Inhalt ALLER einsehbaren
--    Faecher und alle gelesenen Logs noch einmal aus dem Speicher des
--    Clients lesen (ohne Abfrage) - so zaehlt auch eine Antwort, die erst
--    nach dem Weiterschalten kam.
-- 3) Abfragen des INHALTS (deren Antwort GUILDBANKBAGSLOTS_CHANGED auch
--    eine Einzahlung anzeigen koennte) gibt es nur beim Oeffnen, beim
--    Webseiten-Export und auf ausdruecklichen Befehl. Nach einer Ein- oder
--    Auszahlung (GUILDBANKBAGSLOTS_CHANGED, GUILDBANK_UPDATE_MONEY oder ein
--    geaenderter Kontostand) liest Grindkeep entprellt den Inhalt aus dem
--    Client-Speicher und fragt NUR die Logs der Faecher neu an, deren Inhalt
--    sich seit dem Absenden ihrer letzten Log-Abfrage geaendert hat (beim
--    Kontostand: das Geld-Log). Eine Log-Abfrage aendert keinen Inhalt und
--    keinen Kontostand - ein Nachlesen kann also nie ein weiteres Nachlesen
--    ausloesen, egal welche Ereignisse der Client schickt.
-- 4) Ereignisse waehrend eines Laufs werden vorgemerkt; nach dem Lauf
--    wird genau einmal (entprellt) geprueft, ob sich etwas geaendert hat.
--    Aenderungen waehrend eines Laufs erkennt Punkt 3 ebenso: der Inhalt
--    beim Absenden der Log-Abfrage wird gemerkt (visit.sigAtLog).
-- ============================================================
local bankOpen = false

-- Ist die Gildenbank gerade geoeffnet? Ohne geoeffnete Bank liefert der
-- Server nichts Neues. Zusaetzlich das Blizzard-Fenster selbst pruefen -
-- falls ein Client keines der beiden Oeffnen-Ereignisse schickt.
local function IsBankOpen()
    if bankOpen then return true end
    local f = _G.GuildBankFrame
    return f ~= nil and f.IsShown ~= nil and f:IsShown() == true
end

local function Clock()
    return (GetTime and GetTime()) or DB.Now()
end

local function ChatSetting()
    return DB.GetSetting("scanChatMessages")
end

local function CurrentMoney()
    local ok, money = pcall(function() return GetGuildBankMoney and GetGuildBankMoney() end)
    if ok and type(money) == "number" then return money end
    return nil
end

-- Kontostand der Gildenbank merken (seit 1.4.0 beim Scan, seit 1.5.0 auch
-- bei jeder Aenderung). Bei offener Bank haelt der Client den Betrag aktuell.
local function ReadBankMoney()
    local g = DB.GetGuildData()
    local money = CurrentMoney()
    if g and money then
        g.bankMoney, g.bankMoneyAt = money, DB.Now()
        if DB.RecordBankMoney then pcall(DB.RecordBankMoney, money, g.bankMoneyAt) end
        return true
    end
    return false
end

-- Gekaufte Faecher: Liste der einsehbaren Nummern, Anzahl, Namen ALLER
-- gekauften Faecher. Ein Fach ist ueber seine NUMMER bestimmt; der Name
-- kann sich im Spiel aendern und wird immer frisch vom Client genommen.
-- Bewusst nur ueberspringen, wenn der Client AUSDRUECKLICH "nicht
-- einsehbar" meldet.
local function ViewableTabs()
    local numTabs = (GetNumGuildBankTabs and GetNumGuildBankTabs()) or 0
    local list, names = {}, {}
    for t = 1, numTabs do
        local viewable = true
        if GetGuildBankTabInfo then
            local ok, name, _, isViewable = pcall(GetGuildBankTabInfo, t)
            if ok and isViewable == false then viewable = false end
            if ok and type(name) == "string" then names[t] = name end
        end
        if viewable then table.insert(list, t) end
    end
    return list, numTabs, names
end

-- Inhalt eines Fachs aus dem Speicher des Clients (keine Abfrage).
-- sigOnly: nur die Kennung des Inhalts (fuer den Vergleich), ohne Itemnamen.
local MAX_SLOTS = MAX_GUILDBANK_SLOTS_PER_TAB or 98
local function ReadTabMemory(tabIndex, sigOnly)
    local mem = { slots = {}, items = {}, used = 0, incomplete = false, unresolved = 0 }
    local sig = {}
    if not GetGuildBankItemInfo then
        mem.incomplete, mem.sig = true, ""
        return mem
    end
    for slot = 1, MAX_SLOTS do
        local ok, texture, count, _, _, quality = pcall(GetGuildBankItemInfo, tabIndex, slot)
        if not ok then mem.incomplete = true break end
        if texture and count and count > 0 then
            local link
            if GetGuildBankItemLink then
                local ok2, l = pcall(GetGuildBankItemLink, tabIndex, slot)
                if ok2 then link = l end
            end
            local itemID = ItemIdFromLink(link)
            mem.used = mem.used + 1
            sig[#sig + 1] = slot .. ":" .. tostring(itemID or link or texture) .. "x" .. tostring(count)
            if itemID and itemID > 0 then
                -- Platz merken (seit 1.5.0): Platznummer des Spiels, ItemID, Menge
                mem.slots[slot] = { itemID, count }
            else
                -- Ein belegter Platz ohne ItemID: die Platzdaten dieses Fachs
                -- sind nicht vollstaendig, also gar keine (nichts raten).
                mem.incomplete = true
            end
            if not sigOnly then
                if itemID then
                    local entry = mem.items[itemID]
                    if not entry then
                        entry = { count = 0 }
                        mem.items[itemID] = entry
                    end
                    entry.count = entry.count + count
                    entry.itemLink = entry.itemLink or link
                    entry.itemQuality = entry.itemQuality or quality
                    if not entry.itemName then entry.itemName = (GetItemInfoCompat(itemID)) end
                else
                    -- Item-Link (noch) nicht aufloesbar - ehrlich mitzaehlen
                    -- statt stillschweigend zu verschlucken.
                    mem.unresolved = mem.unresolved + 1
                end
            end
        end
    end
    mem.sig = table.concat(sig, ";")
    return mem
end

-- Was in diesem Bankbesuch schon gelesen wurde (beim Oeffnen und
-- Schliessen zurueckgesetzt).
--   cacheValid[tab] = true: der Server hat den Inhalt in diesem Besuch geliefert
--   stepRead[tab]   = Inhalt direkt nach der Antwort (Rueckfall, siehe unten)
--   lost[tab]       = true: der Client hielt den Inhalt nicht im Speicher
--   sigAtLog[tab]   = Inhalt beim Absenden der letzten Log-Abfrage
--   moneyAtLog      = Kontostand beim Absenden der letzten Geld-Log-Abfrage
--   answeredAt[key] = Zeit der letzten frischen Antwort ("inv:3", "log:3", "moneylog"),
--                     gesetzt erst, wenn die Antwort verarbeitet ist
--   storedAt[tab]   = Zeit, zu der der Inhalt dieses Fachs aus dem
--                     Client-Speicher in den Speicherstand geschrieben wurde
--                     (daraus baut der Export S und P)
--   incomplete[tab] = true: beim letzten Speichern hatte ein belegter Platz
--                     keine ItemID (Link noch nicht geladen) - keine Plaetze
--   confirmedAt[tab]= Zeit des letzten ABGLEICHS (Lesen aus dem Client-Speicher
--                     nach einer Ruhezeit ohne Inhalts-Ereignis), der dieses
--                     Fach gespeichert hat. Nur so gilt ein Inhalt fuer den
--                     Export als frisch; jedes Inhalts-Ereignis im Lauf hebt
--                     das fuer alle Faecher auf (es nennt kein Fach).
--   staleClock[tab] = Zeit, zu der ein Export dieses Fach als nicht frisch
--                     gemeldet hat (dazu inventory.tabStale im Speicherstand)
local visit
-- [Art] = { Zeitpunkte }: erwartete Antworten auf Abfragen AUSSERHALB eines
-- Laufs (Namen nachlesen, siehe RetryNames); sie zaehlen nicht fuer eine
-- Abfrage eines Laufs
local lateOwed
local function ResetVisit()
    visit = { cacheValid = {}, stepRead = {}, lost = {}, sigAtLog = {}, answeredAt = {}, storedAt = {},
              incomplete = {}, confirmedAt = {}, logConfirmedAt = {}, answeredWall = {}, staleClock = {},
              lastMoney = CurrentMoney() }
    lateOwed = { BAG = {}, LOG = {} }
end
ResetVisit()

local function AddLate(kind)
    table.insert(lateOwed[kind], Clock())
end

-- Ist dieses Ereignis die Antwort auf eine Abfrage ausserhalb des Laufs?
-- Dann zaehlt sie nicht fuer die gerade laufende Abfrage.
local function ConsumeLate(kind, now)
    local list = lateOwed[kind]
    if not list then return false end
    while list[1] and now - list[1] > LATE_FORGET_SECONDS do table.remove(list, 1) end
    if list[1] then
        table.remove(list, 1)
        return true
    end
    return false
end

local function StepKey(step)
    if step.kind == "tab" then return "inv:" .. step.tab end
    if step.kind == "log" then return "log:" .. step.tab end
    return "moneylog"
end

local function EventKindOf(step)
    return step.kind == "tab" and "BAG" or "LOG"
end

-- Abfrage abschicken. Rueckgabe: false, wenn der Client sie nicht kennt.
local function FireStepQuery(step)
    if step.kind == "tab" then
        if not QueryGuildBankTab then return false end
        QueryGuildBankTab(step.tab)
        return true
    end
    if not QueryGuildBankLog then return false end
    if step.kind == "log" then
        QueryGuildBankLog(step.tab)
    else
        -- Das Geld-Log hat einen festen Index hinter dem letzten MOEGLICHEN
        -- Fach (so fragt es auch Blizzards eigene Gildenbank ab), nicht
        -- hinter dem letzten gekauften. Die Konstante stammt aus dem
        -- Gildenbank-Modul, das bei geoeffneter Bank geladen ist.
        local numTabs = (GetNumGuildBankTabs and GetNumGuildBankTabs()) or 0
        local maxTabs = MAX_GUILDBANK_TABS or math.max(numTabs, 8)
        QueryGuildBankLog(maxTabs + 1)
    end
    return true
end

-- Bestand aus dem Speicher des Clients bilden und speichern. Nur Faecher,
-- deren Inhalt der Server in diesem Besuch geliefert hat; fuer die uebrigen
-- bleiben die Mengen aus dem letzten Stand (nicht als leer werten - sonst
-- stuende nach einem Aussetzer ploetzlich alles auf der Fehlliste), aber
-- ohne Plaetze. atRunEnd: direkt nach einem Lauf; liefert der Speicher dann
-- fuer ein Fach gar nichts mehr, obwohl die Antwort Gegenstaende hatte, gilt
-- die Lesung direkt nach der Antwort (der Client haelt dann nur das
-- zuletzt abgefragte Fach im Speicher). Rueckgabe: Anzahl verschiedener
-- Gegenstaende und nicht aufloesbarer Plaetze, oder nil (nichts gelesen).
-- confirm: dies ist ein Abgleich nach einer Ruhezeit (siehe confirmedAt).
-- Ein Fach mit einem Platz ohne ItemID behaelt die Mengen aus dem letzten
-- Stand (wie ein nicht gelesenes Fach), sofern es dort schon Mengen hatte.
local function SnapshotFromMemory(atRunEnd, force, confirm)
    local tabs, numTabs, names = ViewableTabs()
    -- Meldet das Spiel (noch) kein gekauftes Fach, z. B. kurz nach dem
    -- Oeffnen: den gespeicherten Stand gar nicht anfassen
    if numTabs == 0 then return nil end
    local accum, tabNames = {}, {}
    local layout = { tabCount = numTabs, names = names, read = {}, slots = {} }
    local carry, anyValid, unresolved, fromMemory = {}, false, 0, {}
    local previous = DB.GetInventory()
    local prevHas = {}
    if previous and previous.items then
        for _, old in pairs(previous.items) do
            for t, n in pairs(type(old.tabs) == "table" and old.tabs or {}) do
                if type(n) == "number" and n > 0 then prevHas[t] = true end
            end
        end
    end
    for _, t in ipairs(tabs) do
        local mem
        if visit.cacheValid[t] then
            mem = ReadTabMemory(t)
            local before = visit.stepRead[t]
            if mem.used == 0 and before and before.used > 0 then
                if atRunEnd then visit.lost[t] = true end
                mem = visit.lost[t] and before or mem
            end
        end
        if mem and mem.incomplete and prevHas[t] then
            -- Platz ohne ItemID: Mengen dieses Fachs aus dem letzten Stand
            visit.incomplete[t] = true
            unresolved = unresolved + mem.unresolved
            if names[t] and names[t] ~= "" then tabNames[t] = names[t] end
            anyValid = true
            carry[t] = true
            mem = nil
        elseif mem then
            anyValid = true
            fromMemory[#fromMemory + 1] = t
            if names[t] and names[t] ~= "" then tabNames[t] = names[t] end
            for itemID, e in pairs(mem.items) do
                local a = accum[itemID]
                if not a then
                    a = { count = 0, tabs = {} }
                    accum[itemID] = a
                end
                a.count = a.count + e.count
                a.itemLink = a.itemLink or e.itemLink
                a.itemQuality = a.itemQuality or e.itemQuality
                a.itemName = a.itemName or e.itemName
                a.tabs[t] = (a.tabs[t] or 0) + e.count
            end
            unresolved = unresolved + mem.unresolved
            if not mem.incomplete then
                layout.read[t] = true
                layout.slots[t] = mem.slots
            end
            visit.incomplete[t] = mem.incomplete or nil
        elseif not carry[t] then
            carry[t] = true
        end
    end
    -- Gekaufte, aber nicht einsehbare Faecher: ihr Bestand bleibt der
    -- zuletzt gespeicherte (keine Plaetze). Gab es nie einen, bleiben sie leer.
    local viewable = {}
    for _, t in ipairs(tabs) do viewable[t] = true end
    for t = 1, numTabs do
        if not viewable[t] then carry[t] = true end
    end
    -- force: der Lauf hat den Inhalt angefragt - auch ohne eine einzige
    -- Antwort neu speichern (alte Mengen, aber keine alten Plaetze)
    if not anyValid and not force then return nil end

    if previous and previous.items and next(carry) then
        for itemID, old in pairs(previous.items) do
            for tabIndex in pairs(carry) do
                local n = old.tabs and old.tabs[tabIndex]
                if n and n > 0 then
                    local entry = accum[itemID]
                    if not entry then
                        entry = { count = 0, tabs = {}, itemLink = old.itemLink,
                                  itemName = old.itemName, itemQuality = old.itemQuality }
                        accum[itemID] = entry
                    end
                    entry.count = entry.count + n
                    entry.tabs[tabIndex] = (entry.tabs[tabIndex] or 0) + n
                end
            end
        end
    end
    if DB.SetInventorySnapshot(accum, tabNames, layout) then
        local now = Clock()
        for _, t in ipairs(fromMemory) do visit.storedAt[t] = now end
        if confirm then
            local inv = DB.GetInventory()
            inv.tabAt = type(inv.tabAt) == "table" and inv.tabAt or {}
            for _, t in ipairs(fromMemory) do
                if not visit.incomplete[t] then
                    visit.confirmedAt[t] = now
                    -- Alter des Inhalts: seit der letzten Antwort des Servers
                    -- fuer dieses Fach (nicht seit dem Speichern)
                    if visit.answeredWall[t] then inv.tabAt[t] = visit.answeredWall[t] end
                    -- wieder frisch gelesen (nach der Meldung "nicht frisch"):
                    -- das Fach zeigt wieder Plaetze, auch bei geschlossener Bank
                    local at = visit.answeredAt["inv:" .. t]
                    if type(inv.tabStale) == "table" and inv.tabStale[t] and at
                        and at > (visit.staleClock[t] or -math.huge) then
                        inv.tabStale[t] = nil
                    end
                end
            end
        end
    end

    local total = 0
    for _ in pairs(accum) do total = total + 1 end
    return total, unresolved
end

-- Welche Logs muessen neu angefragt werden? Die Faecher, deren Inhalt im
-- Client-Speicher sich seit dem Absenden ihrer letzten Log-Abfrage
-- geaendert hat, und das Geld-Log, wenn sich der Kontostand geaendert hat.
-- Faecher ohne Log-Abfrage in diesem Besuch zaehlen nicht (dann ist das
-- Einlesen beim Oeffnen abgeschaltet).
local function ChangedSinceLog()
    local steps = {}
    local tabs = ViewableTabs()
    for _, t in ipairs(tabs) do
        local before = visit.sigAtLog[t]
        if before ~= nil and not visit.lost[t] and ReadTabMemory(t, true).sig ~= before then
            table.insert(steps, { kind = "log", tab = t })
        end
    end
    if visit.moneyAtLog ~= nil then
        local m = CurrentMoney()
        if m ~= nil and m ~= visit.moneyAtLog then table.insert(steps, { kind = "money" }) end
    end
    return steps
end

-- Volles Einlesen: erst der Inhalt jedes einsehbaren Fachs, dann die Logs
-- und zuletzt das Geld-Log. Inhalt zuerst, damit beim Absenden jeder
-- Log-Abfrage der frische Inhalt im Speicher steht (Vergleich in Punkt 3).
local function FullSteps(withItems)
    local tabs = ViewableTabs()
    local steps = {}
    if withItems then
        for _, t in ipairs(tabs) do table.insert(steps, { kind = "tab", tab = t }) end
    end
    for _, t in ipairs(tabs) do table.insert(steps, { kind = "log", tab = t }) end
    table.insert(steps, { kind = "money" })
    return steps, tabs
end

-- Gesamtlimit des frischen Einlesens (nur intern, seit der Schlussrunde von
-- 1.5.0 nicht mehr in der Startmeldung), je Abfrage bemessen: jede Abfrage
-- darf ihr langes Limit samt Nachfenster und Ruhe brauchen. Im Lauf waechst
-- es um STEP_BUDGET je Abfrage der Wiederholungsrunde oder des Nachlesens
-- und um die Restdauer eines Laufs oder einer Bankprobe, auf die der Export
-- wartet.
local function RefreshLimit(nSteps)
    return REFRESH_BASE + RECONCILE_BUDGET + nSteps * STEP_BUDGET
end

-- ------------------------------------------------------------
-- Laufsteuerung
-- ------------------------------------------------------------
local run = nil           -- laufendes Einlesen (hoechstens eines)
local refresh = nil       -- wartender Webseiten-Export (hoechstens einer)
local lastFresh = nil     -- letztes vollstaendig frisches Einlesen fuer einen Export
local probe = nil         -- laufende /gkeep bankprobe
local probeWait = nil     -- /gkeep bankprobe wartet auf das Ende eines Einlesens
local pendingTrigger = false -- Ereignis waehrend eines Laufs: danach einmal pruefen
local debounceGen = 0     -- jede neue Einplanung macht die vorige wirkungslos
local autoScanPending = false -- Einlesen beim Oeffnen ist eingeplant, laeuft aber noch nicht
local moneyEvents = 0     -- GUILDBANK_UPDATE_MONEY in dieser Sitzung (fuer /gkeep bankprobe)
local moneyEventRegistered = false

local StartStep, FinishRun, ProcessStep, OnRunDone, CompleteRefresh, ScheduleCheck
local ProbeOnEvent, ProbeTick, ProbeAbort, ProbeWaitTick -- siehe /gkeep bankprobe
local RetryNamesLater -- siehe RetryNames

local function RunChat(r)
    return ChatSetting() and not r.quiet
end

-- Fehler in einem Lauf duerfen nichts haengen lassen: Lauf beenden,
-- wartenden Export mit dem gespeicherten Stand bedienen.
local function Guarded(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        Print(tostring(err))
        run = nil
        if refresh then pcall(CompleteRefresh, "failed") end
    end
end

-- Fortschritt fuer die Wartemeldung ("Inhalt Fach 3 von 8")
local progressListeners = {}
local function ProgressText()
    local r = run
    -- Der Export wartet noch auf ein anderes Einlesen: nicht dessen
    -- Fortschritt zeigen, sondern dass gewartet wird
    if refresh and refresh.waiting then
        return (r and r.purpose == "open") and L["PROGRESS_WAITOPEN"] or L["PROGRESS_WAITRUN"]
    end
    if not r then return nil end
    if r.state == "final" or not r.step then return L["PROGRESS_FINAL"] end
    local step = r.step
    if step.retry or step.followup then
        -- Wiederholungsrunde und Nachlesen: das Teil beim Namen nennen
        -- ("Wiederholung: Inhalt von Fach 2", "Nachlesen: Log von Fach 1")
        local part = step.kind == "tab" and string.format(L["REFRESH_PART_TABITEMS"], step.tab)
            or step.kind == "log" and string.format(L["REFRESH_PART_TABLOG"], step.tab) or L["REFRESH_PART_MONEYLOG"]
        return string.format(L[step.retry and "PROGRESS_RETRY" or "PROGRESS_FOLLOWUP"], part)
    end
    if step.kind == "money" then return L["PROGRESS_MONEYLOG"] end
    -- echte Fachnummer, dazu die Stelle unter den einsehbaren Faechern
    local n, i = 0, 0
    for idx, s in ipairs(r.steps) do
        if s.kind == step.kind and not s.retry and not s.followup then
            n = n + 1
            if idx <= r.pos then i = n end
        end
    end
    return string.format(step.kind == "tab" and L["PROGRESS_ITEMS"] or L["PROGRESS_LOG"], step.tab, i, n)
end

local function Progress()
    local rf = refresh
    if not rf then return end
    local part = ProgressText()
    if not part then return end
    local text = string.format(L["REFRESH_PROGRESS"], part)
    if text ~= rf.lastText then
        rf.lastText = text
        for _, fn in pairs(progressListeners) do pcall(fn, text) end
    end
    local now = Clock()
    if now - rf.startedAt >= PROGRESS_SECONDS and now - (rf.lastProgress or rf.startedAt) >= PROGRESS_SECONDS then
        rf.lastProgress = now
        Print(text)
    end
end

-- Gehoert der Lauf zum Export, der gerade wartet? (forRefresh ist der Export,
-- fuer den der Lauf gestartet wurde; endete der am Gesamtlimit, wartet ein
-- neuer Export auf diesen Lauf wie auf einen fremden.)
local function OwnRefresh(r)
    return r.forRefresh ~= nil and r.forRefresh == refresh
end


-- ============================================================
-- DIE eine Bedingung fuer jeden Abgleich (seit der Nachpruefung von 1.5.0).
-- Ein Abgleich liest den Client-Speicher und macht damit "frisch" - fuer den
-- Inhalt (kind "BAG") wie fuer die Logs (kind "LOG", auch Geld-Log). Er
-- darf erst laufen, wenn
--  (i)  seit dem letzten Ereignis dieser Art SETTLE_SECONDS Ruhe war, UND
--  (ii) seit dem Absenden der LETZTEN Abfrage dieser Art in diesem Lauf
--       (auch Wiederholungsrunde und Nachlesen) MISS_BUDGET vergangen ist -
--       genau die Grenze, nach der eine Antwort als "nie gekommen" gilt
--       (Tick: Zustand "late" endet bei sentAt + MISS_BUDGET). Jede Antwort,
--       die das Addon ueberhaupt als Antwort gelten liesse, ist dann da -
--       auch wenn vorher ein fremdes Ereignis (Einzahlung, Klick im Spiel,
--       Doppel) als Antwort galt. Die Wartezeit zaehlt ab der letzten Abfrage
--       einer Art, nicht je Abfrage: sie ueberlappt sich mit den uebrigen.
-- Gilt fuer Abgleich (a) nach dem Inhalt (laeuft neben den Logs), das
-- erneute Abgleichen nach einem Inhalts-Ereignis und den letzten Abgleich
-- (Inhalt und Logs). Nicht erkennbar bleibt nur: eine Abfrage bekommt
-- innerhalb der Grenze keine Antwort, und in genau dieser Zeit kommt ein
-- fremdes Ereignis derselben Art.
-- ============================================================
local function QuietReady(r, kind, now)
    if now < (r.lastEvt[kind] or -math.huge) + SETTLE_SECONDS then return false end
    return now >= (r.lastSent[kind] or -math.huge) + MISS_BUDGET
end

local function ReconcileReady(r, now)
    return QuietReady(r, "BAG", now)
end

-- Abgleich: Inhalt aus dem Client-Speicher lesen und speichern; erst so gilt
-- ein Fach fuer den Export als frisch (confirmedAt)
local function Reconcile(r)
    r.reconciled = true
    r.recheck = nil
    local ok, err = pcall(SnapshotFromMemory, true, false, true)
    if not ok then Print(tostring(err)) end
end

-- opts: purpose ("open", "export", "reread", "manual", "stock"), quiet,
-- forRefresh (der Export, zu dem der Lauf gehoert)
local function StartRun(steps, opts)
    local r = { steps = steps, pos = 1, purpose = opts.purpose, quiet = opts.quiet, forRefresh = opts.forRefresh,
        startedAt = Clock(), timedOut = {}, fresh = {}, misses = 0, lastEvt = {}, lastSent = {}, newEntries = 0, hadItems = false,
        logTabs = {}, hadMoney = false }
    for _, s in ipairs(steps) do
        if s.kind == "tab" then r.hadItems = true
        elseif s.kind == "log" then table.insert(r.logTabs, s.tab)
        else r.hadMoney = true end
    end
    run = r
    if RunChat(r) then
        if #r.logTabs > 0 or r.hadMoney then
            -- Anzahl der TATSAECHLICH gelesenen Faecher melden, nicht die
            -- Gesamtzahl moeglicher Faecher.
            Print(string.format(L["CORE_SCAN_START"], #r.logTabs))
        elseif r.hadItems then
            local n = 0
            for _, s in ipairs(steps) do if s.kind == "tab" then n = n + 1 end end
            Print(string.format(L["CORE_STOCK_SCAN_START"], n))
        end
    end
    StartStep()
    return true
end

StartStep = function()
    local r = run
    if not r then return end
    local step = r.steps[r.pos]
    if not step and OwnRefresh(r) and not r.retried and not r.aborted then
        -- Wiederholungsrunde (nur beim Webseiten-Export, hoechstens einmal):
        -- jede Abfrage, die in diesem Lauf nicht frisch beantwortet wurde,
        -- noch einmal, nacheinander und mit denselben Regeln
        r.retried = true
        local seen = {}
        for i = 1, #r.steps do
            local s = r.steps[i]
            local key = StepKey(s)
            if not r.fresh[key] and not seen[key] then
                seen[key] = true
                table.insert(r.steps, { kind = s.kind, tab = s.tab, retry = true })
            end
        end
        local added = #r.steps - r.pos + 1
        if added > 0 then refresh.deadline = refresh.deadline + added * STEP_BUDGET end
        step = r.steps[r.pos]
    end
    r.step = step
    if not step then
        -- Letzter Abgleich (Inhalt und Logs), sobald die eine Bedingung fuer
        -- beide Arten gilt (QuietReady, im Tick)
        r.state = "final"
        Progress()
        return
    end
    r.state = "wait"
    r.sentAt = Clock()
    -- Bedingung (ii) und: bis zur naechsten Antwort samt Abgleich gilt dieser
    -- Teil nicht als abgeglichen
    r.lastSent[EventKindOf(step)] = r.sentAt
    if step.kind == "tab" then visit.confirmedAt[step.tab] = nil
    else visit.logConfirmedAt[StepKey(step)] = nil end
    -- Stand beim Absenden merken: was sich danach aendert, steht vielleicht
    -- nicht mehr in der Antwort und wird nachgelesen (ChangedSinceLog).
    if step.kind == "log" then
        visit.sigAtLog[step.tab] = ReadTabMemory(step.tab, true).sig
    elseif step.kind == "money" then
        visit.moneyAtLog = CurrentMoney()
    end
    Progress()
    if not FireStepQuery(step) then
        -- Ohne Abfrage-Funktion bleibt nur, zu lesen, was der Client hat
        r.noQuery = true
        ProcessStep(false)
    end
end

ProcessStep = function(fresh)
    local r = run
    local step = r and r.step
    if not step then return end
    local key = StepKey(step)
    if fresh then
        r.timedOut[key] = nil
        r.misses = 0
    else
        r.timedOut[key] = true
        if not r.noQuery then r.misses = r.misses + 1 end
    end
    if step.kind == "tab" then
        -- Nach dem Inhalt kommt vor den Logs ein Abgleich (a)
        r.needReconcile = true
        if fresh or r.noQuery then
            visit.cacheValid[step.tab] = true
            visit.lost[step.tab] = nil
            visit.stepRead[step.tab] = ReadTabMemory(step.tab)
            -- Inhalt sofort speichern (Datensicherheit), aber noch NICHT als
            -- frisch: das Ereignis kann auch eine Einzahlung oder ein Klick im
            -- Spiel gewesen sein, dann steht hier noch der alte Inhalt. Frisch
            -- macht erst ein Abgleich nach einer Ruhezeit (Reconcile). Ein
            -- Fehler hier haelt den Lauf nicht an.
            local ok, err = pcall(SnapshotFromMemory, true)
            if not ok then Print(tostring(err)) end
        end
    elseif step.kind == "log" then
        r.newEntries = r.newEntries + ProcessItemTab(step.tab, fresh)
    else
        r.newEntries = r.newEntries + ProcessMoneyLog(fresh)
    end
    -- Erst jetzt als frisch beantwortet merken: bricht die Verarbeitung mit
    -- einem Fehler ab, gilt die Antwort nicht als gelesen.
    if fresh then
        visit.answeredAt[key] = r.answeredAt
        r.fresh[key] = true
        if step.kind == "tab" then visit.answeredWall[step.tab] = DB.Now() end
    end
    r.noQuery = nil
    r.pos = r.pos + 1
    if r.misses >= MAX_MISSES then
        -- Der Server antwortet nicht: nicht jede weitere Abfrage abwarten.
        -- Was noch fehlt, gilt als nicht frisch (der Export nennt es).
        r.aborted = true
        for i = r.pos, #r.steps do r.timedOut[StepKey(r.steps[i])] = true end
        local skipped = r.pos <= #r.steps or (OwnRefresh(r) and not r.retried)
        if skipped and (RunChat(r) or r.forRefresh) then
            Print(string.format(L["CORE_NO_ANSWER"], MAX_MISSES))
        end
        r.pos = #r.steps + 1
    end
    StartStep()
end

FinishRun = function()
    local r = run
    if not r then return end
    -- Letzter Abgleich ohne Abfrage: Inhalt aller einsehbaren Faecher und die
    -- gelesenen Logs noch einmal aus dem Speicher des Clients. Eine Antwort,
    -- die erst nach dem Weiterschalten kam, zaehlt so doch noch mit.
    local total, unresolved
    if r.hadItems or next(visit.cacheValid) or r.forRefresh then
        -- Abgleich (b): nach der Ruhezeit vor dem letzten Abgleich. Beim
        -- Export immer speichern (auch ohne einsehbares Fach: F-Zeilen fuer
        -- jedes gekaufte Fach)
        total, unresolved = SnapshotFromMemory(true, r.hadItems or r.forRefresh ~= nil, true)
        r.recheck = nil
    end
    -- Log-Abgleich: jedes gelesene Log noch einmal aus dem Client-Speicher
    -- (keine Abfrage). Erst so gilt ein Log fuer den Export als frisch
    -- (logConfirmedAt), nach derselben Bedingung wie der Inhalt.
    -- Dazu jedes Log, das in diesem Besuch schon beantwortet war (ein Ereignis
    -- dieses Laufs hat dessen Abgleich aufgehoben).
    local seenLog = {}
    local logNow = Clock()
    local logList = {}
    for _, t in ipairs(r.logTabs) do logList[#logList + 1] = t end
    for _, t in ipairs((ViewableTabs())) do
        if visit.answeredAt["log:" .. t] then logList[#logList + 1] = t end
    end
    -- Nur Faecher, die jetzt einsehbar sind: das Log eines Fachs, das nicht
    -- mehr einsehbar ist, gilt nicht als abgeglichen
    local viewNow = {}
    for _, t in ipairs((ViewableTabs())) do viewNow[t] = true end
    for _, t in ipairs(logList) do
        if not seenLog[t] then
            seenLog[t] = true
            local ok = not r.timedOut["log:" .. t] and viewNow[t] == true
            r.newEntries = r.newEntries + ProcessItemTab(t, ok)
            if ok then visit.logConfirmedAt["log:" .. t] = logNow end
        end
    end
    if r.hadMoney or visit.answeredAt.moneylog then
        local ok = not r.timedOut.moneylog
        r.newEntries = r.newEntries + ProcessMoneyLog(ok)
        if ok then visit.logConfirmedAt.moneylog = logNow end
    end
    ReadBankMoney()
    visit.lastMoney = CurrentMoney()

    -- Hat sich waehrend des Laufs etwas geaendert, nachdem das Log dazu
    -- angefragt war? Fuer einen Export einmal sofort nachlesen.
    local changed = ChangedSinceLog()
    if #changed > 0 and OwnRefresh(r) and not r.followup and not r.aborted then
        r.followup = true
        for _, s in ipairs(changed) do
            s.followup = true
            -- schon jetzt nicht mehr abgeglichen: geht die Bank zu, bevor das
            -- Nachlesen dran ist, nennt der Hinweis dieses Log
            visit.logConfirmedAt[StepKey(s)] = nil
            table.insert(r.steps, s)
            if s.kind == "log" then table.insert(r.logTabs, s.tab) else r.hadMoney = true end
        end
        refresh.deadline = refresh.deadline + #changed * STEP_BUDGET
        StartStep()
        return
    end
    if OwnRefresh(r) then
        for _, s in ipairs(changed) do refresh.stale[StepKey(s)] = true end
    end

    run = nil
    if #r.logTabs > 0 and DB.SetLastLogScan then DB.SetLastLogScan(#r.logTabs) end
    if _G.GrindkeepUI and _G.GrindkeepUI.Refresh then _G.GrindkeepUI.Refresh() end
    if _G.GrindkeepStockUI and _G.GrindkeepStockUI.Refresh then _G.GrindkeepStockUI.Refresh() end
    if RunChat(r) then
        if r.hadItems and total then
            Print(string.format(L["CORE_STOCK_SCAN_DONE"], total))
            if unresolved and unresolved > 0 then Print(string.format(L["CORE_STOCK_UNRESOLVED"], unresolved)) end
        end
        if #r.logTabs > 0 or r.hadMoney then Print(string.format(L["CORE_SCAN_DONE"], r.newEntries)) end
    end
    -- Wenn Mindestbestaende hinterlegt sind: kurz melden, was fehlt
    -- (nicht bei jedem stillen Nachlesen nach einer Einzahlung).
    if r.hadItems and not r.quiet then
        local missing = DB.GetStockList(true)
        if #missing > 0 then Print(string.format(L["CORE_STOCK_MISSING_HINT"], #missing)) end
    end
    if RetryNamesLater then RetryNamesLater() end
    if #changed > 0 or pendingTrigger then
        pendingTrigger = false
        ScheduleCheck()
    end
    OnRunDone(r)
end

-- Prueft nach einem Ereignis (entprellt): Bestand aus dem Client-Speicher,
-- Logs nur fuer geaenderte Faecher neu anfragen.
local function CheckForChanges()
    if not IsBankOpen() then return end
    if run or refresh or probe or probeWait then
        pendingTrigger = true
        return
    end
    -- entprellt, also nach einer Ruhezeit: ein Abgleich
    if SnapshotFromMemory(false, nil, true) and _G.GrindkeepUI and _G.GrindkeepUI.Refresh then _G.GrindkeepUI.Refresh() end
    local steps = ChangedSinceLog()
    if #steps > 0 then StartRun(steps, { purpose = "reread", quiet = true }) end
end

ScheduleCheck = function()
    debounceGen = debounceGen + 1
    local gen = debounceGen
    if not (C_Timer and C_Timer.After) then return end
    C_Timer.After(DEBOUNCE_SECONDS, function()
        if gen ~= debounceGen then return end -- es kam noch ein Ereignis oder die Bank ging zu
        Guarded(CheckForChanges)
    end)
end

-- ------------------------------------------------------------
-- Ereignisse der Gildenbank. kind: "BAG" (GUILDBANKBAGSLOTS_CHANGED),
-- "LOG" (GUILDBANKLOG_UPDATE), "MONEY" (GUILDBANK_UPDATE_MONEY oder ein
-- geaenderter Kontostand).
-- ------------------------------------------------------------
local namesPendingCheck -- Vorwaertsdeklaration (ReprocessPending)

local function OnBankEvent(kind)
    if not IsBankOpen() then return end
    local now = Clock()
    -- Ein frisches Einlesen gilt fuer einen weiteren Export nur, solange seitdem
    -- KEIN Inhalts-, Log- oder Geld-Ereignis kam (auch Ein- und Auszahlung, die
    -- sich aufheben, oder eine Aenderung im Sekunden-Ablesen des Kontostands)
    lastFresh = nil
    if kind == "MONEY" then
        if ReadBankMoney() then visit.lastMoney = CurrentMoney() end
    end
    if probe then
        -- verspaetete Antwort eines Einlesens vor der Probe: nicht mitzaehlen
        if kind ~= "MONEY" and ConsumeLate(kind, now) then
            if kind ~= "LOG" then pendingTrigger = true end
            return
        end
        if ProbeOnEvent then ProbeOnEvent(kind) end
        if kind ~= "LOG" then pendingTrigger = true end
        return
    end
    local r = run
    if r and kind ~= "MONEY" then
        -- Ein Ereignis nennt kein Fach: kein bisheriger Abgleich dieser Art
        -- gilt mehr als frisch (Bedingung (i) beginnt neu); beim Inhalt wird
        -- nach der Ruhezeit erneut abgeglichen, die Logs am Ende
        r.lastEvt[kind] = now
        if kind == "BAG" then
            visit.confirmedAt = {}
            if r.reconciled then r.recheck = true end
        else
            visit.logConfirmedAt = {}
        end
    end
    if r then
        -- Ein-/Auszahlung (Inhalt oder Kontostand geaendert): die zugehoerigen
        -- Logs gelten bis zum naechsten Log-Abgleich nicht als abgeglichen
        -- (dort erkennt ChangedSinceLog, was neu anzufragen ist)
        if kind == "BAG" then
            for key in pairs(visit.logConfirmedAt) do
                if key ~= "moneylog" then visit.logConfirmedAt[key] = nil end
            end
        elseif kind == "MONEY" then
            visit.logConfirmedAt.moneylog = nil
        end
    end
    if r then
        local st, step = r.state, r.step
        if kind ~= "MONEY" and step and kind == EventKindOf(step) and (st == "wait" or st == "settle" or st == "late") then
            -- Antwort auf eine Abfrage ausserhalb des Laufs, nicht diese
            if ConsumeLate(kind, now) then return end
            if st == "settle" then
                r.settleUntil = now + SETTLE_SECONDS -- weiteres Ereignis: weiter abwarten
            else
                -- Antwort: im langen Limit oder in seinem Nachfenster. Es ist
                -- nur diese eine Abfrage unterwegs, also gehoert sie zu ihr.
                r.state = "settle"
                r.answeredAt = now
                r.settleUntil = now + SETTLE_SECONDS
            end
            return
        end
        if kind ~= "MONEY" and ConsumeLate(kind, now) then return end
        if kind ~= "LOG" then pendingTrigger = true end -- Ein-/Auszahlung waehrend des Laufs: vormerken
        return
    end
    if kind == "LOG" then
        -- Antwort auf eine Log-Abfrage ist nie ein Ausloeser
        ConsumeLate("LOG", now)
        if namesPendingCheck then namesPendingCheck() end
        return
    end
    if kind == "BAG" then ConsumeLate("BAG", now) end
    ScheduleCheck()
end

-- ------------------------------------------------------------
-- Zeitgeber (OnUpdate): Zeitlimit je Abfrage, Ruhezeiten, Gesamtlimit des
-- Exports, Kontostand lesen
-- ------------------------------------------------------------
local moneyPollAcc = 0
local function Tick(elapsed)
    local now = Clock()
    local r = run
    if r then
        if r.state == "wait" and now - r.sentAt >= TIMEOUT_SECONDS then
            -- langes Limit vorbei: noch das kurze Nachfenster abwarten
            r.state = "late"
            r.lateUntil = r.sentAt + MISS_BUDGET -- dieselbe Grenze wie in QuietReady
        elseif r.state == "settle" and now >= r.settleUntil then
            ProcessStep(true)
        elseif r.state == "late" and now >= r.lateUntil then
            -- Keine Antwort: trotzdem lesen, was der Client hat (der Abgleich
            -- traegt nichts doppelt ein), aber nicht frisch
            if RunChat(r) then
                local s = r.step
                local label = s.kind == "tab" and string.format(L["REFRESH_PART_TABITEMS"], s.tab)
                    or s.kind == "log" and string.format(L["CORE_TIMEOUT_TAB"], s.tab) or L["CORE_TIMEOUT_MONEYLOG"]
                Print(string.format(L["CORE_TIMEOUT"], label))
            end
            ProcessStep(false)
        elseif r.state == "final" and QuietReady(r, "BAG", now) and QuietReady(r, "LOG", now) then
            FinishRun()
        end
        -- Abgleich (a) nach dem Inhalt (neben den Logs) und erneutes
        -- Abgleichen nach einem Inhalts-Ereignis - nicht waehrend eine
        -- Inhalts-Abfrage auf ihre Antwort wartet
        local rr = run
        if rr and rr == r and (rr.needReconcile or rr.recheck) and rr.state ~= "final"
            and not (rr.step and rr.step.kind == "tab") and ReconcileReady(rr, now) then
            rr.needReconcile = false
            Reconcile(rr)
        end
    end
    -- Fortschritt auch waehrend einer Abfrage und in der Wartezeit vor dem
    -- letzten Abgleich (im Chat hoechstens alle PROGRESS_SECONDS)
    if refresh and (run or refresh.waiting) then Progress() end
    if refresh and refresh.deadline and now >= refresh.deadline then
        CompleteRefresh("timeout")
    end
    if probe and ProbeTick then ProbeTick(now) end
    if probeWait and ProbeWaitTick then ProbeWaitTick(now) end
    moneyPollAcc = moneyPollAcc + (elapsed or 0)
    if moneyPollAcc >= MONEY_POLL_SECONDS then
        moneyPollAcc = 0
        if IsBankOpen() then
            -- Kontostand ohne Abfrage aus dem Client: faengt Goldbewegungen
            -- auch dann, wenn der Client GUILDBANK_UPDATE_MONEY nicht kennt
            local m = CurrentMoney()
            if m ~= nil and visit.lastMoney ~= nil and m ~= visit.lastMoney then
                visit.lastMoney = m
                OnBankEvent("MONEY")
            elseif m ~= nil then
                visit.lastMoney = m
            end
        end
    end
end

-- ------------------------------------------------------------
-- Namen nachlesen (seit 1.4.2): Logs, in denen beim letzten Lesen noch
-- Namen fehlten ("?"), werden bei geoeffneter Bank kurz danach noch einmal
-- gelesen, dann sind die Namen meist geladen und werden nachgetragen.
-- ------------------------------------------------------------
local function ReprocessPending()
    if run or next(namesPending) == nil or not IsBankOpen() then return end
    local targets = {}
    for _, t in pairs(namesPending) do table.insert(targets, t) end
    for _, t in ipairs(targets) do
        if t.kind == "money" then ProcessMoneyLog(true) else ProcessItemTab(t.tab, true) end
    end
    if _G.GrindkeepUI and _G.GrindkeepUI.Refresh then _G.GrindkeepUI.Refresh() end
end
namesPendingCheck = ReprocessPending

local retryCount = 0
local function RetryNames()
    if run or next(namesPending) == nil or not IsBankOpen() then return end
    ReprocessPending()
    retryCount = retryCount + 1
    if next(namesPending) ~= nil and retryCount < 3 then
        -- Logs noch einmal anfordern; die Antwort (GUILDBANKLOG_UPDATE) ist
        -- kein Ausloeser, sie liest nur erneut. Sie wird als erwartete Antwort
        -- vermerkt, damit sie nicht fuer eine Abfrage eines Laufs zaehlt.
        for _, t in pairs(namesPending) do
            if FireStepQuery(t.kind == "money" and { kind = "money" } or { kind = "log", tab = t.tab }) then
                AddLate("LOG")
            end
        end
        if C_Timer and C_Timer.After then C_Timer.After(5, RetryNames) end
    end
end

RetryNamesLater = function()
    retryCount = 0
    if next(namesPending) ~= nil and C_Timer and C_Timer.After then C_Timer.After(5, RetryNames) end
end

-- ------------------------------------------------------------
-- Befehle /gkeep scan und /gkeep stock scan
-- ------------------------------------------------------------
local function CanStart(needItems)
    if not IsInGuild() then
        Print(L["CORE_NOT_IN_GUILD"])
        return false
    end
    if not IsBankOpen() then
        Print(L["CORE_BANK_NOT_OPEN"])
        return false
    end
    if run or refresh or probe then
        Print(L["CORE_SCAN_RUNNING"])
        return false
    end
    if (needItems and not GetGuildBankItemInfo)
        or (not needItems and (not GetGuildBankTransaction or not GetGuildBankMoneyTransaction)) then
        Print(L["CORE_API_MISSING"])
        return false
    end
    return true
end

-- Logs (und, wenn eingestellt, vorher der Inhalt) aller einsehbaren Faecher
local function StartScan(purpose)
    if not CanStart(false) then return end
    ReadBankMoney()
    local steps = FullSteps(DB.GetSetting("autoStockScan") and GetGuildBankItemInfo ~= nil)
    return StartRun(steps, { purpose = purpose or "manual" })
end

-- Nur der Inhalt aller einsehbaren Faecher (Bestand)
local function StartInventoryScan()
    if not CanStart(true) then return end
    local steps = {}
    for _, t in ipairs((ViewableTabs())) do table.insert(steps, { kind = "tab", tab = t }) end
    return StartRun(steps, { purpose = "stock" })
end

-- ------------------------------------------------------------
-- Webseiten-Export: frisch einlesen (seit 1.5.0)
-- ------------------------------------------------------------
-- Was ist bei diesem Export NICHT frisch gelesen worden? Liste von Texten.
-- tabs: die beim Start einsehbaren Faecher; numTabs: gekaufte Faecher (beim
-- Ende); hidden/new: [Fach] = true fuer gekaufte, nicht einsehbare Faecher
-- und fuer Faecher, die waehrend des Exports dazukamen.
local function MissingParts(tabs, fresh, incomplete, numTabs, hidden, new)
    local parts = {}
    -- Das Spiel meldet kein gekauftes Fach: Bestand nicht angefasst, nicht "frisch"
    if (numTabs or 0) == 0 then table.insert(parts, L["REFRESH_PART_NOBANK"]) end
    local inRun = {}
    for _, t in ipairs(tabs) do inRun[t] = true end
    local maxTab = numTabs or 0
    for _, t in ipairs(tabs) do if t > maxTab then maxTab = t end end
    local other = 0 -- Teile, die nicht nur die Einsicht in Faecher betreffen
    for t = 1, maxTab do
        local logOk, invOk = fresh["log:" .. t], fresh["inv:" .. t]
        if hidden and hidden[t] then
            -- am Ende des Exports nicht einsehbar (auch wenn beim Start einsehbar)
            table.insert(parts, string.format(L["REFRESH_PART_TABHIDDEN"], t))
        elseif not inRun[t] then
            if new and new[t] then
                table.insert(parts, string.format(L["REFRESH_PART_TABNEW"], t))
            end
        elseif not logOk and not invOk then
            table.insert(parts, string.format(L["REFRESH_PART_TAB"], t))
        elseif not logOk then
            table.insert(parts, string.format(L["REFRESH_PART_TABLOG"], t))
        elseif not invOk and incomplete[t] then
            table.insert(parts, string.format(L["REFRESH_PART_TABSLOTS"], t))
        elseif not invOk then
            table.insert(parts, string.format(L["REFRESH_PART_TABITEMS"], t))
        end
    end
    if not fresh.moneylog then table.insert(parts, L["REFRESH_PART_MONEYLOG"]) end
    if not fresh.money then table.insert(parts, L["REFRESH_PART_MONEY"]) end
    -- Alles, was nicht hidden/new/kein Fach ist, zaehlt als "anderer" Teil
    local tabOnly = 0
    if (numTabs or 0) == 0 then tabOnly = tabOnly + 1 end
    for t = 1, maxTab do
        if (hidden and hidden[t]) or (not inRun[t] and new and new[t]) then tabOnly = tabOnly + 1 end
    end
    other = #parts - tabOnly
    return parts, other == 0
end

CompleteRefresh = function(reason)
    local rf = refresh
    if not rf then return end
    refresh = nil
    -- Endet der Export vor dem letzten Abgleich (Zeitlimit, Fehler), ist eine
    -- schon gekommene Antwort zwar im Client-Speicher, aber noch nicht im
    -- Speicherstand, aus dem der Export S und P baut: bei offener Bank jetzt
    -- noch einmal aus dem Speicher lesen und speichern.
    local function answered(t)
        local at = visit.answeredAt["inv:" .. t]
        return at ~= nil and at >= rf.startedAt and not rf.stale["inv:" .. t]
    end
    if IsBankOpen() then
        for _, t in ipairs(rf.tabs) do
            if answered(t) and (visit.storedAt[t] or -1) < visit.answeredAt["inv:" .. t] then
                pcall(SnapshotFromMemory, true)
                break
            end
        end
    end
    -- Frisch ist nur, was NACH dem Start dieses Exports beantwortet wurde
    -- und sich danach nicht mehr geaendert hat; beim Inhalt eines Fachs
    -- muss ihn dazu ein ABGLEICH nach der Antwort gespeichert haben (nach
    -- einer Ruhezeit ohne Inhalts-Ereignis, siehe Reconcile). Das sofortige
    -- Speichern direkt nach der Antwort zaehlt nicht.
    -- Hat sich seit dem Absenden einer Log-Abfrage etwas geaendert, das noch
    -- kein Ereignis und kein Ablesen bemerkt hat (z. B. Gold ohne Geld-Ereignis
    -- kurz vor dem Schliessen), gilt dieses Log nicht als frisch.
    local okChanged, changedNow = pcall(ChangedSinceLog)
    if okChanged then
        for _, s in ipairs(changedNow) do rf.stale[StepKey(s)] = true end
    end
    -- Massgeblich ist die Einsehbarkeit AM ENDE des Exports (bei offener
    -- Bank): ein Fach, das jetzt nicht einsehbar ist, ist nicht frisch,
    -- auch wenn es beim Start einsehbar war.
    local nowTabs, nowNum = rf.tabs, rf.numTabs or 0
    if IsBankOpen() then nowTabs, nowNum = ViewableTabs() end
    local isNow, wasStart, hidden, new = {}, {}, {}, {}
    for _, t in ipairs(nowTabs) do isNow[t] = true end
    for _, t in ipairs(rf.tabs) do wasStart[t] = true end
    for t = 1, math.max(nowNum, #rf.tabs > 0 and rf.tabs[#rf.tabs] or 0) do
        if not isNow[t] and (t <= nowNum or wasStart[t]) then hidden[t] = true end
        if isNow[t] and not wasStart[t] then new[t] = true end
    end
    -- Bei den Logs ebenso: frisch erst nach dem Log-Abgleich (logConfirmedAt).
    local fresh = {}
    local function check(key)
        local at = visit.answeredAt[key]
        fresh[key] = at ~= nil and at >= rf.startedAt and not rf.stale[key]
        if fresh[key] and key:sub(1, 4) ~= "inv:" and (visit.logConfirmedAt[key] or -1) < at then
            fresh[key] = false
        end
    end
    local staleTabs, incomplete = {}, {}
    for _, t in ipairs(rf.tabs) do
        check("inv:" .. t); check("log:" .. t)
        if hidden[t] then fresh["inv:" .. t], fresh["log:" .. t] = false, false end
        if fresh["inv:" .. t] then
            if visit.incomplete[t] then
                -- Ein belegter Platz ohne ItemID (auch beim letzten Abgleich
                -- noch): die Plaetze dieses Fachs sind nicht vollstaendig
                fresh["inv:" .. t] = false
                incomplete[t] = true
            elseif (visit.confirmedAt[t] or -1) < visit.answeredAt["inv:" .. t] then
                fresh["inv:" .. t] = false
            end
        end
        -- Nicht frisch gelesener Inhalt: keine (alten) Plaetze fuer dieses Fach
        if not fresh["inv:" .. t] then staleTabs[t] = true end
    end
    -- Ebenso jedes andere gespeicherte Fach, das in diesem Export nicht
    -- gelesen wurde (nicht einsehbar, neu, oder das Spiel meldet kein Fach)
    local invNow = DB.GetInventory()
    local inRf = {}
    for _, t in ipairs(rf.tabs) do inRf[t] = true end
    local _, numNow = ViewableTabs()
    for t = 1, math.max(tonumber(invNow and invNow.tabCount) or 0, numNow) do
        if not inRf[t] then staleTabs[t] = true end
    end
    -- Gemeldet "nicht frisch": im Speicherstand merken, damit auch ein Export
    -- bei geschlossener Bank dieses Fach ohne Plaetze zeigt, bis es wieder
    -- frisch gelesen ist (siehe SnapshotFromMemory, confirm)
    local inv = DB.GetInventory()
    if inv then
        inv.tabStale = type(inv.tabStale) == "table" and inv.tabStale or {}
        for t in pairs(staleTabs) do
            if not inv.tabStale[t] then inv.tabStale[t] = DB.Now() end
            visit.staleClock[t] = Clock()
        end
    end
    check("moneylog")
    -- Kontostand: bei offener Bank haelt der Client ihn aktuell
    if IsBankOpen() and ReadBankMoney() then fresh.money = true end
    local missing, onlyTabs = MissingParts(rf.tabs, fresh, incomplete, nowNum, hidden, new)
    local result = { reason = reason, missing = missing, staleTabs = staleTabs }
    result.complete = #result.missing == 0
    -- Fehlt nur die Einsicht in Faecher (keine ausgebliebene Antwort, Bank
    -- nicht vorher zu): eigener, ruhiger Hinweis (WebExport.StatusNote)
    result.onlyTabs = not result.complete and onlyTabs and reason == "done"
    if result.complete and reason == "done" then
        local viewNow, numView = ViewableTabs()
        lastFresh = { at = Clock(), result = result, tabs = table.concat(viewNow, ","), numTabs = numView }
    end
    local waiters = rf.waiters
    local function notify()
        for _, key in ipairs(rf.order) do
            local fn = waiters[key]
            if fn then
                local ok, err = pcall(fn, result)
                if not ok then Print(tostring(err)) end
            end
        end
    end
    -- Nie innerhalb des Aufrufs von RefreshForExport selbst melden: der
    -- Aufrufer (Export-Fenster) soll erst seine Wartemeldung setzen koennen.
    if rf.starting and C_Timer and C_Timer.After then C_Timer.After(0, notify) else notify() end
end

OnRunDone = function(r)
    local rf = refresh
    if not rf then return end
    if r.forRefresh == rf then
        CompleteRefresh("done")
        return
    end
    if not rf.waiting then return end
    -- Ein anderes Einlesen (z. B. beim Oeffnen) ist fertig: jetzt nur noch
    -- anfragen, was nicht nach dem Start des Exports beantwortet wurde,
    -- dazu Logs, deren Fach sich seitdem geaendert hat.
    rf.waiting = false
    local steps, have = {}, {}
    for _, s in ipairs((FullSteps(true))) do
        local at = visit.answeredAt[StepKey(s)]
        if not (at and at >= rf.startedAt) then
            table.insert(steps, s)
            have[StepKey(s)] = true
        end
    end
    for _, s in ipairs(ChangedSinceLog()) do
        if not have[StepKey(s)] then table.insert(steps, s) end
    end
    if #steps == 0 then
        CompleteRefresh("done")
        return
    end
    rf.deadline = math.max(rf.deadline, Clock() + RefreshLimit(#steps))
    StartRun(steps, { purpose = "export", quiet = true, forRefresh = rf })
end

-- onDone(result) wird gerufen, wenn frisch gelesen ist oder das Zeitlimit
-- ablaeuft. key: wer wartet ("chat", "window"); derselbe key ersetzt seinen
-- vorigen Rueckruf. Rueckgabe: "started", "running" (laeuft schon, kein
-- zweiter Lauf), "recent" (zweite Rueckgabe: das Ergebnis eines frischen
-- Einlesens vor hoechstens FRESH_REUSE_SECONDS, seitdem nichts geaendert;
-- onDone wird dann nicht gerufen) oder "closed" (Bank zu, nichts angefordert).
local function RefreshForExport(key, onDone)
    if not IsBankOpen() then return "closed" end
    key = key or "default"
    if refresh then
        if not refresh.waiters[key] then table.insert(refresh.order, key) end
        refresh.waiters[key] = onDone
        return "running"
    end
    -- Wiederverwendung nur, wenn auch die einsehbaren Faecher und die Fachzahl
    -- noch dieselben sind
    local viewNow, numView = ViewableTabs()
    if lastFresh and not run and not probe and Clock() - lastFresh.at < FRESH_REUSE_SECONDS
        and #ChangedSinceLog() == 0 and lastFresh.tabs == table.concat(viewNow, ",") and lastFresh.numTabs == numView then
        local res = { reason = "recent", missing = {}, complete = true,
                      age = math.floor(Clock() - lastFresh.at + 0.5) }
        return "recent", res
    end
    local steps, tabs = FullSteps(true)
    local rf = { waiters = { [key] = onDone }, order = { key }, startedAt = Clock(), tabs = tabs, stale = {},
                 starting = true }
    rf.numTabs = select(2, ViewableTabs())
    rf.limit = RefreshLimit(#steps)
    rf.deadline = rf.startedAt + rf.limit
    refresh = rf
    debounceGen = debounceGen + 1 -- eine eingeplante Pruefung erledigt das Einlesen mit
    autoScanPending = false       -- ebenso das verzoegerte Einlesen beim Oeffnen
    Print(#tabs == 0 and L["REFRESH_START_NONE"] or #tabs == 1 and L["REFRESH_START_ONE"]
        or string.format(L["REFRESH_START"], #tabs))
    if run or probe then
        -- Laeuft schon ein Einlesen (z. B. direkt nach dem Oeffnen), erst
        -- dessen Ende abwarten und dann nur das Fehlende anfordern.
        rf.waiting = true
        if run then rf.deadline = rf.deadline + (#run.steps - run.pos + 2) * STEP_BUDGET end
        if probe then rf.deadline = rf.deadline + (#probe.queries + 1) * STEP_BUDGET end
    else
        Guarded(StartRun, steps, { purpose = "export", quiet = true, forRefresh = rf })
    end
    rf.starting = false
    return "started"
end

-- Wie alt ist der gespeicherte Stand (Log und Inhalt)? Sekunden oder nil.
-- Seit der Schlussrunde von 1.5.0 zaehlt beim Inhalt das Alter des
-- AELTESTEN Fachinhalts mit Plaetzen (Zeit seines letzten Abgleichs), nicht
-- die Zeit des letzten Speicherns.
local function StoredAge()
    local g = DB.GetGuildData()
    if not g then return nil end
    local at
    local inv = g.inventory
    local logAt = g.lastLogScan and tonumber(g.lastLogScan.at)
    local invAt = inv and tonumber(inv.scannedAt)
    if not logAt and not invAt then return nil end -- noch nie eingelesen
    local times = { logAt or false, invAt or false }
    -- jedes Fach, dessen Inhalt im Code steht (mit Plaetzen oder nur im
    -- Bestand S, auch ein Fach mit Merker "nicht frisch")
    if inv and type(inv.tabAt) == "table" and DB.GetBankLayout then
        for _, tab in ipairs(DB.GetBankLayout() or {}) do
            local hasStock = tab.visible
            for _, e in pairs(type(inv.items) == "table" and inv.items or {}) do
                if type(e.tabs) == "table" and (tonumber(e.tabs[tab.tab]) or 0) > 0 then hasStock = true break end
            end
            if hasStock then times[#times + 1] = tonumber(inv.tabAt[tab.tab]) or invAt or false end
        end
    end
    for _, v in ipairs(times) do
        if v and (not at or v < at) then at = v end
    end
    if not at then return nil end
    return math.max(0, DB.Now() - at)
end

-- Faecher, die ein Export zuletzt als nicht frisch gemeldet hat und die
-- seitdem nicht wieder frisch gelesen wurden: sortiert, als Text ("Fach 2"),
-- so dass WebExport sie nur noch mit ", " verbindet
local function StaleTabList()
    local g = DB.GetGuildData()
    local inv = g and g.inventory
    local list = {}
    if inv and type(inv.tabStale) == "table" then
        local n = tonumber(inv.tabCount) or 0
        for t in pairs(inv.tabStale) do
            if type(t) == "number" and t >= 1 and t <= n then list[#list + 1] = t end
        end
    end
    table.sort(list)
    for i, t in ipairs(list) do list[i] = string.format(L["REFRESH_PART_TAB"], t) end
    return list
end

_G.GrindkeepScanner = {
    StartScan = function() return StartScan("manual") end,
    StartInventoryScan = StartInventoryScan,
    -- seit 1.5.0 (Webseiten-Export)
    IsBankOpen = IsBankOpen,
    RefreshForExport = RefreshForExport,
    IsRefreshing = function() return refresh ~= nil end,
    -- aktueller Fortschritt ("Inhalt Fach 3 (3 von 8)") oder nil
    ProgressText = function() return refresh and ProgressText() or nil end,
    IsBusy = function() return run ~= nil or probe ~= nil or probeWait ~= nil end,
    -- Aktuelle Fachnamen aus dem Spiel bei offener Bank (keine Abfrage), sonst
    -- nil. Sie werden auch im Speicherstand gemerkt (nur die Namen, keine
    -- Plaetze): ein spaeterer Export bei geschlossener Bank nennt dann
    -- ebenfalls den neuen Namen.
    LiveTabNames = function()
        if not IsBankOpen() then return nil end
        local _, _, names = ViewableTabs()
        local g = DB.GetGuildData()
        local inv = g and g.inventory
        if inv and type(inv.tabNamesAll) == "table" then
            for t, name in pairs(names) do inv.tabNamesAll[t] = name end
        end
        return names
    end,
    StoredAge = StoredAge,
    StaleTabList = StaleTabList,
    RefreshLimit = RefreshLimit,
    SetProgressListener = function(key, fn) progressListeners[key] = fn end,
    TIMEOUT_SECONDS = TIMEOUT_SECONDS,
    LATE_WINDOW = LATE_WINDOW,
    MAX_MISSES = MAX_MISSES,
    SETTLE_SECONDS = SETTLE_SECONDS,
    STEP_BUDGET = STEP_BUDGET,
    MISS_BUDGET = MISS_BUDGET,
    PROBE_WAIT_MAX = PROBE_WAIT_MAX,
    REFRESH_BASE = REFRESH_BASE,
    RECONCILE_BUDGET = RECONCILE_BUDGET,
    DEBOUNCE_SECONDS = DEBOUNCE_SECONDS,
    FRESH_REUSE_SECONDS = FRESH_REUSE_SECONDS,
    LATE_FORGET_SECONDS = LATE_FORGET_SECONDS,
    PROBE_WINDOW = PROBE_WINDOW,
}

-- ============================================================
-- Event-Handling
-- ============================================================
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("GUILDBANKFRAME_OPENED")
frame:RegisterEvent("GUILDBANKLOG_UPDATE")
frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")

-- Zusaetzliche Ausloeser fuer den automatischen Scan (Live-Fund Retail,
-- 21.09.2026: dort kam beim Oeffnen der Gildenbank offenbar kein
-- GUILDBANKFRAME_OPENED an, der Scan musste von Hand gestartet werden).
-- Moderne Clients melden das Oeffnen eines Bankiers stattdessen ueber
-- PLAYER_INTERACTION_MANAGER_FRAME_SHOW. Beide Wege sind registriert,
-- eine Sperre (autoScanArmed) verhindert doppelte Scans, falls ein
-- Client BEIDE Ereignisse schickt. RegisterEvent laeuft ueber pcall,
-- da ein Client, der ein Ereignis nicht kennt, sonst einen Fehler wirft.
pcall(frame.RegisterEvent, frame, "GUILDBANKBAGSLOTS_CHANGED") -- Bestand, Ein-/Auszahlung
pcall(frame.RegisterEvent, frame, "GUILDBANKFRAME_CLOSED")
moneyEventRegistered = pcall(frame.RegisterEvent, frame, "GUILDBANK_UPDATE_MONEY") -- Kontostand (seit 1.5.0)
pcall(frame.RegisterEvent, frame, "PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
pcall(frame.RegisterEvent, frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")

local GUILD_BANKER_INTERACTION = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
local autoScanArmed = true -- true = fuer die naechste geoeffnete Bank noch nicht gescannt

local function OnBankOpened()
    if not bankOpen then ResetVisit() end
    bankOpen = true
end

local function OnBankClosed()
    bankOpen = false
    autoScanArmed = true
    autoScanPending = false
    debounceGen = debounceGen + 1 -- eingeplante Pruefung verwerfen
    -- Laufendes Einlesen abbrechen, ohne etwas zu speichern: bereits
    -- gelesene Faecher bleiben erhalten, der Bestand behaelt seinen Stand.
    run = nil
    if (probe or probeWait) and ProbeAbort then ProbeAbort() end
    -- Ein wartender Webseiten-Export bekommt, was bis jetzt da ist
    if refresh then CompleteRefresh("closed") end
    lastFresh = nil
    pendingTrigger = false
    ResetVisit()
end

-- Rechtzeitig vor dem Ablauf pruefen: der Scan startet mit etwas
-- Verzoegerung, in der die Bank schon wieder zu sein kann.
local function StartScanIfOpen()
    if not autoScanPending then return end -- Bank war inzwischen zu oder ein Export liest schon
    autoScanPending = false
    if IsBankOpen() and not run and not refresh and not probe and not probeWait then Guarded(StartScan, "open") end
end

local function TriggerAutoScan()
    if not autoScanArmed then return end
    if not DB.GetSetting("autoScanOnOpen") then return end
    autoScanArmed = false
    autoScanPending = true
    -- Kurz warten: direkt im Moment des Oeffnens hat der Client die Logs
    -- noch nicht angefordert; der Scan wuerde sonst ins Leere laufen.
    if C_Timer and C_Timer.After then
        C_Timer.After(0.5, StartScanIfOpen)
    else
        StartScanIfOpen()
    end
end

-- Item-Infos, die beim letzten Mal nicht mehr eintrafen, erneut anfordern.
local function RequestPendingItems()
    local g = DB.GetGuildData()
    if not g or not (C_Item and C_Item.RequestLoadItemDataByID) then return end
    for itemID in pairs(g.pendingItems) do
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
end

-- Twink-Zuordnungen mit Kurznamen aus 1.4.1 nachholen (seit 1.5.1): beim
-- Laden wird nichts aufgeloest (die Gildenliste ist dann meist noch leer und
-- gehoert nur zur eigenen Gilde). Sobald die Gildenliste Daten hat, prueft
-- Grindkeep 2 Sekunden nach dem ersten Ereignis (weitere Ereignisse in dieser
-- Zeit loesen nichts zusaetzlich aus), ob sie vollstaendig wirkt: gleiche
-- Mitgliederzahl wie bei der Pruefung davor. Wenn nicht, folgt nach 2
-- Sekunden die naechste Pruefung. Ohne Kurznamen kostet ein Ereignis nur die
-- Abfrage eines Merkers. Mit dem Einlesen der Gildenbank hat das nichts zu
-- tun.
local ALT_RETRY_SECONDS = 2
local ALT_REPORT_PER_LINE = 5
local altRetryPending = false
local SafeRetryShortAlts
-- Jede Zuordnung, die Grindkeep selbst nachgeholt hat, nennen (nie still);
-- bei vielen auf mehrere Zeilen verteilt. Als gemeldet gilt eine Zeile erst,
-- wenn sie ohne Fehler ausgegeben wurde; sonst beim naechsten Durchgang oder
-- Gildenlisten-Ereignis dieser Sitzung erneut.
local function FlushAltReports()
    local resolved = DB.PendingAltReports()
    if #resolved > 0 then
        local parts, entries = {}, {}
        for i, e in ipairs(resolved) do
            table.insert(parts, e[1] .. " \226\134\146 " .. e[2])
            table.insert(entries, e)
            if #parts == ALT_REPORT_PER_LINE or i == #resolved then
                local line = string.format(L["CORE_ALTS_RESOLVED"], table.concat(parts, "; "))
                if pcall(Print, line) then DB.MarkAltsReported(entries) end
                parts, entries = {}, {}
            end
        end
    end
end
local function RetryShortAlts()
    DB.altState.changed = false
    local ambiguous, missing = DB.ResolveShortAlts()
    FlushAltReports()
    if ambiguous and #ambiguous > 0 then
        Print(string.format(L["CORE_ALTS_AMBIGUOUS"], table.concat(ambiguous, ", ")))
    end
    if missing and #missing > 0 then
        Print(string.format(L["CORE_ALTS_UNMATCHED"], table.concat(missing, ", ")))
    end
    if DB.altState.changed and _G.GrindkeepUI and _G.GrindkeepUI.Refresh then _G.GrindkeepUI.Refresh() end
end
local function ScheduleShortAlts()
    if altRetryPending then return end
    if C_Timer and C_Timer.After then
        altRetryPending = true
        C_Timer.After(ALT_RETRY_SECONDS, SafeRetryShortAlts)
    else
        SafeRetryShortAlts()
    end
end
-- Eigener Schutz statt Guarded: ein Fehler hier darf kein Einlesen beenden
SafeRetryShortAlts = function()
    altRetryPending = false
    local ok, err = pcall(RetryShortAlts)
    if not ok then Print(tostring(err)) end
    -- Gildenliste noch nicht stabil: nachpruefen (nur mit Timer, sonst
    -- beim naechsten Ereignis)
    if ok and DB.altState.waiting and C_Timer and C_Timer.After then ScheduleShortAlts() end
end
local altFrame = CreateFrame("Frame")
altFrame:RegisterEvent("GUILD_ROSTER_UPDATE")
altFrame:SetScript("OnEvent", function()
    -- neues Ereignis: Pruefungen bei einer Luecke in der Liste wieder frei
    DB.altState.gapTries = 0
    FlushAltReports()
    if altRetryPending or not DB.ShortAltsOpen() then return end
    ScheduleShortAlts()
end)

frame:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName == "Grindkeep" then
            -- Erst jetzt sind die gespeicherten Daten geladen.
            local removed = DB.OnLoad()
            if removed and removed > 0 and DB.GetSetting("scanChatMessages") then
                Print(string.format(L["CORE_PRUNED"], removed))
            end
            -- Nicht eindeutige oder nicht gefundene Twinks meldet seit 1.5.1
            -- RetryShortAlts (oben), erst wenn die Gildenliste da ist
            if _G.GrindkeepStyle then _G.GrindkeepStyle.Apply() end
            if _G.GrindkeepUI and _G.GrindkeepUI.ApplySavedSettings then
                _G.GrindkeepUI.ApplySavedSettings()
            end
        end
    elseif event == "PLAYER_LOGIN" then
        RequestPendingItems()
    elseif event == "GUILDBANKFRAME_OPENED" then
        OnBankOpened()
        TriggerAutoScan()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        local interactionType = ...
        -- Nur echte Gildenbank-Oeffnungen - fehlt die Kennung auf einem
        -- Client, bleibt es beim Ereignis GUILDBANKFRAME_OPENED.
        if GUILD_BANKER_INTERACTION ~= nil and interactionType == GUILD_BANKER_INTERACTION then
            OnBankOpened()
            TriggerAutoScan()
        end
    elseif event == "GUILDBANKFRAME_CLOSED" then
        OnBankClosed()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local interactionType = ...
        if GUILD_BANKER_INTERACTION ~= nil and interactionType == GUILD_BANKER_INTERACTION then
            OnBankClosed()
        end
    elseif event == "GUILDBANKBAGSLOTS_CHANGED" then
        Guarded(OnBankEvent, "BAG")
    elseif event == "GUILDBANK_UPDATE_MONEY" then
        moneyEvents = moneyEvents + 1
        Guarded(OnBankEvent, "MONEY")
    elseif event == "GUILDBANKLOG_UPDATE" then
        Guarded(OnBankEvent, "LOG")
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        local itemID, success = ...
        if success and itemID then
            local itemName, itemLink, itemQuality, _, _, itemType = GetItemInfoCompat(itemID)
            if itemName then
                DB.EnrichItem(itemID, itemName, itemLink, itemQuality, itemType)
            end
        end
    end
end)

frame:SetScript("OnUpdate", function(self, elapsed)
    Guarded(Tick, elapsed)
end)

-- ============================================================
-- Slash-Befehle (funktionieren auch ohne geladenes UI-Modul; ist
-- GrindkeepUI geladen, oeffnet/schliesst der Aufruf ohne Argument
-- stattdessen das Fenster)
-- ============================================================
local function FormatGold(copper)
    copper = copper or 0
    local neg = copper < 0
    copper = math.abs(copper)
    local str = string.format(L["CORE_GOLD_FORMAT"], math.floor(copper / 10000), math.floor((copper % 10000) / 100), copper % 100)
    return neg and ("-" .. str) or str
end

local function PrintList(sortBy)
    local list = DB.GetPlayerList(sortBy)
    if #list == 0 then
        Print(L["CORE_LIST_EMPTY"])
        return
    end
    Print(string.format(L["CORE_LIST_HEADER"], sortBy or "net"))
    for _, entry in ipairs(list) do
        Print(string.format(L["CORE_LIST_ROW"], entry.name, FormatGold(entry.net), entry.summary.itemDeposits, entry.summary.itemWithdrawals))
    end
end

local function PrintDetails(name)
    local d = name and DB.GetPlayerDetails(name)
    if not d or (not d.own and #d.twinks == 0) then
        Print(string.format(L["CORE_DETAILS_NONE"], tostring(name)))
        return
    end
    if d.isTwinkOf then
        Print(string.format(L["CORE_IS_TWINK_OF"], name, d.isTwinkOf))
    end
    if #d.twinks > 0 then
        Print(string.format(L["CORE_HAS_TWINKS"], name, table.concat(d.twinks, ", ")))
    end
    if d.own then
        Print(string.format(L["CORE_OWN_BALANCE"],
            FormatGold(d.own.goldDeposited), FormatGold(d.own.goldWithdrawn), d.own.itemDeposits, d.own.itemWithdrawals))
    end
    Print(string.format(L["CORE_AGGREGATED"],
        FormatGold(d.aggregated.goldDeposited), FormatGold(d.aggregated.goldWithdrawn),
        FormatGold(d.aggregated.goldDeposited - d.aggregated.goldWithdrawn)))
end

local function PrintTransactions(name, category)
    if not name then Print(L["CORE_TX_NEED_NAME"]); return end
    local txs = DB.GetPlayerTransactions(name, category)
    if #txs == 0 then
        Print(string.format(L["CORE_TX_NONE"], name, tostring(category or L["CORE_FILTER_ALL"])))
        return
    end
    Print(string.format(L["CORE_TX_HEADER"], name))
    for i = 1, math.min(10, #txs) do
        local tx = txs[i]
        if tx.kind == "gold" then
            Print(string.format(L["CORE_TX_GOLD_LINE"], tx.action, FormatGold(tx.amount)))
        else
            Print(string.format(L["CORE_TX_ITEM_LINE"], tostring(tx.tab), tx.action, tx.count or 0, tx.itemName or tx.itemLink or L["CORE_ITEM_INFO_PENDING"]))
        end
    end
end

-- ============================================================
-- Bestand / Mindestbestaende / Fehlliste (Chat-Ausgabe)
-- ============================================================
local function FormatStockLine(entry)
    local label = entry.itemLink or entry.itemName or ("Item " .. tostring(entry.itemID))
    return label
end

local function PrintStock(limit)
    local inv = DB.GetInventory()
    if not inv or not inv.scannedAt then
        Print(L["CORE_STOCK_NO_DATA"])
        return
    end

    local list = DB.GetInventoryList("count")
    if #list == 0 then
        Print(L["CORE_STOCK_EMPTY"])
        return
    end

    limit = tonumber(limit) or 20
    Print(string.format(L["CORE_STOCK_HEADER"], #list))
    for i = 1, math.min(limit, #list) do
        local e = list[i]
        Print(string.format(L["CORE_STOCK_LINE"], e.count, FormatStockLine(e)))
    end
    if #list > limit then
        Print(string.format(L["CORE_STOCK_MORE"], #list - limit))
    end
end

local function PrintMissing()
    local list = DB.GetStockList(true)
    if #list == 0 then
        local mins = DB.GetMinimums()
        if next(mins) == nil then
            Print(L["CORE_MIN_NONE"])
        else
            Print(L["CORE_MISSING_NONE"])
        end
        return
    end

    Print(L["CORE_MISSING_HEADER"])
    for _, e in ipairs(list) do
        Print(string.format(L["CORE_MISSING_LINE"], FormatStockLine(e), e.have, e.required, e.missing))
    end
end

-- "/gkeep min <Itemlink oder Item-ID> <Menge>"
-- Der Itemlink wird per Shift-Klick auf ein Item in die Chatzeile
-- eingefuegt; darin steckt die Item-ID, die wir hier herausziehen.
local function HandleMinCommand(rest)
    rest = rest or ""

    if rest == "" or rest:lower() == "list" then
        local mins = DB.GetMinimums()
        if next(mins) == nil then
            Print(L["CORE_MIN_NONE"])
            return
        end
        Print(L["CORE_MIN_HEADER"])
        for _, e in ipairs(DB.GetStockList(false)) do
            Print(string.format(L["CORE_MIN_LINE"], FormatStockLine(e), e.required, e.have))
        end
        return
    end

    local itemID = tonumber(rest:match("|Hitem:(%d+)"))
    -- "|cff..." (klassisch) und "|cnIQ4:" (neuere Clients)
    local itemLink = rest:match("(|c[^|]*|Hitem:.-|h.-|h|r)") or rest:match("(|Hitem:.-|h.-|h)")

    if not itemID then
        -- Kein Link angegeben: dann muss eine reine Item-ID kommen
        itemID = tonumber(rest:match("^(%d+)%s"))
    end

    -- "1.000" ist tausend. Gelesen wurde frueher nur "000", das hat den
    -- Mindestbestand entfernt.
    local count = Texte.Number(rest:match("(%d[%d%.,]*)%s*$"))

    if not itemID or not count or count % 1 ~= 0 then
        Print(L["CORE_MIN_USAGE"])
        return
    end

    local itemName = (GetItemInfoCompat(itemID))
    if DB.SetMinimum(itemID, count, itemName, itemLink) then
        if count == 0 then
            Print(string.format(L["CORE_MIN_REMOVED"], itemLink or itemName or itemID))
        else
            Print(string.format(L["CORE_MIN_SET"], itemLink or itemName or itemID, count))
        end
        if _G.GrindkeepUI and _G.GrindkeepUI.Refresh then _G.GrindkeepUI.Refresh() end
    else
        Print(L["CORE_MIN_USAGE"])
    end
end

-- ============================================================
-- Selbstdiagnose "/gkeep check"
--
-- Entstanden aus der Praxis: bei drei Fehlern an einem Abend war jedes
-- Mal die entscheidende Frage "welche Funktionen kennt dieser Client
-- ueberhaupt und was liefern sie gerade zurueck?". Statt das jedes Mal
-- von Hand zusammenzutippen, beantwortet dieser Befehl es direkt.
-- ============================================================
local function CheckLine(label, value)
    Print(string.format("  %s: %s", label, tostring(value)))
end

local function PrintCheck()
    Print(L["CORE_CHECK_HEADER"])

    CheckLine(L["CORE_CHECK_GUILD"], IsInGuild() and (DB.GuildKey() or "?") or L["CORE_CHECK_NO_GUILD"])

    local apis = {
        { "GetNumGuildBankTabs", GetNumGuildBankTabs },
        { "GetGuildBankTabInfo", GetGuildBankTabInfo },
        { "QueryGuildBankLog", QueryGuildBankLog },
        { "GetGuildBankTransaction", GetGuildBankTransaction },
        { "GetGuildBankMoneyTransaction", GetGuildBankMoneyTransaction },
        { "QueryGuildBankTab", QueryGuildBankTab },
        { "GetGuildBankItemInfo", GetGuildBankItemInfo },
        { "GetGuildBankItemLink", GetGuildBankItemLink },
    }
    local missingApis = {}
    for _, a in ipairs(apis) do
        if type(a[2]) ~= "function" then table.insert(missingApis, a[1]) end
    end
    if #missingApis == 0 then
        CheckLine(L["CORE_CHECK_APIS"], L["CORE_CHECK_ALL_PRESENT"])
    else
        CheckLine(L["CORE_CHECK_APIS"], L["CORE_CHECK_MISSING"] .. " " .. table.concat(missingApis, ", "))
    end

    local numTabs = (GetNumGuildBankTabs and GetNumGuildBankTabs()) or 0
    CheckLine(L["CORE_CHECK_TABS"], numTabs)

    for t = 1, numTabs do
        local name, _, isViewable
        if GetGuildBankTabInfo then
            local ok, a, b, c = pcall(GetGuildBankTabInfo, t)
            if ok then name, _, isViewable = a, b, c end
        end

        -- Erster Log-Eintrag des Fachs, sofern lesbar
        local firstEntry = "-"
        if GetGuildBankTransaction then
            local ok, type_, player = pcall(GetGuildBankTransaction, t, 1)
            if ok and type_ then
                firstEntry = string.format("%s / %s", tostring(type_), tostring(player))
            end
        end

        CheckLine(string.format(L["CORE_CHECK_TAB_LABEL"], t),
            string.format("%s - %s: %s - %s: %s",
                name or "?",
                L["CORE_CHECK_VIEWABLE"], tostring(isViewable),
                L["CORE_CHECK_FIRST_LOG"], firstEntry))
    end

    local inv = DB.GetInventory()
    if inv and inv.scannedAt then
        local count = 0
        for _ in pairs(inv.items) do count = count + 1 end
        CheckLine(L["CORE_CHECK_STOCK"], string.format(L["CORE_CHECK_STOCK_VALUE"], count, date(L["DATE_FORMAT"], inv.scannedAt)))
    else
        CheckLine(L["CORE_CHECK_STOCK"], L["CORE_STOCK_NO_DATA"])
    end

    local g = DB.GetGuildData()
    if g then
        CheckLine(L["CORE_CHECK_TX"], #g.transactions)
    end

    Print(L["CORE_CHECK_FOOTER"])
end

-- ============================================================
-- Diagnose "/gkeep bankprobe" (seit 1.5.0)
--
-- Was der Client auf die Gildenbank-Abfragen antwortet, laesst sich nur im
-- Spiel sehen: wie viele Ereignisse je Abfrage kommen und wie schnell, ob
-- es GUILDBANK_UPDATE_MONEY gibt, wie die Plaetze nummeriert sind und ob
-- der Client den Inhalt eines Fachs behaelt, nachdem ein anderes abgefragt
-- wurde. Der Befehl fragt bei offener Bank einmal alles an (je Abfrage
-- PROBE_WINDOW Sekunden Ereignisse zaehlen) und gibt das kurz im Chat aus.
-- Kommt in ihrem Fenster keine Antwort ihrer Art, wartet die Probe mit der
-- naechsten Abfrage, bis eine kommt ("spaet nach n s") oder das lange Limit
-- samt Nachfenster des Einlesens vorbei ist ("auch spaeter keine Antwort").
-- Alles danach gehoert zur naechsten Abfrage: eine fehlende Antwort
-- verschiebt die uebrigen nicht (Pruefung 1.5.0). Laeuft beim Aufruf gerade
-- ein Einlesen, wartet die Probe dessen Ende ab (hoechstens PROBE_WAIT_MAX).
-- ============================================================
local function Tenths(sec)
    return (string.format("%.1f", sec):gsub("%.", L["CORE_PROBE_DECIMAL"]))
end

local function ProbeEvents(list)
    if #list == 0 then return "0x" end
    local parts = {}
    for i = 1, math.min(3, #list) do parts[i] = Tenths(list[i]) end
    return string.format(L["CORE_PROBE_EVENTS"], #list, table.concat(parts, "/") .. (#list > 3 and "/..." or ""))
end

-- Ereignisse der eigenen Art einer Abfrage (Inhalt: BAGSLOTS_CHANGED,
-- Log: LOG_UPDATE), mit Hinweis, wenn in ihrem Fenster keine kam
local function ProbeOwn(q)
    local list = q.kind == "tab" and q.bag or q.log
    if #list > 0 then return ProbeEvents(list) end
    if q.late then return string.format(L["CORE_PROBE_LATE"], PROBE_WINDOW, Tenths(q.late)) end
    return string.format(L["CORE_PROBE_NONE"], PROBE_WINDOW)
end

local function ProbeKind(q)
    return q.kind == "tab" and "BAG" or "LOG"
end

local ProbeFinish

local function ProbeNext()
    local p = probe
    p.pos = p.pos + 1
    local q = p.queries[p.pos]
    p.current = q
    if not q then
        ProbeFinish()
        return
    end
    q.bag, q.log = {}, {}
    q.sentAt = Clock()
    q.untilAt = q.sentAt + PROBE_WINDOW
    q.lateUntil = q.sentAt + MISS_BUDGET
    q.fired = FireStepQuery(q)
    if not q.fired then q.untilAt = q.sentAt end
end

ProbeOnEvent = function(kind)
    local p = probe
    local q = p and p.current
    if not q then return end
    local dt = Clock() - q.sentAt
    if q.extended and kind == ProbeKind(q) then
        -- verspaetete Antwort DIESER Abfrage (nach ihrem Fenster); kurz Ruhe
        -- abwarten, dann die naechste Abfrage
        if not q.late then q.late = dt end
        q.moveAt = Clock() + SETTLE_SECONDS
        return
    end
    if kind == "BAG" then table.insert(q.bag, dt)
    elseif kind == "LOG" then table.insert(q.log, dt) end
end

ProbeTick = function(now)
    local p = probe
    local q = p and p.current
    if not q then return end
    local function Next()
        -- Fach 1 direkt nach seiner eigenen Abfrage merken (Vergleich am Ende)
        if q.kind == "tab" and q.tab == 1 then p.tab1After = ReadTabMemory(1) end
        ProbeNext()
    end
    if not q.extended then
        if now >= q.untilAt then
            local own = q.kind == "tab" and q.bag or q.log
            if q.fired and #own == 0 then
                q.extended = true -- noch auf die Antwort warten
            else
                Next()
            end
        end
    elseif (q.moveAt and now >= q.moveAt) or (not q.late and now >= q.lateUntil) then
        Next()
    end
end

ProbeAbort = function()
    probe, probeWait = nil, nil
    Print(L["CORE_PROBE_CLOSED"])
end

ProbeFinish = function()
    local p = probe
    probe = nil
    local yes, no = L["CORE_NAMES_YES"], L["CORE_NAMES_NO"]
    local view = {}
    for t = 1, p.numTabs do
        view[#view + 1] = string.format(L["CORE_PROBE_VIEW"], t, p.viewable[t] and yes or no)
    end
    Print(string.format(L["CORE_PROBE_HEADER"], p.numTabs, tostring(MAX_GUILDBANK_TABS or "?"),
        #view > 0 and table.concat(view, ", ") or "-"))
    local byTab, money = {}, nil
    for _, q in ipairs(p.queries) do
        if q.kind == "money" then
            money = q
        else
            byTab[q.tab] = byTab[q.tab] or {}
            byTab[q.tab][q.kind] = q
        end
    end
    for t = 1, p.numTabs do
        local e = byTab[t]
        if e then
            local inv, log = e.tab, e.log
            Print(string.format(L["CORE_PROBE_TAB"], t,
                inv and ProbeOwn(inv) or "-", inv and ProbeEvents(inv.log) or "-",
                log and ProbeOwn(log) or "-", log and ProbeEvents(log.bag) or "-"))
        end
    end
    local m = CurrentMoney()
    Print(string.format(L["CORE_PROBE_MONEY"],
        money and ProbeOwn(money) or "-", money and ProbeEvents(money.bag) or "-",
        m and FormatGold(m) or "?", moneyEventRegistered and yes or no, moneyEvents))
    -- Lage der Plaetze: die ersten fuenf belegten Plaetze von Fach 1
    local mem = ReadTabMemory(1)
    local list = {}
    for slot = 1, MAX_SLOTS do
        local s = mem.slots[slot]
        if s and #list < 5 then
            local name = GetItemInfoCompat(s[1]) or ("Item " .. s[1])
            list[#list + 1] = string.format(L["CORE_PROBE_SLOT"], slot, name, s[2])
        end
    end
    Print(string.format(L["CORE_PROBE_SLOTS"], mem.used, #list > 0 and table.concat(list, ", ") or "-"))
    -- Behaelt der Client Fach 1, nachdem die anderen Faecher abgefragt wurden?
    if p.numTabs > 1 and p.tab1After then
        local kept = p.tab1After.used == 0 and L["CORE_PROBE_KEEP_EMPTY"]
            or (mem.sig == p.tab1After.sig and yes or no)
        Print(string.format(L["CORE_PROBE_KEEP"], kept))
    end
    -- Ein- oder Auszahlungen waehrend der Probe einmal nachpruefen
    ScheduleCheck()
    -- Ein waehrenddessen gestarteter Webseiten-Export liest jetzt ein
    if refresh and refresh.waiting then OnRunDone({}) end
end

local StartProbeNow
local function StartProbe()
    if not IsBankOpen() then
        Print(L["CORE_BANK_NOT_OPEN"])
        return
    end
    if probe or probeWait then
        Print(L["CORE_PROBE_RUNNING"])
        return
    end
    if run or refresh then
        -- Laufendes Einlesen (z. B. Nachlesen nach einer Einzahlung) erst
        -- fertig werden lassen, dann startet die Probe von selbst
        probeWait = { untilAt = Clock() + PROBE_WAIT_MAX }
        Print(L["CORE_PROBE_WAIT"])
        return
    end
    StartProbeNow()
end

-- Wartende Probe: starten, sobald kein Einlesen mehr laeuft
ProbeWaitTick = function(now)
    local w = probeWait
    if not w then return end
    if not IsBankOpen() then
        probeWait = nil
    elseif not run and not refresh and not probe then
        probeWait = nil
        StartProbeNow()
    elseif now >= w.untilAt then
        probeWait = nil
        Print(string.format(L["CORE_PROBE_WAIT_TIMEOUT"], PROBE_WAIT_MAX))
    end
end

StartProbeNow = function()
    local tabs, numTabs = ViewableTabs()
    local p = { queries = {}, pos = 0, numTabs = numTabs, viewable = {} }
    for _, t in ipairs(tabs) do
        p.viewable[t] = true
        table.insert(p.queries, { kind = "tab", tab = t })
        table.insert(p.queries, { kind = "log", tab = t })
    end
    table.insert(p.queries, { kind = "money" })
    probe = p
    debounceGen = debounceGen + 1
    autoScanPending = false
    Print(string.format(L["CORE_PROBE_START"], #p.queries, math.ceil(#p.queries * PROBE_WINDOW)))
    ProbeNext()
end

local function PrintHelp()
    Print(L["CORE_HELP_HEADER"])
    Print(L["CORE_HELP_TOGGLE"])
    Print(L["CORE_HELP_OPTIONS"])
    Print(L["CORE_HELP_SCAN"])
    Print(L["CORE_HELP_LIST"])
    Print(L["CORE_HELP_PLAYER"])
    Print(L["CORE_HELP_TX"])
    Print(L["CORE_HELP_ALT"])
    Print(L["CORE_HELP_UNALT"])
    Print(L["CORE_HELP_NAMES"])
    Print(L["CORE_HELP_BANKPROBE"])
    Print(L["CORE_HELP_WEB"])
    Print(L["CORE_HELP_SEARCH"])
    Print(L["CORE_HELP_LOOT_CHECK"])
    Print(L["CORE_HELP_LOOT_RECENT"])
    Print(L["CORE_HELP_LOOT_UI"])
    Print(L["CORE_HELP_LOOT_STATS"])
    Print(L["CORE_HELP_LOOT_EXPORT"])
    Print(L["CORE_HELP_LOOT_IMPORT"])
    Print(L["CORE_HELP_STOCK"])
    Print(L["CORE_HELP_MIN"])
    Print(L["CORE_HELP_MISSING"])
    Print(L["CORE_HELP_CHECK"])
    Print(L["CORE_HELP_STORAGE"])
    Print(L["CORE_HELP_COLLECT"])
    Print(L["CORE_HELP_KASSE"])
    Print(L["CORE_HELP_FARM"])
    Print(L["CORE_HELP_CRATES"])
    Print(L["CORE_HELP_REPORT"])
    Print(L["CORE_HELP_STYLE"])
    Print(L["CORE_HELP_HELPWINDOW"])
    Print(L["CORE_HELP_EXPORT"])
    Print(L["CORE_HELP_IMPORT"])
    Print(L["CORE_HELP_RESET"])
end

SLASH_GRINDKEEP1 = "/gkeep"
SlashCmdList["GRINDKEEP"] = function(msg)
    local args = {}
    for w in msg:gmatch("%S+") do table.insert(args, w) end
    local cmd = args[1] and args[1]:lower()
    -- Alles nach dem Befehl als ein Text: Charaktere koennen in WoW
    -- Forever Vor- UND Nachnamen haben ("Krunolf Wackelzahn").
    local restText = msg:gsub("^%s*%S+%s*", ""):gsub("%s+$", "")

    if cmd == nil then
        if _G.GrindkeepUI then
            _G.GrindkeepUI.Toggle()
        else
            PrintHelp()
        end
    elseif cmd == "options" then
        if not (_G.GrindkeepOptions and _G.GrindkeepOptions.OpenToCategory()) then
            Print(L["CORE_OPTIONS_UNAVAILABLE"])
        end
    elseif cmd == "scan" then
        StartScan()
    elseif cmd == "stock" then
        if args[2] and args[2]:lower() == "scan" then
            StartInventoryScan()
        else
            PrintStock(args[2])
        end
    elseif cmd == "min" then
        -- Rohtext ab dem Befehl weitergeben: Itemlinks enthalten
        -- Leerzeichen und wuerden durch die Wort-Aufteilung zerrissen.
        HandleMinCommand((msg:gsub("^%s*[Mm][Ii][Nn]%s*", "")))
    elseif cmd == "missing" then
        PrintMissing()
    elseif cmd == "check" then
        PrintCheck()
    elseif cmd == "help" then
        if _G.GrindkeepHelpUI then
            _G.GrindkeepHelpUI.Show()
        else
            PrintHelp()
        end
    elseif cmd == "style" then
        if _G.GrindkeepStyle then
            local rest = {}
            for i = 2, #args do table.insert(rest, args[i]) end
            _G.GrindkeepStyle.HandleCommand(rest)
        end
    elseif cmd == "list" then
        PrintList(args[2])
    elseif cmd == "player" then
        PrintDetails(restText ~= "" and restText or nil)
    elseif cmd == "tx" then
        -- Optionaler Filter am Ende: gold | item | all
        local name, category = restText:match("^(.-)%s+(%a+)$")
        if category and (category == "gold" or category == "item" or category == "all") then
            PrintTransactions(name, category)
        else
            PrintTransactions(restText ~= "" and restText or nil)
        end
    elseif cmd == "alt" then
        -- /gkeep alt Twink = Main   (mit "=" auch fuer Namen mit Leerzeichen)
        -- /gkeep alt Twink Main     (Kurzform fuer einfache Namen)
        local twink, main = restText:match("^(.-)%s*=%s*(.-)$")
        if not twink and #args == 3 then twink, main = args[2], args[3] end
        if twink and main and twink ~= "" and main ~= "" and DB.SetAlt(twink, main) then
            local root = DB.GetMain(twink)
            Print(string.format(L["CORE_ALT_ASSIGNED"], twink, root))
            if _G.GrindkeepComm then _G.GrindkeepComm.BroadcastAltAssignment(twink, root) end
            if _G.GrindkeepUI then _G.GrindkeepUI.Refresh() end
        else
            Print(L["CORE_ALT_USAGE"])
        end
    elseif cmd == "namen" or cmd == "names" then
        -- Diagnose (seit 1.3.1): wie sieht Grindkeep Namen in WoW Forever?
        local info = _G.GrindkeepComm and _G.GrindkeepComm.NameInfo and _G.GrindkeepComm.NameInfo() or {}
        Print(string.format(L["CORE_NAMES_SELF"], tostring(info.unitName), tostring(info.fullName), tostring(info.realm)))
        Print(string.format(L["CORE_NAMES_RANK"], info.rankFound and tostring(info.rank) or L["CORE_NAMES_NOT_FOUND"],
            info.trusted and L["CORE_NAMES_YES"] or L["CORE_NAMES_NO"]))
        local shown = 0
        if IsInGuild and IsInGuild() and GetNumGuildMembers then
            for i = 1, math.min(GetNumGuildMembers() or 0, 3) do
                local full = GetGuildRosterInfo(i)
                if full then
                    Print(string.format(L["CORE_NAMES_ROSTER"], full, tostring(DB.NameKey(full))))
                    shown = shown + 1
                end
            end
        end
        local g = DB.GetGuildData()
        if g and g.transactions then
            local seen, n = {}, 0
            for i = #g.transactions, 1, -1 do
                local p = g.transactions[i].player
                if p and not seen[p] then
                    seen[p] = true
                    Print(string.format(L["CORE_NAMES_BANKLOG"], p, tostring(DB.NameKey(p))))
                    n = n + 1
                    if n >= 3 then break end
                end
            end
        end
        Print(string.format(L["CORE_NAMES_SENDER"], tostring(info.lastSender or "-"), tostring(info.lastSenderFull or "-")))
    elseif cmd == "unalt" then
        if restText ~= "" and DB.ClearAlt(restText) then
            Print(string.format(L["CORE_ALT_CLEARED"], restText))
            if _G.GrindkeepComm and _G.GrindkeepComm.BroadcastAltRemoval then
                _G.GrindkeepComm.BroadcastAltRemoval(restText)
            end
            if _G.GrindkeepUI then _G.GrindkeepUI.Refresh() end
        else
            Print(string.format(L["CORE_ALT_NOT_FOUND"], restText))
        end
    elseif cmd == "bankprobe" or cmd == "probe" then
        -- Diagnose (seit 1.5.0): was antwortet der Client auf die Abfragen?
        StartProbe()
    elseif cmd == "banktab" then
        if _G.GrindkeepUI and _G.GrindkeepUI.BankTabDiagnose then
            _G.GrindkeepUI.BankTabDiagnose()
        end
    elseif cmd == "berufe" or cmd == "professions" then
        if _G.GrindkeepBerufe then _G.GrindkeepBerufe.HandleCommand(restText) end
    elseif cmd == "lager" or cmd == "storage" then
        if _G.GrindkeepStorage then _G.GrindkeepStorage.HandleCommand(restText) end
    elseif cmd == "sammel" or cmd == "sammelliste" or cmd == "collect" then
        if _G.GrindkeepCollectUI then _G.GrindkeepCollectUI.Show() end
    elseif cmd == "farm" or cmd == "farmen" then
        local F = _G.GrindkeepFarm
        local sub = args[2] and args[2]:lower()
        if not F then
            PrintHelp()
        elseif sub == "start" then
            if F.Start() then Print(L["FARM_CMD_STARTED"]) else Print(L["FARM_CMD_RUNNING"]) end
        elseif sub == "pause" or sub == "weiter" or sub == "resume" then
            if F.TogglePause() then Print(F.IsPaused() and L["FARM_CMD_PAUSED"] or L["FARM_CMD_RESUMED"]) else Print(L["FARM_CMD_NONE"]) end
        elseif sub == "ende" or sub == "stop" or sub == "end" then
            local run = F.Stop()
            if run then
                local ev = F.Evaluate(run)
                local hours = (ev.active or 0) / 3600
                local mins = math.floor((ev.active or 0) / 60)
                Print(string.format(L["FARM_CMD_STOPPED"], string.format(L["FARM_MIN"], mins),
                    _G.GrindkeepMoney.Text(math.floor(ev.value)),
                    hours > 0 and string.format(L["FARM_PER_HOUR"], _G.GrindkeepMoney.Text(math.floor(ev.value / hours))) or "-"))
            else
                Print(L["FARM_CMD_NONE"])
            end
        elseif _G.GrindkeepKasseUI and _G.GrindkeepKasseUI.ShowFarm then
            _G.GrindkeepKasseUI.ShowFarm()
        end
    elseif cmd == "kisten" or cmd == "crates" then
        if _G.GrindkeepKasseUI and _G.GrindkeepKasseUI.ShowCrates then _G.GrindkeepKasseUI.ShowCrates() end
    elseif cmd == "kasse" or cmd == "money" or cmd == "gold" then
        if _G.GrindkeepKasseUI then _G.GrindkeepKasseUI.Show() end
    elseif cmd == "bericht" or cmd == "report" then
        if _G.GrindkeepExportUI then
            local map = { sammel = "collect", sammelliste = "collect", collect = "collect", bestand = "stock", stock = "stock",
                vorgaenge = "tx", ["vorgänge"] = "tx", tx = "tx", bilanz = "balances", bilanzen = "balances", balances = "balances" }
            _G.GrindkeepExportUI.Show(map[(args[2] or ""):lower()])
        end
    elseif cmd == "search" then
        if _G.GrindkeepUI and _G.GrindkeepUI.ShowSearch then
            _G.GrindkeepUI.ShowSearch(restText)
        end
    elseif cmd == "loot" then
        if _G.GrindkeepLoot then
            local rest = {}
            for i = 3, #args do table.insert(rest, args[i]) end
            _G.GrindkeepLoot.HandleSlash(args[2], rest)
        else
            Print(L["LOOT_MODULE_NOT_LOADED"])
        end
    elseif cmd == "webseite" or cmd == "website" or cmd == "web" then
        -- Webseiten-Export (seit 1.4.0): /gkeep webseite [alles|<Tage>]
        if _G.GrindkeepWebExport then _G.GrindkeepWebExport.Show(args[2]) end
    elseif cmd == "export" then
        if _G.GrindkeepComm then _G.GrindkeepComm.Export() end
    elseif cmd == "import" then
        if _G.GrindkeepComm then
            if args[2] then
                -- Direkter Weg mit String als Argument: funktioniert nur
                -- zuverlaessig fuer kurze Strings, da die Chat-Eingabezeile
                -- selbst ein festes Zeichenlimit hat (siehe Comm.lua).
                _G.GrindkeepComm.Import(args[2])
            else
                -- Empfohlener Weg fuer laengere Exporte: eigenes,
                -- unbegrenztes Einfuege-Fenster.
                _G.GrindkeepComm.ShowImportDialog()
            end
        end
    elseif cmd == "reset" then
        if args[2] and args[2]:lower() == "confirm" then
            DB.ResetGuildData()
            Print(L["CORE_RESET_DONE"])
        else
            Print(L["CORE_RESET_CONFIRM"])
        end
    else
        PrintHelp()
    end
end
