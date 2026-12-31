--[[
    Grindkeep - Texte.lua (seit 1.15.2)

    Die eine Stelle, an der Grindkeep Blizzards eigene Texte zurueckliest,
    z.B. "Ihr erhaltet Beute: %s." aus dem Chat oder "Benoetigt %s (%d)"
    aus einem Tooltip.

    Je nach Sprache schreibt Blizzard die Platzhalter einfach (%s, %d) oder
    nummeriert (%1$s, %2$d), nummeriert auch in anderer Reihenfolge. Bis
    1.15.0 hatte jede Datei ihre eigene Umwandlung, und nur zwei von sechs
    kannten die nummerierte Schreibweise. Aus "%1$s" wurde sonst ein
    ungueltiges Suchmuster ("invalid capture index").

    Neue Stellen: bitte immer Texte.Read benutzen, nie selbst umwandeln.
    tests/static.lua achtet darauf.
]]

local Texte = {}
_G.GrindkeepTexte = Texte

-- Vorlage -> { pattern, order = { Nummer des Werts je Fundstelle }, number = { [Nummer] = true }, n }
local function Compile(fmt)
    local out, order, number, i, n, following = {}, {}, {}, 1, 0, 0
    while i <= #fmt do
        local pos, conv, stop = fmt:match("^%%(%d+)%$[-+ #]*[%d%.]*(%a)()", i)
        if not conv then conv, stop = fmt:match("^%%[-+ #]*[%d%.]*(%a)()", i) end
        -- "|4Stueck:Stuecke;" und Verwandte: welche Form dasteht, haengt von der Zahl ab
        local grammar = fmt:match("^|%d[^;]*;()", i)
        if fmt:sub(i, i + 1) == "%%" then
            out[#out + 1] = "%%"
            i = i + 2
        elseif conv then
            if not pos then following = following + 1 end
            pos = tonumber(pos) or following
            order[#order + 1] = pos
            n = math.max(n, pos)
            if conv:find("[diu]") then
                number[pos] = true
                out[#out + 1] = "(%d[%d%.,]*)" -- auch mit Tausenderpunkt
            else
                out[#out + 1] = "(.-)"
            end
            i = stop
        elseif grammar then
            out[#out + 1] = ".-"
            i = grammar
        else
            out[#out + 1] = (fmt:sub(i, i):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
            i = i + 1
        end
    end
    return { pattern = table.concat(out), order = order, number = number, n = n }
end

local compiled = {}

-- Passt text zur Vorlage fmt? Rueckgabe: die Werte in der Reihenfolge ihrer
-- Nummern (Zahlen als Zahl), true bei einer Vorlage ohne Platzhalter, sonst
-- nil. inside = true: die Vorlage darf mitten im Text stehen.
function Texte.Match(text, fmt, inside)
    if type(text) ~= "string" or type(fmt) ~= "string" or fmt == "" then return nil end
    local c = compiled[fmt]
    if not c then
        c = Compile(fmt)
        compiled[fmt] = c
    end
    local found = { text:match(inside and c.pattern or "^" .. c.pattern .. "$") }
    if found[1] == nil then return nil end
    if c.n == 0 then return true end
    local values = {}
    for i, pos in ipairs(c.order) do
        values[pos] = c.number[pos] and tonumber((found[i]:gsub("[%.,]", ""))) or found[i]
    end
    return unpack(values, 1, c.n)
end

-- Dasselbe mit dem Namen des Blizzard-Texts, z.B. Texte.Read("LOOT_ITEM_SELF", meldung).
-- Kennt das Spiel den Text nicht, ist das Ergebnis nil.
function Texte.Read(name, text, inside)
    return Texte.Match(text, _G[name], inside)
end

-- Tooltip-Zeile ohne Farben
function Texte.Plain(text)
    if type(text) ~= "string" then return nil end
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:|]*:", ""):gsub("|r", ""))
end

-- Kleinschreibung auch fuer Umlaute und Akzente (UTF-8). string.lower kennt
-- nur A bis Z, "öl" haette "Öl" nie gefunden.
function Texte.Lower(text)
    return (text:lower():gsub("\195([\128-\158])", function(c)
        return c ~= "\151" and "\195" .. string.char(c:byte() + 32) or nil -- \151 ist das Malzeichen
    end))
end

-- Eingetippte Menge: "1.000", "1,000" und "1 000" sind tausend, nicht eins
function Texte.Number(text)
    if type(text) ~= "string" then return tonumber(text) end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    local head, rest = text:match("^(%d%d?%d?)([%., ]%d%d%d[%d%., ]*)$")
    if head then
        local digits, groups = rest:gsub("[%., ](%d%d%d)", "%1")
        if #digits == groups * 3 then return tonumber(head .. digits) end
    end
    return tonumber(text)
end
