--[[
    Grindkeep - Theme.lua

    Aussehen des Hauptfensters und seiner Seiten: das Design "Glut",
    dunkel mit Orange und Seitenleiste. Die frueheren Designs Klassisch,
    Modern, Minimal und Glas gibt es seit 1.14.0 nicht mehr.

    Jedes Element meldet beim Anlegen, WAS es ist ("Fenster", "Tafel",
    "Kachel", "Knopf", "Eingabefeld" ...), nicht wie es aussieht. Das
    Aussehen steht zentral in der Tabelle Look. Wechselt die Akzentfarbe,
    wird alles Angemeldete neu eingefaerbt - ohne /reload.

    Akzentfarbe: "theme" (das Orange von Glut) oder fest (Gold,
    Klassenfarbe, Blau, Gruen, Lila, Rot). Sie faerbt Auswahl und Schalter.

    Blizzard-Vorlagen (rote Knoepfe, Eingabefelder, Schliessen-Kreuz)
    werden umgestaltet: deren Grafiken werden unsichtbar geschaltet und
    durch eine flache Flaeche ersetzt. Fehlt dafuer etwas auf einem Client
    (BackdropTemplateMixin), bleiben sie einfach wie sie sind.
]]

local DB = _G.GrindkeepDatabase

local Theme = {}
_G.GrindkeepTheme = Theme

local FLAT = {
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
}

-- ------------------------------------------------------------
-- Farben: { r, g, b, a }. "roles" beschreibt Hintergrund + Rand je Rolle.
-- ------------------------------------------------------------
local Look = {
    accent = { 1, 0.416, 0.102, 1 },
    roles = {
        window  = { backdrop = FLAT, bg = { 0.05, 0.054, 0.066, 0.95 }, border = { 0, 0, 0, 0.9 } },
        page    = { backdrop = FLAT, bg = { 0, 0, 0, 0 },      border = { 0, 0, 0, 0 } },
        panel   = { backdrop = FLAT, bg = { 1, 1, 1, 0.045 },  border = { 1, 1, 1, 0.02 } },
        card    = { backdrop = FLAT, bg = { 1, 1, 1, 0.045 },  border = { 1, 1, 1, 0.02 } },
        segment = { backdrop = FLAT, bg = { 1, 1, 1, 0.045 },  border = { 1, 1, 1, 0.05 } },
        input   = { backdrop = FLAT, bg = { 0, 0, 0, 0.4 },    border = { 1, 1, 1, 0.14 } },
        button  = { backdrop = FLAT, bg = { 1, 1, 1, 0.07 },   border = { 1, 1, 1, 0.14 } },
    },
    colors = {
        title    = { 1, 1, 1, 1 },
        heading  = { 1, 1, 1, 1 },
        text     = { 0.95, 0.94, 0.92, 1 },
        textDim  = { 0.66, 0.64, 0.61, 1 },
        textMid  = { 0.8, 0.78, 0.75, 1 },
        line     = { 1, 1, 1, 0.09 },
        rowHover = { 1, 1, 1, 0.05 },
        rowSelect = "accent:0.2",
        money    = { 1, 0.816, 0.541, 1 },
        barTop   = { 1, 0.6, 0.29, 1 },
        barBottom = { 0.886, 0.314, 0.06, 1 },
        barNowTop = { 1, 0.816, 0.541, 1 },
    },
}
Theme.Look = Look

Theme.Accents = {
    { key = "theme",  label = "ACCENT_THEME" },
    { key = "gold",   label = "ACCENT_GOLD",   color = { 1, 0.82, 0, 1 } },
    { key = "class",  label = "ACCENT_CLASS" },
    { key = "blue",   label = "ACCENT_BLUE",   color = { 0.25, 0.62, 1, 1 } },
    { key = "green",  label = "ACCENT_GREEN",  color = { 0.18, 0.8, 0.44, 1 } },
    { key = "purple", label = "ACCENT_PURPLE", color = { 0.66, 0.47, 0.96, 1 } },
    { key = "red",    label = "ACCENT_RED",    color = { 0.92, 0.32, 0.26, 1 } },
}

-- ------------------------------------------------------------
-- Farben
-- ------------------------------------------------------------
local function ClassColor()
    local class = UnitClass and select(2, UnitClass("player"))
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c then return { c.r, c.g, c.b, 1 } end
    return { 1, 0.82, 0, 1 }
end

function Theme.Accent()
    local choice = DB.GetSetting("accent") or "theme"
    for _, a in ipairs(Theme.Accents) do
        if a.key == choice and choice ~= "theme" then
            if choice == "class" then return ClassColor() end
            return a.color
        end
    end
    return Look.accent
