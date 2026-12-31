--[[
    Grindkeep - PvPUI.lua (seit 1.14.0)

    Bereich "PvP" im Hauptfenster (Daten: PvP.lua), zwei Ansichten:
    - Uebersicht: Ehre, Rang, Woche, Ehre pro Stunde, Marken, Sparziel,
      Kills und Tode pro Tag, Vergleich mit der Vorwoche
    - Schlachtfelder: Siegquoten, Tageszeit, Gruppe, Serien, Verlauf
]]

local DB = _G.GrindkeepDatabase
local L = _G.GrindkeepLocale
local Theme = _G.GrindkeepTheme
local PvP = _G.GrindkeepPvP
local KUI = _G.GrindkeepKasseUI
local Kit = _G.GrindkeepCharUI
if not (PvP and Kit and KUI and KUI._H) then return end
local H = KUI._H
local Label, GAP, PAD = Kit.Label, Kit.GAP, Kit.PAD
local GREEN, RED = Kit.GREEN, Kit.RED
local Number, Signed = Kit.Number, Kit.SignedNumber

local KILL_BG, KILL_WORLD = { 0.94, 0.44, 0.165, 1 }, { 1, 0.85, 0.64, 1 }
local DEATH_BG, DEATH_WORLD = { 0.545, 0.56, 0.588, 1 }, { 0.353, 0.37, 0.4, 1 }

local function Dim() return Theme.Color("textDim") end

local view, period, scope
local function LoadView() -- noch einmal bei ADDON_LOADED, siehe UI.ApplySavedSettings
    view = DB.GetSetting("pvpView") == "bgs" and "bgs" or "overview"
    period = DB.GetSetting("pvpPeriod")
    if period ~= "7" and period ~= "all" then period = "30" end
    scope = DB.GetSetting("pvpScope") == "all" and "all" or "me"
end
LoadView()

local page
local LayoutOverview, LayoutBGs -- Vorwaertsdeklaration

-- ============================================================
-- Leiste
-- ============================================================
local viewSeg, periodSeg, scopeSeg
local function LayoutBar(width)
    viewSeg:SetActive(view)
    periodSeg:SetActive(period)
    periodSeg:SetShown(view == "bgs")
    local used = 2 + (tonumber(viewSeg:GetWidth()) or 0)
    if view == "bgs" then used = used + 14 + (tonumber(periodSeg:GetWidth()) or 0) end
    scopeSeg:Fit(width, used)
end

page = Kit.Page("GrindkeepPvPFrame", function(w, h)
    if view == "bgs" then return LayoutBGs(w, h) end
    return LayoutOverview(w, h)
end, LayoutBar)
local canvas = page.canvas

local overview = CreateFrame("Frame", nil, canvas)
overview:SetAllPoints(canvas)
local fields = CreateFrame("Frame", nil, canvas)
fields:SetAllPoints(canvas)
fields:Hide()

local function Setter(key, apply)
    return function(value)
        apply(value)
        DB.SetSetting(key, value)
        page.offset = 0
        page:Refresh()
    end
end
viewSeg = H.MakeSegments(page.bar, { { key = "overview", label = L["PVP_VIEW_OVERVIEW"] }, { key = "bgs", label = L["PVP_VIEW_BGS"] } },
    Setter("pvpView", function(v) view = v end))
viewSeg:SetPoint("LEFT", page.bar, "LEFT", 2, 0)
periodSeg = H.MakeSegments(page.bar, { { key = "7", label = L["UI_PERIOD_7"] }, { key = "30", label = L["UI_PERIOD_30"] }, { key = "all", label = L["UI_PERIOD_ALL"] } },
    Setter("pvpPeriod", function(v) period = v end))
periodSeg:SetPoint("LEFT", viewSeg, "RIGHT", 14, 0)
scopeSeg = Kit.Scope(page.bar, function() return scope end, Setter("pvpScope", function(v) scope = v end))

-- ============================================================
-- Uebersicht
-- ============================================================
local cards = {}
for i = 1, 4 do cards[i] = Kit.Card(overview) end

