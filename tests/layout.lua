--[[
    Nachgebaute Anordnung fuer die Tests (seit 1.14.0): rechnet Breiten,
    Hoehen und Lagen aus den gesetzten Punkten aus, damit sich pruefen
    laesst, ob Texte sich ueberlappen oder aus dem Fenster laufen.

    Das ist eine Naeherung, nicht das Spiel: Schriftbreiten stammen aus
    einer Tabelle fuer eine Arial-aehnliche Schrift, 5 % breiter gerechnet.

    Benutzung: local Layout = require("layout"); Layout.Install(Stub)
    VOR Stub.LoadAddon. Danach Layout.Flush(), Layout.Rect(w),
    Layout.Problems(fenster), Layout.Dump(fenster) (fuer Bilder).
]]

local Layout = {}
local WIDE = 1.05
local FONT = {
    GameFontNormal = { 12, 1, 0.82, 0 }, GameFontNormalSmall = { 10, 1, 0.82, 0 }, GameFontNormalLarge = { 16, 1, 0.82, 0 },
    GameFontHighlight = { 12, 1, 1, 1 }, GameFontHighlightSmall = { 10, 1, 1, 1 }, GameFontHighlightLarge = { 16, 1, 1, 1 },
    GameFontDisable = { 12, 0.5, 0.5, 0.5 }, GameFontDisableSmall = { 10, 0.5, 0.5, 0.5 },
}
-- Breiten in Tausendstel der Schriftgroesse
local W = {}
for set, w in pairs({ ["il'"] = 222, ["jtfI.,:;!/| "] = 278, ["r()-"] = 333, ["ckszvxyJ"] = 500, ["abdeghnopqu0123456789LäöüßT?+=_<>~\"„“"] = 556,
    ["FZ"] = 611, ["ABEKPSVXY&ÄÜ"] = 667, ["CDHNRUwÜ"] = 722, ["GOQÖ"] = 778, ["mM%Ø"] = 860, ["W@"] = 960 }) do
    for ch in set:gmatch("[%z\1-\127\194-\244][\128-\191]*") do W[ch] = w end
end

local function Plain(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "@@"))
end
local function TextW(text, size)
    local n = 0
    for ch in Plain(text):gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + (W[ch] or 556) end
    return n * size * WIDE / 1000
