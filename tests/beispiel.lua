-- Erfundene Beispieldaten fuer tests/ansicht.lua und fuer Bilder der Ansichten
return function(Stub)
    Stub.now = os.time({ year = 2026, month = 12, day = 23, hour = 20, min = 30 })
    Stub.playerName = "Aldric"
    _G.GetMoney = function() return 3821500 end
    _G.GetRealZoneText = function() return "Orgrimmar" end
    _G.UnitLevel = function() return 60 end
    _G.UnitClass = function() return "Krieger", "WARRIOR" end
    _G.UnitGUID = function() return "Player-1-A" end
    _G.UnitFactionGroup = function() return "Horde" end
    _G.GetPVPLifetimeStats = function() return 2310, 7 end
    _G.IsInInstance = function() return false, "none" end
    _G.IsInRaid, _G.IsInGroup = function() return false end, function() return false end
    _G.BreakUpLargeNumbers = function(n) local s = tostring(n):reverse():gsub("(%d%d%d)", "%1."):reverse() return (s:gsub("^%.", "")) end
    _G.ITEM_QUALITY_COLORS = { [0] = { r = .6, g = .6, b = .6 }, { r = 1, g = 1, b = 1 }, { r = .12, g = 1, b = 0 }, { r = 0, g = .44, b = .87 }, { r = .64, g = .21, b = .93 } }
    _G.ITEM_UNIQUE_MULTIPLE, _G.ITEM_MIN_SKILL, _G.ITEM_SPELL_KNOWN = "Einzigartig (%d)", "Benötigt %s (%d)", "Bereits bekannt"
    local cur = { [1792] = { quantity = 23150, maxQuantity = 25000 }, [3473] = { quantity = 9, maxQuantity = 13 } }
    _G.C_CurrencyInfo = { GetCurrencyInfo = function(id) return cur[id] end, GetCurrencyListSize = function() return 0 end }
    _G.C_MajorFactions = { GetMajorFactionProgressionInfo = function() return { renownLevel = 7, currentWeekProgressiveMaxLevel = 9, renownReputationEarned = 310, renownLevelThreshold = 1500 } end }
    local n = { [20560] = 11, [274895] = 17, [20559] = 28, [20558] = 22 }
    local function I(id, name, q, class, sub, sell, ah) Stub.items[id] = { name = name, quality = q, type = "x", class = class or 7, subclass = sub or 0, sell = sell or 100, ah = ah } end
    I(20560, "Ehrenabzeichen des Alteractals", 1) I(20559, "Marke", 1) I(20558, "Marke", 1) I(274895, "Marke", 1)
    I(12360, "Arkanitbarren", 2, 7, 7, 100, 295000) I(14342, "Mondstoff", 2, 7, 5, 100, 164000) I(13452, "Elixier des Mungos", 1, 0, 0, 100, 71000)
    I(13446, "Erheblicher Heiltrank", 1, 0, 0, 100, 42500) I(14046, "Runenstofftasche", 2, 1, 0, 100, 58000) I(13444, "Erheblicher Manatrank", 1, 0, 0, 100, 63000)
    I(14529, "Runenstoffverband", 1, 0, 0, 0) I(13465, "Bergsilberweisling", 1, 7, 9, 100, 13500) I(13466, "Pestblüte", 1, 7, 9, 100, 9200)
    I(8925, "Kristallphiole", 1, 7, 9, 400) I(12359, "Thoriumbarren", 1, 7, 7, 100, 6200) I(12363, "Arkankristall", 2, 7, 7, 100, 214000)
    I(14256, "Teufelsstoff", 1, 7, 5, 100, 61500) I(13464, "Goldener Sansam", 1, 7, 9, 100, 7800) I(13463, "Traumblatt", 1, 7, 9, 100, 14800) I(14047, "Runenstoff", 1, 7, 5, 100, 1450)
    I(14048, "Runenstoffballen", 1, 7, 5, 100, 6900) I(8170, "Unverwüstliches Leder", 1, 7, 6, 100, 3500) I(15407, "Verfeinertes unverwüstliches Leder", 1, 7, 6, 100, 90000)
    I(15846, "Salzstreuer", 1, 7, 0) I(14499, "Muster: Mondstofftasche", 2, 9, 2, 100) I(13519, "Rezept: Fläschchen der Titanen", 3, 9, 6, 100) I(12716, "Pläne: Thoriumgürtel", 2, 9, 4, 100)
    C_Item.GetItemInfo = function(q) local id = tonumber(q) or tonumber(tostring(q):match("item:(%d+)")) or 0 local it = Stub.items[id] if it then return it.name, Stub.Link(id), it.quality, 60, 55, it.type, "", 20, "", 134400, it.sell, it.class end end
    C_Item.GetItemCount = function(id) return n[id] or 0 end
    -- Auctionator mit drei Wochen Preisverlauf und eigenen Einstellpreisen
    local AU = require("auctionator")
    AU.Install()
    I(7001, "Smaragdgrüne Schultern", 2, 4, 2, 9800, 21000) I(7002, "Klinge der Verbannten", 3, 2, 7, 31000, 148000) I(7003, "Todesstahlgürtel", 3, 4, 4, 12500)
    I(16204, "Illusionsstaub", 1, 7, 12, 0, 18200) I(16203, "Große ewige Essenz", 2, 7, 12, 0, 61000) I(14344, "Großer glänzender Splitter", 3, 7, 12, 0, 74000)
    I(8169, "Unverwüstlicher Balg", 1, 7, 6, 500, 14200) I(12809, "Wächterstein", 2, 7, 7, 1000, 96000) I(13468, "Schwarzer Lotus", 2, 7, 9, 1000, 1180000)
    I(7911, "Echtsilbererz", 2, 7, 7, 250, 8600) I(4500, "Rucksack eines Reisenden", 2, 1, 0, 8750, 52000) I(2592, "Wollstoff", 1, 7, 5, 33, 610) I(3914, "Matrosentasche", 1, 1, 0, 4500)
    local WAVE = { 104, 98, 101, 96, 105, 99, 102, 97, 100, 103, 95, 101, 106, 99, 98, 102, 100, 97, 103, 101 }
    local NOW = { [8169] = 141, [7911] = 74, [4500] = 122 } -- Prozent heute gegen sonst
    for id, it in pairs(Stub.items) do
        if it.ah then
            local usual = it.ah * 100 / (NOW[id] or 100)
            for i, p in ipairs(WAVE) do if (i + id) % 7 ~= 0 then AU.Scan(id, math.floor(usual * p / 100), 21 - i) end end
            AU.Scan(id, it.ah, 0)
        end
    end
    for i, id in ipairs({ 8169, 13465, 13464, 12359, 14047, 2592, 7911, 13463, 8925 }) do
        local h = AU.db[tostring(id)]
        if h then for _, ago in ipairs({ 2, 6, 11 }) do
            local day = Auctionator.Database:GetPriceHistory(tostring(id))
            for _, d in ipairs(day) do if math.abs(d.rawDay - day[1].rawDay + ago) < 1 then AU.Post(id, math.floor(d.maxSeen * (0.9 + i % 3 * 0.02)), ago) end end
        end end
    end
    AU.disenchant = { [7001] = 45600, [7002] = 74000, [7003] = 74000 }
    local tips = { [14499] = 300, [13519] = 300, [12716] = 250 }
    _G.C_TooltipInfo = { GetItemByID = function(id) local l = { { leftText = "x" } } if tips[id] then l[2] = { leftText = "Benötigt Beruf (" .. tips[id] .. ")" } end
        if id == 20560 or id == 20559 or id == 20558 or id == 274895 then l[2] = { leftText = "Einzigartig (30)" } end return { lines = l } end }
    _G.GetProfessions = function() return 1, nil, 2 end
    _G.GetProfessionInfo = function(i) if i == 1 then return "Alchemie", 1, 285, 300, 0, 0, 171 end return "Erste Hilfe", 1, 300, 300, 0, 0, 129 end
    -- PvP
    local day = 86400
    local function at(ago, h, m) return os.time({ year = 2026, month = 12, day = 23 - ago, hour = h, min = m }) end
    local days, kb, kw, db, dw = {}, { 16, 12, 18, 42, 0, 31, 24 }, { 1, 6, 0, 2, 9, 0, 3 }, { 9, 7, 11, 22, 0, 19, 14 }, { 0, 3, 0, 1, 5, 1, 2 }
    for i = 1, 7 do days[os.date("%Y-%m-%d", at(i - 1, 12, 0))] = { bk = kb[i], wk = kw[i], bd = db[i], wd = dw[i], honor = 1280 } end
    for i = 8, 14 do days[os.date("%Y-%m-%d", at(i - 1, 12, 0))] = { bk = 17, wk = 4, bd = 10, wd = 1, honor = 1017 } end
    local ms, id, M = {}, 0, { av = 30, di = 9999, ab = 529, wsg = 489 }
    local function game(ago, h, m, bg, res, dur, honor, marks, hk, dead, group, early)
        id = id + 1
        ms[#ms + 1] = { id = id, map = M[bg], t = at(ago, h, m), res = res, dur = dur, mine = dur + 60, honor = honor, marks = marks, hk = hk, dead = dead, group = group, early = early, kb = hk and math.floor(hk / 3) }
    end
    math.randomseed(7)
    local keys = { "ab", "wsg", "ab", "di", "wsg", "ab", "av", "di", "wsg", "ab" }
    for i = 29, 4, -1 do
        for g = 1, (i % 7 == 2 or i % 7 == 3) and 4 or 2 do
            local k = keys[math.random(#keys)]
            local solo = math.random() < 0.5
            local win = math.random() < (solo and 0.5 or 0.7)
            local hour = (i % 7 == 2 or i % 7 == 3) and ({ 14, 17, 19, 21 })[g] or ({ 19, 21 })[g]
            game(i, hour, math.random(0, 59), k, win and "win" or "loss", 700 + math.random(0, 500), (win and 420 or 230) + math.random(0, 90), win and 3 or 1, 9, 5, solo and 1 or 3, math.random() < 0.8)
        end
    end
    game(3, 17, 49, "ab", "win", 1022, 624, 3, 14, 6, 2, true) game(3, 18, 20, "wsg", "win", 696, 530, 3, nil, nil, 2, true)
    game(2, 20, 2, "ab", "loss", 912, 260, 1, 10, 5, 1, true) game(2, 20, 37, "av", "loss", 1420, 395, 1, 8, 6, 1, false)
    game(1, 21, 5, "di", "win", 891, 570, 3, 12, 7, 1, true) game(0, 19, 11, "wsg", "win", 728, 548, 3, 7, 5, 3, true) game(0, 19, 42, "ab", "win", 984, 612, 3, 9, 4, 3, true)
    _G.GrindkeepPvPDB = { version = 1, learned = { [9999] = "di" }, chars = {
        ["Player-1-A"] = { name = "Aldric", since = at(40, 12, 0), matches = ms, days = days, have = {}, goal = { honor = 22500, av = 20 } },
        ["Player-1-M"] = { name = "Merle", since = at(40, 12, 0), matches = {}, days = {}, have = { honor = 4100 }, goal = {} } } }
    -- Berufe
    local R = {
        [17187] = { name = "Transmutieren: Arkanit", prof = 171, out = 12360, min = 1, max = 1, reag = { { id = 12359, n = 1 }, { id = 12363, n = 1 } } },
        [18560] = { name = "Mondstoff", prof = 197, out = 14342, min = 1, max = 1, reag = { { id = 14256, n = 2 } } },
        [17571] = { name = "Elixier des Mungos", prof = 171, out = 13452, min = 1, max = 1, reag = { { id = 13465, n = 2 }, { id = 13466, n = 2 }, { id = 8925, n = 1 } } },
        [17556] = { name = "Erheblicher Heiltrank", prof = 171, out = 13446, min = 1, max = 1, reag = { { id = 13464, n = 2 }, { id = 13465, n = 1 }, { id = 8925, n = 1 } } },
        [18405] = { name = "Runenstofftasche", prof = 197, out = 14046, min = 1, max = 1, reag = { { id = 14048, n = 5 }, { id = 8170, n = 2 } } },
        [17580] = { name = "Erheblicher Manatrank", prof = 171, out = 13444, min = 1, max = 1, reag = { { id = 13463, n = 3 }, { id = 13466, n = 2 }, { id = 8925, n = 1 } } },
        [18629] = { name = "Runenstoffverband", prof = 129, out = 14529, min = 1, max = 1, reag = { { id = 14047, n = 2 } } } }
    local now = Stub.now
    _G.GrindkeepBerufeDB = { version = 1, recipes = R, books = {}, plans = {}, names = {}, chars = {
        ["Player-1-A"] = { name = "Aldric", dbKey = "Aldric-Testrealm", profs = { [171] = { name = "Alchemie", rank = 285, max = 300 }, [129] = { name = "Erste Hilfe", rank = 300, max = 300 } },
            recipes = { [17187] = true, [17571] = true, [17556] = true, [17580] = true, [18629] = true }, bags = {}, bagsBound = {}, bank = { [13465] = 4, [13466] = 8, [13519] = 1 }, bankBound = {}, knows = {},
            cds = { [17187] = { ready = now + 90000, len = 169200 } }, diary = {
                { id = 17571, t = at(0, 20, 15), n = 5, made = 5, cost = 229000, value = 337250 }, { id = 17187, t = at(1, 19, 0), n = 1, made = 1, cost = 220200, value = 280250 },
                { id = 17556, t = at(4, 18, 0), n = 10, made = 10, cost = 295000, value = 403750 } } },
        ["Player-1-M"] = { name = "Merle", dbKey = "Merle-Testrealm", profs = { [197] = { name = "Schneiderei", rank = 300, max = 300 } }, recipes = { [18560] = true, [18405] = true },
            bags = { [13465] = 5, [14256] = 6, [14048] = 22, [8170] = 8, [14499] = 1 }, bagsBound = {}, bank = {}, bankBound = {}, knows = {}, cds = { [18560] = { ready = now - 500, len = 342000, told = true } },
            diary = { { id = 18405, t = at(3, 20, 0), n = 2, made = 2, cost = 83000, value = 110200, approx = false }, { id = 18560, t = at(5, 21, 0), n = 1, made = 1, cost = 123000, value = 155800 } } },
        ["Player-1-T"] = { name = "Tovin", dbKey = "Tovin-Testrealm", profs = { [165] = { name = "Lederverarbeitung", rank = 300, max = 300 }, [333] = { name = "Verzauberkunst", rank = 275, max = 300 } }, recipes = {}, bags = { [15846] = 1 }, bagsBound = {}, bank = {}, bankBound = {}, knows = {},
            cds = { i15846 = { ready = now + 32400, len = 255600, item = 15846 } }, diary = {} } } }
    C_Item.GetDetailedItemLevelInfo = function() return 60 end
    -- Kisten und Farmrunden, zum Teil verkauft
    local key = "Aldric-" .. GetNormalizedRealmName()
    local crates, runs, items = {}, {}, {}
    local function sold(n, money, fee) return { n = n, money = money, fee = fee, v = 2 } end
    local CONTENT = { { 8169, 3 }, { 13465, 4 }, { 13463, 2 }, { 7911, 5 }, { 12809, 1 }, { 2592, 8 }, { 13468, 1 }, { 14047, 9 } }
    for i = 1, 34 do
        local a, b = CONTENT[i % 7 == 0 and 5 or i % 4 + 1], CONTENT[i == 21 and 7 or (i % 2 == 0 and 6 or 8)]
        local rec = { t = at(math.floor((34 - i) / 3), 18, i % 60), n = 1, gold = i % 5 * 700, items = { [a[1]] = a[2], [b[1]] = b[2] } }
        if i > 9 then rec.p = { [a[1]] = math.floor(Stub.items[a[1]].ah * 0.97), [b[1]] = math.floor(Stub.items[b[1]].ah * 1.02) } end
        if i <= 22 then
            local ah = Stub.items[a[1]].ah
            rec.sold = { [a[1]] = sold(a[2], math.floor(ah * a[2] * 0.95 * 0.9), 60) }
        end
        crates[i] = rec
    end
    crates[#crates + 1] = { t = at(1, 20, 5), n = 1, c = 7209, gold = 1200, items = { [14047] = 6, [7911] = 2 }, p = { [14047] = 1400, [7911] = 8800 } }
    crates[#crates + 1] = { t = at(0, 20, 5), n = 1, c = 7209, gold = 900, items = { [12809] = 1 }, p = { [12809] = 95000 } }
    I(7209, "Schließkassette aus Echtsilber", 2, 15, 0, 1500)
    local function run(ago, h, sec, zone, list, gold, done, dj)
        local r = { start = at(ago, h, 10), ende = at(ago, h, 10) + sec + 200, active = sec, zone = zone, gold = gold, items = {}, prices = {}, sold = done, dj = dj }
        local v = gold
        for id, n in pairs(list) do
            local ah = Stub.items[id].ah
            r.items[id] = { n = n, name = Stub.items[id].name, q = Stub.items[id].quality }
            r.prices[id] = { v = math.floor(ah * 0.95), s = "ah", m = ah }
            v = v + n * math.floor(ah * 0.95)
        end
        r.value = v
        runs[#runs + 1] = r
    end
    run(0, 17, 3900, "Winterquell", { [8169] = 31, [13465] = 6, [2592] = 14, [14047] = 22 }, 18400, { [8169] = sold(20, 236000, 1900), [2592] = sold(14, 7100, 120) })
    run(1, 18, 2700, "Un'Goro-Krater", { [13464] = 19, [13463] = 8, [7911] = 17 }, 9100, { [13464] = sold(19, 126500, 800) })
    run(3, 19, 3300, "Scholomance", { [14047] = 34, [12363] = 1 }, 46200, nil, 77)
    run(5, 21, 1800, "Winterquell", { [8169] = 14 }, 5200, { [8169] = sold(14, 178000, 700) })
    local cdays = {}
    for i = 0, 8 do
        cdays[os.date("%Y-%m-%d", at(i, 12, 0))] = { inn = { auction = 90000 + i * 13000, loot = 21000 }, out = { repair = 6000, auction = 12000 }, cur = { [3469] = { g = 15 + i % 4 * 5 } },
            items = { [8169] = { n = 14 - i, name = Stub.items[8169].name, q = 1 }, [13465] = { n = 5, name = Stub.items[13465].name, q = 1 }, [14047] = { n = 9 + i, name = Stub.items[14047].name, q = 1 }, [12809] = i == 2 and { n = 1, name = Stub.items[12809].name, q = 2 } or nil } }
    end
    local names = {}
    for id, it in pairs(Stub.items) do names[id] = { name = it.name, q = it.quality } end
    _G.GrindkeepKasseDB = { version = 1, crateItems = names, chars = { [key] = { name = "Aldric", money = 3821500, days = cdays, cur = { [3469] = 96 }, itemsSince = at(40, 0, 0),
        crates = { list = crates, chests = { { t = at(3, 19, 40), n = 1, z = "Scholomance", dj = 77, gold = 3100, items = { [12363] = 1 }, p = { [12363] = 210000 } } } }, farm = { runs = runs } } } }
    Stub.bags = { [1] = { { id = 8169, count = 20 }, { id = 7911, count = 12 }, { id = 4500, count = 1 }, { id = 3914, count = 1 }, { id = 7001, count = 1 }, { id = 7002, count = 1 }, { id = 7003, count = 1, bound = true }, { id = 2592, count = 40 }, { id = 12809, count = 2 } }, [0] = { { id = 13465, count = 6 }, { id = 8925, count = 10 }, { id = 12716, count = 1 }, { id = 12359, count = 12 }, { id = 12363, count = 1 }, { id = 13464, count = 24 }, { id = 13463, count = 6 }, { id = 14047, count = 40 } } }
    Stub.LoadAddon(".")
    Stub.Fire("ADDON_LOADED", "Grindkeep") Stub.Fire("PLAYER_LOGIN") Stub.Fire("PLAYER_ENTERING_WORLD", true, false)
    Stub.RunTimers()
end
