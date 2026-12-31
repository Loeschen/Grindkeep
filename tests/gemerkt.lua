--[[
    Gespeicherte Ansichten (Nr. 5 der Gegenpruefung von 1.14.0). Im Spiel
    gibt es die gespeicherten Daten erst nach dem Laden aller Dateien, kurz
    vor ADDON_LOADED. Genau so laeuft es hier.

    Aufruf (aus dem Hauptordner des Addons): lua5.1 tests/gemerkt.lua forever|retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"
Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
_G.GetMoney = function() return 0 end
_G.UnitGUID = function() return "Player-1-A" end

local MODULES = { "Kasse", "Week", "Crates", "Stats", "PvP", "Berufe" }
local passed, failed = 0, 0
local function check(name, got, want)
    if got == want then passed = passed + 1 return end
    failed = failed + 1
    io.stdout:write(("FAIL [gemerkt %s] %s: erwartet %s, bekommen %s\n"):format(profile, name, tostring(want), tostring(got)))
end

Stub.LoadAddon(".")

-- Die Auswahl steckt in lokalen Variablen der Dateien: ueber debug nachsehen
local function value(module, name)
    local seen = {}
    local function search(fn, depth)
        if seen[fn] or depth > 4 then return nil end
        seen[fn] = true
        for i = 1, 60 do
            local n, v = debug.getupvalue(fn, i)
            if not n then break end
            if n == name and type(v) == "string" then return v end
        end
        for i = 1, 60 do
            local n, v = debug.getupvalue(fn, i)
            if not n then break end
            if type(v) == "function" then local r = search(v, depth + 1) if r then return r end end
        end
    end
    local ui = _G["Grindkeep" .. module .. "UI"]
    -- nur ueber die Setter der Datei selbst, die genau diese Variable kennen
    for _, fn in pairs(ui) do
        if type(fn) == "function" then
            for i = 1, 60 do
                local n, v = debug.getupvalue(fn, i)
                if not n then break end
                if n == name and type(v) ~= "function" and type(v) ~= "table" then return v end
            end
        end
    end
    for _, fn in pairs(ui) do if type(fn) == "function" then local r = search(fn, 0) if r then return r end end end
end

local SAVED = {
    { "Kasse", "range", "kasseRange", "30", "today" }, { "Kasse", "scope", "kasseScope", "all", "me" }, { "Kasse", "mode", "kasseMode", "week", "gold" },
    { "Week", "period", "weekPeriod", "4w", "week" }, { "Week", "scope", "weekScope", "all", "me" }, { "Week", "filter", "weekFilter", "ore", "all" },
    { "Crates", "period", "cratesPeriod", "7", "all" }, { "Crates", "scope", "cratesScope", "all", "me" }, { "Crates", "tab", "cratesTab", "chests", "undermine" },
    { "Stats", "period", "statsPeriod", "12w", "4w" }, { "Stats", "board", "statsBoard", "net", "gold" },
    { "PvP", "view", "pvpView", "bgs", "overview" }, { "PvP", "period", "pvpPeriod", "7", "30" }, { "PvP", "scope", "pvpScope", "all", "me" },
    { "Berufe", "view", "berufeView", "diary", "recipes" }, { "Berufe", "period", "berufePeriod", "all", "7" },
    { "Berufe", "scope", "berufeScope", "me", "all" }, { "Berufe", "prof", "berufeProf", "171", "all" },
}
local settings = {}
for _, s in ipairs(SAVED) do
    check(s[3] .. " vor dem Laden", value(s[1], s[2]), s[5])
    settings[s[3]] = s[4]
end

-- Jetzt legt das Spiel die gespeicherten Daten hin
_G.GrindkeepDB = { settings = settings }
Stub.Fire("ADDON_LOADED", "Grindkeep")
for _, s in ipairs(SAVED) do check(s[3], value(s[1], s[2]), s[4]) end
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.Advance(5, 0.5)
for _, tab in ipairs({ "pvp", "berufe", "stats", "kasse" }) do GrindkeepUI.ShowTab(tab) end
for _, s in ipairs(SAVED) do check(s[3] .. " gespeichert", GrindkeepDB.settings[s[3]], s[4]) end

-- Unbrauchbare Werte werden zu den Standardwerten
for _, s in ipairs(SAVED) do if s[3] ~= "weekFilter" and s[3] ~= "berufeProf" and s[1] ~= "Kasse" then GrindkeepDB.settings[s[3]] = "Unsinn" end end
for _, m in ipairs(MODULES) do _G["Grindkeep" .. m .. "UI"].LoadView() end
for _, s in ipairs(SAVED) do if s[3] ~= "weekFilter" and s[3] ~= "berufeProf" and s[1] ~= "Kasse" then check(s[3] .. " Unsinn", value(s[1], s[2]), s[5]) end end

io.stdout:write(("[gemerkt %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
