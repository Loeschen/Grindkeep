--[[
    Tests fuer Aussehen, Seitenleiste und Fenstergroesse (seit 1.12.0):
    Theme.lua, UI.lua, KasseUI.lua, WeekUI.lua.

    Aufruf (aus dem Hauptordner des Addons):
        lua5.1 tests/design.lua forever
        lua5.1 tests/design.lua retail
]]

package.path = "./tests/?.lua;" .. package.path
local Stub = require("wowstub")
local profile = arg[1] or "forever"
Stub.locale = profile == "forever" and "deDE" or "enUS"
Stub.Install(profile)
_G.GetMoney = function() return 1000000 end
-- Gespeicherter Stand eines Nutzers mit altem Design und schmalem Fenster
local OLD = arg[2] or "glass"
_G.GrindkeepDB = { guilds = {}, storage = {}, settings = { theme = OLD, accent = "blue", windowWidth = 660, windowHeight = 400,
    fontScale = 1.1, realGoal = 77, kasseMode = "week" } }
Stub.LoadAddon(".")
Stub.Fire("ADDON_LOADED", "Grindkeep")
Stub.Fire("PLAYER_LOGIN")
Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
Stub.RunTimers()

local Theme, UI, KUI, DB = GrindkeepTheme, GrindkeepUI, GrindkeepKasseUI, GrindkeepDatabase
local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1 else
        failed = failed + 1
        io.stdout:write(("FAIL [design %s] %s\n    %s\n"):format(profile, name, tostring(err)))
    end
end
local function eq(a, e, what)
    if a ~= e then error(("%s: erwartet %s, bekommen %s"):format(what or "Wert", tostring(e), tostring(a)), 2) end
end
local function truthy(v, what) if not v then error((what or "Bedingung") .. " nicht erfuellt", 2) end end

test("Altes Design wird Glut, der Rest bleibt", function()
    local s = GrindkeepDB.settings
    eq(s.theme, "glut", "Umstellung")
    eq(s.accent, "blue", "Akzentfarbe") eq(s.fontScale, 1.1, "Schrift") eq(s.realGoal, 77, "Wochenziel") eq(s.kasseMode, "week", "Ansicht")
    eq(s.windowWidth, 660, "gespeicherte Breite unangetastet")
    for _, old in ipairs({ "classic", "modern", "minimal", "glass", "glut", "quatsch" }) do
        s.theme = old
        DB.OnLoad()
        eq(s.theme, "glut", old)
    end
    s.theme = nil
    DB.OnLoad()
    eq(DB.GetSetting("theme"), "glut", "Standard fuer neue Nutzer")
end)

test("Farben und Rollen vollstaendig, Akzentfarbe waehlbar", function()
    for _, r in ipairs({ "window", "page", "panel", "card", "segment", "input", "button" }) do truthy(Theme.Look.roles[r], r) end
    for _, c in ipairs({ "title", "heading", "text", "textDim", "textMid", "line", "rowHover", "rowSelect", "money", "barTop", "barBottom", "barNowTop" }) do
        truthy(Theme.Look.colors[c], c)
    end
    eq(Theme.Accent()[3], 1, "Blau aus dem alten Stand")
    for _, a in ipairs(Theme.Accents) do truthy(Theme.SetAccent(a.key), a.key) end
    eq(Theme.SetAccent("gibtsnicht"), false)
    Theme.SetAccent("theme")
    eq(Theme.Accent()[2], 0.416, "Orange")
end)

test("Alle Seiten in allen Akzentfarben ohne Fehler", function()
    local pages = { "overview", "members", "search", "stock", "collect", "stats", "pvp", "berufe", "kasse" }
    for _, a in ipairs(Theme.Accents) do
        Theme.SetAccent(a.key)
        for _, fn in ipairs(Theme._listeners) do fn() end -- ungeschuetzt, ApplyAll faengt Fehler ab
        for _, p in ipairs(pages) do
            UI.ShowTab(p)
            eq(UI.ActiveTab(), p, a.key .. " " .. p)
        end
        for _, m in ipairs(KUI.Modes()) do
            KUI.SetMode(m.key)
            eq(KUI.Mode(), m.key, "Ansicht")
        end
    end
    Theme.SetAccent("theme")
end)

