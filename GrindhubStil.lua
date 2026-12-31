-- Grindhub-Stil: gemeinsamer Schalter für alle angepassten Addons.
-- Diese Datei liegt in jedem angepassten Addon. Sie läuft nur einmal (das erste
-- geladene Addon legt _G.GrindhubStil an, alle weiteren benutzen es).
-- Gewählter Stil: SavedVariables "GrindhubStilWahl" (in jedem angepassten Addon eingetragen).
if _G.GrindhubStil then return end

local GS = { version = 2, listeners = {}, ready = false }
_G.GrindhubStil = GS

local PREFIX = "|cffff6a1aGrindhub-Stil:|r "
function GS.Say(msg) DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg) end

function GS.C(hex)
	hex = hex:gsub("#", "")
	if #hex == 6 then hex = hex .. "ff" end
	return {
		tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255,
		tonumber(hex:sub(5, 6), 16) / 255, tonumber(hex:sub(7, 8), 16) / 255,
	}
end
local C = GS.C

GS.ORDER = { "glut", "schmiede", "schatten", "frostglas", "banner" }
GS.NAMES = { glut = "Glut", schmiede = "Schmiede", schatten = "Schatten", frostglas = "Frostglas",
	banner = "Kriegsbanner", original = "Original" }

GS.PAL = {
	glut = { base = "stealth-glass", main = "#101011b8", border = "#ffffff1a", sec = "#00000040", tri = "#00000066",
		step = "#00000040", stepborder = "#ff6a1aff", title = "#0a0a0bcc", titleborder = "#ffffff14", titletext = "#ffffffff",
		button = "#1a1a1acc", buttonborder = "#ff6a1a99", highlight = "#ff6a1a40", barback = "#ffffff1f", barborder = "#00000000",
		scroll = "#ff6a1aaa", tabon = "#ff6a1a2e", taboff = "#00000059", tabsep = "#ff6a1a88", menu = "#111111eb", menu2 = "#181818f0", edge = 1 },
	schmiede = { base = "stealth", main = "#1e1f21f5", border = "#4a4c50ff", sec = "#18191bff", tri = "#2a2b2eff",
		step = "#1b1c1eff", stepborder = "#ff6a1aff", title = "#2e3034ff", titleborder = "#0d0d0eff", titletext = "#e9e9e9ff",
		button = "#3a3c40ff", buttonborder = "#5a5d63ff", highlight = "#ff6a1a55", barback = "#0d0d0eff", barborder = "#3a3c40ff",
		scroll = "#7d8086ff", tabon = "#ff6a1aff", taboff = "#2a2b2eff", tabsep = "#4a4c50ff", menu = "#1b1c1ef8", menu2 = "#232427f8", edge = 2 },
	schatten = { base = "stealth-glass", main = "#0a0a0a55", border = "#00000000", sec = "#00000038", tri = "#00000055",
		step = "#00000038", stepborder = "#ff6a1acc", title = "#00000066", titleborder = "#00000000", titletext = "#ffffffff",
		button = "#141414aa", buttonborder = "#00000000", highlight = "#ff6a1a40", barback = "#00000066", barborder = "#00000000",
		scroll = "#ff6a1aaa", tabon = "#0a0a0a99", taboff = "#00000055", tabsep = "#ff6a1a88", menu = "#0e0e0ee8", menu2 = "#161616f0", edge = 1 },
	frostglas = { base = "stealth-glass", main = "#3e4045a6", border = "#ff6a1a99", sec = "#50535a73", tri = "#5a5d6480",
		step = "#50535a73", stepborder = "#ff6a1aff", title = "#2c2e3299", titleborder = "#ff6a1a66", titletext = "#ffffffff",
		button = "#5a5d64b3", buttonborder = "#ffffff33", highlight = "#ff6a1a55", barback = "#ffffff26", barborder = "#ffffff33",
		scroll = "#ffb07acc", tabon = "#4a4d53b3", taboff = "#2c2e3299", tabsep = "#ff6a1a88", menu = "#2a2c30f0", menu2 = "#33363bf0", edge = 1 },
	banner = { base = "stealth", main = "#0c0c0ce6", border = "#b3360fff", sec = "#161616ff", tri = "#262626ff",
		step = "#161616ff", stepborder = "#ff6a1aff", title = "#c2410cff", titleborder = "#ff6a1aff", titletext = "#130c08ff",
		button = "#262626ff", buttonborder = "#b3360fff", highlight = "#ff6a1a55", barback = "#262626ff", barborder = "#b3360fff",
		scroll = "#b3360fff", tabon = "#b3360fff", taboff = "#161616ff", tabsep = "#ff6a1aff", menu = "#0f0f0ff5", menu2 = "#151515f5", edge = 2 },
}

