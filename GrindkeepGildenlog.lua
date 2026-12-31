-- Grindkeep: Gildenlog dauerhaft merken
-- Das Spiel zeigt im Gildenlog nur die letzten rund 100 Eintraege mit "vor X Stunden".
-- Dieses Modul liest den Log beim Einloggen, alle 10 Minuten und beim Oeffnen des Logs aus
-- und speichert jeden neuen Eintrag dauerhaft mit geschaetztem Datum (GrindkeepGildenlogDB).
-- Anzeige und Kopieren: /gklog   (Strg+A, Strg+C im Fenster)
-- Ob die Funktion spaeter auch in GrindhubUI kommt, ist noch offen.

local ADDON = "Grindkeep"
local VERSION = 1
local ABFRAGE_SEK = 600

local f = CreateFrame("Frame")
local letzteAbfrage = 0
local neuSeitLogin = 0

local TEXTE = {
    invite  = "%s lädt %s ein",
    join    = "%s tritt der Gilde bei",
    promote = "%s befördert %s zu %s",
    demote  = "%s degradiert %s zu %s",
    remove  = "%s entfernt %s aus der Gilde",
    quit    = "%s verlässt die Gilde",
}

local function gildenSchluessel()
    if not IsInGuild() then return nil end
    local name = GetGuildInfo("player")
    if not name or name == "" then return nil end
    local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName and GetRealmName()) or "?"
    return name .. "-" .. (realm or "?")
end

local function db()
    GrindkeepGildenlogDB = GrindkeepGildenlogDB or {}
    local d = GrindkeepGildenlogDB
    d.version = VERSION
    d.gilden = d.gilden or {}
    local key = gildenSchluessel()
    if not key then return nil end
    d.gilden[key] = d.gilden[key] or { eintraege = {} }
    return d.gilden[key]
end

-- Alter in Sekunden und Genauigkeit (Toleranz) aus den Relativwerten des Spiels
local function alterUndToleranz(jahr, monat, tag, stunde)
    jahr, monat, tag, stunde = jahr or 0, monat or 0, tag or 0, stunde or 0
    local alter = ((jahr * 365 + monat * 30 + tag) * 24 + stunde) * 3600
    local tol
    if jahr > 0 then tol = 400 * 86400
    elseif monat > 0 then tol = 32 * 86400
    elseif tag > 0 then tol = 26 * 3600
    else tol = 2 * 3600 end
    return alter, tol
end

-- Der Forever-Client liefert den Rang teils als Namen (Text), teils als Index (Zahl)
local function rangName(rang)
    if rang == nil then return nil end
    local idx = tonumber(rang)
    if not idx then
        if type(rang) == "string" and rang ~= "" then return rang end
        return nil
    end
    if GuildControlGetRankName then
        local ok, n = pcall(GuildControlGetRankName, idx + 1)
        if ok and n and n ~= "" then return n end
    end
    return nil
end

