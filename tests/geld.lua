--[[
    Tests fuer das gemeinsame Geldformat (seit 1.8.1, Locale.lua).

    Anlass: In WoW Forever stand im Gold-Log "+180000c" statt "+18" mit
    Goldmuenze, weil GetCoinTextureString dort fehlt.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/geld.lua forever
        lua5.1 tests/geld.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local print = function(s) io.stdout:write(tostring(s) .. "\n") end
local profile = arg[1] or "forever"

Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
C_Timer.NewTicker = C_Timer.NewTicker or function() return { Cancel = function() end } end
-- Wie im Forever-Client: die alte globale Blizzard-Funktion gibt es nicht
_G.GetCoinTextureString = nil
Stub.LoadAddon(".")

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then
        passed = passed + 1
        print("ok   " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name .. (detail and ("\n    " .. detail) or ""))
    end
end

local M = _G.GrindkeepMoney
check("GrindkeepMoney ist geladen", type(M) == "table" and type(M.Text) == "function")

local G, S, K = M.Icons.gold, M.Icons.silver, M.Icons.copper
local cases = {
    { 180000, "18" .. G, "der Fall aus dem Spiel: 180000 Kupfer = 18 Gold" },
    { 182503, "18" .. G .. " 25" .. S .. " 3" .. K, "Gold, Silber und Kupfer" },
    { 5000, "50" .. S, "nur Silber" },
    { 7, "7" .. K, "nur Kupfer" },
    { 10007, "1" .. G .. " 7" .. K, "leeres Silber faellt weg" },
    { 0, "0" .. G, "null" },
    { -180000, "18" .. G, "ohne Vorzeichen (das setzt der Aufrufer)" },
    { 123450000, "12345" .. G, "grosse Betraege (Tausender macht BreakUpLargeNumbers)" },
}
for _, c in ipairs(cases) do
    local got = M.Text(c[1])
    check(c[3], got == c[2], "erwartet " .. c[2] .. ", bekommen " .. tostring(got))
end
check("nil ergibt 0", M.Text(nil) == "0" .. G)

-- Ohne BreakUpLargeNumbers selbst mit Punkt trennen
local saved = _G.BreakUpLargeNumbers
_G.BreakUpLargeNumbers = nil
check("Tausenderpunkt ohne Blizzard-Funktion", M.Text(123450000) == "12.345" .. G, M.Text(123450000))
_G.BreakUpLargeNumbers = saved

-- Kein Addon-Code darf mehr auf GetCoinTextureString oder "..c" als
-- Geldanzeige zurueckfallen (Export und Chat-Bericht sind reiner Text
-- und duerfen "g/s/c" weiter nutzen)
local allowedPlain = { ["Export.lua"] = true, ["KasseUI.lua"] = true }
local toc = assert(io.open("Grindkeep.toc")):read("*a")
for line in toc:gmatch("[^\r\n]+") do
    if line:match("%.lua$") and not line:match("^#") then
        local f = io.open(line)
        if f then
            local src = f:read("*a"); f:close()
            local code = src:gsub("%-%-[^\n]*", "")
            check(line .. ": kein GetCoinTextureString", not code:find("GetCoinTextureString", 1, true))
            if not allowedPlain[line] then
                check(line .. ': kein tostring(...) .. "c"', not code:find('%)%s*%.%.%s*"c"'))
            end
        end
    end
end

print(string.format("[geld %s] %d bestanden, %d fehlgeschlagen", profile, passed, failed))
if failed > 0 then os.exit(1) end
