-- IFF (Identification Friend or Foe): core data, events, kill attribution, detection, slash commands.
local ADDON, ns = ...

local issecret = issecretvalue or function() return false end
local function ok(v) return v ~= nil and not issecret(v) end
ns.ok = ok

local FRIENDLY, HOSTILE, KOS = 1, 2, 3
ns.FRIENDLY, ns.HOSTILE, ns.KOS = FRIENDLY, HOSTILE, KOS
ns.DNAME  = { "Friendly", "Hostile", "KOS" }
ns.DLONG  = { "Friendly", "Hostile", "Kill on Sight" }
ns.DCOLOR = { "ff40e040", "ffff9a1a", "ffff3333" }
ns.DRGB   = { {0.25, 0.88, 0.25}, {1, 0.6, 0.1}, {1, 0.2, 0.2} }

local IS_FOREVER = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
local SEP = " " -- confirmed in game: Forever joins first name and surname with a space
do
	local c = Constants and Constants.CharacterNameSeparatorConsts
	if c and type(c.CHARACTERNAME_SURNAME_SEPARATOR) == "string" then SEP = c.CHARACTERNAME_SURNAME_SEPARATOR end
end

local DEFAULTS = { toast = { false, true, true }, sound = true, auto = true, inst = false, btn = true, thr = 300, ext = false, recentF = false, chatplates = false, toastScale = 100, minimap = true, minimapLock = false, minimapAngle = 225, splitList = false, kosSound = "TELL_MESSAGE", kosSoundVol = 100, recentMax = 25 }

-- Entry layout (compact array, DB v2): { designation, deaths(killedMe), kills(iKilled), displayName, lastGUID, lastSeen(time()),
--   lastZone, faction, raceToken, sex ("M"/"F"), classToken, note, guild, level }  (fields 9-14 nil until seen / set)
-- Keyed by normalized full name only (Forever has rulesets, not named realms).
-- faction (8) is the last known UnitFactionGroup (any playable side); nil = unverified (manual name add).
-- Same-faction players can be listed as Friendly or Hostile only (not Kill on Sight).
-- guild (13) is set from GetGuildInfo when the player is seen as a unit; nil = unknown or not in a guild. Old saves stay valid.
-- level (14) is UnitLevel on a unit sighting: a positive number, or -1 when the client reports a skull / "??".
-- nil means never read (blank in the list). Display uses "??" for -1. GUID gap-fill cannot supply level.
local NAME, GUID, SEEN, ZONE, FAC, RACE, SEX, CLASS, NOTE, GUILD, LEVEL = 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
ns.SEEN, ns.ZONE, ns.FAC, ns.RACE, ns.SEX, ns.CLASS, ns.NOTE, ns.GUILD, ns.LEVEL = SEEN, ZONE, FAC, RACE, SEX, CLASS, NOTE, GUILD, LEVEL
ns.NOTE_MAX = 255

local db, opts                       -- IFFDB, IFFDB.o
local byGUID = {}                    -- runtime index (rebuilt on load)
local seen, seenN = {}, 0            -- recently seen opposing-faction players: guid -> {full, faction}
local lastToast, recentCredit = {}, {}
local lastHostile = { t = 0 }
local myGUID, myFaction
local honorPat, raceFaction
local raceNames = {}                 -- raceToken -> localized race name (runtime only)

local function Print(msg) print("|cffff5555IFF:|r " .. msg) end
ns.Print = Print