end

-- Farbe nach Name: "accent", "title", "text", "textDim", "textMid", "line",
-- "rowHover", "rowSelect", "accentFill" oder eine Rolle wie "panel.border".
function Theme.Color(name)
    if name == "accent" then return Theme.Accent() end
    if name == "accentFill" then
        local a = Theme.Accent()
        return { a[1], a[2], a[3], 0.22 }
    end
    local role, part = name:match("^(%a+)%.(%a+)$")
    if role and Look.roles[role] then return Look.roles[role][part] or { 1, 1, 1, 1 } end
    local c = Look.colors[name]
    if type(c) == "string" then
        local alpha = tonumber(c:match("^accent:([%d%.]+)$"))
        if alpha then
            local a = Theme.Accent()
            return { a[1], a[2], a[3], alpha }
        end
    end
    return c or { 1, 1, 1, 1 }
end

function Theme.Hex(name)
    local c = Theme.Color(name)
    return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255))
end

-- Farbverlauf (seit 1.12.0). VERTICAL: a unten, b oben; HORIZONTAL: a links, b rechts.
-- Immer hierueber faerben, sonst bleibt beim Farbwechsel der alte Verlauf stehen.
function Theme.Gradient(tex, orientation, a, b)
    tex:SetColorTexture(1, 1, 1, 1)
    if tex.SetGradient and CreateColor then
        local ok = pcall(tex.SetGradient, tex, orientation, CreateColor(a[1], a[2], a[3], a[4] or 1),
            CreateColor(b[1], b[2], b[3], b[4] or 1))
        if ok then return end
    end
    tex:SetColorTexture(b[1], b[2], b[3], b[4] or 1)
end

-- Ein Feld eines Umschalters einfaerben (label = Text darauf)
function Theme.StyleSegment(b, label, on)
    local seg = Look.roles.segment
    if b.SetBackdrop then b:SetBackdrop(seg.backdrop) end
    if on then
        b:SetBackdropColor(unpack(Theme.Color("accent")))
        b:SetBackdropBorderColor(unpack(Theme.Color("accent")))
        label:SetTextColor(0.09, 0.04, 0.01, 1)
    else
        b:SetBackdropColor(unpack(seg.bg))
        b:SetBackdropBorderColor(unpack(seg.border))
        label:SetTextColor(unpack(Theme.Color("textMid")))
    end
end

-- ------------------------------------------------------------
-- Anmelden und Einfaerben
-- ------------------------------------------------------------
local skinned = {}   -- { obj, kind, key }
local listeners = {} -- Funktionen, die nach einem Wechsel der Akzentfarbe laufen

local CLOSE_ROLE = { backdrop = FLAT, bg = { 0, 0, 0, 0 }, border = { 0, 0, 0, 0 } }

local function ApplyBackdrop(frame, role)
    if not frame.SetBackdrop then return end
    local r = (role == "close" and CLOSE_ROLE) or Look.roles[role] or Look.roles.panel
    pcall(frame.SetBackdrop, frame, r.backdrop)
    if frame.SetBackdropColor then frame:SetBackdropColor(unpack(r.bg)) end
    if frame.SetBackdropBorderColor then frame:SetBackdropBorderColor(unpack(r.border)) end
end

-- Knopf/Eingabefeld/Kreuz einer Blizzard-Vorlage: deren Grafiken
local function TemplateTextures(obj)
    local list = {}
    for _, key in ipairs({ "Left", "Middle", "Right", "Mid" }) do
        local r = rawget(obj, key)
        if type(r) == "table" and r.SetAlpha then table.insert(list, r) end
    end
    for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
        if obj[getter] then
            local ok, tex = pcall(obj[getter], obj)
            if ok and type(tex) == "table" and tex.SetAlpha then table.insert(list, tex) end
        end
    end
    return list
end

local function EnsureBackdrop(obj)
    if obj.SetBackdrop then return true end
    if not (Mixin and BackdropTemplateMixin) then return false end
    Mixin(obj, BackdropTemplateMixin)
    if obj.HookScript and obj.OnBackdropSizeChanged then
        obj:HookScript("OnSizeChanged", obj.OnBackdropSizeChanged)
    end
    return true
end