function GS:Current()
	local w = _G.GrindhubStilWahl
	return (type(w) == "table" and w.style and (self.PAL[w.style] or w.style == "original") and w.style) or "original"
end

-- name: Name des Addons, fn(stil) färbt das Addon ein ("original" = zurück zum Original)
function GS:Register(name, fn)
	self.listeners[name] = fn
	if self.ready then
		local ok, err = pcall(fn, self:Current())
		if not ok then self.Say(name .. ": " .. tostring(err)) end
	end
end

function GS:Set(style, quiet)
	if style ~= "original" and not self.PAL[style] then
		self.Say("Unbekannter Stil. Möglich: glut, schmiede, schatten, frostglas, banner, original")
		return
	end
	if type(_G.GrindhubStilWahl) ~= "table" then _G.GrindhubStilWahl = {} end
	_G.GrindhubStilWahl.style = style
	for name, fn in pairs(self.listeners) do
		local ok, err = pcall(fn, style)
		if not ok then self.Say(name .. ": " .. tostring(err)) end
	end
	if self.UpdateChooser then self.UpdateChooser() end
	if not quiet then self.Say("Stil: " .. self.NAMES[style]) end
end

---------------------------------------------------------------------------
-- Fenster einfärben (für Addons mit eigenen Fenstern)
--  "backdrop": Fenster mit BackdropTemplate -> Hintergrund, Rand, Titelleiste umfärben
--  "rahmen":   Fenster mit Blizzards BasicFrameTemplate -> Rahmen ausblenden, eigenen Hintergrund darunterlegen
---------------------------------------------------------------------------
local WHITE = "Interface\\Buttons\\WHITE8x8"
local state = {}

local function applyBackdrop(f, s, p)
	if not f.SetBackdrop then return end
	if not s.saved then
		s.saved = true
		s.backdrop = f.GetBackdrop and f:GetBackdrop() or nil
		if f.GetBackdropColor then s.bg = { f:GetBackdropColor() } end
		if f.GetBackdropBorderColor then s.border = { f:GetBackdropBorderColor() } end
	end
	local e = p.edge or 1
	f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = e, insets = { left = 0, right = 0, top = 0, bottom = 0 } })
	f:SetBackdropColor(unpack(C(p.main)))
	f:SetBackdropBorderColor(unpack(C(p.border)))
	if not s.title then
		local t = f:CreateTexture(nil, "BACKGROUND", nil, 1)
		t:SetTexture(WHITE)
		t:SetPoint("TOPLEFT", f, "TOPLEFT", e, -e)
		t:SetPoint("TOPRIGHT", f, "TOPRIGHT", -e, -e)
		t:SetHeight(24)
		s.title = t
	end
	s.title:SetVertexColor(unpack(C(p.title)))
	s.title:Show()
end

local function restoreBackdrop(f, s)
	if s.title then s.title:Hide() end
	if not s.saved or not f.SetBackdrop then return end
	f:SetBackdrop(s.backdrop)
	if s.backdrop then
		if s.bg then f:SetBackdropColor(unpack(s.bg)) end
		if s.border then f:SetBackdropBorderColor(unpack(s.border)) end
	end
end

local function decoTextures(f)
	local list = {}
	local function collect(obj)
		if not obj or not obj.GetRegions then return end
		for _, r in ipairs({ obj:GetRegions() }) do
			if r.GetObjectType and r:GetObjectType() == "Texture" then table.insert(list, r) end
		end
	end
	collect(f); collect(f.NineSlice); collect(f.Inset)
	return list
end

local function titleText(f)
	return f.TitleText or (f.TitleContainer and f.TitleContainer.TitleText)
end

local function applyRahmen(f, s, p)
	if not s.saved then
		s.saved = true
		s.hidden = {}
		for _, tex in ipairs(decoTextures(f)) do
			if tex:IsShown() then table.insert(s.hidden, tex) end
		end
	end
	for _, tex in ipairs(s.hidden) do tex:SetAlpha(0) end
	if not s.holder then
		local h = CreateFrame("Frame", nil, f, "BackdropTemplate")
		h:SetAllPoints(f)
		h:SetFrameLevel(math.max(0, f:GetFrameLevel() - 1))
		local t = h:CreateTexture(nil, "BORDER")
		t:SetTexture(WHITE)
		t:SetPoint("TOPLEFT", 1, -1)
		t:SetPoint("TOPRIGHT", -1, -1)
		t:SetHeight(24)
		h.title = t
		s.holder = h
	end
	local h = s.holder
	h:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = p.edge or 1 })
	h:SetBackdropColor(unpack(C(p.main)))
	h:SetBackdropBorderColor(unpack(C(p.border)))
	h.title:SetVertexColor(unpack(C(p.title)))
	h:Show()
	local tt = titleText(f)
	if tt and tt.SetTextColor then
		if not s.titleColor then s.titleColor = { tt:GetTextColor() } end
		tt:SetTextColor(unpack(C(p.titletext)))
	end
