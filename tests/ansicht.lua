--[[
    Anordnung der Bereiche PvP und Berufe (seit 1.14.0): zeichnet beide
    Bereiche mit Beispieldaten in mehreren Fenstergroessen und meldet
    Texte, die sich ueberlappen oder aus dem Fenster laufen.
    Naeherung ueber tests/layout.lua, ersetzt keinen Blick ins Spiel.

    Aufruf (aus dem Hauptordner des Addons): lua5.1 tests/ansicht.lua
]]

package.path = "./tests/?.lua;" .. package.path

-- Jede Sprache braucht eine eigene Umgebung
if not arg[1] then
    local bad = false
    for _, lang in ipairs({ "deDE", "enUS" }) do
        local r = os.execute("lua5.1 tests/ansicht.lua " .. lang)
        if r ~= 0 and r ~= true then bad = true end
    end
    os.exit(bad and 1 or 0)
end

local Stub = require("wowstub")
local Layout = require("layout")
Stub.locale = arg[1]
Stub.Install("forever")
Layout.Install(Stub)
require("beispiel")(Stub)
local UI, P, B = GrindkeepUI, GrindkeepPvPUI, GrindkeepBerufeUI
local checks, failed = 0, 0
local where
local function check()
    if not Layout.Flush() then failed = failed + 1 io.stdout:write("FAIL [ansicht] " .. where .. ": Groesse pendelt\n") end
    checks = checks + 1
    for _, p in ipairs(Layout.Problems(UI.Frame)) do
        if p.kind ~= "gekuerzt" then
            failed = failed + 1
            io.stdout:write(("FAIL [ansicht] %s: %s: %s\n"):format(where, p.kind, p.text))
        end
    end
end
local function views(name)
    for _, scope in ipairs({ "me", "all" }) do
        UI.ShowTab("pvp") Layout.Flush()
        for _, v in ipairs({ "overview", "bgs" }) do
            P._SetScope(scope) P._SetView(v)
            where = name .. " PvP " .. v .. " " .. scope
            check()
            P._Page:SetOffset(1e6) check() P._Page:SetOffset(0)
        end
        UI.ShowTab("berufe") Layout.Flush()
        for _, v in ipairs({ "recipes", "diary" }) do
            B._SetScope(scope) B._SetView(v)
            where = name .. " Berufe " .. v .. " " .. scope
            check()
            B._Page:SetOffset(1e6) check() B._Page:SetOffset(0)
        end
    end
    -- Kasse mit dem Streifen "Schaetzung gegen echten Erloes" (seit 1.15.0)
    B._SetView("recipes") B._SetScope("all") B._SetProf("333")
    where = name .. " Berufe Verzauberkunst"
    UI.ShowTab("berufe") Layout.Flush() check()
    B._SetProf("all")
    UI.ShowTab("kasse")
    for _, m in ipairs(GrindkeepKasseUI.Modes()) do
        for _, tab in ipairs(m.key == "crates" and { "undermine", "other", "chests" } or { "" }) do
            GrindkeepCratesUI._SetTab(tab == "" and "undermine" or tab)
            GrindkeepKasseUI.SetMode(m.key)
            where = name .. " Kasse " .. m.key .. " " .. tab
            check()
        end
    end
end
local SIZES = { { 960, 400 }, { 960, 540 }, { 1160, 700 }, { 1600, 1000 } }
local function all(name, sizes)
    for _, s in ipairs(sizes) do
        UI.Frame:SetSize(s[1], s[2])
        views(("%s %dx%d"):format(name, s[1], s[2]))
    end
end

all("Beispiel", SIZES)
GrindkeepDatabase.SetSetting("auctionDrafts", true)
GrindkeepMarktUI.Apply()
all("Entwuerfe", SIZES)

-- Die uebrigen Seiten in der kleinsten Groesse (seit der Umstellung auf eine Mindestbreite)
UI.Frame:SetSize(960, 400)
for _, key in ipairs({ "overview", "members", "search", "stock", "collect", "stats" }) do
    UI.ShowTab(key)
    where = "960x400 " .. key
    check()
end
UI.ShowTab("kasse")
for _, m in ipairs(GrindkeepKasseUI.Modes()) do
    GrindkeepKasseUI.SetMode(m.key)
    where = "960x400 kasse " .. m.key
    check()
end

-- Fuenf Sparziele, Einkaufsliste mit mehreren Rezepten, lange Namen
GrindkeepPvP.SetGoal({ honor = 24000, av = 30, di = 30, ab = 30, wsg = 30 })
for id in pairs(GrindkeepBerufeDB.recipes) do GrindkeepBerufe.AddPlan(id, 25) end
GrindkeepBerufeDB.recipes[17571].name = "Ein ausgesprochen langer Rezeptname mit noch mehr Text dahinter"
GrindkeepBerufeDB.chars["Player-1-M"].name = "Maximiliane Sonnenschein"
B._Select(17571, 999)
all("Voll", SIZES)

-- Ohne Auctionator, dann ein alter Scan
local Auctionator = _G.Auctionator
_G.Auctionator = nil
GrindkeepAuktion._Updated()
all("Ohne Auctionator", { { 960, 400 }, { 1160, 700 } })
_G.Auctionator = Auctionator
Stub.now = Stub.now + 9 * 86400
GrindkeepAuktion._Updated()
all("Alter Scan", { { 960, 400 }, { 1160, 700 } })

-- Noch keine Daten
_G.GrindkeepKasseDB = { crateItems = {} }
Stub.bags = {}
for k in pairs(GrindkeepPvPDB.chars) do GrindkeepPvPDB.chars[k] = nil end
for k in pairs(GrindkeepBerufeDB.chars) do GrindkeepBerufeDB.chars[k] = nil end
GrindkeepBerufe.ClearPlans()
all("Leer", { { 960, 400 }, { 1160, 700 } })

io.stdout:write(("[ansicht %s] %d Ansichten geprueft, %d Probleme\n"):format(arg[1], checks, failed))
os.exit(failed == 0 and 0 or 1)