local function ApplyTemplateSkin(obj, role)
    local flat = EnsureBackdrop(obj) -- geht das nicht, bleibt Blizzards Aussehen
    for _, tex in ipairs(TemplateTextures(obj)) do tex:SetAlpha(flat and 0 or 1) end
    if flat then ApplyBackdrop(obj, role) end
    if flat and role == "input" and obj.SetTextInsets then obj:SetTextInsets(6, 6, 0, 0) end
    if role == "close" and obj.gkX then obj.gkX:SetShown(flat) end
end

local function Apply(entry)
    local obj, kind, key = entry[1], entry[2], entry[3]
    if kind == "backdrop" then
        ApplyBackdrop(obj, key)
    elseif kind == "texture" then
        if obj.SetColorTexture then obj:SetColorTexture(unpack(Theme.Color(key))) end
    elseif kind == "text" then
        if obj.SetTextColor then obj:SetTextColor(unpack(Theme.Color(key))) end
    elseif kind == "template" then
        ApplyTemplateSkin(obj, key)
    end
end

local function Register(obj, kind, key)
    if not obj then return obj end
    local entry = { obj, kind, key }
    table.insert(skinned, entry)
    pcall(Apply, entry)
    return obj
end

-- Rahmen/Hintergrund einer eigenen Flaeche (BackdropTemplate)
function Theme.Skin(frame, role) return Register(frame, "backdrop", role) end
-- Farbflaeche (Linie, Hover, Auswahl)
function Theme.Tint(texture, colorName) return Register(texture, "texture", colorName) end
-- Textfarbe
function Theme.TextColor(fontString, colorName) return Register(fontString, "text", colorName) end

-- Blizzard-Knopf (UIPanelButtonTemplate)
function Theme.SkinButton(btn)
    if not btn or btn.gkSkinned then return btn end
    btn.gkSkinned = true
    if btn.HookScript then
        btn:HookScript("OnEnter", function(self)
            if self.SetBackdropBorderColor then
                self:SetBackdropBorderColor(unpack(Theme.Accent()))
            end
        end)
        btn:HookScript("OnLeave", function(self)
            if self.SetBackdropBorderColor then
                self:SetBackdropBorderColor(unpack(Look.roles.button.border))
            end
        end)
    end
    return Register(btn, "template", "button")
end

-- Blizzard-Eingabefeld (InputBoxTemplate)
function Theme.SkinInput(box)
    if not box or box.gkSkinned then return box end
    box.gkSkinned = true
    return Register(box, "template", "input")
end

-- Blizzard-Schliessen-Kreuz (UIPanelCloseButton)
function Theme.SkinClose(btn)
    if not btn or btn.gkSkinned then return btn end
    btn.gkSkinned = true
    if btn.CreateFontString then
        btn.gkX = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        btn.gkX:SetPoint("CENTER", 0, 0)
        btn.gkX:SetText("X")
        btn.gkX:Hide()
        if btn.HookScript then
            btn:HookScript("OnEnter", function(self) if self.gkX then self.gkX:SetTextColor(1, 0.35, 0.3) end end)
            btn:HookScript("OnLeave", function(self) if self.gkX then self.gkX:SetTextColor(unpack(Theme.Color("textMid"))) end end)
        end
        Register(btn.gkX, "text", "textMid")
    end
    btn.gkCloseOnly = true
    return Register(btn, "template", "close")
end

-- Alle Blizzard-Knoepfe und -Eingabefelder unterhalb eines Rahmens
-- (fuer die eingebetteten Seiten Vorgaenge/Bestand/Loot).
function Theme.SkinTree(frame, depth)
    depth = depth or 1
    if not frame or depth > 8 or not frame.GetChildren then return end
    for _, child in ipairs({ frame:GetChildren() }) do
        if type(child) == "table" and child.GetObjectType then
            local ok, t = pcall(child.GetObjectType, child)
            local hasParts = rawget(child, "Left") and rawget(child, "Right")
            if ok and t == "Button" and hasParts then
                Theme.SkinButton(child)
            elseif ok and t == "EditBox" and hasParts then
                Theme.SkinInput(child)
            end
            Theme.SkinTree(child, depth + 1)
        end
    end
end

function Theme.OnChange(fn) table.insert(listeners, fn) end

function Theme.ApplyAll()
    for _, entry in ipairs(skinned) do pcall(Apply, entry) end
    for _, fn in ipairs(listeners) do pcall(fn) end
end

function Theme.SetAccent(key)
    for _, a in ipairs(Theme.Accents) do
        if a.key == key then
            DB.SetSetting("accent", key)
            Theme.ApplyAll()
            return true
        end
    end
    return false
end

-- Nur fuer Tests
Theme._skinned = skinned
Theme._listeners = listeners