-- Fenster mit echter Groesse statt der festen 100 aus wowstub.lua
local function Sized(f, w, h)
    f.GetWidth = function() return w end
    f.GetHeight = function() return h end
    f.SetWidth = function(_, v) w = v end
    f.SetHeight = function(_, v) h = v end
    f.SetSize = function(_, a, b) w, h = a, b end
    f.SetScale = function(_, v) f.testScale = v end
    f.SetResizeBounds = function(_, a, b, c, d) f.testBounds = { a, b, c, d } end
end
local function Reopen() UI.Frame:Hide() UI.Frame:Show() end

test("Schmales gespeichertes Fenster wird breit genug", function()
    local f = UI.Frame
    Sized(UIParent, 1365, 768)
    Sized(f, 660, 400)
    Reopen()
    eq(f:GetWidth(), 960, "Breite") eq(f:GetHeight(), 400, "Hoehe") eq(f.testScale, 1)
    UI.ApplySavedSettings()
    eq(f:GetWidth(), 960, "auch direkt nach dem Laden")
end)

test("Fenster passt auf jeden Bildschirm", function()
    local f = UI.Frame
    Sized(UIParent, 1365, 768)
    f:SetSize(1600, 1000)
    Reopen()
    eq(f:GetWidth(), 1365, "nicht breiter als der Bildschirm") eq(f:GetHeight(), 768, "nicht hoeher") eq(f.testScale, 1)
    eq(f.testBounds[1], 960) eq(f.testBounds[3], 1365) eq(f.testBounds[4], 768)
    Sized(UIParent, 768, 1024)
    Reopen()
    eq(f:GetWidth(), 960, "Mindestbreite bleibt")
    truthy(f:GetWidth() * f.testScale <= 768 + 0.01, "im Ganzen verkleinert")
    Sized(UIParent, 0, 0)
    Reopen()
    eq(f:GetWidth(), 960, "Groesse unbekannt: nichts tun")
    Sized(UIParent, 1365, 768)
    Stub.Fire("UI_SCALE_CHANGED")
    eq(f.testScale, 1, "nach Aenderung der UI-Skalierung")
end)

test("Zahnrad: keine Designauswahl mehr", function()
    for _, k in ipairs({ "THEME_CLASSIC", "THEME_GLUT", "MENU_DESIGN", "OPT_THEME_LABEL", "THEME_SET" }) do
        eq(rawget(GrindkeepLocale, k), nil, k)
    end
    eq(Theme.Set, nil)
end)

test("Verlauf: mit und ohne SetGradient", function()
    local t = Stub.NewWidget("Texture")
    local got
    t.SetColorTexture = function(_, r) got = r end
    local saved = _G.CreateColor
    _G.CreateColor = nil
    Theme.Gradient(t, "VERTICAL", { 0, 0, 0, 1 }, { 0.5, 0, 0, 1 })
    eq(got, 0.5, "Ersatz ohne CreateColor")
    _G.CreateColor = function(r) return { r = r } end
    local a, b
    t.SetGradient = function(_, _, x, y) a, b = x, y end
    Theme.Gradient(t, "VERTICAL", { 0, 0, 0, 1 }, { 0.5, 0, 0, 1 })
    eq(b.r, 0.5, "oben") eq(a.r, 0, "unten")
    _G.CreateColor = saved
end)

test("Grafiken der Seitenleiste sind da", function()
    for _, n in ipairs({ "overview", "members", "search", "stock", "collect", "loot", "stats", "gold", "farm", "week", "crates", "pvp", "berufe", "ring", "ringseg" }) do
        local f = io.open("Assets/" .. n .. ".tga", "rb")
        truthy(f, n)
        local h = f:read(18)
        eq(h:byte(3), 2, n .. " unkomprimiert") eq(h:byte(17), 32, n .. " mit Deckkraft")
        f:close()
    end
end)

io.stdout:write(("[design %s] %d bestanden, %d fehlgeschlagen\n"):format(profile, passed, failed))
os.exit(failed == 0 and 0 or 1)
