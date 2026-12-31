--[[
    Grindkeep - CharUI.lua (seit 1.14.0)

    Gemeinsame Bausteine der Bereiche "PvP" (PvPUI.lua) und "Berufe"
    (BerufeUI.lua): Seite mit eigener Leiste, Tafeln, Kacheln, Tabellen
    und kleine Dialoge im Hauptfenster.

    Eine Seite sagt, wie hoch sie mindestens sein muss. Ist das Fenster
    niedriger, laesst sie sich mit dem Mausrad oder dem Balken rechts
    verschieben, statt unten abgeschnitten zu werden.
]]

local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local KUI = _G.GrindkeepKasseUI
if not (Theme and KUI and KUI._H) then return end
local H = KUI._H
local Text, Tooltip = H.Text, H.Tooltip

local Kit = {}
_G.GrindkeepCharUI = Kit

Kit.GAP = H.GAP
Kit.CARD_H = 82
Kit.HEAD_H = 16
Kit.GREEN = H.GREEN
Kit.RED = { 0.94, 0.44, 0.37, 1 }
Kit.PAD = 10

function Kit.Orange() return Theme.Color("barTop") end

-- Volle Breite eines Textes, auch wenn er gerade gekuerzt dargestellt wird
local function TextWidth(fs)
    return tonumber(fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()) or tonumber(fs:GetStringWidth()) or 0
end
Kit.TextWidth = TextWidth

-- Ersten Text nehmen, der passt; sonst den letzten
function Kit.Fit(fs, width, ...)
    local n = select("#", ...)
    for i = 1, n do
        fs:SetText((select(i, ...)))
        if TextWidth(fs) <= width then return i end
    end
    return n
end

local function Label(parent, template, color, justify)
    local fs = Text(parent, template, color)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end
Kit.Label = Label

-- "22g 02s", unter 1 Silber mit Muenzsymbol. signed = mit Vorzeichen
function Kit.Money(copper, signed)
    if not copper then return "-" end
    local a = math.abs(copper)
    local sign = signed and copper >= 0.5 and "+" or (copper <= -0.5 and "-" or "")
    if a < 100 then return sign .. H.Coins(a) end
    a = math.floor(a / 100 + 0.5)
    local gold, silver = math.floor(a / 100), a % 100
    local g, s = "|cffffd08ag|r", "|cffa8a39cs|r"
    if gold == 0 then return sign .. silver .. s end
    if gold >= 1000 then return sign .. H.Thousands(gold) .. g end
    return string.format("%s%s%s %02d%s", sign, H.Thousands(gold), g, silver, s)
end

function Kit.Number(n) return H.Thousands(math.floor((n or 0) + 0.5)) end
function Kit.SignedNumber(n)
    n = math.floor((n or 0) + 0.5)
    if n > 0 then return "+" .. H.Thousands(n) end
    if n < 0 then return "-" .. H.Thousands(-n) end
    return "0"
end