end
local function Lines(text, size, width)
    local lines = {}
    for para in (text .. "\n"):gmatch("(.-)\n") do
        local line = ""
        for word in para:gmatch("%S+") do
            local try = line == "" and word or line .. " " .. word
            if width and line ~= "" and TextW(try, size) > width then lines[#lines + 1] = line line = word else line = try end
        end
        lines[#lines + 1] = line
    end
    return lines
end

local memo, busy, version = {}, {}, 0
local function Dirty() memo = {} end
local order = 0

function Layout.Install(Stub)
    Layout.Stub = Stub
    local probe = Stub.NewWidget("Frame")
    local mt = getmetatable(probe)
    local old = mt.__index
    local M = {}

    local function New(kind, parent)
        local w = Stub.NewWidget(kind, nil, parent)
        order = order + 1
        rawset(w, "_order", order)
        rawset(w, "_points", {})
        return w
    end
    function M:CreateFontString(_, layer, template)
        local w = New("FontString", self)
        local f = FONT[template] or FONT.GameFontHighlight
        w._font, w._layer, w._color = f[1], layer or "ARTWORK", { f[2], f[3], f[4], 1 }
        self._regions[#self._regions + 1] = w
        return w
    end
    function M:CreateTexture(_, layer, _, sub)
        local w = New("Texture", self)
        w._layer, w._sub = layer or "ARTWORK", sub or 0
        self._regions[#self._regions + 1] = w
        return w
    end
    function M:CreateLine(_, layer)
        local w = New("Line", self)
        w._layer = layer or "ARTWORK"
        self._regions[#self._regions + 1] = w
        return w
    end
    function M:SetStartPoint(p, rel, x, y) self._a = { p, rel, x, y } end
    function M:SetEndPoint(p, rel, x, y) self._b = { p, rel, x, y } end
    function M:ClearAllPoints() self._points = {} Dirty() end
    function M:SetPoint(p, a, b, c, d)
        local rel, rp, x, y = self._parent, p, 0, 0
        if type(a) == "number" then x, y = a, b or 0
        elseif type(a) == "table" then
            rel = a
            if type(b) == "string" then rp, x, y = b, c or 0, d or 0
            elseif type(b) == "number" then x, y = b, c or 0 end
        elseif type(b) == "string" then rp, x, y = b, c or 0, d or 0 end
        for i = #self._points, 1, -1 do if self._points[i][1] == p then table.remove(self._points, i) end end
        self._points[#self._points + 1] = { p, rel, rp, x, y }
        Dirty()
    end
    function M:SetAllPoints(rel)
        self._points = { { "TOPLEFT", rel or self._parent, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", rel or self._parent, "BOTTOMRIGHT", 0, 0 } }
        Dirty()
    end
    function M:SetWidth(w) assert(type(w) == "number" and w == w and w > -1, "Breite " .. tostring(w)) self._w = w Dirty() end
    function M:SetHeight(h) assert(type(h) == "number" and h == h and h > -1, "Hoehe " .. tostring(h)) self._h = h Dirty() end
    function M:SetSize(w, h) self:SetWidth(w) self:SetHeight(h or w) end
    function M:SetParent(p) self._parent = p Dirty() end
    function M:SetText(t) self._text = t == nil and "" or tostring(t) Dirty() end
    function M:SetWordWrap(v) self._nowrap = not v Dirty() end
    function M:SetJustifyH(v) self._justify = v end
    function M:SetTextColor(r, g, b, a) self._color = { r, g, b, a or 1 } end
    function M:SetFont(_, size) if self._font then self._font = size Dirty() end return true end
    function M:GetFont() return "Fonts\\FRIZQT__.TTF", self._font or 12, "" end
    function M:GetUnboundedStringWidth() return TextW(self._text, self._font or 12) end
    function M:GetStringWidth()
        local w = TextW(self._text, self._font or 12)
        return self._w and self._w > 0 and math.min(w, self._w) or w
    end
    function M:GetStringHeight() local _, h = Layout.Natural(self) return h end
    function M:GetWidth() local r = Layout.Rect(self) return r.r - r.l end
    function M:GetHeight() local r = Layout.Rect(self) return r.b - r.t end
    function M:GetSize() return self:GetWidth(), self:GetHeight() end
    function M:SetColorTexture(r, g, b, a) self._fill, self._tex, self._grad = { r, g, b, a or 1 }, nil, nil end
    function M:SetGradient(o, a, b) self._grad = { o, a, b } end
    function M:SetTexture(t) self._tex, self._fill, self._grad = t, nil, nil end
    function M:SetVertexColor(r, g, b, a) self._tint = { r, g, b, a or 1 } end
    function M:SetAlpha(a) self._alpha = a end
    function M:GetAlpha() return self._alpha or 1 end
    function M:SetBackdrop(b) self._backdrop = b end
    function M:GetBackdrop() return self._backdrop end
    function M:SetBackdropColor(...) self._bg = { ... } end
    function M:SetBackdropBorderColor(...) self._edge = { ... } end
    function M:SetFrameStrata(s) self._strata = s end
    function M:GetFrameStrata()
        local w = self
        while w do if w._strata then return w._strata end w = w._parent end
        return "MEDIUM"
    end
    function M:SetScrollChild(c) self._child = c c._scrollParent = self Dirty() end
    function M:SetVerticalScroll(v) self._scroll = v Dirty() end
    function M:GetVerticalScroll() return self._scroll or 0 end
    function M:GetVerticalScrollRange()
        local a, b = Layout.Rect(self), Layout.Rect(self._child)
        return math.max(0, (b.b - b.t) - (a.b - a.t))
    end
    function M:IsVisible()
        local w = self
        while w do if not w._shown then return false end w = w._parent end
        return true
    end
    function M:GetRegions() return unpack(self._regions) end
    function M:GetChildren()
        local t = {}
        for _, f in ipairs(Stub.frames) do if f._parent == self and f._isFrame then t[#t + 1] = f end end
        return unpack(t)
    end
    local base = old
    mt.__index = function(t, k)
        if M[k] then return M[k] end
        if k == "_regions" then rawset(t, "_regions", {}) return t._regions end
        if k == "_points" then rawset(t, "_points", {}) return t._points end
        return base(t, k)
    end
    local create = _G.CreateFrame
    _G.CreateFrame = function(kind, name, parent, template)
        local w = create(kind, name, parent, template)
        order = order + 1
        w._order, w._isFrame, w._regions, w._points, w._template = order, true, {}, {}, template
        if template == "UIPanelButtonTemplate" or template == "UIPanelCloseButton" then
            w.Text = w:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            w.Text:SetPoint("CENTER")
            function w:SetText(t) self.Text:SetText(t) end
            function w:GetText() return self.Text:GetText() end
            function w:GetFontString() return self.Text end
            if template == "UIPanelCloseButton" then w:SetSize(24, 24) end
        end
        return w
    end
    _G.CreateColor = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
    Layout.Screen(1920, 1080)
end

function Layout.Screen(w, h)
    Layout.sw, Layout.sh = w, h
    UIParent._w, UIParent._h, UIParent._root = w, h, true
    Dirty()
end

function Layout.Natural(w)
    if w._kind == "FontString" then
        local size = w._font or 12
        if w._text == "" then return 0.01, size * 1.2 end
        local width = w._w and w._w > 0 and w._w or nil
        if not width and not w._nowrap then
            local l, r -- Breite aus zwei Punkten
            for _, p in ipairs(w._points) do if p[1]:find("LEFT") then l = true elseif p[1]:find("RIGHT") then r = true end end
            if l and r then width = Layout.Rect(w, true) end
        end
        if w._nowrap then return TextW(w._text, size), size * 1.2 end
        local lines, mx = Lines(w._text, size, width), 0
        for _, l in ipairs(lines) do mx = math.max(mx, TextW(l, size)) end
        return mx, #lines * size * 1.2
    end
    return 0, 0
end

-- { l, t, r, b } auf dem Bildschirm, y nach unten
function Layout.Rect(w, widthOnly)
    if w._root then return { l = 0, t = 0, r = Layout.sw, b = Layout.sh } end
    if not widthOnly and memo[w] then return memo[w] end
    if busy[w] and not widthOnly then error("Punkte im Kreis bei " .. tostring(w._name or w._text)) end
    if not widthOnly then busy[w] = true end
    local x1, x2, y1, y2, cx, cy
    if w._scrollParent then
        local s = Layout.Rect(w._scrollParent)
        x1, y1 = s.l, s.t - (w._scrollParent._scroll or 0)
    end
    for _, p in ipairs(w._points) do
        local rel = p[2] or UIParent
        local r = Layout.Rect(rel)
        local rx = p[3]:find("LEFT") and r.l or (p[3]:find("RIGHT") and r.r or (r.l + r.r) / 2)
        local ry = p[3]:find("TOP") and r.t or (p[3]:find("BOTTOM") and r.b or (r.t + r.b) / 2)
        rx, ry = rx + p[4], ry - p[5]
        if p[1]:find("LEFT") then x1 = rx elseif p[1]:find("RIGHT") then x2 = rx else cx = cx or rx end
        if p[1]:find("TOP") then y1 = ry elseif p[1]:find("BOTTOM") then y2 = ry else cy = cy or ry end
    end
    if widthOnly then return x1 and x2 and x2 - x1 or nil end
    local nw, nh = Layout.Natural(w)
    local width, height = w._w and w._w > 0 and w._w or nw, w._h or nh
    if x1 and x2 then width = x2 - x1 elseif x2 then x1 = x2 - width elseif not x1 then x1 = (cx or 0) - width / 2 end
    if y1 and y2 then height = y2 - y1 elseif y2 then y1 = y2 - height elseif not y1 then y1 = (cy or 0) - height / 2 end
    busy[w] = nil
    memo[w] = { l = x1, t = y1, r = x1 + width, b = y1 + height }
    return memo[w]
end

-- OnSizeChanged ausloesen, bis sich nichts mehr aendert
function Layout.Flush()
    for _ = 1, 12 do
        local again = false
        for _, f in ipairs(Layout.Stub.frames) do
            if f._scripts.OnSizeChanged and f:IsVisible() then
                local w, h = f:GetWidth(), f:GetHeight()
                if math.abs((f._lw or -1) - w) > 0.01 or math.abs((f._lh or -1) - h) > 0.01 then
                    f._lw, f._lh, again = w, h, true
                    f._scripts.OnSizeChanged(f, w, h)
                end
            end
        end
        if not again then return true end
    end
    return false
end

local function Below(w, root)
    while w do if w == root then return true end w = w._parent end
    return false
end
local function Clip(w)
    local c = w._parent
    local r
    while c do
        if c._child or c._scrollBox then
            local s = Layout.Rect(c)
            r = r and { l = math.max(r.l, s.l), t = math.max(r.t, s.t), r = math.min(r.r, s.r), b = math.min(r.b, s.b) } or s
        end
        c = c._parent
    end
    return r
end

-- Wo die Schrift wirklich steht (nicht der ganze Rahmen)
function Layout.Ink(w)
    local r = Layout.Rect(w)
    local size = w._font
    local tw = select(1, Layout.Natural(w))
    local box = r.r - r.l
    local cut = tw > box + 0.6 and box > 0.1
    tw = math.min(tw, box)
    local l = r.l
    local j = w._justify or "CENTER"
    if j == "RIGHT" then l = r.r - tw elseif j == "CENTER" then l = (r.l + r.r) / 2 - tw / 2 end
    local mid = (r.t + r.b) / 2
    local h = r.b - r.t
    if w._h then h = math.min(h, select(2, Layout.Natural(w))) end
    return { l = l, r = l + tw, t = mid - h / 2, b = mid + h / 2, cut = cut, size = size }
end

local STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }

-- Meldet Texte, die sich ueberlappen, abgeschnitten sind oder hinausragen.
-- names = nur Teile unter diesen Rahmen pruefen
function Layout.Problems(root)
    local out, texts = {}, {}
    local win = Layout.Rect(root)
    for _, f in ipairs(Layout.Stub.frames) do
        if f._kind == "FontString" and f._text ~= "" and Below(f, root) and f:IsVisible() then
            local i = Layout.Ink(f)
            local clip = Clip(f)
            local seen = not clip or (i.b > clip.t + 2 and i.t < clip.b - 2)
            texts[#texts + 1] = { f = f, i = i, strata = f:GetFrameStrata() }
            if clip then i.t, i.b = math.max(i.t, clip.t), math.min(i.b, clip.b) end
            if i.cut then out[#out + 1] = { kind = "gekuerzt", text = Plain(f._text) } end
            if seen and (i.l < win.l - 0.5 or i.r > win.r + 0.5 or (not clip and (i.t < win.t - 1 or i.b > win.b + 1))) then
                out[#out + 1] = { kind = "ausserhalb", text = Plain(f._text) }
            end
        end
    end
    for a = 1, #texts do
        for b = a + 1, #texts do
            local x, y = texts[a], texts[b]
            local i, j = x.i, y.i
            if x.strata == y.strata and math.min(i.r, j.r) - math.max(i.l, j.l) > 1 and math.min(i.b, j.b) - math.max(i.t, j.t) > 2.5 then
                out[#out + 1] = { kind = "ueberlappt", text = Plain(x.f._text) .. " / " .. Plain(y.f._text) }
            end
        end
    end
    return out
end

-- Zeichenliste fuer ein Bild (Text, eine Zeile je Element)
function Layout.Dump(root, path)
    local LAYER = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4 }
    local frames = {}
    local function depth(f) local d = 0 while f do d = d + 1 f = f._parent end return d end
    for _, f in ipairs(Layout.Stub.frames) do
        if f._isFrame and Below(f, root) and f:IsVisible() then
            frames[#frames + 1] = { f = f, s = STRATA[f:GetFrameStrata()] or 3, d = depth(f) }
        end
    end
    table.sort(frames, function(a, b)
        if a.s ~= b.s then return a.s < b.s end
        if a.d ~= b.d then return a.d < b.d end
        return a.f._order < b.f._order
    end)
    local win = Layout.Rect(root)
    local out = assert(io.open(path, "w"))
    local function col(c) return ("%.3f,%.3f,%.3f,%.3f"):format(c[1] or c.r or 1, c[2] or c.g or 1, c[3] or c.b or 1, c[4] or c.a or 1) end
    local function put(kind, r, clip, ...)
        local c = clip or win
        out:write(table.concat({ kind, ("%.2f"):format(r.l - win.l), ("%.2f"):format(r.t - win.t), ("%.2f"):format(r.r - r.l), ("%.2f"):format(r.b - r.t),
            ("%.2f"):format(c.l - win.l), ("%.2f"):format(c.t - win.t), ("%.2f"):format(c.r - c.l), ("%.2f"):format(c.b - c.t), ... }, "\t"), "\n")
    end
    out:write(("size\t%.0f\t%.0f\n"):format(win.r - win.l, win.b - win.t))
    for _, e in ipairs(frames) do
        local f = e.f
        local r, clip = Layout.Rect(f), Clip(f)
        if f._backdrop then
            put("box", r, clip, f._backdrop.bgFile and f._bg and col(f._bg) or "0,0,0,0", f._edge and col(f._edge) or "0,0,0,0")
        end
        local regs = {}
        for _, g in ipairs(f._regions) do if g._shown and g._layer ~= "HIGHLIGHT" then regs[#regs + 1] = g end end
        table.sort(regs, function(a, b)
            local x, y = (LAYER[a._layer] or 3) * 100 + (a._sub or 0), (LAYER[b._layer] or 3) * 100 + (b._sub or 0)
            if x ~= y then return x < y end
            return a._order < b._order
        end)
        for _, g in ipairs(regs) do
            if g._kind == "FontString" then
                if g._text ~= "" then
                    local i = Layout.Ink(g)
                    put("text", i, clip, tostring(g._font), col(g._color), i.cut and "1" or "0", (g._text:gsub("\n", " ")), (g._nowrap or #Lines(g._text, g._font, i.r - i.l + 1) < 2) and "1" or "0")
                end
            elseif g._kind == "Line" then
                if g._a and g._b then
                    local pr = Layout.Rect(g._a[2])
                    out:write(("line\t%.2f\t%.2f\t%.2f\t%.2f\t%s\n"):format(pr.l + g._a[3] - win.l, pr.b - g._a[4] - win.t, pr.l + g._b[3] - win.l, pr.b - g._b[4] - win.t, col(g._fill or { 1, 1, 1, 1 })))
                end
            else
                local gr = Layout.Rect(g)
                if g._grad then put("grad", gr, clip, g._grad[1], col(g._grad[2]), col(g._grad[3]))
                elseif g._fill then put("fill", gr, clip, col(g._fill), tostring(g._alpha or 1))
                elseif g._tex then put("icon", gr, clip, (tostring(g._tex):gsub("\\", "/")), g._tint and col(g._tint) or "1,1,1,1") end
            end
        end
    end
    out:close()
end

return Layout