-- Aktuellen Spiel-Log mit dem Gespeicherten zusammenfuehren
local function zusammenfuehren()
    local g = db()
    if not g or not GetNumGuildEvents or not GetGuildEventInfo then return 0 end
    local jetzt = time()
    local n = GetNumGuildEvents() or 0
    local liste = g.eintraege
    local benutzt = {}
    local neu = 0
    for i = 1, n do
        local typ, p1, p2, rang, jahr, monat, tag, stunde = GetGuildEventInfo(i)
        if typ then
            local alter, tol = alterUndToleranz(jahr, monat, tag, stunde)
            local t = jetzt - alter
            local treffer
            for k = #liste, 1, -1 do
                local e = liste[k]
                if not benutzt[k] and e.typ == typ and e.p1 == p1 and e.p2 == p2 and e.rang == rang
                    and math.abs((e.t or 0) - t) <= math.max(tol, e.tol or 0) then
                    treffer = k
                    break
                end
            end
            if treffer then
                benutzt[treffer] = true
                local e = liste[treffer]
                if tol < (e.tol or math.huge) then e.t = t; e.tol = tol end
                e.zuletzt = jetzt
            else
                liste[#liste + 1] = { typ = typ, p1 = p1, p2 = p2, rang = rang, rangName = rangName(rang),
                    t = t, tol = tol, erfasst = jetzt, zuletzt = jetzt }
                benutzt[#liste] = true
                neu = neu + 1
            end
        end
    end
    if neu > 0 then
        table.sort(liste, function(a, b) return (a.t or 0) < (b.t or 0) end)
    end
    g.letzterAbgleich = jetzt
    return neu
end

local function anfragen()
    if not IsInGuild() or not QueryGuildEventLog then return end
    letzteAbfrage = GetTime and GetTime() or 0
    QueryGuildEventLog()
end

local function zeile(e)
    local muster = TEXTE[e.typ] or (e.typ .. ": %s %s %s")
    local text = string.format(muster, e.p1 or "?", e.p2 or "?", e.rangName or rangName(e.rang) or (e.rang and ("Rang " .. tostring(e.rang))) or "?")
    local ungefaehr = (e.tol or 0) > 2 * 3600 and "ca. " or ""
    local zeit
    if (e.tol or 0) > 26 * 3600 then
        zeit = ungefaehr .. date("%d.%m.%Y", e.t)
    elseif (e.tol or 0) > 2 * 3600 then
        zeit = ungefaehr .. date("%d.%m.%Y", e.t)
    else
        zeit = date("%d.%m.%Y %H:00", e.t)
    end
    return zeit .. "  " .. text
end

-- Fenster mit kopierbarem Text
local fenster
local function fensterZeigen()
    local g = db()
    if not fenster then
        fenster = CreateFrame("Frame", "GrindkeepGildenlogFrame", UIParent, "BackdropTemplate")
        fenster:SetSize(620, 460)
        fenster:SetPoint("CENTER")
        fenster:SetFrameStrata("DIALOG")
        fenster:SetMovable(true)
        fenster:EnableMouse(true)
        fenster:RegisterForDrag("LeftButton")
        fenster:SetScript("OnDragStart", fenster.StartMoving)
        fenster:SetScript("OnDragStop", fenster.StopMovingOrSizing)
        if _G.BACKDROP_DARK_DIALOG_32_32 then
            fenster:SetBackdrop(_G.BACKDROP_DARK_DIALOG_32_32)
        else
            fenster:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
            fenster:SetBackdropColor(0.06, 0.05, 0.04, 0.95)
            fenster:SetBackdropBorderColor(1, 0.42, 0.1, 1)
        end
        tinsert(UISpecialFrames, "GrindkeepGildenlogFrame")
        local titel = fenster:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        titel:SetPoint("TOPLEFT", 18, -16)
        titel:SetText("|cffff6a1aGrindkeep|r – Gildenlog")
        fenster.info = fenster:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fenster.info:SetPoint("TOPLEFT", titel, "BOTTOMLEFT", 0, -4)
        local zu = CreateFrame("Button", nil, fenster, "UIPanelCloseButton")
        zu:SetPoint("TOPRIGHT", -4, -4)
        local sf = CreateFrame("ScrollFrame", "GrindkeepGildenlogScroll", fenster, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 18, -58)
        sf:SetPoint("BOTTOMRIGHT", -34, 18)
        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true)
        eb:SetAutoFocus(false)
        eb:SetFontObject(ChatFontNormal)
        eb:SetWidth(560)
        eb:SetScript("OnEscapePressed", function() fenster:Hide() end)
        sf:SetScrollChild(eb)
        fenster.eb = eb
    end
    local zeilen = {}
    local anzahl = 0
    if g then
        for k = #g.eintraege, 1, -1 do
            zeilen[#zeilen + 1] = zeile(g.eintraege[k])
        end
        anzahl = #g.eintraege
    end
    local seit = (g and g.eintraege[1]) and date("%d.%m.%Y", g.eintraege[1].t) or "-"
    fenster.info:SetText(anzahl .. " Einträge gespeichert (ältester: " .. seit .. ") · Strg+A, Strg+C zum Kopieren")
    fenster.eb:SetText(#zeilen > 0 and table.concat(zeilen, "\n") or "Noch nichts gespeichert. Einmal kurz warten oder den Gildenlog im Spiel öffnen.")
    fenster.eb:HighlightText(0, 0)
    fenster:Show()
end

f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("GUILD_EVENT_LOG_UPDATE")
f:SetScript("OnEvent", function(_, ereignis)
    if ereignis == "PLAYER_LOGIN" then
        db()
        if C_Timer then
            C_Timer.After(15, anfragen)
            C_Timer.NewTicker(ABFRAGE_SEK, anfragen)
        end
    elseif ereignis == "GUILD_EVENT_LOG_UPDATE" then
        local neu = zusammenfuehren()
        neuSeitLogin = neuSeitLogin + neu
    end
end)

SLASH_GRINDKEEPGILDENLOG1 = "/gklog"
SlashCmdList["GRINDKEEPGILDENLOG"] = function(msg)
    msg = (msg or ""):lower()
    if msg == "status" then
        local g = db()
        print("|cffff6a1aGrindkeep|r Gildenlog: " .. (g and #g.eintraege or 0) .. " Einträge gespeichert, " .. neuSeitLogin .. " neu seit dem Einloggen.")
        return
    end
    anfragen()
    fensterZeigen()
end

_G.GrindkeepGildenlog_Zusammenfuehren = zusammenfuehren -- fuer Tests