function Kit.Duration(sec)
    if not sec then return "-" end
    sec = math.floor(sec + 0.5)
    if sec >= 3600 then return string.format("%d:%02d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60) end
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- "1 T. 1 Std.", "9 Std.", "12 Min."; short = "1 T."
function Kit.TimeLeft(sec, short)
    if sec <= 0 then return L["BERUFE_READY"] end
    local min = math.max(1, math.ceil(sec / 60))
    if min < 60 then return string.format(L["CHAR_TIME_M"], min) end
    local h = math.floor(min / 60 + 0.5)
    if h < 24 then return string.format(L["CHAR_TIME_H"], h) end
    if short then return string.format(L["CHAR_TIME_D"], math.floor(h / 24)) end
    return string.format(L["CHAR_TIME_DH"], math.floor(h / 24), h % 24)
end

-- "Heute 20:15", "Di 22.12."; nach Mitternacht immer das echte Datum
function Kit.When(t, withTime)
    local today = _G.GrindkeepTag.Word(t) == 0
    local day = today and L["KASSE_TODAY"] or (H.WeekdayShort(t) .. " " .. date(L["CHAR_DATE"], t))
    if today or withTime then return day .. " " .. date("%H:%M", t) end
    return day
end

-- ---------- Balken ----------
function Kit.Bar(parent, height)
    local b = CreateFrame("Frame", nil, parent)
    b:SetHeight(height or 6)
    b.isBar = true
    b.track = b:CreateTexture(nil, "BACKGROUND")
    b.track:SetAllPoints()
    b.track:SetColorTexture(1, 1, 1, 0.1)
    b.fill = b:CreateTexture(nil, "ARTWORK")
    b.fill:SetPoint("TOPLEFT")
    b.fill:SetPoint("BOTTOMLEFT")
    function b:SetShare(width, share)
        self:SetWidth(width)
        local w = width * math.max(0, math.min(1, share or 0))
        self.share = share
        self.fill:SetShown(w >= 1)
        if w >= 1 then
            self.fill:SetWidth(w)
            Theme.Gradient(self.fill, "HORIZONTAL", Theme.Color("barBottom"), Kit.Orange())
        end
    end
    return b
end

-- ---------- Tafel mit Ueberschrift, Hinweis rechts und Fusszeile ----------
function Kit.Panel(parent, titleKey)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    Theme.Skin(p, "panel")
    p.title = Label(p, "GameFontNormal", "text")
    p.title:SetPoint("TOPLEFT", Kit.PAD, -8)
    if titleKey then p.title:SetText(L[titleKey]) end
    p.note = Label(p, "GameFontDisableSmall", "textDim", "RIGHT")
    p.note:SetPoint("TOPRIGHT", -Kit.PAD, -10)
    p.foot = Label(p, "GameFontDisableSmall", "textDim")
    p.foot:SetPoint("BOTTOMLEFT", Kit.PAD, 7)
    -- Lage im Verhaeltnis zur Seite; merkt sich die Masse fuer das Fuellen
    function p:Place(x, y, w, h)
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", self:GetParent(), "TOPLEFT", x, -y)
        self:SetSize(w, h)
        self.w, self.h = w, h
        self.inner = w - Kit.PAD * 2
        self.foot:SetWidth(self.inner)
    end
    -- Hinweis nur zeigen, wenn neben der Ueberschrift Platz ist
    function p:SetNote(...)
        Kit.Fit(self.note, self.inner - TextWidth(self.title) - 14, ...)
        self.note:SetShown(TextWidth(self.note) <= self.inner - TextWidth(self.title) - 14)
    end
    -- Fusszeile: erste passende Fassung
    function p:SetFoot(...)
        Kit.Fit(self.foot, self.inner, ...)
    end
    return p
end

-- ---------- Kachel ----------
function Kit.Card(parent)
    local c = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    Theme.Skin(c, "card")
    c.label = Label(c, "GameFontDisableSmall", "textDim")
    c.label:SetPoint("TOPLEFT", Kit.PAD, -9)
    c.value = Label(c, "GameFontHighlightLarge", "text")
    c.value:SetPoint("TOPLEFT", Kit.PAD, -29)
    c.sub = Label(c, "GameFontDisableSmall", "textDim")
    c.sub:SetPoint("TOPLEFT", Kit.PAD, -54)
    c.bar = Kit.Bar(c, 3)
    c.bar:SetPoint("BOTTOMLEFT", Kit.PAD, 7)
    Tooltip(c, function(self) return self.tip end)
    -- e: { label, value = Text oder { lang, kurz }, color, sub = ebenso, subColor, share, warn, tip }
    function c:Fill(e)
        local w = self.w - Kit.PAD * 2
        self.label:SetWidth(w)
        self.label:SetText(e.label)
        self.value:SetWidth(w)
        self.sub:SetWidth(w)
        Kit.Fit(self.value, w, unpack(type(e.value) == "table" and e.value or { e.value }))
        Kit.Fit(self.sub, w, unpack(type(e.sub) == "table" and e.sub or { e.sub or "" }))
        self.value:SetTextColor(unpack(e.color or Theme.Color("text")))
        self.sub:SetTextColor(unpack(e.subColor or Theme.Color("textDim")))
        self.bar:SetShown(e.share ~= nil)
        if e.share then self.bar:SetShare(w, e.share) end
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(unpack(e.warn and Theme.Accent() or Theme.Color("card.border")))
        end
        self.tip = e.tip
    end
    return c
end

-- Kacheln einer Reihe verteilen; weights = Breiten im Verhaeltnis zueinander
function Kit.SpreadCards(cards, y, width, weights)
    local sum = 0
    for i = 1, #cards do sum = sum + (weights and weights[i] or 1) end
    local x, unit = 0, (width - Kit.GAP * (#cards - 1)) / sum
    for i, c in ipairs(cards) do
        c.w = unit * (weights and weights[i] or 1)
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", c:GetParent(), "TOPLEFT", x, -y)
        c:SetSize(c.w, Kit.CARD_H)
        x = x + c.w + Kit.GAP
    end
end

-- ---------- Tabelle ----------
-- cols: { key, title (Schluessel), w = feste Breite oder flex = Anteil am Rest,
--         align, from = erst ab dieser Tabellenbreite zeigen, bar = true, icon = true, pad }
-- Passen nicht alle Zeilen hinein, blaettert das Mausrad ueber der Tafel.
function Kit.Table(page, panel, cols)
    local t = { cols = cols, rows = {}, offset = 0, list = {} }
    t.head = CreateFrame("Frame", nil, panel)
    t.head:SetHeight(Kit.HEAD_H)
    t.titles = {}
    for _, col in ipairs(cols) do
        local fs = Label(t.head, "GameFontDisableSmall", "textDim", col.align)
        fs:SetText(col.title and L[col.title] or "")
        t.titles[col.key] = fs
    end

    local function Columns(width)
        local x, rest, flex, out = 0, width, 0, {}
        for _, col in ipairs(cols) do
            if not col.from or width >= col.from then
                out[#out + 1] = { col = col }
                rest = rest - (col.w or 0) - (col.pad or 0)
                flex = flex + (col.flex or 0)
            end
        end
        for _, c in ipairs(out) do
            x = x + (c.col.pad or 0)
            c.x, c.w = x, c.col.w or math.max(20, rest * c.col.flex / flex)
            x = x + c.w
        end
        return out
    end

    local function NewRow()
        local r = CreateFrame("Button", nil, panel)
        r.sel = r:CreateTexture(nil, "BACKGROUND")
        r.sel:SetAllPoints()
        Theme.Tint(r.sel, "rowSelect")
        r.sel:Hide()
        r.line = r:CreateTexture(nil, "BORDER")
        r.line:SetHeight(1)
        r.line:SetPoint("BOTTOMLEFT")
        r.line:SetPoint("BOTTOMRIGHT")
        r.line:SetColorTexture(1, 1, 1, 0.05)
        r.cells = {}
        for _, col in ipairs(cols) do
            if col.bar then
                r.cells[col.key] = Kit.Bar(r, 6)
            else
                r.cells[col.key] = Label(r, "GameFontHighlightSmall", "text", col.align)
            end
            if col.icon then
                r.icon = r:CreateTexture(nil, "ARTWORK")
                r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                H.Decorate(r, r.icon)
            end
        end
        if t.onClick then r:SetScript("OnClick", function(self) if self.entry then t.onClick(self.entry) end end) end
        Tooltip(r, function(self) return self.tip end)
        -- Text (oder Anteil bei Balken) einer Spalte setzen
        function r:Set(key, value, color)
            local cell = self.cells[key]
            if not cell or not cell.w then return end
            if cell.isBar then
                cell:SetShown(value ~= nil)
                if value then cell:SetShare(cell.w, value) end
            else
                cell:SetText(value or "")
                cell:SetTextColor(unpack(color or Theme.Color("text")))
            end
        end
        function r:SetIcon(texture, quality)
            self.icon:SetTexture(texture)
            H.SetDecor(self, 0, 0, quality)
        end
        if _G.GrindkeepStyle then _G.GrindkeepStyle.ApplyToFrame(r) end
        return r
    end

    -- top = Abstand zur Oberkante der Tafel, bottom = ebenso unten
    function t:Fill(list, top, bottom, rowH, fn)
        self.list, self.last = list, { top, bottom, rowH, fn }
        local width = panel.inner
        local columns = Columns(width)
        self.head:ClearAllPoints()
        self.head:SetPoint("TOPLEFT", panel, "TOPLEFT", Kit.PAD, -top)
        self.head:SetWidth(width)
        for _, fs in pairs(self.titles) do fs:Hide() end
        for _, c in ipairs(columns) do
            local fs = self.titles[c.col.key]
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", self.head, "LEFT", c.x, 0)
            fs:SetWidth(c.w)
            fs:Show()
        end
        self.fits = math.max(1, math.floor((panel.h - top - Kit.HEAD_H - bottom) / rowH + 0.001))
        self.offset = math.max(0, math.min(self.offset, #list - self.fits))
        local n = math.min(self.fits, #list - self.offset)
        for i = 1, math.max(n, #self.rows) do
            local r = self.rows[i]
            if i <= n then
                if not r then r = NewRow() self.rows[i] = r end
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", panel, "TOPLEFT", Kit.PAD, -top - Kit.HEAD_H - (i - 1) * rowH)
                r:SetSize(width, rowH)
                for _, cell in pairs(r.cells) do cell.w = nil cell:Hide() end
                for _, c in ipairs(columns) do
                    local cell, x, w = r.cells[c.col.key], c.x, c.w
                    if c.col.icon then
                        local size = math.min(18, rowH - 4)
                        r.icon:SetSize(size, size)
                        r.icon:ClearAllPoints()
                        r.icon:SetPoint("LEFT", r, "LEFT", x + 1, 0)
                        x, w = x + 26, w - 26
                    end
                    cell:ClearAllPoints()
                    cell:SetPoint("LEFT", r, "LEFT", x, 0)
                    cell.w, cell.x = w, x
                    cell:SetWidth(w)
                    cell:Show()
                end
                r.entry, r.tip = list[self.offset + i], nil
                r.sel:Hide()
                fn(r, r.entry, self.offset + i)
                r:Show()
            elseif r then
                r:Hide()
            end
        end
        return n
    end
    function t:Scroll(delta)
        if not self.last then return false end
        local new = math.max(0, math.min(self.offset - delta, #self.list - (self.fits or 1)))
        if new == self.offset then return false end
        self.offset = new
        self:Fill(self.list, unpack(self.last))
        if self.onScroll then self.onScroll() end
        return true
    end
    -- "7 von 69, Mausrad blaettert", nur wenn nicht alles zu sehen ist
    function t:Hint()
        if #self.list <= (self.fits or 0) then return "" end
        return string.format(L["CHAR_SCROLL"], self.offset + 1, self.offset + self.fits, #self.list)
    end
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        if not t:Scroll(delta) then page:Wheel(delta) end
    end)
    return t
end

-- ---------- Knopf ----------
function Kit.Button(parent, text, onClick)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    Theme.Skin(b, "button")
    b:SetHeight(22)
    b.hover = b:CreateTexture(nil, "BACKGROUND")
    b.hover:SetAllPoints()
    Theme.Tint(b.hover, "rowHover")
    b.hover:Hide()
    b.label = Label(b, "GameFontHighlightSmall", "text", "CENTER")
    b.label:SetPoint("CENTER")
    function b:SetLabel(s, min)
        self.label:SetText(s)
        self:SetWidth(math.max(min or 24, TextWidth(self.label) + 18))
    end
    b:SetLabel(text)
    b:SetScript("OnEnter", function(self) self.hover:Show() end)
    b:SetScript("OnLeave", function(self) self.hover:Hide() end)
    b:SetScript("OnClick", onClick)
    return b
end

-- ---------- Seite ----------
-- layout(width, height, compact) zeichnet alles und gibt die noetige Mindesthoehe
-- zurueck; ist sie groesser als height, wird die Seite verschiebbar.
function Kit.Page(name, layout, layoutBar)
    local frame = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    frame:SetSize(794, 400)
    frame:SetPoint("CENTER")
    frame:Hide()
    local page = { frame = frame, offset = 0 }
    page.bar = CreateFrame("Frame", nil, frame)
    page.bar:SetHeight(28)
    page.bar:SetPoint("TOPLEFT")
    page.bar:SetPoint("TOPRIGHT")
    page.bar:Hide()
    local scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT")
    scroll:SetPoint("BOTTOMRIGHT")
    page.canvas = CreateFrame("Frame", nil, scroll)
    page.canvas:SetSize(794, 400)
    scroll:SetScrollChild(page.canvas)
    page.scroll = scroll

    local track = CreateFrame("Frame", nil, frame)
    track:SetPoint("TOPRIGHT")
    track:SetPoint("BOTTOMRIGHT")
    track:SetWidth(5)
    track.bg = track:CreateTexture(nil, "BACKGROUND")
    track.bg:SetAllPoints()
    track.bg:SetColorTexture(1, 1, 1, 0.05)
    track:Hide()
    local thumb = CreateFrame("Button", nil, track)
    thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
    thumb.tex:SetAllPoints()
    Theme.Tint(thumb.tex, "accent")
    page.track = track

    function page:SetOffset(v)
        local range = math.max(0, (self.need or 0) - (self.h or 0))
        self.offset = math.max(0, math.min(v, range))
        scroll:SetVerticalScroll(self.offset)
        if range > 0 then
            local size = math.max(24, self.h * self.h / self.need)
            thumb:ClearAllPoints()
            thumb:SetPoint("TOPRIGHT", track, "TOPRIGHT", 0, -(self.h - size) * self.offset / range)
            thumb:SetSize(5, size)
            self.perPixel = range / math.max(1, self.h - size)
        end
    end
    function page:Wheel(delta) self:SetOffset(self.offset - delta * 40) end
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta) page:Wheel(delta) end)

    local function CursorY()
        local _, y = GetCursorPosition()
        return (tonumber(y) or 0) / (tonumber(frame:GetEffectiveScale()) or 1)
    end
    thumb:SetScript("OnMouseDown", function(self)
        local from, start = CursorY(), page.offset
        self:SetScript("OnUpdate", function() page:SetOffset(start + (from - CursorY()) * (page.perPixel or 1)) end)
    end)
    local function Drop(self) self:SetScript("OnUpdate", nil) end
    thumb:SetScript("OnMouseUp", Drop)
    thumb:SetScript("OnHide", Drop)

    function page:Refresh()
        if not frame:IsShown() then return end
        local w, h = tonumber(frame:GetWidth()) or 0, tonumber(frame:GetHeight()) or 0
        if w < 50 or h < 20 then return end
        self.h = h
        if layoutBar then layoutBar(tonumber(self.bar:GetWidth()) or 0) end
        -- Hoehe bestimmen, bei Bedarf rechts Platz fuer den Balken lassen
        local need = layout(w, h)
        local over = need > h + 0.5
        if over then need = layout(w - 11, need) end
        self.need = need
        self.canvas:SetSize(over and w - 11 or w, math.max(need, h))
        track:SetShown(over)
        self:SetOffset(self.offset)
    end
    function page:SetBarShown(on) self.bar:SetShown(on and true or false) end

    local embedded = false
    function page.Embed(parent, barParent)
        if embedded then return frame end
        embedded = true
        _G.GrindkeepStyle.EmbedFrame(frame, parent)
        if barParent then
            page.bar:SetParent(barParent)
            page.bar:ClearAllPoints()
            page.bar:SetPoint("TOPLEFT", barParent, "TOPLEFT", 0, 0)
            page.bar:SetPoint("BOTTOMRIGHT", barParent, "BOTTOMRIGHT", 0, 0)
            pcall(_G.GrindkeepStyle.ApplyToFrame, page.bar)
        end
        return frame
    end
    local function Again() page:Refresh() end
    frame:SetScript("OnShow", Again)
    frame:SetScript("OnSizeChanged", Again)
    Theme.OnChange(Again)

    -- Haeufige Ereignisse (Taschen, Ehre) hoechstens einmal je halbe Sekunde zeichnen
    local waiting = false
    function page.Later()
        if waiting or not frame:IsShown() then return end
        waiting = true
        local function run() waiting = false page:Refresh() end
        if C_Timer and C_Timer.After then C_Timer.After(0.5, run) else run() end
    end
    return page
end

-- Umschalter "dieser Charakter / Alle Charaktere" rechts in der Leiste
function Kit.Scope(bar, get, set)
    local seg
    seg = H.MakeSegments(bar, { { key = "me", label = L["KASSE_ME"] }, { key = "all", label = L["KASSE_ALL_CHARS"] } }, set)
    seg:SetPoint("RIGHT", bar, "RIGHT", -2, 0)
    local label = Label(bar, "GameFontHighlightSmall", "textDim", "RIGHT")
    label:SetText(L["KASSE_FOR"])
    label:SetPoint("RIGHT", seg, "LEFT", -8, 0)
    -- used = Breite, die links schon belegt ist
    function seg:Fit(width, used)
        local name = _G.GrindkeepKasse and _G.GrindkeepKasse.PlayerName() or L["KASSE_ME"]
        self:SetLabel("me", name:match("^%S+") or name)
        self:SetLabel("all", L["KASSE_ALL_CHARS"])
        local w = tonumber(self:GetWidth()) or 0
        if used + w + 12 > width then
            self:SetLabel("all", L["KASSE_ALL_SHORT"])
            w = tonumber(self:GetWidth()) or 0
        end
        label:SetShown(used + w + 12 + TextWidth(label) + 8 <= width)
        self:SetActive(get())
        return w
    end
    return seg
end

-- ---------- Kleiner Dialog im Hauptfenster ----------
-- Bewusst kein StaticPopup: das wuerde Blizzards Fenster mitbenutzen.
-- Ein Eingabefeld mit Fokus faengt alle Tasten ab. Deshalb schliesst der
-- Beginn eines Kampfes die Dialoge, und im Kampf nimmt keiner den Fokus.
local dialogs = {}
local combat = CreateFrame("Frame")
combat:SetScript("OnEvent", function()
    for _, f in ipairs(dialogs) do
        if f:IsShown() then
            if f.OnCombat then f.OnCombat() end
            f:Hide()
        end
    end
end)
pcall(combat.RegisterEvent, combat, "PLAYER_REGEN_DISABLED")
function Kit.Focus(edit)
    if type(_G.InCombatLockdown) == "function" and InCombatLockdown() then return end
    edit:SetFocus()
end

function Kit.Dialog(parent, titleKey, width, height)
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    f:SetSize(width, height)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    Theme.Skin(f, "window")
    f.shade = f:CreateTexture(nil, "BACKGROUND", nil, -8)
    f.shade:SetAllPoints()
    f.shade:SetColorTexture(0.05, 0.054, 0.066, 1) -- deckend, damit die Seite nicht durchscheint
    f.title = Label(f, "GameFontNormal", "text")
    f.title:SetPoint("TOPLEFT", 16, -14)
    f.title:SetText(L[titleKey])
    f:Hide()
    dialogs[#dialogs + 1] = f
    return f
end

function Kit.Input(parent, width, numeric)
    local e = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    Theme.Skin(e, "input")
    e:SetSize(width, 22)
    e:SetFontObject(_G.GameFontHighlightSmall)
    e:SetTextInsets(6, 6, 0, 0)
    e:SetAutoFocus(false)
    if numeric then e:SetMaxLetters(9) end
    return e
end

-- Fenster zum Kopieren eines Textes (Strg+C)
local copy
function Kit.ShowCopy(parent, text)
    if not copy then
        copy = Kit.Dialog(parent, "CHAR_COPY_TITLE", 380, 260)
        copy.box = CreateFrame("Frame", nil, copy, "BackdropTemplate")
        Theme.Skin(copy.box, "input")
        copy.box:SetPoint("TOPLEFT", 16, -38)
        copy.box:SetPoint("BOTTOMRIGHT", -16, 46)
        local scroll = CreateFrame("ScrollFrame", nil, copy.box)
        scroll:SetPoint("TOPLEFT", 6, -6)
        scroll:SetPoint("BOTTOMRIGHT", -6, 6)
        copy.edit = CreateFrame("EditBox", nil, scroll)
        copy.edit:SetMultiLine(true)
        copy.edit:SetAutoFocus(false)
        copy.edit:SetMaxLetters(0)
        copy.edit:SetFontObject(_G.GameFontHighlightSmall)
        copy.edit:SetWidth(336)
        copy.edit:SetScript("OnEscapePressed", function() copy:Hide() end)
        scroll:SetScrollChild(copy.edit)
        scroll:EnableMouseWheel(true)
        scroll:SetScript("OnMouseWheel", function(self, delta)
            local max = tonumber(self:GetVerticalScrollRange()) or 0
            self:SetVerticalScroll(math.max(0, math.min(max, (tonumber(self:GetVerticalScroll()) or 0) - delta * 30)))
        end)
        copy.close = Kit.Button(copy, L["CHAR_CLOSE"], function() copy:Hide() end)
        copy.close:SetPoint("BOTTOMRIGHT", -16, 14)
        if _G.GrindkeepStyle then _G.GrindkeepStyle.ApplyToFrame(copy) end
    end
    copy:SetParent(parent)
    copy:ClearAllPoints()
    copy:SetPoint("CENTER")
    copy.edit:SetText(text or "")
    copy:Show()
    Kit.Focus(copy.edit)
    copy.edit:HighlightText()
    return copy
end