end

local function restoreRahmen(f, s)
	if s.hidden then for _, tex in ipairs(s.hidden) do tex:SetAlpha(1) end end
	if s.holder then s.holder:Hide() end
	local tt = titleText(f)
	if tt and s.titleColor then tt:SetTextColor(unpack(s.titleColor)) end
end

-- Färbt ein Fenster (globaler Name) im Stil ein. Gibt true zurück, wenn es das Fenster schon gibt.
-- kind "auto": Fenster mit eigenem Backdrop -> "backdrop", sonst "rahmen"
function GS.SkinFrame(name, kind, style)
	local f = _G[name]
	if not f then return false end
	if kind == "auto" then
		kind = (f.GetBackdrop and f:GetBackdrop()) and "backdrop" or "rahmen"
	end
	state[name] = state[name] or {}
	local s = state[name]
	local function doit(st)
		if st == "original" then
			if kind == "backdrop" then restoreBackdrop(f, s) else restoreRahmen(f, s) end
		else
			local p = GS.PAL[st]
			if kind == "backdrop" then applyBackdrop(f, s, p) else applyRahmen(f, s, p) end
		end
	end
	doit(style)
	if not s.hooked and f.HookScript then
		s.hooked = true
		-- manche Addons setzen ihre Farben beim Öffnen neu
		f:HookScript("OnShow", function() if GS:Current() ~= "original" then doit(GS:Current()) end end)
	end
	return true
end

-- Liste von Fenstern einfärben; fehlende Fenster (entstehen oft erst beim ersten Öffnen)
-- werden alle 3 Sekunden gesucht, bis alle gefunden sind.
function GS.SkinFrameList(list, style)
	list._found = list._found or {}
	for _, e in ipairs(list) do
		if GS.SkinFrame(e[1], e[2], style) then list._found[e[1]] = true end
	end
	if not list._ticker then
		list._ticker = C_Timer.NewTicker(3, function()
			local missing = 0
			for _, e in ipairs(list) do
				if not list._found[e[1]] then
					if GS.SkinFrame(e[1], e[2], GS:Current()) then list._found[e[1]] = true else missing = missing + 1 end
				end
			end
			if missing == 0 then list._ticker:Cancel() end
		end)
	end
end

---------------------------------------------------------------------------
-- Auswahlfenster und Befehl /ghskin
---------------------------------------------------------------------------
local chooser, buttons = nil, {}
function GS.UpdateChooser()
	if not chooser then return end
	local cur = GS:Current()
	for key, b in pairs(buttons) do
		b:SetText((key == cur and "> " or "") .. GS.NAMES[key] .. (key == cur and " <" or ""))
	end
end

function GS.ShowChooser()
	if chooser then chooser:SetShown(not chooser:IsShown()) return end
	local f = CreateFrame("Frame", "GrindhubStilAuswahl", UIParent, "BackdropTemplate")
	f:SetSize(230, 268)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	f:SetBackdropColor(0.06, 0.06, 0.06, 0.94)
	f:SetBackdropBorderColor(1, 0.416, 0.102, 0.8)
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOP", 0, -10)
	title:SetText("|cffff6a1aGrindhub|r-Stil")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)
	local list = {}
	for _, k in ipairs(GS.ORDER) do table.insert(list, k) end
	table.insert(list, "original")
	for i, key in ipairs(list) do
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(190, 26)
		b:SetPoint("TOP", 0, -38 - (i - 1) * 36)
		b:SetScript("OnClick", function() GS:Set(key) end)
		buttons[key] = b
	end
	chooser = f
	GS.UpdateChooser()
end

SLASH_GRINDHUBSTIL1 = "/ghskin"
SLASH_GRINDHUBSTIL2 = "/ghstil"
SlashCmdList.GRINDHUBSTIL = function(msg)
	msg = ((msg or ""):match("^%s*(.-)%s*$")):lower()
	if msg == "" then GS.ShowChooser()
	elseif msg == "kriegsbanner" then GS:Set("banner")
	else GS:Set(msg) end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function(self)
	self:UnregisterAllEvents()
	-- Fenster der Addons entstehen teils erst nach dem Login, deshalb kurz warten
	C_Timer.After(2, function()
		GS.ready = true
		GS:Set(GS:Current(), true)
	end)
end)