local function OthersTip(tip, key)
    local me = PvP.CharKey()
    local lines = {}
    for k, c in pairs(PvP._CharsFor("all")) do
        if k ~= me and c.have and c.have[key] then
            lines[#lines + 1] = string.format("%s: %s", (c.name or "?"):match("^%S+") or "?", Number(c.have[key]))
        end
    end
    table.sort(lines)
    if #lines > 0 then
        tip[#tip + 1] = L["PVP_OTHERS"]
        for i = 1, math.min(10, #lines) do tip[#tip + 1] = lines[i] end
    end
    return tip
end

local function StreakText(n)
    if n == 0 then return L["PVP_STREAK_NONE"] end
    if n > 0 then return string.format(n == 1 and L["PVP_STREAK_WIN1"] or L["PVP_STREAK_WIN"], n) end
    return string.format(n == -1 and L["PVP_STREAK_LOSS1"] or L["PVP_STREAK_LOSS"], -n)
end

local function Percent(v) return math.floor(v * 100 + 0.5) .. " %" end

local function FillCards(now, before)
    local orange = Kit.Orange()
    -- Ehre
    local honor, cap = PvP.Honor()
    local st = PvP.HonorState(honor, cap)
    local e = { label = L["PVP_HONOR"], tip = OthersTip({ L["PVP_HONOR"], L["PVP_HONOR_TIP"] }, "honor") }
    if not honor then
        e.value, e.sub = "-", L["PVP_NOT_READABLE"]
    else
        e.value = cap and { string.format(L["PVP_OF"], Number(honor), Number(cap)), Number(honor) } or Number(honor)
        e.share = cap and honor / cap or nil
        if st == 2 then e.sub, e.warn = L["PVP_FULL"], true
        elseif st == 1 then e.sub, e.warn = string.format(L["PVP_NEARLY_FULL"], Number(cap - honor)), true
        elseif cap then e.sub = string.format(L["PVP_ROOM"], Number(cap - honor)) end
        if e.warn then e.color, e.subColor = orange, orange end
    end
    cards[1]:Fill(e)
    -- Rang
    local r = PvP.Rank()
    e = { label = L["PVP_RANK"], tip = { L["PVP_RANK"] } }
    if not r.level then
        e.value, e.sub = "-", L["PVP_NOT_READABLE"]
    else
        e.value = string.format(L["PVP_RANK_N"], r.level)
        if r.maxLevel then
            e.share = math.min(1, r.level / r.maxLevel)
            e.sub = { string.format(L["PVP_RANK_SUB"], r.maxLevel), string.format(L["PVP_OF"], Number(r.level), Number(r.maxLevel)) }
            if PvP.RankState(r) == 2 then
                e.warn, e.subColor = true, orange
                e.sub = { L["PVP_RANK_FULL"], L["PVP_FULL"] }
            end
            e.tip[#e.tip + 1] = string.format(L["PVP_RANK_MAX"], r.maxLevel)
        end
        if r.earned and r.need then e.tip[#e.tip + 1] = string.format(L["PVP_RANK_NEXT"], Number(r.earned), Number(r.need)) end
    end
    cards[2]:Fill(e)
    -- Diese Woche
    local rate = PvP.Rate(now)
    local streak = PvP.Streaks(PvP.Matches(scope)).now
    cards[3]:Fill({ label = L["PVP_THIS_WEEK"],
        value = { string.format(L["PVP_WL"], now.win, now.loss), string.format(L["PVP_WL_SHORT"], now.win, now.loss) },
        sub = { (rate and string.format(L["PVP_RATE"], Percent(rate)) .. ", " or "") .. string.format(L["PVP_STREAK"], StreakText(streak)),
            rate and string.format(L["PVP_RATE"], Percent(rate)) or "" },
        tip = { L["PVP_THIS_WEEK"], string.format(L["PVP_WEEK_TIP"], now.win, now.loss, now.draw, now.left, now.unknown),
            string.format(L["PVP_STREAK"], StreakText(streak)) } })
    -- Ehre pro Stunde
    local per, old = PvP.HonorPerHour(now), before.known and PvP.HonorPerHour(before)
    e = { label = L["PVP_HONOR_HOUR"], value = per and Number(per) or "-", tip = { L["PVP_HONOR_HOUR"], L["PVP_HONOR_HOUR_TIP"] } }
    if per and old then
        e.sub = { string.format(L["PVP_TO_LAST_WEEK"], Signed(per - old)), Signed(per - old) }
        e.subColor = per >= old and GREEN or RED
    else
        e.sub = per and L["PVP_IN_BGS"] or L["PVP_NO_GAMES"]
    end
    cards[4]:Fill(e)
end

-- ---------- Marken ----------
local marks = Kit.Panel(overview, "PVP_MARKS")
local marksTable = Kit.Table(page, marks, {
    { key = "name", flex = 1, icon = true },
    { key = "bar", flex = 1, bar = true, pad = 8 },
    { key = "n", w = 66, align = "RIGHT", pad = 8 },
})
marksTable.head:Hide()
local function ItemIcon(id)
    if C_Item and C_Item.GetItemIconByID then
        local ok, icon = pcall(C_Item.GetItemIconByID, id)
        if ok and icon then return icon end
    end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end
local function FillMarks(rowH)
    local list, foot, others = PvP.Marks(), nil, 0
    marksTable:Fill(list, 28 - Kit.HEAD_H, 22, rowH, function(r, m)
        local st = PvP.MarkState(m.have, m.cap)
        local name = PvP.BGName(m.key)
        r:SetIcon(ItemIcon(m.id), 1)
        r:Set("name", name)
        r:Set("bar", m.have and m.have / m.cap or 0)
        r:Set("n", m.have and string.format(L["PVP_OF"], m.have, m.cap) or "-", st > 0 and Kit.Orange() or nil)
        r.tip = OthersTip({ name, m.capKnown and string.format(L["PVP_MARK_CAP"], m.cap) or string.format(L["PVP_MARK_CAP_GUESS"], m.cap) }, m.key)
    end)
    for _, m in ipairs(list) do
        if PvP.MarkState(m.have, m.cap) > 0 then
            if foot then others = others + 1 else
                local lost = PvP.WIN_MARKS - (m.cap - m.have)
                foot = m.have >= m.cap and string.format(L["PVP_MARK_FULL"], PvP.BGName(m.key))
                    or string.format(lost == 1 and L["PVP_MARK_LOST1"] or L["PVP_MARK_LOST"], PvP.BGName(m.key), lost)
            end
        end
    end
    if foot and others > 0 then marks:SetFoot(foot .. " " .. string.format(L["PVP_MARK_MORE"], others), foot)
    else marks:SetFoot(foot or L["PVP_MARK_OK"]) end
    marks.foot:SetTextColor(unpack(foot and Kit.Orange() or Dim()))
end

-- ---------- Sparziel ----------
local goal = Kit.Panel(overview, "PVP_GOAL")
local dialog
local GOAL_KEYS = { "honor", "av", "di", "ab", "wsg" }
local function GoalName(key, long)
    if key == "honor" then return L["PVP_HONOR"] end
    return long and string.format(L["PVP_MARKS_OF"], PvP.BGName(key)) or PvP.BGName(key)
end

local function OpenGoal()
    if not dialog then
        dialog = Kit.Dialog(page.frame, "PVP_GOAL", 330, 256)
        dialog.edits = {}
        -- Schliesst ein Kampf das Fenster, steht das Getippte beim naechsten Oeffnen wieder da
        function dialog.OnCombat()
            dialog.draft = {}
            for key, e in pairs(dialog.edits) do dialog.draft[key] = e:GetText() end
        end
        for i, key in ipairs(GOAL_KEYS) do
            local y = -40 - (i - 1) * 28
            local name = Label(dialog, "GameFontHighlightSmall", "text")
            name:SetPoint("TOPLEFT", 16, y - 4)
            name:SetText(GoalName(key, true))
            local e = Kit.Input(dialog, 90, true)
            e:SetPoint("TOPRIGHT", -16, y)
            e:SetScript("OnEscapePressed", function() dialog:Hide() end)
            e:SetScript("OnEnterPressed", function() dialog.Save() end)
            e:SetScript("OnTabPressed", function()
                e:ClearFocus()
                dialog.edits[GOAL_KEYS[i % #GOAL_KEYS + 1]]:SetFocus()
            end)
            dialog.edits[key] = e
        end
        dialog.hint = Label(dialog, "GameFontDisableSmall", "textDim")
        dialog.hint:SetPoint("BOTTOMLEFT", 16, 46)
        dialog.hint:SetWidth(298)
        dialog.hint:SetText(L["PVP_GOAL_HINT"])
        function dialog.Save()
            local g = {}
            for key, e in pairs(dialog.edits) do g[key] = e:GetText() end
            dialog:Hide()
            PvP.SetGoal(g)
        end
        dialog.save = Kit.Button(dialog, L["CHAR_SAVE"], function() dialog.Save() end)
        dialog.save:SetPoint("BOTTOMRIGHT", -16, 14)
        dialog.cancel = Kit.Button(dialog, L["CHAR_CANCEL"], function() dialog:Hide() end)
        dialog.cancel:SetPoint("RIGHT", dialog.save, "LEFT", -8, 0)
        if _G.GrindkeepStyle then _G.GrindkeepStyle.ApplyToFrame(dialog) end
    end
    local g = dialog.draft or PvP.Goal()
    dialog.draft = nil
    for key, e in pairs(dialog.edits) do e:SetText(g[key] and tostring(g[key]) or "") end
    dialog:Show()
    Kit.Focus(dialog.edits.honor)
end

goal.change = Kit.Button(goal, L["PVP_GOAL_CHANGE"], OpenGoal)
goal.change:SetPoint("TOPRIGHT", -PAD, -6)
goal.rows, goal.chips = {}, {}
for i = 1, #GOAL_KEYS do
    local r = { name = Label(goal, "GameFontHighlightSmall", "text"), value = Label(goal, "GameFontHighlightSmall", "text", "RIGHT"), bar = Kit.Bar(goal, 6) }
    goal.rows[i] = r
end
for i = 1, 2 do
    local c = CreateFrame("Frame", nil, goal, "BackdropTemplate")
    Theme.Skin(c, "button")
    c:SetHeight(22)
    c.label = Label(c, "GameFontHighlightSmall", "text", "CENTER")
    c.label:SetPoint("CENTER")
    goal.chips[i] = c
end
goal.big = Label(goal, "GameFontHighlight", "text")
goal.small = Label(goal, "GameFontDisableSmall", "textDim")

local function OneDecimal(v)
    local s = string.format("%.1f", v)
    if GetLocale and GetLocale() == "deDE" then s = s:gsub("%.", ",") end
    return s
end

local function FillGoal()
    local g = PvP.GoalState()
    local roomy = goal.h >= 176 and #g.rows <= 2
    local y = roomy and 60 or 32
    for i, c in ipairs(goal.chips) do
        local row = roomy and g.rows[i]
        c:SetShown(row and true or false)
        if row then
            c.label:SetText(GoalName(row.key, true) .. " " .. Number(row.need))
            c:SetWidth(Kit.TextWidth(c.label) + 18)
            c:ClearAllPoints()
            if i == 1 then c:SetPoint("TOPLEFT", PAD, -30) else c:SetPoint("LEFT", goal.chips[1], "RIGHT", 8, 0) end
            if i == 2 and Kit.TextWidth(goal.chips[1].label) + Kit.TextWidth(c.label) + 44 > goal.inner then c:Hide() end
        end
    end
    for i, r in ipairs(goal.rows) do
        local row = g.rows[i]
        for _, part in pairs(r) do part:SetShown(row and true or false) part:ClearAllPoints() end
        if row then
            local done = row.have and row.have >= row.need
            r.value:SetText(done and L["PVP_GOAL_DONE"] or (row.have and string.format(L["PVP_OF"], Number(row.have), Number(row.need)) or "-"))
            r.value:SetTextColor(unpack(done and GREEN or Theme.Color("text")))
            local vw = roomy and 120 or 104
            r.name:SetPoint("TOPLEFT", PAD, -y)
            r.value:SetPoint("TOPRIGHT", -PAD, -y)
            r.value:SetWidth(vw)
            if roomy then
                r.name:SetText(GoalName(row.key, true))
                r.name:SetWidth(goal.inner - vw - 8)
                r.bar:SetPoint("TOPLEFT", PAD, -y - 17)
                r.bar:SetShare(goal.inner, row.have and row.have / row.need or 0)
                y = y + 32
            else
                local nw = math.min(120, goal.inner * 0.34)
                r.name:SetText(GoalName(row.key))
                r.name:SetWidth(nw)
                r.bar:SetPoint("TOPLEFT", PAD + nw + 8, -y - 4)
                r.bar:SetShare(math.max(10, goal.inner - nw - vw - 16), row.have and row.have / row.need or 0)
                y = y + 16
            end
        end
    end
    -- Ergebnis und Begruendung
    local big, small, accent = "", { "" }, false
    if g.reason == "none" then small = { L["PVP_GOAL_NONE"], L["PVP_GOAL_NONE_SHORT"] }
    elseif g.reason == "done" then big = L["PVP_GOAL_ALL_DONE"]
    elseif g.reason == "unknown" then small = { L["PVP_NOT_READABLE"] }
    elseif g.reason == "few" then small = { string.format(L["PVP_GOAL_FEW"], PvP.MIN_DAYS), string.format(L["PVP_GOAL_FEW_SHORT"], PvP.MIN_DAYS) }
    elseif g.reason == "never" then small = { string.format(L["PVP_GOAL_NEVER"], GoalName(g.missing.key, true), g.span), string.format(L["PVP_GOAL_NEVER_SHORT"], GoalName(g.missing.key, true)) }
    else
        accent = true
        big = string.format(g.days == 1 and L["PVP_GOAL_DAY"] or L["PVP_GOAL_DAYS"], Theme.Hex("accent"), g.days, "|r")
        local s = g.slow
        local missing, rate = Number(s.need - s.have), s.rate >= 10 and Number(s.rate) or OneDecimal(s.rate)
        small = { string.format(L["PVP_GOAL_WHY"], missing, GoalName(s.key, true), g.span, rate),
            string.format(L["PVP_GOAL_WHY_SHORT"], missing, rate) }
    end
    for _, row in ipairs(g.rows) do
        if row.over then
            small = { string.format(L["PVP_GOAL_OVER"], GoalName(row.key, true), Number(row.cap)), string.format(L["PVP_GOAL_OVER_SHORT"], Number(row.cap)) }
        end
    end
    y = y + 4
    goal.big:SetText(big)
    goal.big:SetShown(big ~= "")
    goal.big:ClearAllPoints()
    goal.big:SetPoint("TOPLEFT", PAD, -y)
    if big ~= "" then y = y + 17 end
    goal.small:ClearAllPoints()
    goal.small:SetPoint("TOPLEFT", PAD, -y)
    goal.small:SetWidth(goal.inner)
    Kit.Fit(goal.small, goal.inner, unpack(small))
    goal._state, goal._accent = g, accent
end

-- Platz, den das Sparziel im engen Aufbau braucht
local function GoalHeight()
    local n = 0
    for _ in pairs(PvP.Goal()) do n = n + 1 end
    return 32 + n * 16 + 4 + 17 + 14 + 8
end

-- ---------- Kills und Tode pro Tag ----------
local chart = Kit.Panel(overview, "PVP_CHART")
chart.base = chart:CreateTexture(nil, "ARTWORK")
chart.base:SetHeight(1)
Theme.Tint(chart.base, "line")
chart.days = {}
for i = 1, 7 do
    local d = CreateFrame("Frame", nil, chart)
    d.parts = {}
    for k, color in ipairs({ KILL_BG, KILL_WORLD, DEATH_BG, DEATH_WORLD }) do
        d.parts[k] = d:CreateTexture(nil, "ARTWORK")
        d.parts[k]:SetColorTexture(unpack(color))
    end
    d.up = Label(d, "GameFontHighlightSmall", "text", "CENTER")
    d.down = Label(d, "GameFontDisableSmall", "textDim", "CENTER")
    d.day = Label(d, "GameFontDisableSmall", "textDim", "CENTER")
    H.Tooltip(d, function(self) return self.tip end)
    chart.days[i] = d
end
chart.legend = {}
for i, e in ipairs({ { "PVP_LEG_KB", KILL_BG }, { "PVP_LEG_KW", KILL_WORLD }, { "PVP_LEG_DB", DEATH_BG }, { "PVP_LEG_DW", DEATH_WORLD } }) do
    local box = chart:CreateTexture(nil, "ARTWORK")
    box:SetSize(8, 8)
    box:SetColorTexture(unpack(e[2]))
    local fs = Label(chart, "GameFontDisableSmall", "textDim")
    fs:SetText(L[e[1]])
    chart.legend[i] = { box = box, text = fs, key = e[1] }
end

local function FillChart()
    local list = PvP.Daily(scope, 7)
    -- Legende: bei wenig Platz kurze Woerter, zur Not zwei Zeilen
    local function legendWidth()
        local w = 0
        for _, e in ipairs(chart.legend) do w = w + 13 + Kit.TextWidth(e.text) + 12 end
        return w - 12
    end
    for _, e in ipairs(chart.legend) do e.text:SetText(L[e.key]) end
    if legendWidth() > chart.inner then for _, e in ipairs(chart.legend) do e.text:SetText(L[e.key .. "_S"]) end end
    local lx = PAD
    for _, e in ipairs(chart.legend) do
        e.box:ClearAllPoints()
        e.box:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", lx, 10)
        e.text:ClearAllPoints()
        e.text:SetPoint("LEFT", e.box, "RIGHT", 5, 0)
        lx = lx + 13 + Kit.TextWidth(e.text) + 12
    end
    local top, bottom = 28, 42 -- Ueberschrift; Legende und Wochentage
    local up, down = 0, 0
    for _, e in ipairs(list) do up, down = math.max(up, e.bk + e.wk), math.max(down, e.bd + e.wd) end
    local room = chart.h - top - bottom - 28 -- je 14 fuer die Zahlen oben und unten
    local unit = up + down > 0 and room / (up + down) or 0
    local baseY = top + 14 + (up + down > 0 and up * unit or room * 0.6)
    chart.base:ClearAllPoints()
    chart.base:SetPoint("TOPLEFT", chart, "TOPLEFT", PAD, -baseY)
    chart.base:SetWidth(chart.inner)
    local slot = chart.inner / 7
    local bw = math.min(36, slot * 0.55)
    for i, d in ipairs(chart.days) do
        local e = list[i]
        d:ClearAllPoints()
        d:SetPoint("TOPLEFT", chart, "TOPLEFT", PAD + (i - 1) * slot, -top)
        d:SetSize(slot, chart.h - top - 24)
        local x, b = (slot - bw) / 2, baseY - top
        local function part(k, y, hgt)
            local tex = d.parts[k]
            tex:SetShown(hgt > 0)
            if hgt > 0 then
                tex:ClearAllPoints()
                tex:SetPoint("TOPLEFT", d, "TOPLEFT", x, -y)
                tex:SetSize(bw, math.max(1, hgt))
            end
        end
        local h1, h2, h3, h4 = e.bk * unit, e.wk * unit, e.bd * unit, e.wd * unit
        part(1, b - h1, h1)
        part(2, b - h1 - h2, h2 > 0 and math.max(1, h2 - 1) or 0)
        part(3, b + 2, h3)
        part(4, b + 2 + h3 + 1, h4 > 0 and math.max(1, h4 - 1) or 0)
        d.up:ClearAllPoints()
        d.up:SetPoint("BOTTOM", d, "TOPLEFT", slot / 2, -(b - h1 - h2 - 2))
        d.up:SetText(e.bk + e.wk > 0 and Number(e.bk + e.wk) or "")
        d.down:ClearAllPoints()
        d.down:SetPoint("TOP", d, "TOPLEFT", slot / 2, -(b + h3 + h4 + 4))
        d.down:SetText(e.bd + e.wd > 0 and Number(e.bd + e.wd) or "")
        d.day:ClearAllPoints()
        d.day:SetPoint("BOTTOM", d, "BOTTOMLEFT", slot / 2, 2)
        d.day:SetText(e.ago == 0 and L["KASSE_TODAY"] or H.WeekdayShort(e.t) .. " " .. date(L["CHAR_DAY"], e.t))
        d.tip = { d.day:GetText(), string.format(L["PVP_CHART_TIP_K"], e.bk, e.wk), string.format(L["PVP_CHART_TIP_D"], e.bd, e.wd) }
        if e.wu > 0 then d.tip[#d.tip + 1] = string.format(L["PVP_CHART_TIP_U"], e.wu) end
        if e.ago == 0 then d.tip[#d.tip + 1] = string.format(L["TAG_RESET_TIP"], _G.GrindkeepTag.Clock()) end
    end
end

-- ---------- Vergleich mit der Vorwoche ----------
local compare = Kit.Panel(overview, "PVP_COMPARE")
local compareTable = Kit.Table(page, compare, {
    { key = "name", flex = 1 },
    { key = "now", title = "PVP_THIS_WEEK", w = 74, align = "RIGHT", pad = 4 },
    { key = "old", title = "PVP_LAST_WEEK", w = 60, align = "RIGHT", pad = 4 },
    { key = "diff", title = "PVP_CHANGE", w = 74, align = "RIGHT", pad = 4 },
})
local function FillCompare(now, before, rowH)
    local r1, r2 = PvP.Rate(now), PvP.Rate(before)
    local h1, h2 = PvP.HonorPerHour(now), PvP.HonorPerHour(before)
    local list = {
        { "PVP_VIEW_BGS", now.n, before.n, 0 },
        { "PVP_WINRATE", r1 and r1 * 100, r2 and r2 * 100, 1, "rate" },
        { "PVP_HONOR", now.gain, before.gain, 1 },
        { "PVP_HONOR_HOUR", h1, h2, 1 },
        { "PVP_KILLS_BG", now.bk, before.bk, 1 },
        { "PVP_DEATHS_BG", now.bd, before.bd, -1 },
        { "PVP_KILLS_WORLD", now.wk, before.wk, 1 },
    }
    local function show(v, kind)
        if not v then return "-" end
        return kind == "rate" and math.floor(v + 0.5) .. " %" or Number(v)
    end
    compareTable:Fill(list, 28, 21, rowH, function(r, e)
        local a, b, good, kind = e[2], before.known and e[3] or nil, e[4], e[5]
        r:Set("name", L[e[1]])
        r:Set("now", show(a, kind))
        r:Set("old", show(b, kind), Dim())
        if a and b then
            local d = math.floor(a + 0.5) - math.floor(b + 0.5)
            r:Set("diff", kind == "rate" and string.format(L["PVP_POINTS"], Signed(d)) or Signed(d),
                (d == 0 or good == 0) and Dim() or (d * good > 0 and GREEN or RED))
        else
            r:Set("diff", "-", Dim())
        end
    end)
    if before.known then compare:SetFoot(L["PVP_WEEK_NOTE"], L["PVP_WEEK_NOTE_SHORT"]) else compare:SetFoot(L["PVP_WEEK_NONE"]) end
end

function LayoutOverview(w, h)
    overview:Show() fields:Hide()
    local dense = page.h < 520
    local rowH = dense and 20 or 23
    local now, before = PvP.Week(scope, 0), PvP.Week(scope, 1)
    local mid = math.max(28 + 4 * rowH + 22, GoalHeight())
    if not dense then mid = math.max(mid, 180) end
    local low = 28 + Kit.HEAD_H + 7 * rowH + 21
    local need = Kit.CARD_H + mid + low + GAP * 2
    Kit.SpreadCards(cards, 0, w, { 1.25, 1.25, 1.1, 0.9 })
    local half = (w - GAP) / 2
    local y = Kit.CARD_H + GAP
    marks:Place(0, y, half, mid)
    goal:Place(half + GAP, y, half, mid)
    y = y + mid + GAP
    low = math.max(low, h - y)
    chart:Place(0, y, half, low)
    compare:Place(half + GAP, y, half, low)
    FillCards(now, before)
    FillMarks(rowH)
    FillGoal()
    FillChart()
    FillCompare(now, before, rowH)
    return need
end

-- ============================================================
-- Schlachtfelder
-- ============================================================
local rates = Kit.Panel(fields, "PVP_RATES")
local ratesTable = Kit.Table(page, rates, {
    { key = "name", title = "PVP_COL_BG", flex = 1 },
    { key = "rate", title = "PVP_WINRATE", w = 56, align = "RIGHT", pad = 4 },
    { key = "bar", flex = 0.5, bar = true, pad = 8, from = 385 },
    { key = "wl", title = "PVP_COL_WLL", w = 66, align = "RIGHT", pad = 6 },
    { key = "dur", title = "PVP_COL_AVG", w = 54, align = "RIGHT", pad = 4 },
    { key = "honor", title = "PVP_COL_HOUR", w = 62, align = "RIGHT", pad = 6 },
})
-- Allein, Gruppe, Serien
local function Split(key)
    local s = { name = Label(rates, "GameFontHighlightSmall", "text"), value = Label(rates, "GameFontHighlightSmall", "text", "RIGHT"),
        bar = Kit.Bar(rates, 6), sub = Label(rates, "GameFontDisableSmall", "textDim") }
    s.name:SetText(L[key])
    return s
end
local solo, group = Split("PVP_SOLO"), Split("PVP_GROUP")
local streakTitle = Label(rates, "GameFontHighlightSmall", "text")
streakTitle:SetText(L["PVP_STREAKS"])
local streakNow, streakBest = Label(rates, "GameFontHighlightSmall"), Label(rates, "GameFontDisableSmall", "textDim")

local function FillRates(a, rowH)
    rates:SetNote(L["PVP_WLL_NOTE"], L["PVP_WLL_NOTE_SHORT"])
    local lower = 54
    ratesTable:Fill(a.bgs, 28, lower + 8, rowH, function(r, s)
        local rate = PvP.Rate(s)
        r:Set("name", s.label, s.n == 0 and Dim() or nil)
        r:Set("rate", rate and Percent(rate) or "-", not rate and Dim() or nil)
        r:Set("bar", rate or 0)
        r:Set("wl", string.format("%d / %d / %d", s.win, s.loss, s.left), s.n == 0 and Dim() or nil)
        r:Set("dur", s.durN > 0 and Kit.Duration(s.dur / s.durN) or "-", s.durN == 0 and Dim() or nil)
        local per = PvP.HonorPerHour(s)
        r:Set("honor", per and Number(per) or "-", not per and Dim() or nil)
        r.tip = { s.label, string.format(L["PVP_WEEK_TIP"], s.win, s.loss, s.draw, s.left, s.unknown) }
    end)
    local third = (rates.inner - 32) / 3
    local top = rates.h - lower
    local function place(s, x, sum)
        local rate = PvP.Rate(sum)
        s.name:ClearAllPoints() s.name:SetPoint("TOPLEFT", x, -top) s.name:SetWidth(third - 40)
        s.value:ClearAllPoints() s.value:SetPoint("TOPLEFT", x + third - 40, -top) s.value:SetWidth(40)
        s.value:SetText(rate and Percent(rate) or "-")
        s.bar:ClearAllPoints() s.bar:SetPoint("TOPLEFT", x, -top - 17)
        s.bar:SetShare(third, rate or 0)
        s.sub:ClearAllPoints() s.sub:SetPoint("TOPLEFT", x, -top - 27) s.sub:SetWidth(third)
        Kit.Fit(s.sub, third, string.format(L["PVP_WL"], sum.win, sum.loss), string.format(L["PVP_WL_SHORT"], sum.win, sum.loss))
    end
    place(solo, PAD, a.solo)
    place(group, PAD + third + 16, a.group)
    local x = PAD + (third + 16) * 2
    local s = a.streak
    streakTitle:ClearAllPoints() streakTitle:SetPoint("TOPLEFT", x, -top)
    streakNow:ClearAllPoints() streakNow:SetPoint("TOPLEFT", x, -top - 14) streakNow:SetWidth(third)
    streakNow:SetTextColor(unpack(s.now > 0 and GREEN or (s.now < 0 and RED or Dim())))
    Kit.Fit(streakNow, third, string.format(L["PVP_STREAK_NOW"], StreakText(s.now)), StreakText(s.now))
    streakBest:ClearAllPoints() streakBest:SetPoint("TOPLEFT", x, -top - 27) streakBest:SetWidth(third)
    Kit.Fit(streakBest, third, string.format(L["PVP_STREAK_BEST"], s.bestWin, s.bestLoss), string.format(L["PVP_STREAK_BEST_S"], s.bestWin, s.bestLoss))
end

-- ---------- Wochentag und Uhrzeit ----------
local heat = Kit.Panel(fields, "PVP_HEAT")
heat.heads, heat.rows = {}, {}
local SLOTS = #PvP.SLOTS + 1
for i = 1, SLOTS do heat.heads[i] = Label(heat, "GameFontDisableSmall", "textDim", "CENTER") end
for d = 1, 7 do
    local r = { name = Label(heat, "GameFontDisableSmall", "textDim"), cells = {} }
    r.name:SetText(L["STATS_DAYS_SHORT_" .. d])
    for i = 1, SLOTS do
        local c = CreateFrame("Frame", nil, heat)
        c.bg = c:CreateTexture(nil, "BACKGROUND")
        c.bg:SetAllPoints()
        c.text = Label(c, "GameFontHighlightSmall", nil, "CENTER")
        c.text:SetPoint("CENTER")
        H.Tooltip(c, function(self) return self.tip end)
        r.cells[i] = c
    end
    heat.rows[d] = r
end
local function SlotName(i, short)
    local s = PvP.SLOTS
    local text = i == 1 and string.format(L["PVP_SLOT_UNTIL"], s[1]) or i == SLOTS and string.format(L["PVP_SLOT_FROM"], s[#s])
        or string.format("%d-%d", s[i - 1], s[i])
    return short and text or string.format(L["PVP_SLOT_OCLOCK"], text)
end
local function FillHeat(a)
    local left, gap = 24, 3
    local cw = (heat.inner - left - gap * (SLOTS - 1)) / SLOTS
    local ch = math.max(14, math.min(26, (heat.h - 46 - 26) / 7 - gap))
    local accent = Theme.Accent()
    for i, fs in ipairs(heat.heads) do
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", PAD + left + (i - 1) * (cw + gap), -30)
        fs:SetWidth(cw)
        Kit.Fit(fs, cw, SlotName(i), SlotName(i, true))
    end
    for d, r in ipairs(heat.rows) do
        local y = 46 + (d - 1) * (ch + gap)
        r.name:ClearAllPoints()
        r.name:SetPoint("TOPLEFT", PAD, -y - (ch - 11) / 2)
        for i, c in ipairs(r.cells) do
            local cell = a.grid[d][i]
            local n = cell.win + cell.loss
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", PAD + left + (i - 1) * (cw + gap), -y)
            c:SetSize(cw, ch)
            c.tip = nil
            if n == 0 then
                c.text:SetText("")
                c.bg:SetColorTexture(1, 1, 1, 0.025)
            else
                local rate = cell.win / n
                if n < PvP.MIN_GAMES then
                    c.text:SetText(string.format(L["PVP_FEW_GAMES"], n))
                    c.text:SetTextColor(unpack(Dim()))
                    c.bg:SetColorTexture(1, 1, 1, 0.06)
                else
                    c.text:SetText(Percent(rate))
                    c.text:SetTextColor(1, 1, 1, 1)
                    c.bg:SetColorTexture(accent[1], accent[2], accent[3], 0.12 + rate * 0.6)
                end
                c.tip = { L["STATS_DAY_" .. d] .. ", " .. SlotName(i), string.format(L["PVP_WL"], cell.win, cell.loss) }
            end
        end
    end
    heat:SetFoot(string.format(L["PVP_HEAT_NOTE"], PvP.MIN_GAMES), string.format(L["PVP_HEAT_NOTE_S"], PvP.MIN_GAMES))
end

-- ---------- Letzte Schlachtfelder ----------
local recent = Kit.Panel(fields, "PVP_RECENT")
local RESULT = { win = { "PVP_RES_WIN", GREEN }, loss = { "PVP_RES_LOSS", RED }, draw = { "PVP_RES_DRAW" }, left = { "PVP_RES_LEFT" }, unknown = { "PVP_LOCKED" } }
local recentTable = Kit.Table(page, recent, {
    { key = "date", title = "PVP_COL_DATE", w = 98 },
    { key = "bg", title = "PVP_COL_BG", flex = 1.3, pad = 6 },
    { key = "res", title = "PVP_COL_RESULT", w = 72, pad = 6 },
    { key = "dur", title = "PVP_COL_DUR", w = 48, align = "RIGHT", pad = 4 },
    { key = "honor", title = "PVP_HONOR", w = 50, align = "RIGHT", pad = 4 },
    { key = "marks", title = "PVP_MARKS", w = 50, align = "RIGHT", pad = 4 },
    { key = "kd", title = "PVP_COL_KD", w = 74, align = "RIGHT", pad = 4 },
    { key = "with", title = "PVP_COL_WITH", w = 74, pad = 14 },
    { key = "early", title = "PVP_COL_EARLY", flex = 0.8, pad = 4, from = 690 },
})
local function Locked(v, text) if v == nil then return L["PVP_LOCKED"], Dim() end return text or Number(v) end

local function FillRecent(a, rowH)
    local list = {}
    for i = #a.list, 1, -1 do list[#list + 1] = a.list[i] end
    recentTable:Fill(list, 28, 24, rowH, function(r, m)
        local res = RESULT[m.res] or RESULT.unknown
        local name = PvP.BGName(PvP.KeyOf(m), m.name)
        r:Set("date", H.WeekdayShort(m.t) .. " " .. date(L["CHAR_DATE"] .. " %H:%M", m.t), Dim())
        r:Set("bg", name)
        r:Set("res", L[res[1]], res[2] or Dim())
        r:Set("dur", Kit.Duration(m.dur or m.mine))
        r:Set("honor", Locked(m.honor, m.honor and Signed(m.honor)))
        r:Set("marks", Locked(m.marks, m.marks and Signed(m.marks)))
        r:Set("kd", Locked(m.hk and m.dead or nil, m.hk and m.dead and m.hk .. " / " .. m.dead))
        local with = m.group and (m.group > 1 and string.format(L["PVP_WITH_GROUP"], m.group) or L["PVP_WITH_NONE"])
        r:Set("with", with or L["PVP_UNKNOWN"], not with and Dim() or nil)
        local early = m.early == nil and L["PVP_UNKNOWN"] or (m.early and L["PVP_EARLY"] or L["PVP_LATE"])
        r:Set("early", early, Dim())
        r.tip = { name, date("%d.%m.%Y %H:%M", m.t), string.format(L["PVP_TIP_WITH"], with or L["PVP_UNKNOWN"], early) }
        if m.kb then r.tip[#r.tip + 1] = string.format(L["PVP_TIP_KB"], m.kb) end
        if m.mine then r.tip[#r.tip + 1] = string.format(L["PVP_TIP_MINE"], Kit.Duration(m.mine)) end
    end)
    if #list == 0 then recent:SetFoot(L["PVP_RECENT_NONE"], L["PVP_RECENT_NONE_S"])
    else recent:SetFoot(L["PVP_RECENT_NOTE"], L["PVP_RECENT_NOTE_S"]) end
    recent:SetNote(recentTable:Hint())
end
recentTable.onScroll = function() recent:SetNote(recentTable:Hint()) end

function LayoutBGs(w, h)
    overview:Hide() fields:Show()
    local dense = page.h < 520
    local rowH = dense and 20 or 23
    local a = PvP.Analyze(scope, period)
    local rowsN = math.min(6, #a.bgs)
    local topH = math.max(28 + Kit.HEAD_H + rowsN * rowH + 62, dense and 190 or 214)
    local minList = 28 + Kit.HEAD_H + 5 * rowH + 24
    local need = topH + GAP + minList
    local lw = math.floor((w - GAP) * 0.555)
    rates:Place(0, 0, lw, topH)
    heat:Place(lw + GAP, 0, w - GAP - lw, topH)
    recent:Place(0, topH + GAP, w, math.max(minList, h - topH - GAP))
    FillRates(a, rowH)
    FillHeat(a)
    FillRecent(a, rowH)
    return need
end

PvP.OnChange(page.Later)

_G.GrindkeepPvPUI = {
    LoadView = LoadView,
    Frame = page.frame,
    Embed = page.Embed,
    Refresh = function() page:Refresh() end,
    SetBarShown = function(on) page:SetBarShown(on) end,
    -- Nur fuer Tests
    _Page = page, _Cards = cards, _Marks = marksTable, _Goal = goal, _Compare = compareTable, _Rates = ratesTable,
    _Heat = heat, _Recent = recentTable, _RecentPanel = recent, _MarksPanel = marks, _Chart = chart, _OpenGoal = OpenGoal, _Dialog = function() return dialog end,
    _SetView = Setter("pvpView", function(v) view = v end), _SetScope = Setter("pvpScope", function(v) scope = v end),
    _SetPeriod = Setter("pvpPeriod", function(v) period = v end),
}