-- A playable PvP side from UnitFactionGroup / C_CreatureInfo (not secret, not the API's "Neutral" unchosen state).
-- Comparisons never name a particular side: enemy = any other playable faction than the player's current one.
local function PlayableFaction(fac)
	return ok(fac) and type(fac) == "string" and fac ~= "" and fac ~= "Neutral"
end
-- True only when both sides are known playable factions and they match. Unknown is never "same".
local function SameFaction(fac)
	return PlayableFaction(myFaction) and PlayableFaction(fac) and fac == myFaction
end
ns.SameFaction = SameFaction
local function OpposingFaction(fac)
	return PlayableFaction(myFaction) and PlayableFaction(fac) and fac ~= myFaction
end
ns.OpposingFaction = OpposingFaction

-- Alliance blue / Horde red for the race column and chat. Prefer Forever's GetFactionColor / PLAYER_FACTION_COLORS.
local function FactionRGB(fac)
	if not PlayableFaction(fac) then return end
	local c
	if GetFactionColor then
		c = GetFactionColor(fac)
	end
	if not c and PLAYER_FACTION_COLORS and PLAYER_FACTION_GROUP then
		c = PLAYER_FACTION_COLORS[PLAYER_FACTION_GROUP[fac]]
	end
	if type(c) == "table" then
		if c.GetRGB then return c:GetRGB() end
		if c.r then return c.r, c.g, c.b end
	end
	-- Cata/Mists FrameXMLBase Constants.lua (used if the color table isn't loaded)
	if fac == "Alliance" then return 0.29, 0.33, 0.91 end
	if fac == "Horde" then return 0.90, 0.05, 0.07 end
end
function ns.FactionHex(fac)
	local r, g, b = FactionRGB(fac)
	if not r then return end
	return ("%02x%02x%02x"):format(r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5)
end
-- Colored faction word for chat ("Horde" / "Alliance"); nil if unknown.
function ns.FactionColored(fac)
	if not PlayableFaction(fac) then return end
	local hex = ns.FactionHex(fac)
	if not hex then return fac end
	return "|cff" .. hex .. fac .. "|r"
end
-- "Name (Horde)" with the faction word colored; faction omitted when unknown.
local function Named(name, fac)
	local f = ns.FactionColored(fac)
	if f and name then return name .. " (" .. f .. ")" end
	return name or "?"
end
local function NamedE(e)
	return e and Named(e[NAME], e[FAC]) or "?"
end


local function Key(full) return (full:lower():gsub("[%s%-]", "")) end
ns.Key = Key

function ns.Color(d, text) return "|c" .. ns.DCOLOR[d] .. text .. "|r" end
function ns.Entries() return db.p end
function ns.Opts() return opts end
function ns.DisplayName(e) return e[NAME] end

function ns.Find(full)
	if not full or full == "" then return end
	local k = Key(full)
	if db.p[k] then return k end
end

local function SetGUID(key, e, guid)
	if not guid or e[GUID] == guid then return end
	if e[GUID] and byGUID[e[GUID]] == key then byGUID[e[GUID]] = nil end
	e[GUID] = guid
	byGUID[guid] = key
end

---------------------------------------------------------------------------
-- Migration: v1 keys were "name@realm" with realm in field 5. Merge by name.
---------------------------------------------------------------------------
local function Migrate()
	if (db.v or 1) >= 2 then return end
	local old = db.p
	local new = {}
	for _, e in pairs(old) do
		local name = type(e[4]) == "string" and e[4]:gsub("%s*%(.-%)%s*$", "") or nil
		if name and name ~= "" then
			local k = Key(name)
			local n = new[k]
			local guid, t, zone = e[6], e[7], e[8]
			if not n then
				new[k] = { e[1] or HOSTILE, e[2] or 0, e[3] or 0, name, guid, t, zone }
			else
				n[1] = math.max(n[1], e[1] or HOSTILE)       -- KOS > Hostile > Friendly
				n[2] = n[2] + (e[2] or 0)
				n[3] = n[3] + (e[3] or 0)
				if t and (not n[SEEN] or t > n[SEEN]) then
					n[SEEN], n[ZONE] = t, zone or n[ZONE]
					if guid then n[GUID] = guid end
				elseif not n[GUID] then
					n[GUID] = guid
				end
			end
		end
	end
	db.p = new
	db.v = 2
end

---------------------------------------------------------------------------
-- Unit identity (guarded: never touches a secret value)
---------------------------------------------------------------------------
-- Returns full, guid, faction  - or nil, nil, nil, reason (reason is used by /iff debug)
local function RawUnitInfo(unit)
	local ex = UnitExists(unit)
	if not ok(ex) then return nil, nil, nil, "UnitExists is secret" end
	if not ex then return nil, nil, nil, "no unit" end
	local isP = UnitIsPlayer(unit)
	if not ok(isP) then return nil, nil, nil, "UnitIsPlayer is secret" end
	if not isP then return nil, nil, nil, "not a player (NPC/pet)" end
	local guid = UnitGUID(unit)
	if not ok(guid) then guid = nil end
	if guid and guid == myGUID then return nil, nil, nil, "that's you" end
	local name, second = UnitName(unit)
	if not ok(second) then second = nil end
	if not ok(name) or name == "" or name == UNKNOWNOBJECT then
		name, second = nil, nil
		if guid then -- fallback: name from the GUID
			local n = select(6, GetPlayerInfoByGUID(guid))
			if ok(n) and n ~= "" then name = n end
		end
		if not name then return nil, nil, nil, guid and "UnitName secret/unknown and GUID lookup failed" or "UnitName and UnitGUID secret/unknown" end
	end
	local full = name
	-- Forever: the second return is the surname (Blizzard_FrameXMLUtil/Camelot/NameUtil.lua). Elsewhere it is a realm: ignored.
	if IS_FOREVER and second and second ~= "" and name:sub(-(#second + #SEP)) ~= SEP .. second then full = name .. SEP .. second end
	local fac = UnitFactionGroup(unit)
	if not ok(fac) then fac = nil end
	return full, guid, fac
end

function ns.UnitInfo(unit)
	local s, full, guid, fac, why = pcall(RawUnitInfo, unit)
	if s then return full, guid, fac, why end
	return nil, nil, nil, "Lua error: " .. tostring(full)
end

-- returns key (if listed), full, guid, faction  - or nil, nil, nil, nil, reason
function ns.UnitKey(unit)
	local full, guid, fac, why = ns.UnitInfo(unit)
	if not full then return nil, nil, nil, nil, why end
	local key = (guid and byGUID[guid]) or ns.Find(full)
	if key and guid then
		local e = db.p[key]
		if e then SetGUID(key, e, guid) end
	end
	return key, full, guid, fac
end

local function Remember(guid, full, fac)
	local s = seen[guid]
	if not s then
		seenN = seenN + 1
		if seenN > 200 then wipe(seen); seenN = 1 end
		seen[guid] = { full, fac }
	else
		s[1], s[2] = full, fac
	end
end

local function RaceFaction(race)
	if not raceFaction then
		raceFaction = {}
		if C_CreatureInfo and C_CreatureInfo.GetRaceInfo then
			for id = 1, 255 do
				local _, ri = pcall(C_CreatureInfo.GetRaceInfo, id)
				if type(ri) == "table" and ok(ri.clientFileString) and ok(ri.raceName) and not raceNames[ri.clientFileString] then
					raceNames[ri.clientFileString] = ri.raceName
				end
				local fi = type(ri) == "table" and select(2, pcall(C_CreatureInfo.GetFactionInfo, id))
				if type(fi) ~= "table" then fi = nil end
				if fi and ok(ri.clientFileString) and ok(fi.groupTag) then
					local cur = raceFaction[ri.clientFileString]
					raceFaction[ri.clientFileString] = (cur and cur ~= fi.groupTag) and false or fi.groupTag
				end
			end
		end
	end
	return raceFaction[race] or nil -- false (ambiguous, e.g. a race on both factions such as Skyborne) -> nil
end
-- Preferred faction for an entry: stored UnitFactionGroup (field 8). Race-map fill is only used when that
-- is missing and the race is unambiguous. Skyborne exists on both sides, so its token alone is not used to color.
function ns.EntryFaction(e)
	if not e then return end
	if PlayableFaction(e[FAC]) then return e[FAC] end
	if e[RACE] then
		local f = RaceFaction(e[RACE])
		if PlayableFaction(f) then return f end
	end
end

---------------------------------------------------------------------------
-- Race / gender / class (stored as tokens; existing values are kept when a read fails or is secret)
---------------------------------------------------------------------------
local SEXES = { [2] = "M", [3] = "F" }
local function str(v) return ok(v) and type(v) == "string" and v ~= "" and v or nil end
local function StoreTraits(e, raceTok, raceLoc, sex, classTok)
	if not e then return end
	raceTok, raceLoc, classTok = str(raceTok), str(raceLoc), str(classTok)
	if raceTok then e[RACE] = raceTok; if raceLoc then raceNames[raceTok] = raceLoc end end
	if ok(sex) and SEXES[sex] then e[SEX] = SEXES[sex] end
	if classTok then e[CLASS] = classTok end
end
-- Guild from a unit token only (GetGuildInfo has no GUID form). Secret or failed reads keep the stored value;
-- a successful empty result clears it (they left the guild, or were never in one).
local function StoreGuild(e, unit)
	if not e or not unit then return end
	local okc, name = pcall(GetGuildInfo, unit)
	if not okc or issecret(name) then return end
	if type(name) == "string" and name ~= "" then e[GUILD] = name else e[GUILD] = nil end
end
-- Level from a unit token only (UnitLevel has no GUID form). Secret or failed reads keep the stored value.
-- The client returns -1 (or the display string "??") for a skull / unknown-high level; we store -1 and show "??".
-- A missing field stays nil (blank in the list) until a successful read.
local function StoreLevel(e, unit)
	if not e or not unit or not UnitLevel then return end
	local okc, lvl = pcall(UnitLevel, unit)
	if not okc or lvl == nil or issecret(lvl) then return end
	if type(lvl) == "string" then
		if lvl == "??" or lvl == "?" then e[LEVEL] = -1; return end
		lvl = tonumber(lvl)
	end
	if type(lvl) ~= "number" then return end
	if lvl < 0 then e[LEVEL] = -1 else e[LEVEL] = math.floor(lvl) end
end
-- Display: "??" for a stored skull, "" if never recorded, otherwise the number.
function ns.LevelText(e)
	if not e then return "" end
	local lvl = e[LEVEL]
	if lvl == nil then return "" end
	if type(lvl) == "number" and lvl < 0 then return "??" end
	if lvl == "??" or lvl == "?" then return "??" end
	return tostring(lvl)
end
local function UnitTraits(unit, e)
	if not e then return end
	pcall(function()
		local lr, er = UnitRace(unit)
		local _, cf = UnitClass(unit)
		StoreTraits(e, er, lr, UnitSex(unit), cf)
	end)
	StoreGuild(e, unit)
	StoreLevel(e, unit)
end
local function GUIDTraits(guid, e)
	if not e or not ok(guid) then return end
	local okc, _, ec, lr, er, sx = pcall(GetPlayerInfoByGUID, guid)
	if okc then StoreTraits(e, er, lr, sx, ec) end
end
ns.UnitTraits = UnitTraits

function ns.RaceName(tok)
	if not tok then return end
	if not raceNames[tok] and not raceFaction then RaceFaction(tok) end -- builds the race table once
	return raceNames[tok] or tok
end
-- Concise race: Forever's localized race name can carry a faction/clan title before the core race
-- (e.g. "Windshaper Skyborne" for token "Skyborne"). If the last word of the name equals the race token, show just
-- that word. Multi-word races whose token is the joined name ("Night Elf" / NightElf) stay intact, as do names
-- that don't end with the token (e.g. "Undead" / Scourge, or other locales).
local raceShort = {}
function ns.RaceShort(tok)
	if not tok then return end
	local name = ns.RaceName(tok)
	local c = raceShort[name]
	if c then return c end
	local last = name:match("(%S+)%s*$")
	c = (last and last ~= name and last:lower() == tok:lower()) and last or name
	raceShort[name] = c
	return c
end

function ns.ClassName(tok, sex)
	if not tok then return end
	local t = (sex == "F" and LOCALIZED_CLASS_NAMES_FEMALE) or LOCALIZED_CLASS_NAMES_MALE
	return (type(t) == "table" and t[tok]) or (tok:sub(1, 1) .. tok:sub(2):lower())
end
-- Gender icons use the default-UI character-creation gender sheet
-- (Interface\Glues\CharacterCreate\UI-CharacterCreate-Gender): male on the left half, female on the right.
-- The sheet is a neutral figure, then tinted blue (male) / red (female). ♂/♀ glyphs are missing from default fonts;
-- the previous charactercreate-gendericon-* body-type atlases looked like a large blue/red figure in the list.
-- If the file can't be applied, colored M/F text is used instead.
local GENDER_TEX = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Gender"
local GENDER_TW, GENDER_TH = 128, 64
local GENDER = {
	M = { tex = GENDER_TEX, l = 0, r = 0.5, t = 0, b = 1, cr = 90, cg = 160, cb = 255, hex = "ff5aa0ff" },
	F = { tex = GENDER_TEX, l = 0.5, r = 1, t = 0, b = 1, cr = 255, cg = 90, cb = 110, hex = "ffff5a6e" },
}
local genderMarkup = {}
-- For list textures: path, r, g, b (0-1), hex, left/right/top/bottom tex coords.
function ns.GenderInfo(sex)
	local g = GENDER[sex]
	if not g then return end
	return g.tex, g.cr / 255, g.cg / 255, g.cb / 255, g.hex, g.l, g.r, g.t, g.b
end
function ns.ApplyGenderIcon(tex, sex)
	if not tex then return false end
	local path, r, g, b, _, l, rr, tt, bb = ns.GenderInfo(sex)
	if not path then
		if tex.Hide then tex:Hide() end
		return false
	end
	tex:SetTexture(path)
	if tex.SetTexCoord then tex:SetTexCoord(l, rr, tt, bb) end
	if tex.SetDesaturated then tex:SetDesaturated(true) end
	if tex.SetVertexColor then tex:SetVertexColor(r, g, b) end
	tex:Show()
	return true
end
function ns.GenderMarkup(sex)
	local g = GENDER[sex]
	if not g then return sex end
	local m = genderMarkup[sex]
	if not m then
		local left = math.floor(g.l * GENDER_TW + 0.5)
		local right = math.floor(g.r * GENDER_TW + 0.5)
		local top = math.floor(g.t * GENDER_TH + 0.5)
		local bot = math.floor(g.b * GENDER_TH + 0.5)
		m = ("|T%s:14:14:0:0:%d:%d:%d:%d:%d:%d:%d:%d:%d|t"):format(g.tex, GENDER_TW, GENDER_TH, left, right, top, bot, g.cr, g.cg, g.cb)
		genderMarkup[sex] = m
	end
	return m
end
-- Kills/Deaths are only meaningful versus the opposing faction (duels / FFA are ignored).
function ns.HasCounters(e)
	if not e then return false end
	local fac = ns.EntryFaction and ns.EntryFaction(e)
	return not (fac and SameFaction(fac))
end

-- "Human <gender icon> Warrior" (class part class-colored when colored is true); "" when nothing is known
function ns.TraitText(e, colored)
	local parts = {}
	if e[RACE] then parts[#parts + 1] = ns.RaceShort(e[RACE]) end
	if e[SEX] then parts[#parts + 1] = ns.GenderMarkup(e[SEX]) end
	if e[CLASS] then
		local c = ns.ClassName(e[CLASS], e[SEX])
		local col = colored and type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS[e[CLASS]]
		if col and col.colorStr then c = "|c" .. col.colorStr .. c .. "|r" end
		parts[#parts + 1] = c
	end
	local lvl = ns.LevelText(e)
	if lvl ~= "" then parts[#parts + 1] = lvl end
	return table.concat(parts, " ")
end

-- Class icon for the Recent window: Forever's classicon-<class> atlas (GetClassAtlas,
-- Blizzard_SharedXML/SharedConstants.lua:44), else Interface\TargetingFrame\UI-Classes-Circles
-- with CLASS_ICON_TCOORDS. Returns atlas, or nil, file, coords. Nil if class is unknown.
function ns.ClassIcon(classTok)
	if type(classTok) ~= "string" or classTok == "" then return end
	local seen = {}
	local cands = {}
	if GetClassAtlas then
		cands[#cands + 1] = GetClassAtlas(classTok)
		local low = classTok:lower()
		if low ~= classTok then cands[#cands + 1] = GetClassAtlas(low) end
	end
	cands[#cands + 1] = "classicon-" .. classTok
	cands[#cands + 1] = "classicon-" .. classTok:lower()
	local info = C_Texture and C_Texture.GetAtlasInfo
	if info then
		for i = 1, #cands do
			local a = cands[i]
			if type(a) == "string" and a ~= "" and not seen[a] then
				seen[a] = true
				local okc, r = pcall(info, a)
				if okc and r then return a end
			end
		end
	end
	local coords = CLASS_ICON_TCOORDS and (CLASS_ICON_TCOORDS[classTok] or CLASS_ICON_TCOORDS[classTok:upper()])
	if coords then return nil, "Interface\\TargetingFrame\\UI-Classes-Circles", coords end
end
function ns.ApplyClassIcon(tex, classTok)
	if not tex then return end
	local atlas, file, coords = ns.ClassIcon(classTok)
	if atlas then
		if tex.SetTexCoord then tex:SetTexCoord(0, 1, 0, 1) end
		tex:SetAtlas(atlas)
		tex:Show()
	elseif file then
		tex:SetTexture(file)
		if coords then tex:SetTexCoord(coords[1], coords[2], coords[3], coords[4]) end
		tex:Show()
	else
		tex:Hide()
	end
end

-- Resolve a player GUID that has no unit token (death recap / PARTY_KILL): key, full, faction
local function ResolveGUID(guid, nameHint)
	local key = byGUID[guid]
	local s = seen[guid]
	if s then return key or ns.Find(s[1]), s[1], s[2] end
	local okc, _, _, _, race, _, name = pcall(GetPlayerInfoByGUID, guid)
	if not okc then return key end
	local full
	if ok(nameHint) and type(nameHint) == "string" and nameHint ~= "" then full = nameHint
	elseif ok(name) and name ~= "" then full = name end
	local fac = ok(race) and RaceFaction(race) or nil
	return key or (full and ns.Find(full)), full, fac
end

---------------------------------------------------------------------------
-- Mutations (designation only; counters are changed solely by detected kills)
---------------------------------------------------------------------------
function ns.Changed()
	if ns.UpdateButton then ns.UpdateButton() end
	if ns.RefreshList then ns.RefreshList() end
	if ns.RefreshRecent then ns.RefreshRecent() end
end

local function Drop(key, msg)
	local e = db.p[key]
	if not e then return end
	if e[GUID] and byGUID[e[GUID]] == key then byGUID[e[GUID]] = nil end
	db.p[key] = nil
	if ns.ForgetTargeting then ns.ForgetTargeting(key) end
	Print(msg or (e[NAME] .. " removed from the list."))
end

-- Store a known playable faction on a listed entry. Same-faction Kill on Sight is downgraded to Hostile
-- (same-faction players can only be Friendly or Hostile). Never removes the entry. Returns true if designation changed.
local function StoreFaction(key, fac, e)
	e = e or (key and db.p[key])
	if not e or not PlayableFaction(fac) then return end
	e[FAC] = fac
	if SameFaction(fac) and e[1] == KOS then
		e[1] = HOSTILE
		Print(("%s was Kill on Sight; same-faction players can only be Friendly or Hostile — set to Hostile."):format(NamedE(e)))
		return true
	end
end
ns.StoreFaction = StoreFaction

-- Fill missing race / gender / class / faction from GetPlayerInfoByGUID(lastGUID). Never overwrites a
-- known value with nil. Guild is unit-only and is not filled here. Same-faction KOS is clamped to Hostile.
-- Returns whether any field (including a KOS clamp) changed.
local function NeedsGapFill(e)
	return e and ok(e[GUID]) and not (e[RACE] and e[SEX] and e[CLASS] and e[FAC])
end
local function FillFromGUID(e, key, guid)
	if not e then return end
	guid = guid or e[GUID]
	if not ok(guid) or type(guid) ~= "string" then return end
	if e[RACE] and e[SEX] and e[CLASS] and e[FAC] and not (SameFaction(e[FAC]) and e[1] == KOS) then return end
	local r0, s0, c0, f0, d0 = e[RACE], e[SEX], e[CLASS], e[FAC], e[1]
	GUIDTraits(guid, e)
	key = key or (e[GUID] and byGUID[e[GUID]]) or (e[NAME] and ns.Find(e[NAME]))
	if not e[FAC] then
		local fac = ok(e[RACE]) and RaceFaction(e[RACE]) or nil
		if PlayableFaction(fac) then StoreFaction(key, fac, e) end
	else
		StoreFaction(key, e[FAC], e)
	end
	return (e[RACE] ~= r0 or e[SEX] ~= s0 or e[CLASS] ~= c0 or e[FAC] ~= f0 or e[1] ~= d0)
end

-- Login / entering the world: fill a few incomplete entries per frame so a large list stays cheap.
local fillQ, fillQueued, fillPending = {}, {}, false
local FILL_BATCH = 4
local function PumpFill()
	fillPending = false
	if not db or not db.p then return end
	local n, changed = 0, false
	while n < FILL_BATCH do
		local key = table.remove(fillQ, 1)
		if not key then break end
		fillQueued[key] = nil
		n = n + 1
		local e = db.p[key]
		if e then
			if FillFromGUID(e, key) then changed = true end
		end
	end
	if #fillQ > 0 then
		fillPending = true
		C_Timer.After(0, PumpFill)
	elseif changed and ns.RefreshList then
		ns.RefreshList()
	end
end
function ns.QueueGapFill()
	if not db or not db.p then return end
	for key, e in pairs(db.p) do
		if NeedsGapFill(e) and not fillQueued[key] then
			fillQueued[key] = true
			fillQ[#fillQ + 1] = key
		end
	end
	if #fillQ > 0 and not fillPending then
		fillPending = true
		C_Timer.After(0, PumpFill)
	end
end

-- d = nil removes. fac = the player's faction when known (unit/GUID adds). Returns key.
-- Same-faction players can be added, but only as Friendly or Hostile: KOS is rejected or clamped.
function ns.Set(full, guid, d, key, fac)
	key = key or (guid and byGUID[guid]) or ns.Find(full)
	local e = key and db.p[key]
	local knownFac = PlayableFaction(fac) and fac or (e and PlayableFaction(e[FAC]) and e[FAC]) or nil
	if d == KOS and SameFaction(knownFac) then
		if e then
			StoreFaction(key, knownFac, e)
			if e[1] ~= KOS then
				Print(("%s can't be Kill on Sight (same faction)."):format(NamedE(e)))
			end
			ns.Changed()
			return key
		end
		d = HOSTILE
	end
	if not d then
		if not e then return end
		Drop(key)
	elseif e then
		if e[1] ~= d then
			Print(("%s: %s -> %s."):format(NamedE(e), ns.Color(e[1], ns.DNAME[e[1]]), ns.Color(d, ns.DNAME[d])))
		end
		e[1] = d
		SetGUID(key, e, guid)
		if PlayableFaction(fac) then e[FAC] = fac end
	elseif full then
		key = Key(full)
		e = { d, 0, 0, full }
		db.p[key] = e
		SetGUID(key, e, guid)
		if PlayableFaction(fac) then e[FAC] = fac end
		Print(("%s added as %s%s."):format(Named(full, e[FAC]), ns.Color(d, ns.DNAME[d]),
			e[FAC] and "" or " |cff888888(unverified until seen)|r"))
	else
		return
	end
	ns.Changed()
	return key
end

-- Add/change from a unit. Also records a sighting (time, zone, race/sex/class; faction via ns.Set) so the player
-- appears in the Recent window right away. Pre-resolved values (unit menu) may be passed in.
function ns.SetUnit(unit, d, full, guid, fac, key)
	if not full then key, full, guid, fac = ns.UnitKey(unit) end
	if not full then return end
	local k = ns.Set(full, guid, d, key, fac)
	local e = k and d and db.p[k]
	if e then
		local okg, ug = pcall(UnitGUID, unit)
		if not guid or (okg and ok(ug) and ug == guid) then UnitTraits(unit, e) end -- same player still on that unit
		ns.Seen(e, true)
		ns.Changed() -- refreshes button, list and Recent (Recent defers in combat)
	end
	return k
end

local function InWorld() return opts.inst or not IsInInstance() end

-- Record a sighting (persists: time() + zone). Recent window refresh is coalesced.
local refreshPending
local function FlushRecent() refreshPending = nil; if ns.RefreshRecent then ns.RefreshRecent() end end
ns.RECENT_STORE_CAP = 50
ns.RECENT_MAX_CHOICES = { 10, 25, 50 }
function ns.RecentMax()
	local v = opts and tonumber(opts.recentMax)
	if v == 10 or v == 25 or v == 50 then return v end
	return 25
end
-- Hard cap: at most 50 entries keep a last-seen time. Oldest beyond that are cleared (they stay on the list).
function ns.CullRecents()
	local ents = db and db.p
	if not ents then return 0 end
	local cap, list = ns.RECENT_STORE_CAP, {}
	for _, e in pairs(ents) do
		if e[SEEN] then list[#list + 1] = e end
	end
	if #list <= cap then return 0 end
	table.sort(list, function(a, b) return (a[SEEN] or 0) > (b[SEEN] or 0) end)
	local n = 0
	for i = cap + 1, #list do
		list[i][SEEN] = nil
		n = n + 1
	end
	return n
end

function ns.Seen(e, hasUnit)
	e[SEEN] = time()
	local z = GetZoneText()
	if ok(z) and z ~= "" then e[ZONE] = z end
	-- Sighting with no usable unit (death recap, kill, honor): fill any trait/faction gaps from lastGUID.
	-- Unit sightings already use UnitTraits / UnitFactionGroup; don't guess faction from the GUID then.
	if not hasUnit and NeedsGapFill(e) then FillFromGUID(e) end
	ns.CullRecents()
	if not refreshPending and ns.RecentShown and ns.RecentShown() then
		refreshPending = true
		C_Timer.After(1, FlushRecent)
	end
end

-- Per-player note (plain text, max NOTE_MAX chars; "|" is replaced so notes can't inject UI escape codes).
-- Flatten newlines for single-line chat (tooltips keep the original line breaks).
function ns.NoteChat(text)
	return (text or ""):gsub("[\r\n]+", " / ")
end

-- Per-player note (plain text, max NOTE_MAX chars; "|" is replaced so notes can't inject UI escape codes).
-- Newlines are stored and shown in tooltips; chat messages use a " / " stand-in.
function ns.SetNote(key, text)
	local e = key and db.p[key]
	if not e then return end
	text = strtrim(((text or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("|", "/")))
	if #text > ns.NOTE_MAX then text = text:sub(1, ns.NOTE_MAX) end
	if text == "" then
		if not e[NOTE] then return end
		e[NOTE] = nil
		Print("Note cleared for " .. NamedE(e) .. ".")
	else
		if e[NOTE] == text then return end
		e[NOTE] = text
		Print(("Note saved for %s: %s"):format(NamedE(e), ns.NoteChat(text)))
	end
	ns.Changed()
end

-- "Name is Kill on Sight (Kills 1, Deaths 3) - Note: ...". Counters omitted for same-faction players. At most once per 60 s per player, counted from the
-- last message actually printed (any trigger); calls inside the window are dropped and don't extend it.
local lastAnnounce = {}
function ns.Announce(key)
	local e = key and db.p[key]
	if not e then return end
	local now = GetTime()
	if now - (lastAnnounce[key] or -1e9) < 60 then return end
	lastAnnounce[key] = now
	local note = e[NOTE] and (" - Note: " .. ns.NoteChat(e[NOTE])) or ""
	local counters = ns.HasCounters(e) and (" (Kills %d, Deaths %d)"):format(e[3], e[2]) or ""
	Print(("%s is %s%s%s."):format(NamedE(e), ns.Color(e[1], ns.DLONG[e[1]]), counters, note))
	return true
end

---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- Debug traces (cheap when off: one flag check, no extra events or allocations)
---------------------------------------------------------------------------
local dbgKills, dbgDeaths = false, false
local KLOG_N = 8
local klog, klogI = {}, 1
for i = 1, KLOG_N do klog[i] = { ev = "", guid = "", name = "", fac = "", ok = false, why = "" } end
local function TracingKills() return ns.debug or dbgKills end
local function TracingDeaths() return ns.debug or dbgDeaths end
local function LogKill(ev, guid, name, fac, ok, why)
	if not TracingKills() then return end
	local r = klog[klogI]
	r.ev, r.guid, r.name, r.fac, r.ok, r.why = ev, guid or "", name or "", fac or "", not not ok, why or ""
	klogI = klogI % KLOG_N + 1
	Print("|cff88ccff[debug kills]|r " .. ev
		.. " name=" .. (name ~= "" and name or "?")
		.. " guid=" .. (guid ~= "" and guid or "?")
		.. " fac=" .. (fac ~= "" and tostring(fac) or "?")
		.. (ok and " counted" or " not counted")
		.. (why ~= "" and (" (" .. why .. ")") or ""))
end
ns.LogKill = LogKill -- used from Honor/PARTY paths below
local dlog, dlogN = {}, 0
local function LogDeath(line)
	if not TracingDeaths() then return end
	dlogN = dlogN + 1
	dlog[dlogN] = line
	if dlogN > 24 then
		for i = 1, 12 do dlog[i] = dlog[i + 12] end
		for i = 13, dlogN do dlog[i] = nil end
		dlogN = 12
	end
	Print("|cff88ccff[debug deaths]|r " .. line)
end
ns.LogDeath = LogDeath

-- They killed me: PLAYER_DEAD -> C_DeathRecap
---------------------------------------------------------------------------
local function OnKilledBy(guid, hint)
	local key, full, fac = ResolveGUID(guid, hint)
	if SameFaction(fac) then
		if key then StoreFaction(key, fac) end
		LogKill("death", guid, full, fac, false, "same faction (duel/FFA ignored)")
		LogDeath("killer is same faction; ignored guid=" .. tostring(guid) .. " name=" .. tostring(full))
		return
	end
	local e = key and db.p[key]
	if not e then
		if not opts.auto then
			LogKill("death", guid, full, fac, false, "auto-add off")
			LogDeath("unlisted killer, auto-add off guid=" .. tostring(guid) .. " name=" .. tostring(full))
			return
		end
		if not full then
			Print("You were killed by a player, but their name could not be read.")
			LogDeath("killer name unreadable guid=" .. tostring(guid))
			return
		end
		key = ns.Set(full, guid, HOSTILE, nil, fac)
		e = key and db.p[key]
		if not e then
			LogKill("death", guid, full, fac, false, "add failed")
			return
		end
	else
		StoreFaction(key, fac) -- listed: keep designation; store faction
	end
	e[2] = e[2] + 1
	LogKill("death", guid, e[NAME], e[FAC] or fac, true, "deaths=" .. tostring(e[2]))
	GUIDTraits(guid, e)
	ns.Seen(e)
	Print(("Killed by %s - %s (Kills %d, Deaths %d)."):format(NamedE(e), ns.Color(e[1], ns.DNAME[e[1]]), e[3], e[2]))
	ns.Changed()
end

local deathToken, deathHandled = 0, true
local function TryRecap(token, last)
	if token ~= deathToken or deathHandled then return end
	local readable, sawPet = false, false
	if C_DeathRecap and C_DeathRecap.GetRecapEvents then
		local okc, events = pcall(C_DeathRecap.GetRecapEvents)
		if okc and ok(events) and type(events) == "table" and #events > 0 then
			readable = true
			for i = 1, #events do -- [1] is the killing blow; skip non-players (pets, NPCs, environment)
				local ev = events[i]
				local g = ev and ev.sourceGUID
				local gOk = ok(g) and type(g) == "string"
				if TracingDeaths() then
					local src = ev and ev.sourceName
					LogDeath(("recap[%d] sourceGUID=%s%s sourceName=%s%s"):format(
						i,
						gOk and g or tostring(g),
						(g ~= nil and not gOk) and " (secret/invalid)" or "",
						ok(src) and tostring(src) or tostring(src),
						(src ~= nil and not ok(src)) and " (secret)" or ""))
				end
				if gOk then
					if g:find("^Player%-") and g ~= myGUID then
						deathHandled = true
						OnKilledBy(g, ev.sourceName)
						return
					elseif g:find("^Pet%-") then
						sawPet = true
						LogDeath("recap[" .. i .. "] is a pet (owner unknown)")
					end
				end
			end
		end
	end
	if readable and not sawPet then deathHandled = true; return end -- NPC / environmental death: stay silent
	if last then
		deathHandled = true
		if lastHostile.name and GetTime() - lastHostile.t < 20 then
			Print(("%s Last hostile player you targeted: %s  (/iff add %s)"):format(
				sawPet and "A pet landed the kill, so the owner is unknown." or "Couldn't read your killer from the death recap.",
				lastHostile.name, lastHostile.name))
		end
	end
end

---------------------------------------------------------------------------
-- I killed them: PARTY_KILL (primary), honor-kill message while solo (fallback)
---------------------------------------------------------------------------
local function Credit(key)
	local e = db.p[key]
	if not e then return end
	if SameFaction(e[FAC] or ns.EntryFaction(e)) then return end -- duels / FFA: no credit
	local now = GetTime()
	if now - (recentCredit[key] or -100) < 5 then return end
	recentCredit[key] = now
	e[3] = e[3] + 1
	ns.Seen(e)
	Print(("You killed %s (Kills %d, Deaths %d)."):format(ns.Color(e[1], NamedE(e)), e[3], e[2]))
	ns.Changed()
end

local function BuildHonorPattern()
	local fmt = COMBATLOG_HONORGAIN
	if type(fmt) ~= "string" then return end
	fmt = fmt:gsub("%%%d?%$?s", "\001", 1)
	fmt = fmt:gsub("%%%d?%$?s", "\002"):gsub("%%%d?%$?d", "\003")
	fmt = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$%%])", "%%%1")
	fmt = fmt:gsub("\001", "(.-)"):gsub("\002", ".-"):gsub("\003", "%%d+")
	return "^" .. fmt
end

-- I killed them: credit a listed player (designation unchanged), or auto-add an unlisted enemy as Hostile.
local function OnIKilled(guid, nameHint)
	local key, full, fac = ResolveGUID(guid, nameHint)
	if SameFaction(fac) then
		if key then StoreFaction(key, fac) end
		LogKill("PARTY_KILL", guid, full, fac, false, "same faction (duel/FFA ignored)")
		return
	end
	local e = key and db.p[key]
	if not e then
		if not opts.auto or not full or not OpposingFaction(fac) then
			LogKill("PARTY_KILL", guid, full, fac, false, (not opts.auto and "auto-add off")
				or (not full and "no name")
				or (not OpposingFaction(fac) and "faction not opposing/unknown")
				or "skipped")
			return
		end
		key = ns.Set(full, guid, HOSTILE, nil, fac)
		e = key and db.p[key]
		if not e then LogKill("PARTY_KILL", guid, full, fac, false, "add failed"); return end
	else
		StoreFaction(key, fac)
	end
	if guid then GUIDTraits(guid, e) end
	local before = e[3]
	Credit(key)
	LogKill("PARTY_KILL", guid, e[NAME], e[FAC] or fac, e[3] ~= before, e[3] == before and "deduped" or ("kills=" .. tostring(e[3])))
end

local function HonorFallback(victim)
	if not victim or victim == "" then return end
	local key = ns.Find(victim) or ns.Find(victim:match("^[^-]+") or victim)
	if key then
		local e = db.p[key]
		local before = e and e[3]
		Credit(key)
		LogKill("honor", nil, victim, e and e[FAC], e and e[3] ~= before, (e and e[3] == before) and "deduped" or "honor fallback")
		return
	end
	if not opts.auto then LogKill("honor", nil, victim, nil, false, "auto-add off"); return end
	-- Honor text has no GUID; use a recent sighting of this name to confirm they are an enemy.
	local want = Key(victim:match("^[^-]+") or victim)
	local full, fac
	for _, s in pairs(seen) do
		if type(s[1]) == "string" and Key(s[1]) == want then
			full, fac = s[1], s[2]
			break
		end
	end
	if full and OpposingFaction(fac) then
		key = ns.Set(full, nil, HOSTILE, nil, fac)
		if key then
			local e = db.p[key]
			local before = e and e[3]
			Credit(key)
			LogKill("honor", nil, victim, fac, e and e[3] ~= before, "honor fallback auto-add")
		else
			LogKill("honor", nil, victim, fac, false, "auto-add failed")
		end
	else
		LogKill("honor", nil, victim, fac, false, full and "same faction or unknown" or "no recent sighting")
	end
end

---------------------------------------------------------------------------
-- Targeting you: listed players whose current target is you
-- (nameplates, target, mouseover, focus, and group members' targets when ext is on).
---------------------------------------------------------------------------
local aimByUnit, aimCount = {}, {} -- unit token -> key; key -> number of units
local function AimNotify(key, on, src)
	local e = key and db.p[key]
	if not e then return end
	if ns.debug then
		Print("|cff88ccff[debug]|r targeting: " .. e[NAME] .. (on and " is targeting you" or " is no longer targeting you")
			.. (src and (" (" .. src .. ")") or ""))
	end
	if ns.RefreshRecent then ns.RefreshRecent() end
	if ns.RefreshList then ns.RefreshList() end
end
local function AimClear(unit, src)
	local key = aimByUnit[unit]
	if not key then return end
	aimByUnit[unit] = nil
	local n = (aimCount[key] or 1) - 1
	if n <= 0 then aimCount[key] = nil; AimNotify(key, false, src) else aimCount[key] = n end
end
local function AimSet(unit, key, src)
	if aimByUnit[unit] == key then return end
	AimClear(unit)
	if not key then return end
	aimByUnit[unit] = key
	aimCount[key] = (aimCount[key] or 0) + 1
	if aimCount[key] == 1 then AimNotify(key, true, src) end
end
local function UnitIsMe(unit)
	if not unit or not UnitExists or not UnitExists(unit) then return false end
	local okc, v = pcall(UnitIsUnit, unit, "player")
	return okc and ok(v) and v
end
local function CheckTargeting(unit, src)
	if not unit then return end
	local key = ns.UnitKey(unit)
	local t = unit .. "target"
	if key and db.p[key] and UnitIsMe(t) then AimSet(unit, key, src or unit) else AimClear(unit, src or unit) end
end
function ns.IsTargetingMe(key) return key and aimCount[key] ~= nil end
function ns.ForgetTargeting(key)
	if not key then return end
	for unit, k in pairs(aimByUnit) do if k == key then aimByUnit[unit] = nil end end
	aimCount[key] = nil
end
function ns.DebugTargeting()
	local n = 0
	Print("|cff88ccff[debug targeting]|r listed players currently seen targeting you:")
	for key, _ in pairs(aimCount) do
		local e = db.p[key]
		if e then
			n = n + 1
			local src = {}
			for unit, k in pairs(aimByUnit) do if k == key then src[#src + 1] = unit end end
			table.sort(src)
			Print("  " .. e[NAME] .. " via " .. (#src > 0 and table.concat(src, ", ") or "?"))
		end
	end
	if n == 0 then Print("  none") end
	Print("  sources: nameplates, your target, mouseover, focus"
		.. (opts.ext and ", group members' targets (extended scanning on)" or ", group members' targets (turn on /iff ext)"))
end

---------------------------------------------------------------------------
-- KOS nearby alert sound
-- Kits verified in ui-forever SoundKitConstants.lua (Mainline, used by Forever).
-- LEVELUPSOUND is not defined there, so it is omitted.
-- Volume: Forever's PlaySound / C_Sound.PlaySoundWithOptions accepts volumeOverride
-- (0-1; Combat Audio Alerts uses categoryVolume * 0.01). That is the primary path and
-- does not touch the user's volume CVars. If that argument is unavailable, we briefly
-- scale Sound_SFXVolume by the slider percent, play on the SFX channel, and restore
-- the original CVar after 2s. Overlapping plays share one saved value and one restore
-- timer so the CVar is never left altered. Restore also runs on PLAYER_LOGOUT.
---------------------------------------------------------------------------
ns.KOS_SOUNDS = {
	{ key = "None", label = "None" },
	{ key = "RAID_WARNING", label = "Raid Warning" },
	{ key = "READY_CHECK", label = "Ready Check" },
	{ key = "PVP_THROUGH_QUEUE", label = "PvP Queue Ready" },
	{ key = "ALARM_CLOCK_WARNING_3", label = "Alarm Clock" },
	{ key = "UI_RAID_BOSS_WHISPER_WARNING", label = "Boss Whisper" },
	{ key = "RAID_BOSS_EMOTE_WARNING", label = "Boss Emote" },
	{ key = "MAP_PING", label = "Map Ping" },
	{ key = "IG_PLAYER_INVITE", label = "Invite" },
	{ key = "TELL_MESSAGE", label = "Whisper" },
	{ key = "UI_BNET_TOAST", label = "Battle.net Toast" },
	{ key = "LFG_ROLE_CHECK", label = "Role Check" },
}
local kosSoundLabel = {}
for i = 1, #ns.KOS_SOUNDS do
	kosSoundLabel[ns.KOS_SOUNDS[i].key] = ns.KOS_SOUNDS[i].label
end
function ns.KOSSoundLabel(key)
	return kosSoundLabel[key or (opts and opts.kosSound) or ""] or "Whisper"
end
function ns.KOSSoundKey()
	local k = opts and opts.kosSound
	if not k or k == "" or not kosSoundLabel[k] then return "TELL_MESSAGE" end
	return k
end
function ns.KOSSoundVolume()
	local v = opts and tonumber(opts.kosSoundVol)
	if not v then return 100 end
	if v < 0 then return 0 end
	if v > 100 then return 100 end
	return math.floor(v + 0.5)
end

local savedSFX, sfxRestore
function ns.RestoreSoundVolume()
	if sfxRestore then sfxRestore:Cancel(); sfxRestore = nil end
	if savedSFX ~= nil and SetCVar then
		pcall(SetCVar, "Sound_SFXVolume", savedSFX)
	end
	savedSFX = nil
end
local lastPreview = -1e9
local lastKosAlert = {}
local function KitID(key)
	if not key or key == "None" then return end
	return SOUNDKIT and SOUNDKIT[key]
end
-- Play the configured (or given) kit at the slider volume. preview=true uses a short throttle.
function ns.PlayKOSSound(key, preview)
	key = key or ns.KOSSoundKey()
	if key == "None" then return end
	local kit = KitID(key)
	if not kit then return end
	local volPct = ns.KOSSoundVolume()
	if volPct <= 0 then return end
	local now = GetTime and GetTime() or 0
	if preview then
		if now - lastPreview < 0.35 then return end
		lastPreview = now
	end
	local vol = volPct / 100
	local played
	if C_Sound and C_Sound.PlaySoundWithOptions then
		local okc, success = pcall(C_Sound.PlaySoundWithOptions, {
			soundKitID = kit,
			forceNoDuplicates = true,
			volumeOverride = vol,
		})
		played = okc and success ~= false
	end
	if not played and PlaySound then
		-- Forever SoundDocumentation.lua: PlaySound(kit, uiSoundSubType, forceNoDuplicates, runFinishCallback, overridePriority, volumeOverride)
		local okc, success = pcall(PlaySound, kit, "SFX", false, false, nil, vol)
		played = okc and success ~= false
	end
	if played then return true end
	-- Fallback: scale the current SFX CVar, play, restore after 2s. Never leave it changed.
	if GetCVar and SetCVar and PlaySound then
		if savedSFX == nil then
			local okc, cur = pcall(GetCVar, "Sound_SFXVolume")
			if okc then savedSFX = cur end
		end
		local base = tonumber(savedSFX) or 1
		pcall(SetCVar, "Sound_SFXVolume", base * vol)
		pcall(PlaySound, kit, "SFX")
		if sfxRestore then sfxRestore:Cancel() end
		if C_Timer and C_Timer.After then
			sfxRestore = C_Timer.After(2, function()
				sfxRestore = nil
				ns.RestoreSoundVolume()
			end)
		end
		return true
	end
end
-- Same trigger as the nearby toast (canToast: nameplate or a group member's target). 60 s per player.
function ns.AlertKOS(key)
	if not key or ns.KOSSoundKey() == "None" then return end
	local now = GetTime and GetTime() or 0
	if now - (lastKosAlert[key] or -1e9) < 60 then return end
	lastKosAlert[key] = now
	ns.PlayKOSSound(nil, false)
end

---------------------------------------------------------------------------
-- Options memory footer (only computed while the Options menu is open)
---------------------------------------------------------------------------
local function FmtMem(kb)
	if type(kb) ~= "number" then return "?" end
	if kb >= 1024 then return ("%.1f MB"):format(kb / 1024) end
	if kb >= 10 then return ("%d KB"):format(math.floor(kb + 0.5)) end
	if kb <= 0 then return "0 KB" end
	return ("%.1f KB"):format(kb)
end
-- Approximate SavedVariables list size: string lengths plus a small per-key / per-field overhead.
-- This is not a collector reading; the figure is labeled "~".
function ns.EstimateListMemory()
	local bytes, n = 0, 0
	local ents = db and db.p
	if not ents then return 0, 0 end
	for key, e in pairs(ents) do
		n = n + 1
		bytes = bytes + 40 -- entry table
		if type(key) == "string" then bytes = bytes + #key + 24 else bytes = bytes + 16 end
		if type(e) == "table" then
			for i = 1, 16 do
				local v = e[i]
				local tv = type(v)
				if tv == "string" then bytes = bytes + #v + 24
				elseif tv == "number" or tv == "boolean" then bytes = bytes + 16
				else bytes = bytes + 8
				end
			end
		end
	end
	return bytes, n
end
-- scanAddon=true runs UpdateAddOnMemoryUsage (costly); only do that while Options is open.
-- Two short lines so they fit the Options menu at 1.0 UI scale (a single long line was truncated).
function ns.MemoryFooterLines(scanAddon)
	local bytes = ns.EstimateListMemory()
	local addon = "?"
	if scanAddon then
		if UpdateAddOnMemoryUsage then pcall(UpdateAddOnMemoryUsage) end
		local okc, kb = pcall(function()
			if C_AddOns and C_AddOns.GetAddOnMemoryUsage then
				return C_AddOns.GetAddOnMemoryUsage(ADDON)
			end
			if GetAddOnMemoryUsage then return GetAddOnMemoryUsage(ADDON) end
		end)
		if okc and type(kb) == "number" then addon = FmtMem(kb) end
	end
	return ("List memory: ~%s"):format(FmtMem(bytes / 1024)), ("Addon memory: %s"):format(addon)
end
function ns.MemoryFooter(scanAddon)
	return ns.MemoryFooterLines(scanAddon)
end

---------------------------------------------------------------------------
-- Proximity detection
---------------------------------------------------------------------------
local function Check(unit, canToast, nameplate)
	CheckTargeting(unit)
	local key, full, guid, fac = ns.UnitKey(unit)
	if not full then return end
	local hostileFaction = OpposingFaction(fac)
	if hostileFaction and guid then Remember(guid, full, fac) end
	if unit == "target" and hostileFaction then lastHostile.name, lastHostile.t = full, GetTime() end
	if not key then return end
	StoreFaction(key, fac)
	local e = db.p[key]
	if not e then return end
	UnitTraits(unit, e)
	ns.Seen(e, true)
	if nameplate and opts.chatplates then ns.Announce(key) end -- shared strict 60 s per-player chat throttle
	-- KOS alert sound uses the same nearby trigger as the toast (nameplate / group target),
	-- with its own 60 s per-player throttle, independent of the visual toast.
	if canToast and e[1] == KOS then ns.AlertKOS(key) end
	if not opts.toast[e[1]] then return end
	local now = GetTime()
	if now - (lastToast[key] or -1e9) < opts.thr then return end
	lastToast[key] = now -- seeing them via target/mouseover also suppresses a toast for a while
	if canToast and ns.Toast then ns.Toast(e) end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local f = CreateFrame("Frame")
local H = {}

function H.ADDON_LOADED(name)
	if name ~= ADDON then return end
	f:UnregisterEvent("ADDON_LOADED")
	-- One-time import from legacy SavedVariables still declared in IFF.toc (names unchanged so an
	-- old file can load). Do not rename these globals; the import path depends on them.
	if IFFDB == nil and type(KillOnSightDB) == "table" then IFFDB = KillOnSightDB; Print("Imported your previous list.") end
	KillOnSightDB = nil
	if IFFCharDB == nil and type(KillOnSightCharDB) == "table" then IFFCharDB = KillOnSightCharDB end
	KillOnSightCharDB = nil
	IFFDB = IFFDB or {}
	db = IFFDB
	db.p = db.p or {}
	if next(db.p) == nil then db.v = 2 end
	Migrate()
	db.o = db.o or {}
	opts = db.o
	local hadKosSound = opts.kosSound ~= nil
	for k, v in pairs(DEFAULTS) do
		if opts[k] == nil then
			if type(v) == "table" then opts[k] = { unpack(v) } else opts[k] = v end
		end
	end
	-- Old "Sound for KOS" checkbox: off means no alert sound.
	if not hadKosSound and opts.sound == false then opts.kosSound = "None" end
	opts.sound = opts.kosSound ~= "None"
	opts.recentMax = ns.RecentMax()
	ns.CullRecents() -- once on load: drop last-seen on anything past the stored cap of 50
	IFFCharDB = IFFCharDB or {}
	ns.char = IFFCharDB
	for key, e in pairs(db.p) do if e[GUID] then byGUID[e[GUID]] = key end end
end

-- Extended scanning: group members' targets only (never /who or chat)
local groupTarget = {}
function H.UNIT_TARGET(unit)
	if not ok(unit) or type(unit) ~= "string" then return end
	CheckTargeting(unit, "UNIT_TARGET")
	if opts.ext and (unit:find("^party%d$") or unit:find("^raid%d+$")) then
		local t = groupTarget[unit]
		if not t then t = unit .. "target"; groupTarget[unit] = t end
		Check(t, true) -- also updates targeting-you for that enemy
	end
end
function ns.ApplyExt()
	-- UNIT_TARGET stays registered: it also drives the Targeting You indicator
end

-- Re-read the player's faction tag (login, entering the world, or a late faction pick).
-- Same-faction entries are kept; any leftover Kill on Sight on a same-faction player is clamped to Hostile.
local function RefreshPlayer()
	local guid = UnitGUID("player")
	if ok(guid) then myGUID = guid end
	local fac = UnitFactionGroup("player")
	if not PlayableFaction(fac) then fac = nil end
	local changed = fac ~= myFaction
	myFaction = fac
	if not changed or not db or not db.p then return end
	local clamped = false
	for key, e in pairs(db.p) do
		local efac = e[FAC]
		if not efac and e[GUID] then
			local okc, _, _, _, race = pcall(GetPlayerInfoByGUID, e[GUID])
			if okc and ok(race) then efac = RaceFaction(race) end
		end
		if StoreFaction(key, efac, e) then clamped = true end
		if e[GUID] and not (e[RACE] and e[SEX] and e[CLASS]) then GUIDTraits(e[GUID], e) end
	end
	if clamped and ns.Changed then ns.Changed() end
end

function H.PLAYER_LOGIN()
	RefreshPlayer()
	ns.QueueGapFill() -- any leftover gaps (GUID not cached yet) fill a few per frame
	honorPat = BuildHonorPattern()
	for _, ev in ipairs({ "PLAYER_DEAD", "PARTY_KILL", "CHAT_MSG_COMBAT_HONOR_GAIN", "NAME_PLATE_UNIT_ADDED",
		"NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "PLAYER_FOCUS_CHANGED",
		"PLAYER_ENTERING_WORLD", "UNIT_TARGET", "NEUTRAL_FACTION_SELECT_RESULT", "PLAYER_LOGOUT" }) do
		pcall(f.RegisterEvent, f, ev)
	end
	if ns.InitUI then ns.InitUI() end
	if GetCVar and GetCVar("nameplateShowEnemies") == "0" then
		Print("Enemy nameplates are off, so nearby players can only be detected when you target or mouse over them. Turn them on with Shift+V (or Options > Nameplates).")
	end
end

function H.PLAYER_ENTERING_WORLD()
	RefreshPlayer()
	ns.QueueGapFill() -- GUID cache is often warmer after entering the world
end
function H.PLAYER_LOGOUT()
	if ns.RestoreSoundVolume then ns.RestoreSoundVolume() end
end

function H.NEUTRAL_FACTION_SELECT_RESULT(success)
	if success == false then return end
	RefreshPlayer()
	ns.QueueGapFill()
	if ns.UpdateButton then ns.UpdateButton() end
end

function H.PLAYER_DEAD()
	if not InWorld() then return end
	deathToken = deathToken + 1
	deathHandled = false
	local t = deathToken
	C_Timer.After(0.3, function() TryRecap(t) end)
	C_Timer.After(1.5, function() TryRecap(t) end)
	C_Timer.After(3.0, function() TryRecap(t, true) end)
end

function H.PARTY_KILL(attackerGUID, targetGUID)
	if not ok(attackerGUID) or not ok(targetGUID) or attackerGUID ~= myGUID then return end
	if type(targetGUID) ~= "string" or not targetGUID:find("^Player%-") or not InWorld() then return end
	OnIKilled(targetGUID)
end

local honorQ, honorWaiting = {}, false
local function RunHonorFallback()
	honorWaiting = false
	for i = 1, #honorQ do
		local v = honorQ[i]; honorQ[i] = nil
		HonorFallback(v)
	end
end
function H.CHAT_MSG_COMBAT_HONOR_GAIN(text)
	if not honorPat or not ok(text) or IsInGroup() or not InWorld() then return end
	local victim = text:match(honorPat)
	if victim and victim ~= "" then
		honorQ[#honorQ + 1] = victim
		if not honorWaiting then
			honorWaiting = true
			C_Timer.After(1, RunHonorFallback) -- let PARTY_KILL win if it fires first
		end
	end
end

function H.NAME_PLATE_UNIT_ADDED(unit) if ok(unit) then Check(unit, true, true) end end
function H.NAME_PLATE_UNIT_REMOVED(unit) if ok(unit) then AimClear(unit, "plate-removed") end end
function H.UPDATE_MOUSEOVER_UNIT() Check("mouseover", false) end
function H.PLAYER_FOCUS_CHANGED() CheckTargeting("focus", "focus") end
function H.PLAYER_TARGET_CHANGED()
	Check("target", false)
	local key = ns.UnitKey("target")
	if key then ns.Announce(key) end
	if ns.UpdateButton then ns.UpdateButton() end
end

f:SetScript("OnEvent", function(_, event, ...) H[event](...) end)
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")

-- Wipe every listed player (designations, counters, notes, guild, sightings) but keep options and window positions.
function ns.NukeList()
	local n = 0
	for _ in pairs(db.p) do n = n + 1 end
	wipe(db.p)
	wipe(byGUID)
	wipe(seen); seenN = 0
	wipe(lastToast); wipe(recentCredit)
	wipe(lastAnnounce); wipe(lastKosAlert)
	wipe(honorQ); honorWaiting = false
	lastHostile = { t = 0 }
	wipe(fillQ); wipe(fillQueued); fillPending = false
	wipe(aimByUnit); wipe(aimCount)
	if n == 0 then
		Print("The list is already empty.")
	else
		Print(n == 1 and "Wiped 1 player from the list." or ("Wiped %d players from the list."):format(n))
	end
	ns.Changed()
	return n
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local DWORD = { f = FRIENDLY, friendly = FRIENDLY, h = HOSTILE, hostile = HOSTILE, k = KOS, kos = KOS }

-- "Name Surname"
-- Returns key, nil (empty), or false (refused). Character names never contain digits, so a
-- trailing number (e.g. "/iff set Name Surname 5") is rejected instead of becoming part of the name.
function ns.AddByName(text, d)
	text = text and strtrim(text) or ""
	if text == "" then return end
	if text:find("%d") then
		Print("Names can't contain numbers (kill counters can't be set by hand). Use: /iff add Name Surname [f|h|kos]")
		return false
	end
	local k = ns.Set(text, nil, d)
	if k then -- typed the name of the current target: treat as a unit add (faction check + sighting)
		local _, tfull = ns.UnitKey("target")
		if tfull and Key(tfull) == k then return ns.SetUnit("target", d) end
	end
	return k
end


-- Cheap: only runs when the player types /iff debug level (or faction). No extra events.
function ns.DebugLevel(unit)
	unit = unit or "target"
	Print("|cff88ccff[debug level]|r unit=" .. unit)
	if UnitLevel then
		local okc, lvl = pcall(UnitLevel, unit)
		local sec = lvl ~= nil and issecret(lvl)
		Print("  UnitLevel ok=" .. tostring(okc) .. " secret=" .. tostring(not not sec)
			.. " raw=" .. (okc and not sec and tostring(lvl) or "?")
			.. (okc and not sec and type(lvl) == "number" and lvl < 0 and " (skull/??)" or ""))
	else
		Print("  UnitLevel is not available")
	end
	if unit == "player" then return end
	local key, full = ns.UnitKey(unit)
	local e = key and db.p[key]
	Print("  stored=" .. (e and (ns.LevelText(e) ~= "" and ns.LevelText(e) or "(none)") or (full and "not listed" or "no player")))
end

function ns.DebugCmd(rest)
	rest = strtrim(rest or "")
	if rest == "targeting" then
		ns.DebugTargeting()
		return
	end
	if rest == "kills" then
		dbgKills = not dbgKills
		Print("|cff88ccff[debug kills]|r tracing " .. (dbgKills and "on" or "off") .. " (PARTY_KILL and honor-gain fallback)")
		local n = 0
		for i = 0, KLOG_N - 1 do
			local r = klog[(klogI + i - 1 - 1) % KLOG_N + 1]
			if r and r.ev ~= "" then
				n = n + 1
				Print(("  %s  %s  guid=%s  fac=%s  %s%s"):format(
					r.ev, r.name ~= "" and r.name or "?", r.guid ~= "" and r.guid or "?",
					r.fac ~= "" and r.fac or "?",
					r.ok and "counted" or "not counted",
					r.why ~= "" and (" (" .. r.why .. ")") or ""))
			end
		end
		if n == 0 then Print("  no events recorded yet (enable tracing, then get a kill)") end
		return
	end
	if rest == "deaths" then
		dbgDeaths = not dbgDeaths
		Print("|cff88ccff[debug deaths]|r tracing " .. (dbgDeaths and "on" or "off") .. " (death recap fields, secret status)")
		if dlogN == 0 then
			Print("  no recap parsed yet (enable tracing, then die in PvP)")
		else
			for i = 1, dlogN do Print("  " .. dlog[i]) end
		end
		return
	end
	if rest == "faction" then
		Print("|cff88ccff[debug faction]|r yours=" .. tostring(myFaction or "unknown/neutral"))
		local key, full, guid, fac = ns.UnitKey("target")
		if not full then
			Print("  no player targeted")
			return
		end
		local e = key and db.p[key]
		local raceTok, raceLoc
		if UnitRace then
			local okc, loc, tok = pcall(UnitRace, "target")
			if okc then raceLoc, raceTok = loc, tok end
		end
		Print("  target=" .. tostring(full) .. " guid=" .. tostring(guid or "?")
			.. " UnitFactionGroup=" .. tostring(fac or "nil/secret"))
		Print("  UnitRace=" .. tostring(raceLoc or "?") .. " token=" .. tostring(raceTok or "?"))
		local mapped = raceTok and RaceFaction(raceTok)
		Print("  race-map faction=" .. (mapped ~= nil and tostring(mapped) or "nil (unknown or both-faction race, e.g. Skyborne)"))
		if e then
			Print("  stored faction=" .. tostring(e[FAC] or "nil")
				.. " EntryFaction=" .. tostring(ns.EntryFaction(e) or "nil")
				.. " designation=" .. ns.DNAME[e[1]]
				.. " level=" .. (ns.LevelText(e) ~= "" and ns.LevelText(e) or "nil"))
		else
			Print("  not on the list")
		end
		if (raceTok == "Skyborne" or (raceLoc and tostring(raceLoc):find("Skyborne"))) then
			Print("  Skyborne is on both factions; color and section use stored UnitFactionGroup, not the race token")
		end
		ns.DebugLevel("target")
		return
	end
	if rest == "level" then
		ns.DebugLevel("target")
		return
	end
	if rest == "guild" then
		local key, full = ns.UnitKey("target")
		Print("|cff88ccff[debug guild]|r target=" .. tostring(full or "none"))
		if GetGuildInfo then
			local okc, name = pcall(GetGuildInfo, "target")
			local sec = name ~= nil and issecret(name)
			Print("  GetGuildInfo ok=" .. tostring(okc) .. " secret=" .. tostring(not not sec)
				.. " value=" .. (okc and not sec and tostring(name or "(empty)") or "?"))
		end
		local e = key and db.p[key]
		Print("  stored=" .. tostring(e and e[GUILD] or (e and "(none)" or "not listed")))
		return
	end
	if rest == "gapfill" or rest == "gap" then
		Print("|cff88ccff[debug gapfill]|r entries with a GUID still missing race, gender, class or faction:")
		local n = 0
		for key, e in pairs(db.p) do
			if e[GUID] and not (e[RACE] and e[SEX] and e[CLASS] and e[FAC]) then
				n = n + 1
				Print("  " .. e[NAME] .. " guid=" .. tostring(e[GUID])
					.. " race=" .. tostring(e[RACE] or "-")
					.. " sex=" .. tostring(e[SEX] or "-")
					.. " class=" .. tostring(e[CLASS] or "-")
					.. " fac=" .. tostring(e[FAC] or "-"))
			end
		end
		if n == 0 then Print("  none (all GUID entries are complete, or no GUIDs stored)") end
		return
	end
	if rest == "recent" then
		Print("|cff88ccff[debug recent]|r click-to-target /targetexact on visible Recent rows:")
		if not ns.RecentShown or not ns.RecentShown() then
			Print("  Recent window is hidden")
			return
		end
		local dumped = 0
		if ns.DebugRecentRows then
			dumped = ns.DebugRecentRows()
		end
		if dumped == 0 then Print("  no visible rows") end
		return
	end
	if rest ~= "" then
		Print("Unknown debug command. See /iff help.")
		return
	end
	ns.debug = not ns.debug
	Print("Debug: " .. (ns.debug and "on - target someone to see why the button is shown/hidden; targeting-you changes also print; kill/death traces are recorded" or "off"))
	if ns.debug then
		if ns.UpdateButton then ns.UpdateButton() end
		ns.DebugTargeting()
	end
end

local function Help()
	Print("/iff  or  /iff list - open the list")
	Print("/iff add [Name Surname] [friendly|hostile|kos] - add/set (no name = your target; default hostile). Same-faction players can be Friendly or Hostile, not Kill on Sight; name adds stay unverified until seen")
	Print("/iff remove [Name Surname] - remove (no name = your target)")
	Print("/iff toast friendly|hostile|kos - toggle toasts for that designation")
	Print("/iff sound - toggle the KOS nearby alert sound off / on (Options has the sound list and volume)")
	Print("/iff button [reset|always|lock] - toggle the target button, reset its position (top-center), always show it, lock it")
	Print("/iff debug - toggle general debug (target buttons, targeting-you changes; also records kill/death traces)")
	Print("/iff debug targeting - list listed players currently seen targeting you")
	Print("/iff debug kills - toggle kill tracing (PARTY_KILL / honor fallback) and dump recent traces")
	Print("/iff debug deaths - toggle death-recap tracing and dump the last recap parse")
	Print("/iff debug faction - your faction, your target's faction/race mapping (including Skyborne)")
	Print("/iff debug level - UnitLevel on your target (raw, secret, skull/??) vs the stored level")
	Print("/iff debug guild - GetGuildInfo on your target vs the stored guild")
	Print("/iff debug gapfill - listed players with a GUID still missing race, class, gender or faction")
	Print("/iff debug recent - click-to-target /targetexact macros on visible Recent rows")
	Print("/iff recent [lock|click|friendly] - toggle the Recent Players window, its lock, click-through, Friendly rows")
	Print("/iff ext - toggle extended scanning (party/raid members' targets)")
	Print("/iff toastsize <50-200|reset> | buttonsize <50-200|reset> - size of the toast / target buttons in percent")
	Print("/iff chatplates - also print the player chat message when a listed player's nameplate appears (60 s per player)")
	Print("/iff throttle <seconds> - repeat-toast delay per player (now " .. opts.thr .. ")")
end

SLASH_IFF1 = "/iff"
function ns.SlashCmd(msg) SlashCmdList.IFF(msg) end
SlashCmdList.IFF = function(msg)
	msg = strtrim(msg or "")
	local cmd, rest = msg:match("^(%S*)%s*(.-)$")
	cmd = cmd:lower()
	if cmd == "" or cmd == "list" then
		ns.ToggleList()
	elseif cmd == "add" or cmd == "set" then
		local d = HOSTILE
		local head, last = rest:match("^(.-)%s*(%S+)$")
		if last and DWORD[last:lower()] then d = DWORD[last:lower()]; rest = head end
		local key
		if rest == "" then key = ns.SetUnit("target", d) else key = ns.AddByName(rest, d) end
		if key == nil then Print("Target a player or give a name.") end
	elseif cmd == "remove" or cmd == "del" then
		local key
		if rest == "" then key = ns.UnitKey("target") else key = ns.Find(rest) end
		if key and db.p[key] then ns.Set(nil, nil, nil, key) else Print("Not on the list.") end
	elseif cmd == "recent" then
		ns.RecentCmd(rest:lower())
	elseif cmd == "ext" then
		opts.ext = not opts.ext
		ns.ApplyExt()
		Print("Extended scanning (group members' targets): " .. (opts.ext and "on" or "off"))
	elseif cmd == "toast" and DWORD[rest:lower()] then
		local d = DWORD[rest:lower()]
		opts.toast[d] = not opts.toast[d]
		Print(("Toasts for %s: %s"):format(ns.DNAME[d], opts.toast[d] and "on" or "off"))
	elseif cmd == "debug" then
		ns.DebugCmd(rest:lower())
	elseif cmd == "button" then
		ns.ButtonCmd(rest:lower())
	elseif cmd == "toastsize" or cmd == "buttonsize" then
		local pct = rest:lower() == "reset" and 100 or tonumber((rest:gsub("%%", "")))
		if pct then ns.SetScalePct(cmd == "toastsize" and "toast" or "button", pct)
		else Print("Usage: /iff " .. cmd .. " <50-200> (percent, or reset)") end
	elseif cmd == "chatplates" then
		opts.chatplates = not opts.chatplates
		Print("Chat message when a listed player's nameplate appears: " .. (opts.chatplates and "on" or "off"))
	elseif cmd == "sound" then
		if ns.KOSSoundKey() ~= "None" then
			opts.kosSoundPrev = opts.kosSound
			opts.kosSound = "None"
			opts.sound = false
			Print("KOS alert sound: off")
		else
			opts.kosSound = opts.kosSoundPrev or "TELL_MESSAGE"
			opts.sound = opts.kosSound ~= "None"
			Print("KOS alert sound: " .. ns.KOSSoundLabel(opts.kosSound))
		end
	elseif cmd == "auto" or cmd == "inst" then
		opts[cmd] = not opts[cmd]
		if cmd == "auto" then
			Print("Auto-add unlisted enemies I kill or who kill me: " .. (opts.auto and "on" or "off"))
		else
			Print(cmd .. ": " .. (opts[cmd] and "on" or "off"))
		end
	elseif cmd == "throttle" and tonumber(rest) then
		opts.thr = math.max(10, tonumber(rest))
		Print("Throttle: " .. opts.thr .. "s")
	else
		Help()
	end
end
