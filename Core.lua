-- IFF (Identification Friend or Foe): core data, events, kill attribution, detection, slash commands.
local addonName, addon = ...

local isSecretValue = issecretvalue or function() return false end
local function isReadable(value) return value ~= nil and not isSecretValue(value) end
addon.ok = isReadable

local FRIENDLY, HOSTILE, KOS = 1, 2, 3
addon.FRIENDLY, addon.HOSTILE, addon.KOS = FRIENDLY, HOSTILE, KOS
addon.DNAME  = { "Friendly", "Hostile", "KOS" }
addon.DLONG  = { "Friendly", "Hostile", "Kill on Sight" }
addon.DCOLOR = { "ff40e040", "ffff9a1a", "ffff3333" }
addon.DRGB   = { {0.25, 0.88, 0.25}, {1, 0.6, 0.1}, {1, 0.2, 0.2} }

local IS_FOREVER = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
local NAME_SEPARATOR = " " -- confirmed in game: Forever joins first name and surname with a space
do
	local separatorConstants = Constants and Constants.CharacterNameSeparatorConsts
	if separatorConstants and type(separatorConstants.CHARACTERNAME_SURNAME_SEPARATOR) == "string" then NAME_SEPARATOR = separatorConstants.CHARACTERNAME_SURNAME_SEPARATOR end
end

local DEFAULTS = { toast = { false, true, true }, sound = true, auto = true, inst = false, btn = true, thr = 300, ext = false, recentF = false, chatplates = false, toastScale = 100, minimap = true, minimapLock = false, minimapAngle = 225, splitList = false, kosSound = "TELL_MESSAGE", kosSoundVol = 100, recentMax = 25 }

-- Entry layout (compact array, DB v2): { designation, deaths(killedMe), kills(iKilled), displayName, lastGUID, lastSeen(time()),
--   lastZone, faction, raceToken, sex, classToken, note, guild, level, raceLabel }
-- Keyed by normalized full name only (Forever has rulesets, not named realms).
-- faction (8) is the last known UnitFactionGroup (any playable side); nil = unverified (manual name add).
-- Same-faction players can be listed as Friendly or Hostile only (not Kill on Sight).
-- guild (13) is set from GetGuildInfo when the player is seen as a unit; nil = unknown or not in a guild. Old saves stay valid.
-- level (14) is UnitLevel on a unit sighting: a positive number, or -1 when the client reports a skull / "??".
-- nil means never read (blank in the list). Display uses "??" for -1. GUID gap-fill cannot supply level.
local DISPLAY_NAME_INDEX, GUID_INDEX, LAST_SEEN_INDEX, LAST_ZONE_INDEX, FACTION_INDEX, RACE_TOKEN_INDEX, SEX_INDEX, CLASS_TOKEN_INDEX, NOTE_INDEX, GUILD_INDEX, LEVEL_INDEX = 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
local RACE_LABEL_INDEX = 15
addon.SEEN, addon.ZONE, addon.FAC, addon.RACE, addon.SEX, addon.CLASS, addon.NOTE, addon.GUILD, addon.LEVEL = LAST_SEEN_INDEX, LAST_ZONE_INDEX, FACTION_INDEX, RACE_TOKEN_INDEX, SEX_INDEX, CLASS_TOKEN_INDEX, NOTE_INDEX, GUILD_INDEX, LEVEL_INDEX
addon.NOTE_MAX = 255

local savedData, options                       -- IFFDB, IFFDB.o
local playerKeyByGUID = {}                    -- rebuilt from saved entries on load
local enemySightingsByGUID, enemySightingCount = {}, 0            -- opposing-faction sightings indexed by GUID: {fullName, faction, timestamp}
local lastToastByPlayerKey, lastKillCreditByPlayerKey = {}, {}
local lastHostileTarget = { t = 0 }
local playerGUID, playerFaction
local honorMessagePattern, factionByRaceToken
local localizedRaceNames = {}                 -- raceToken -> localized race name (runtime only)

local function Print(message) print("|cffff5555IFF:|r " .. message) end
addon.Print = Print

-- A playable PvP side from UnitFactionGroup / C_CreatureInfo (not secret, not the API's "Neutral" unchosen state).
-- Comparisons never name a particular side: enemy = any other playable faction than the player's current one.
local function PlayableFaction(faction)
	return isReadable(faction) and type(faction) == "string" and faction ~= "" and faction ~= "Neutral"
end
-- True only when both sides are known playable factions and they match. Unknown is never "same".
local function SameFaction(faction)
	return PlayableFaction(playerFaction) and PlayableFaction(faction) and faction == playerFaction
end
addon.SameFaction = SameFaction
local function OpposingFaction(faction)
	return PlayableFaction(playerFaction) and PlayableFaction(faction) and faction ~= playerFaction
end
addon.OpposingFaction = OpposingFaction

-- Alliance blue / Horde red for the race column and chat. Prefer Forever's GetFactionColor / PLAYER_FACTION_COLORS.
local function FactionRGB(faction)
	if not PlayableFaction(faction) then return end
	local factionColor
	if GetFactionColor then
		factionColor = GetFactionColor(faction)
	end
	if not factionColor and PLAYER_FACTION_COLORS and PLAYER_FACTION_GROUP then
		factionColor = PLAYER_FACTION_COLORS[PLAYER_FACTION_GROUP[faction]]
	end
	if type(factionColor) == "table" then
		if factionColor.GetRGB then return factionColor:GetRGB() end
		if factionColor.r then return factionColor.r, factionColor.g, factionColor.b end
	end
	-- Cata/Mists FrameXMLBase Constants.lua (used if the color table isn't loaded)
	if faction == "Alliance" then return 0.29, 0.33, 0.91 end
	if faction == "Horde" then return 0.90, 0.05, 0.07 end
end
function addon.FactionHex(faction)
	local r, g, b = FactionRGB(faction)
	if not r then return end
	return ("%02x%02x%02x"):format(r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5)
end
-- Colored faction word for chat ("Horde" / "Alliance"); nil if unknown.
function addon.FactionColored(faction)
	if not PlayableFaction(faction) then return end
	local hex = addon.FactionHex(faction)
	if not hex then return faction end
	return "|cff" .. hex .. faction .. "|r"
end
-- "Name (Horde)" with the faction word colored; faction omitted when unknown.
local function Named(name, faction)
	local coloredFaction = addon.FactionColored(faction)
	if coloredFaction and name then return name .. " (" .. coloredFaction .. ")" end
	return name or "?"
end
local function NamedE(entry)
	return entry and Named(entry[DISPLAY_NAME_INDEX], entry[FACTION_INDEX]) or "?"
end


local function Key(fullName) return (fullName:lower():gsub("[%s%-]", "")) end
addon.Key = Key

function addon.Color(designation, text) return "|c" .. addon.DCOLOR[designation] .. text .. "|r" end
function addon.Entries() return savedData.p end
function addon.Opts() return options end
function addon.DisplayName(entry) return entry[DISPLAY_NAME_INDEX] end

function addon.Find(fullName)
	if not fullName or fullName == "" then return end
	local k = Key(fullName)
	if savedData.p[k] then return k end
end

local function SetGUID(key, entry, guid)
	if not guid or entry[GUID_INDEX] == guid then return end
	if entry[GUID_INDEX] and playerKeyByGUID[entry[GUID_INDEX]] == key then playerKeyByGUID[entry[GUID_INDEX]] = nil end
	entry[GUID_INDEX] = guid
	playerKeyByGUID[guid] = key
end

---------------------------------------------------------------------------
-- Migration: v1 keys were "name@realm" with realm in field 5. Merge by name.
---------------------------------------------------------------------------
local function Migrate()
	if (savedData.v or 1) >= 2 then return end
	local oldEntries = savedData.p
	local mergedEntries = {}
	for _, entry in pairs(oldEntries) do
		local name = type(entry[4]) == "string" and entry[4]:gsub("%s*%(.-%)%s*$", "") or nil
		if name and name ~= "" then
			local playerKey = Key(name)
			local mergedEntry = mergedEntries[playerKey]
			local guid, lastSeen, zone = entry[6], entry[7], entry[8]
			if not mergedEntry then
				mergedEntries[playerKey] = { entry[1] or HOSTILE, entry[2] or 0, entry[3] or 0, name, guid, lastSeen, zone }
			else
				mergedEntry[1] = math.max(mergedEntry[1], entry[1] or HOSTILE)       -- KOS > Hostile > Friendly
				mergedEntry[2] = mergedEntry[2] + (entry[2] or 0)
				mergedEntry[3] = mergedEntry[3] + (entry[3] or 0)
				if lastSeen and (not mergedEntry[LAST_SEEN_INDEX] or lastSeen > mergedEntry[LAST_SEEN_INDEX]) then
					mergedEntry[LAST_SEEN_INDEX], mergedEntry[LAST_ZONE_INDEX] = lastSeen, zone or mergedEntry[LAST_ZONE_INDEX]
					if guid then mergedEntry[GUID_INDEX] = guid end
				elseif not mergedEntry[GUID_INDEX] then
					mergedEntry[GUID_INDEX] = guid
				end
			end
		end
	end
	savedData.p = mergedEntries
	savedData.v = 2
end

---------------------------------------------------------------------------
-- Unit identity (guarded: never touches a secret value)
---------------------------------------------------------------------------
-- Returns full, guid, faction  - or nil, nil, nil, reason (reason is used by /iff debug)
local function RawUnitInfo(unit)
	local unitExists = UnitExists(unit)
	if not isReadable(unitExists) then return nil, nil, nil, "UnitExists is secret" end
	if not unitExists then return nil, nil, nil, "no unit" end
	local isPlayer = UnitIsPlayer(unit)
	if not isReadable(isPlayer) then return nil, nil, nil, "UnitIsPlayer is secret" end
	if not isPlayer then return nil, nil, nil, "not a player (NPC/pet)" end
	local guid = UnitGUID(unit)
	if not isReadable(guid) then guid = nil end
	if guid and guid == playerGUID then return nil, nil, nil, "that's you" end
	local name, surname = UnitName(unit)
	if not isReadable(surname) then surname = nil end
	if not isReadable(name) or name == "" or name == UNKNOWNOBJECT then
		name, surname = nil, nil
		if guid then -- fallback: name from the GUID
			local guidName = select(6, GetPlayerInfoByGUID(guid))
			if isReadable(guidName) and guidName ~= "" then name = guidName end
		end
		if not name then return nil, nil, nil, guid and "UnitName secret/unknown and GUID lookup failed" or "UnitName and UnitGUID secret/unknown" end
	end
	local fullName = name
	-- Forever: the second return is the surname (Blizzard_FrameXMLUtil/Camelot/NameUtil.lua). Elsewhere it is a realm: ignored.
	if IS_FOREVER and surname and surname ~= "" and name:sub(-(#surname + #NAME_SEPARATOR)) ~= NAME_SEPARATOR .. surname then fullName = name .. NAME_SEPARATOR .. surname end
	local faction = UnitFactionGroup(unit)
	if not isReadable(faction) then faction = nil end
	return fullName, guid, faction
end

function addon.UnitInfo(unit)
	local callSucceeded, fullName, guid, faction, reason = pcall(RawUnitInfo, unit)
	if callSucceeded then return fullName, guid, faction, reason end
	return nil, nil, nil, "Lua error: " .. tostring(fullName)
end

-- returns key (if listed), full, guid, faction  - or nil, nil, nil, nil, reason
function addon.UnitKey(unit)
	local fullName, guid, faction, reason = addon.UnitInfo(unit)
	if not fullName then return nil, nil, nil, nil, reason end
	local key = (guid and playerKeyByGUID[guid]) or addon.Find(fullName)
	if key and guid then
		local entry = savedData.p[key]
		if entry then SetGUID(key, entry, guid) end
	end
	return key, fullName, guid, faction
end

local function Remember(guid, fullName, faction)
	local sighting = enemySightingsByGUID[guid]
	if not sighting then
		enemySightingCount = enemySightingCount + 1
		if enemySightingCount > 200 then wipe(enemySightingsByGUID); enemySightingCount = 1 end
		enemySightingsByGUID[guid] = { fullName, faction, GetTime() }
	else
		sighting[1], sighting[2], sighting[3] = fullName, faction, GetTime()
	end
end

local function RaceFaction(race)
	if not factionByRaceToken then
		factionByRaceToken = {}
		if C_CreatureInfo and C_CreatureInfo.GetRaceInfo then
			for id = 1, 255 do
				local _, ri = pcall(C_CreatureInfo.GetRaceInfo, id)
				if type(ri) == "table" and isReadable(ri.clientFileString) and isReadable(ri.raceName) and not localizedRaceNames[ri.clientFileString] then
					localizedRaceNames[ri.clientFileString] = ri.raceName
				end
				local fi = type(ri) == "table" and select(2, pcall(C_CreatureInfo.GetFactionInfo, id))
				if type(fi) ~= "table" then fi = nil end
				if fi and isReadable(ri.clientFileString) and isReadable(fi.groupTag) then
					local cur = factionByRaceToken[ri.clientFileString]
					factionByRaceToken[ri.clientFileString] = (cur and cur ~= fi.groupTag) and false or fi.groupTag
				end
			end
		end
	end
	return factionByRaceToken[race] or nil -- false (ambiguous, e.g. a race on both factions such as Skyborne) -> nil
end
-- Preferred faction for an entry: stored UnitFactionGroup (field 8). Race-map fill is only used when that
-- is missing and the race is unambiguous. Skyborne exists on both sides, so its token alone is not used to color.
function addon.EntryFaction(entry)
	if not entry then return end
	if PlayableFaction(entry[FACTION_INDEX]) then return entry[FACTION_INDEX] end
	if entry[RACE_TOKEN_INDEX] then
		local inferredFaction = RaceFaction(entry[RACE_TOKEN_INDEX])
		if PlayableFaction(inferredFaction) then return inferredFaction end
	end
end

---------------------------------------------------------------------------
-- Race / gender / class (stored as tokens; existing values are kept when a read fails or is secret)
---------------------------------------------------------------------------
local SEXES = { [2] = "M", [3] = "F" }
local function str(value) return isReadable(value) and type(value) == "string" and value ~= "" and value or nil end
local function StoreTraits(entry, raceToken, localizedRaceName, sex, classToken)
	if not entry then return end
	raceToken, localizedRaceName, classToken = str(raceToken), str(localizedRaceName), str(classToken)
	if raceToken then
		if entry[RACE_TOKEN_INDEX] ~= raceToken then entry[RACE_LABEL_INDEX] = nil end
		entry[RACE_TOKEN_INDEX] = raceToken
		if localizedRaceName then localizedRaceNames[raceToken] = localizedRaceName end
	end
	if localizedRaceName then entry[RACE_LABEL_INDEX] = localizedRaceName end
	if isReadable(sex) and SEXES[sex] then entry[SEX_INDEX] = SEXES[sex] end
	if classToken then entry[CLASS_TOKEN_INDEX] = classToken end
end
-- Guild from a unit token only (GetGuildInfo has no GUID form). Secret or failed reads keep the stored value;
-- a successful empty result clears it (they left the guild, or were never in one).
local function StoreGuild(entry, unit)
	if not entry or not unit then return end
	local callSucceeded, name = pcall(GetGuildInfo, unit)
	if not callSucceeded or isSecretValue(name) then return end
	if type(name) == "string" and name ~= "" then entry[GUILD_INDEX] = name else entry[GUILD_INDEX] = nil end
end
-- Level from a unit token only (UnitLevel has no GUID form). Secret or failed reads keep the stored value.
-- The client returns -1 (or the display string "??") for a skull / unknown-high level; we store -1 and show "??".
-- A missing field stays nil (blank in the list) until a successful read.
local function StoreLevel(entry, unit)
	if not entry or not unit or not UnitLevel then return end
	local callSucceeded, level = pcall(UnitLevel, unit)
	if not callSucceeded or level == nil or isSecretValue(level) then return end
	if type(level) == "string" then
		if level == "??" or level == "?" then entry[LEVEL_INDEX] = -1; return end
		level = tonumber(level)
	end
	if type(level) ~= "number" then return end
	if level < 0 then entry[LEVEL_INDEX] = -1 else entry[LEVEL_INDEX] = math.floor(level) end
end
-- Display: "??" for a stored skull, "" if never recorded, otherwise the number.
function addon.LevelText(entry)
	if not entry then return "" end
	local level = entry[LEVEL_INDEX]
	if level == nil then return "" end
	if type(level) == "number" and level < 0 then return "??" end
	if level == "??" or level == "?" then return "??" end
	return tostring(level)
end
local function UnitTraits(unit, entry)
	if not entry then return end
	pcall(function()
		local localizedRaceName, raceToken = UnitRace(unit)
		local _, classToken = UnitClass(unit)
		StoreTraits(entry, raceToken, localizedRaceName, UnitSex(unit), classToken)
	end)
	StoreGuild(entry, unit)
	StoreLevel(entry, unit)
end
local function GUIDTraits(guid, entry)
	if not entry or not isReadable(guid) then return end
	local callSucceeded, _, classToken, localizedRaceName, raceToken, sexCode = pcall(GetPlayerInfoByGUID, guid)
	if callSucceeded then StoreTraits(entry, raceToken, localizedRaceName, sexCode, classToken) end
end
addon.UnitTraits = UnitTraits

function addon.RaceName(tok)
	if not tok then return end
	if not localizedRaceNames[tok] and not factionByRaceToken then RaceFaction(tok) end -- builds the race table once
	return localizedRaceNames[tok] or tok
end
-- Concise race: Forever's localized race name can carry a faction/clan title before the core race
-- (e.g. "Windshaper Skyborne" for token "Skyborne"). If the last word of the name equals the race token, show just
-- that word. Multi-word races whose token is the joined name ("Night Elf" / NightElf) stay intact, as do names
-- that don't end with the token (e.g. "Undead" / Scourge, or other locales).
function addon.EntryRaceName(entry)
	local tok = entry[RACE_TOKEN_INDEX]
	local name = entry[RACE_LABEL_INDEX] or addon.RaceName(tok)
	if not tok or not name then return name end
	local last = name:match("(%S+)%s*$")
	return (last and last ~= name and last:lower() == tok:lower()) and last or name
end

function addon.ClassName(tok, sex)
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
function addon.GenderInfo(sex)
	local g = GENDER[sex]
	if not g then return end
	return g.tex, g.cr / 255, g.cg / 255, g.cb / 255, g.hex, g.l, g.r, g.t, g.b
end
function addon.ApplyGenderIcon(tex, sex)
	if not tex then return false end
	local path, r, g, b, _, l, rr, tt, bb = addon.GenderInfo(sex)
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
function addon.GenderMarkup(sex)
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
function addon.HasCounters(entry)
	if not entry then return false end
	local faction = addon.EntryFaction and addon.EntryFaction(entry)
	return not (faction and SameFaction(faction))
end

-- "Human <gender icon> Warrior" (class part class-colored when colored is true); "" when nothing is known
function addon.TraitText(entry, colored)
	local parts = {}
	local race = addon.EntryRaceName(entry)
	if race then parts[#parts + 1] = race end
	if entry[SEX_INDEX] then parts[#parts + 1] = addon.GenderMarkup(entry[SEX_INDEX]) end
	if entry[CLASS_TOKEN_INDEX] then
		local c = addon.ClassName(entry[CLASS_TOKEN_INDEX], entry[SEX_INDEX])
		local col = colored and type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS[entry[CLASS_TOKEN_INDEX]]
		if col and col.colorStr then c = "|c" .. col.colorStr .. c .. "|r" end
		parts[#parts + 1] = c
	end
	local level = addon.LevelText(entry)
	if level ~= "" then parts[#parts + 1] = level end
	return table.concat(parts, " ")
end

-- Class icon for the Recent window: Forever's classicon-<class> atlas (GetClassAtlas,
-- Blizzard_SharedXML/SharedConstants.lua:44), else Interface\TargetingFrame\UI-Classes-Circles
-- with CLASS_ICON_TCOORDS. Returns atlas, or nil, file, coords. Nil if class is unknown.
function addon.ClassIcon(classToken)
	if type(classToken) ~= "string" or classToken == "" then return end
	local checkedAtlasNames = {}
	local cands = {}
	if GetClassAtlas then
		cands[#cands + 1] = GetClassAtlas(classToken)
		local low = classToken:lower()
		if low ~= classToken then cands[#cands + 1] = GetClassAtlas(low) end
	end
	cands[#cands + 1] = "classicon-" .. classToken
	cands[#cands + 1] = "classicon-" .. classToken:lower()
	local info = C_Texture and C_Texture.GetAtlasInfo
	if info then
		for i = 1, #cands do
			local a = cands[i]
			if type(a) == "string" and a ~= "" and not checkedAtlasNames[a] then
				checkedAtlasNames[a] = true
				local callSucceeded, r = pcall(info, a)
				if callSucceeded and r then return a end
			end
		end
	end
	local coords = CLASS_ICON_TCOORDS and (CLASS_ICON_TCOORDS[classToken] or CLASS_ICON_TCOORDS[classToken:upper()])
	if coords then return nil, "Interface\\TargetingFrame\\UI-Classes-Circles", coords end
end
function addon.ApplyClassIcon(tex, classToken)
	if not tex then return end
	local atlas, file, coords = addon.ClassIcon(classToken)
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
	local key = playerKeyByGUID[guid]
	local sighting = enemySightingsByGUID[guid]
	if sighting then return key or addon.Find(sighting[1]), sighting[1], sighting[2] end
	local callSucceeded, _, _, _, race, _, name = pcall(GetPlayerInfoByGUID, guid)
	if not callSucceeded then return key end
	local fullName
	if isReadable(nameHint) and type(nameHint) == "string" and nameHint ~= "" then fullName = nameHint
	elseif isReadable(name) and name ~= "" then fullName = name end
	local faction = isReadable(race) and RaceFaction(race) or nil
	return key or (fullName and addon.Find(fullName)), fullName, faction
end

---------------------------------------------------------------------------
-- Mutations (designation only; counters are changed solely by detected kills)
---------------------------------------------------------------------------
function addon.Changed()
	if addon.UpdateButton then addon.UpdateButton() end
	if addon.RefreshList then addon.RefreshList() end
	if addon.RefreshRecent then addon.RefreshRecent() end
end

local function Drop(key, message)
	local entry = savedData.p[key]
	if not entry then return end
	if entry[GUID_INDEX] and playerKeyByGUID[entry[GUID_INDEX]] == key then playerKeyByGUID[entry[GUID_INDEX]] = nil end
	savedData.p[key] = nil
	if addon.ForgetTargeting then addon.ForgetTargeting(key) end
	Print(message or (entry[DISPLAY_NAME_INDEX] .. " removed from the list."))
end

-- Store a known playable faction on a listed entry. Same-faction Kill on Sight is downgraded to Hostile
-- (same-faction players can only be Friendly or Hostile). Never removes the entry. Returns true if designation changed.
local function StoreFaction(key, faction, entry)
	entry = entry or (key and savedData.p[key])
	if not entry or not PlayableFaction(faction) then return end
	entry[FACTION_INDEX] = faction
	if SameFaction(faction) and entry[1] == KOS then
		entry[1] = HOSTILE
		Print(("%s was Kill on Sight; same-faction players can only be Friendly or Hostile — set to Hostile."):format(NamedE(entry)))
		return true
	end
end
addon.StoreFaction = StoreFaction

-- Fill missing race / gender / class / faction from GetPlayerInfoByGUID(lastGUID). Never overwrites a
-- known value with nil. Guild is unit-only and is not filled here. Same-faction KOS is clamped to Hostile.
-- Returns whether any field (including a KOS clamp) changed.
local function NeedsGapFill(entry)
	return entry and isReadable(entry[GUID_INDEX]) and not (entry[RACE_TOKEN_INDEX] and entry[SEX_INDEX] and entry[CLASS_TOKEN_INDEX] and entry[FACTION_INDEX])
end
local function FillFromGUID(entry, key, guid)
	if not entry then return end
	guid = guid or entry[GUID_INDEX]
	if not isReadable(guid) or type(guid) ~= "string" then return end
	if entry[RACE_TOKEN_INDEX] and entry[SEX_INDEX] and entry[CLASS_TOKEN_INDEX] and entry[FACTION_INDEX] and not (SameFaction(entry[FACTION_INDEX]) and entry[1] == KOS) then return end
	local r0, s0, c0, f0, d0 = entry[RACE_TOKEN_INDEX], entry[SEX_INDEX], entry[CLASS_TOKEN_INDEX], entry[FACTION_INDEX], entry[1]
	GUIDTraits(guid, entry)
	key = key or (entry[GUID_INDEX] and playerKeyByGUID[entry[GUID_INDEX]]) or (entry[DISPLAY_NAME_INDEX] and addon.Find(entry[DISPLAY_NAME_INDEX]))
	if not entry[FACTION_INDEX] then
		local faction = isReadable(entry[RACE_TOKEN_INDEX]) and RaceFaction(entry[RACE_TOKEN_INDEX]) or nil
		if PlayableFaction(faction) then StoreFaction(key, faction, entry) end
	else
		StoreFaction(key, entry[FACTION_INDEX], entry)
	end
	return (entry[RACE_TOKEN_INDEX] ~= r0 or entry[SEX_INDEX] ~= s0 or entry[CLASS_TOKEN_INDEX] ~= c0 or entry[FACTION_INDEX] ~= f0 or entry[1] ~= d0)
end

-- Login / entering the world: fill a few incomplete entries per frame so a large list stays cheap.
local guidFillQueue, guidFillQueued, guidFillScheduled = {}, {}, false
local GUID_FILL_BATCH_SIZE = 4
local function PumpFill()
	guidFillScheduled = false
	if not savedData or not savedData.p then return end
	local processedCount, changed = 0, false
	while processedCount < GUID_FILL_BATCH_SIZE do
		local key = table.remove(guidFillQueue, 1)
		if not key then break end
		guidFillQueued[key] = nil
		processedCount = processedCount + 1
		local entry = savedData.p[key]
		if entry then
			if FillFromGUID(entry, key) then changed = true end
		end
	end
	if #guidFillQueue > 0 then
		guidFillScheduled = true
		C_Timer.After(0, PumpFill)
	elseif changed and addon.RefreshList then
		addon.RefreshList()
	end
end
function addon.QueueGapFill()
	if not savedData or not savedData.p then return end
	for key, entry in pairs(savedData.p) do
		if NeedsGapFill(entry) and not guidFillQueued[key] then
			guidFillQueued[key] = true
			guidFillQueue[#guidFillQueue + 1] = key
		end
	end
	if #guidFillQueue > 0 and not guidFillScheduled then
		guidFillScheduled = true
		C_Timer.After(0, PumpFill)
	end
end

-- d = nil removes. fac = the player's faction when known (unit/GUID adds). Returns key.
-- Same-faction players can be added, but only as Friendly or Hostile: KOS is rejected or clamped.
function addon.Set(fullName, guid, designation, key, faction)
	key = key or (guid and playerKeyByGUID[guid]) or addon.Find(fullName)
	local entry = key and savedData.p[key]
	local knownFac = PlayableFaction(faction) and faction or (entry and PlayableFaction(entry[FACTION_INDEX]) and entry[FACTION_INDEX]) or nil
	if designation == KOS and SameFaction(knownFac) then
		if entry then
			StoreFaction(key, knownFac, entry)
			if entry[1] ~= KOS then
				Print(("%s can't be Kill on Sight (same faction)."):format(NamedE(entry)))
			end
			addon.Changed()
			return key
		end
		designation = HOSTILE
	end
	if not designation then
		if not entry then return end
		Drop(key)
	elseif entry then
		if entry[1] ~= designation then
			Print(("%s: %s -> %s."):format(NamedE(entry), addon.Color(entry[1], addon.DNAME[entry[1]]), addon.Color(designation, addon.DNAME[designation])))
		end
		entry[1] = designation
		SetGUID(key, entry, guid)
		if PlayableFaction(faction) then entry[FACTION_INDEX] = faction end
	elseif fullName then
		key = Key(fullName)
		entry = { designation, 0, 0, fullName }
		savedData.p[key] = entry
		SetGUID(key, entry, guid)
		if PlayableFaction(faction) then entry[FACTION_INDEX] = faction end
		Print(("%s added as %s%s."):format(Named(fullName, entry[FACTION_INDEX]), addon.Color(designation, addon.DNAME[designation]),
			entry[FACTION_INDEX] and "" or " |cff888888(unverified until seen)|r"))
	else
		return
	end
	addon.Changed()
	return key
end

-- Add/change from a unit. Also records a sighting (time, zone, race/sex/class; faction via ns.Set) so the player
-- appears in the Recent window right away. Pre-resolved values (unit menu) may be passed in.
function addon.SetUnit(unit, designation, fullName, guid, faction, key)
	if not fullName then key, fullName, guid, faction = addon.UnitKey(unit) end
	if not fullName then return end
	local k = addon.Set(fullName, guid, designation, key, faction)
	local entry = k and designation and savedData.p[k]
	if entry then
		local okg, ug = pcall(UnitGUID, unit)
		if not guid or (okg and isReadable(ug) and ug == guid) then UnitTraits(unit, entry) end -- same player still on that unit
		addon.Seen(entry, true)
		addon.Changed() -- refreshes button, list and Recent (Recent defers in combat)
	end
	return k
end

local function InWorld() return options.inst or not IsInInstance() end

-- Record a sighting (persists: time() + zone). Recent window refresh is coalesced.
local recentRefreshScheduled
local function FlushRecent() recentRefreshScheduled = nil; if addon.RefreshRecent then addon.RefreshRecent() end end
addon.RECENT_STORE_CAP = 50
addon.RECENT_MAX_CHOICES = { 10, 25, 50 }
function addon.RecentMax()
	local value = options and tonumber(options.recentMax)
	if value == 10 or value == 25 or value == 50 then return value end
	return 25
end
-- Hard cap: at most 50 entries keep a last-seen time. Oldest beyond that are cleared (they stay on the list).
function addon.CullRecents()
	local entries = savedData and savedData.p
	if not entries then return 0 end
	local capacity, recentEntries = addon.RECENT_STORE_CAP, {}
	for _, entry in pairs(entries) do
		if entry[LAST_SEEN_INDEX] then recentEntries[#recentEntries + 1] = entry end
	end
	if #recentEntries <= capacity then return 0 end
	table.sort(recentEntries, function(a, b) return (a[LAST_SEEN_INDEX] or 0) > (b[LAST_SEEN_INDEX] or 0) end)
	local prunedCount = 0
	for i = capacity + 1, #recentEntries do
		recentEntries[i][LAST_SEEN_INDEX] = nil
		prunedCount = prunedCount + 1
	end
	return prunedCount
end

function addon.Seen(entry, hasUnit, deferCull)
	entry[LAST_SEEN_INDEX] = time()
	local z = GetZoneText()
	if isReadable(z) and z ~= "" then entry[LAST_ZONE_INDEX] = z end
	-- Sighting with no usable unit (death recap, kill, honor): fill any trait/faction gaps from lastGUID.
	-- Unit sightings already use UnitTraits / UnitFactionGroup; don't guess faction from the GUID then.
	if not hasUnit and NeedsGapFill(entry) then FillFromGUID(entry) end
	if not deferCull then addon.CullRecents() end
	if not recentRefreshScheduled and addon.RecentShown and addon.RecentShown() then
		recentRefreshScheduled = true
		C_Timer.After(1, FlushRecent)
	end
end

-- Per-player note (plain text, max NOTE_MAX chars; "|" is replaced so notes can't inject UI escape codes).
-- Flatten newlines for single-line chat (tooltips keep the original line breaks).
function addon.NoteChat(text)
	return (text or ""):gsub("[\r\n]+", " / ")
end

-- Per-player note (plain text, max NOTE_MAX chars; "|" is replaced so notes can't inject UI escape codes).
-- Newlines are stored and shown in tooltips; chat messages use a " / " stand-in.
function addon.SetNote(key, text)
	local entry = key and savedData.p[key]
	if not entry then return end
	text = strtrim(((text or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("|", "/")))
	if #text > addon.NOTE_MAX then text = text:sub(1, addon.NOTE_MAX) end
	if text == "" then
		if not entry[NOTE_INDEX] then return end
		entry[NOTE_INDEX] = nil
		Print("Note cleared for " .. NamedE(entry) .. ".")
	else
		if entry[NOTE_INDEX] == text then return end
		entry[NOTE_INDEX] = text
		Print(("Note saved for %s: %s"):format(NamedE(entry), addon.NoteChat(text)))
	end
	addon.Changed()
end

-- "Name is Kill on Sight (Kills 1, Deaths 3) - Note: ...". Counters omitted for same-faction players. At most once per 60 s per player, counted from the
-- last message actually printed (any trigger); calls inside the window are dropped and don't extend it.
local lastAnnouncementByPlayerKey = {}
function addon.Announce(key)
	local entry = key and savedData.p[key]
	if not entry then return end
	local now = GetTime()
	if now - (lastAnnouncementByPlayerKey[key] or -1e9) < 60 then return end
	lastAnnouncementByPlayerKey[key] = now
	local note = entry[NOTE_INDEX] and (" - Note: " .. addon.NoteChat(entry[NOTE_INDEX])) or ""
	local counters = addon.HasCounters(entry) and (" (Kills %d, Deaths %d)"):format(entry[3], entry[2]) or ""
	Print(("%s is %s%s%s."):format(NamedE(entry), addon.Color(entry[1], addon.DLONG[entry[1]]), counters, note))
	return true
end

---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- Debug traces (cheap when off: one flag check, no extra events or allocations)
---------------------------------------------------------------------------
local traceKills, traceDeaths = false, false
local KILL_LOG_CAPACITY = 8
local killLog, nextKillLogIndex = {}, 1
for i = 1, KILL_LOG_CAPACITY do killLog[i] = { ev = "", guid = "", name = "", fac = "", ok = false, why = "" } end
local function TracingKills() return addon.debug or traceKills end
local function TracingDeaths() return addon.debug or traceDeaths end
local function LogKill(eventName, guid, name, faction, counted, reason)
	if not TracingKills() then return end
	local logEntry = killLog[nextKillLogIndex]
	logEntry.ev, logEntry.guid, logEntry.name, logEntry.fac, logEntry.ok, logEntry.why = eventName, guid or "", name or "", faction or "", not not counted, reason or ""
	nextKillLogIndex = nextKillLogIndex % KILL_LOG_CAPACITY + 1
	Print("|cff88ccff[debug kills]|r " .. eventName
		.. " name=" .. (name ~= "" and name or "?")
		.. " guid=" .. (guid ~= "" and guid or "?")
		.. " fac=" .. (faction ~= "" and tostring(faction) or "?")
		.. (counted and " counted" or " not counted")
		.. (reason ~= "" and (" (" .. reason .. ")") or ""))
end
addon.LogKill = LogKill -- used from Honor/PARTY paths below
local deathLog, deathLogCount = {}, 0
local function LogDeath(line)
	if not TracingDeaths() then return end
	deathLogCount = deathLogCount + 1
	deathLog[deathLogCount] = line
	if deathLogCount > 24 then
		for i = 1, 12 do deathLog[i] = deathLog[i + 12] end
		for i = 13, deathLogCount do deathLog[i] = nil end
		deathLogCount = 12
	end
	Print("|cff88ccff[debug deaths]|r " .. line)
end
addon.LogDeath = LogDeath

-- They killed me: PLAYER_DEAD -> C_DeathRecap
---------------------------------------------------------------------------
local function OnKilledBy(guid, hint)
	local key, fullName, faction = ResolveGUID(guid, hint)
	if SameFaction(faction) then
		if key then StoreFaction(key, faction) end
		LogKill("death", guid, fullName, faction, false, "same faction (duel/FFA ignored)")
		LogDeath("killer is same faction; ignored guid=" .. tostring(guid) .. " name=" .. tostring(fullName))
		return
	end
	local entry = key and savedData.p[key]
	if not entry then
		if not options.auto then
			LogKill("death", guid, fullName, faction, false, "auto-add off")
			LogDeath("unlisted killer, auto-add off guid=" .. tostring(guid) .. " name=" .. tostring(fullName))
			return
		end
		if not fullName then
			Print("You were killed by a player, but their name could not be read.")
			LogDeath("killer name unreadable guid=" .. tostring(guid))
			return
		end
		key = addon.Set(fullName, guid, HOSTILE, nil, faction)
		entry = key and savedData.p[key]
		if not entry then
			LogKill("death", guid, fullName, faction, false, "add failed")
			return
		end
	else
		StoreFaction(key, faction) -- listed: keep designation; store faction
	end
	entry[2] = entry[2] + 1
	LogKill("death", guid, entry[DISPLAY_NAME_INDEX], entry[FACTION_INDEX] or faction, true, "deaths=" .. tostring(entry[2]))
	GUIDTraits(guid, entry)
	addon.Seen(entry)
	Print(("Killed by %s - %s (Kills %d, Deaths %d)."):format(NamedE(entry), addon.Color(entry[1], addon.DNAME[entry[1]]), entry[3], entry[2]))
	addon.Changed()
end

local deathToken, deathHandled = 0, true
local function TryRecap(token, last)
	if token ~= deathToken or deathHandled then return end
	local readable, sawPet = false, false
	if C_DeathRecap and C_DeathRecap.GetRecapEvents then
		local callSucceeded, events = pcall(C_DeathRecap.GetRecapEvents)
		if callSucceeded and isReadable(events) and type(events) == "table" and #events > 0 then
			readable = true
			for i = 1, #events do -- [1] is the killing blow; skip non-players (pets, NPCs, environment)
				local eventName = events[i]
				local g = eventName and eventName.sourceGUID
				local gOk = isReadable(g) and type(g) == "string"
				if TracingDeaths() then
					local source = eventName and eventName.sourceName
					LogDeath(("recap[%d] sourceGUID=%s%s sourceName=%s%s"):format(
						i,
						gOk and g or tostring(g),
						(g ~= nil and not gOk) and " (secret/invalid)" or "",
						isReadable(source) and tostring(source) or tostring(source),
						(source ~= nil and not isReadable(source)) and " (secret)" or ""))
				end
				if gOk then
					if g:find("^Player%-") and g ~= playerGUID then
						deathHandled = true
						OnKilledBy(g, eventName.sourceName)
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
		if lastHostileTarget.name and GetTime() - lastHostileTarget.t < 20 then
			Print(("%s Last hostile player you targeted: %s  (/iff add %s)"):format(
				sawPet and "A pet landed the kill, so the owner is unknown." or "Couldn't read your killer from the death recap.",
				lastHostileTarget.name, lastHostileTarget.name))
		end
	end
end

---------------------------------------------------------------------------
-- I killed them: PARTY_KILL (primary), honor-kill message while solo (fallback)
---------------------------------------------------------------------------
local function Credit(key)
	local entry = savedData.p[key]
	if not entry then return end
	if SameFaction(entry[FACTION_INDEX] or addon.EntryFaction(entry)) then return end -- duels / FFA: no credit
	local now = GetTime()
	if now - (lastKillCreditByPlayerKey[key] or -100) < 5 then return end
	lastKillCreditByPlayerKey[key] = now
	entry[3] = entry[3] + 1
	addon.Seen(entry)
	Print(("You killed %s (Kills %d, Deaths %d)."):format(addon.Color(entry[1], NamedE(entry)), entry[3], entry[2]))
	addon.Changed()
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
	local key, fullName, faction = ResolveGUID(guid, nameHint)
	if SameFaction(faction) then
		if key then StoreFaction(key, faction) end
		LogKill("PARTY_KILL", guid, fullName, faction, false, "same faction (duel/FFA ignored)")
		return
	end
	local entry = key and savedData.p[key]
	if not entry then
		if not options.auto or not fullName or not OpposingFaction(faction) then
			LogKill("PARTY_KILL", guid, fullName, faction, false, (not options.auto and "auto-add off")
				or (not fullName and "no name")
				or (not OpposingFaction(faction) and "faction not opposing/unknown")
				or "skipped")
			return
		end
		key = addon.Set(fullName, guid, HOSTILE, nil, faction)
		entry = key and savedData.p[key]
		if not entry then LogKill("PARTY_KILL", guid, fullName, faction, false, "add failed"); return end
	else
		StoreFaction(key, faction)
	end
	if guid then GUIDTraits(guid, entry) end
	local before = entry[3]
	Credit(key)
	LogKill("PARTY_KILL", guid, entry[DISPLAY_NAME_INDEX], entry[FACTION_INDEX] or faction, entry[3] ~= before, entry[3] == before and "deduped" or ("kills=" .. tostring(entry[3])))
end

local function HonorFallback(victim)
	if not victim or victim == "" then return end
	local key = addon.Find(victim) or addon.Find(victim:match("^[^-]+") or victim)
	if key then
		local entry = savedData.p[key]
		local before = entry and entry[3]
		Credit(key)
		LogKill("honor", nil, victim, entry and entry[FACTION_INDEX], entry and entry[3] ~= before, (entry and entry[3] == before) and "deduped" or "honor fallback")
		return
	end
	if not options.auto then LogKill("honor", nil, victim, nil, false, "auto-add off"); return end
	-- Honor text has no GUID; use a recent sighting of this name to confirm they are an enemy.
	local victimKey = Key(victim)
	local oldestAllowedSighting = GetTime() - 60
	local fullName, faction
	for _, sighting in pairs(enemySightingsByGUID) do
		if sighting[3] >= oldestAllowedSighting and Key(sighting[1]) == victimKey then
			if fullName then
				LogKill("honor", nil, victim, nil, false, "ambiguous recent sighting")
				return
			end
			fullName, faction = sighting[1], sighting[2]
		end
	end
	if fullName and OpposingFaction(faction) then
		key = addon.Set(fullName, nil, HOSTILE, nil, faction)
		if key then
			local entry = savedData.p[key]
			local before = entry and entry[3]
			Credit(key)
			LogKill("honor", nil, victim, faction, entry and entry[3] ~= before, "honor fallback auto-add")
		else
			LogKill("honor", nil, victim, faction, false, "auto-add failed")
		end
	else
		LogKill("honor", nil, victim, faction, false, fullName and "same faction or unknown" or "no recent sighting")
	end
end

---------------------------------------------------------------------------
-- Targeting you: listed players whose current target is you
-- (nameplates, target, mouseover, focus, and group members' targets when ext is on).
---------------------------------------------------------------------------
local targetingPlayerKeyByUnit, targetingUnitCountByPlayerKey = {}, {} -- unit token -> key; key -> number of units
local function AimNotify(key, on, source)
	local entry = key and savedData.p[key]
	if not entry then return end
	if addon.debug then
		Print("|cff88ccff[debug]|r targeting: " .. entry[DISPLAY_NAME_INDEX] .. (on and " is targeting you" or " is no longer targeting you")
			.. (source and (" (" .. source .. ")") or ""))
	end
	if addon.RefreshRecent then addon.RefreshRecent() end
	if addon.RefreshList then addon.RefreshList() end
end
local function AimClear(unit, source)
	local key = targetingPlayerKeyByUnit[unit]
	if not key then return end
	targetingPlayerKeyByUnit[unit] = nil
	local n = (targetingUnitCountByPlayerKey[key] or 1) - 1
	if n <= 0 then targetingUnitCountByPlayerKey[key] = nil; AimNotify(key, false, source) else targetingUnitCountByPlayerKey[key] = n end
end
local function AimSet(unit, key, source)
	if targetingPlayerKeyByUnit[unit] == key then return end
	AimClear(unit)
	if not key then return end
	targetingPlayerKeyByUnit[unit] = key
	targetingUnitCountByPlayerKey[key] = (targetingUnitCountByPlayerKey[key] or 0) + 1
	if targetingUnitCountByPlayerKey[key] == 1 then AimNotify(key, true, source) end
end
local function UnitIsMe(unit)
	if not unit or not UnitExists or not UnitExists(unit) then return false end
	local callSucceeded, value = pcall(UnitIsUnit, unit, "player")
	return callSucceeded and isReadable(value) and value
end
local function CheckTargeting(unit, source)
	if not unit then return end
	local key = addon.UnitKey(unit)
	local t = unit .. "target"
	if key and savedData.p[key] and UnitIsMe(t) then AimSet(unit, key, source or unit) else AimClear(unit, source or unit) end
end
function addon.IsTargetingMe(key) return key and targetingUnitCountByPlayerKey[key] ~= nil end
function addon.ForgetTargeting(key)
	if not key then return end
	for unit, k in pairs(targetingPlayerKeyByUnit) do if k == key then targetingPlayerKeyByUnit[unit] = nil end end
	targetingUnitCountByPlayerKey[key] = nil
end
function addon.DebugTargeting()
	local n = 0
	Print("|cff88ccff[debug targeting]|r listed players currently seen targeting you:")
	for key, _ in pairs(targetingUnitCountByPlayerKey) do
		local entry = savedData.p[key]
		if entry then
			n = n + 1
			local source = {}
			for unit, k in pairs(targetingPlayerKeyByUnit) do if k == key then source[#source + 1] = unit end end
			table.sort(source)
			Print("  " .. entry[DISPLAY_NAME_INDEX] .. " via " .. (#source > 0 and table.concat(source, ", ") or "?"))
		end
	end
	if n == 0 then Print("  none") end
	Print("  sources: nameplates, your target, mouseover, focus"
		.. (options.ext and ", group members' targets (extended scanning on)" or ", group members' targets (turn on /iff ext)"))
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
addon.KOS_SOUNDS = {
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
for i = 1, #addon.KOS_SOUNDS do
	kosSoundLabel[addon.KOS_SOUNDS[i].key] = addon.KOS_SOUNDS[i].label
end
function addon.KOSSoundLabel(key)
	return kosSoundLabel[key or (options and options.kosSound) or ""] or "Whisper"
end
function addon.KOSSoundKey()
	local k = options and options.kosSound
	if not k or k == "" or not kosSoundLabel[k] then return "TELL_MESSAGE" end
	return k
end
function addon.KOSSoundVolume()
	local value = options and tonumber(options.kosSoundVol)
	if not value then return 100 end
	if value < 0 then return 0 end
	if value > 100 then return 100 end
	return math.floor(value + 0.5)
end

local originalEffectsVolume, effectsVolumeRestoreHandle
function addon.RestoreSoundVolume()
	if effectsVolumeRestoreHandle then effectsVolumeRestoreHandle:Cancel(); effectsVolumeRestoreHandle = nil end
	if originalEffectsVolume ~= nil and SetCVar then
		pcall(SetCVar, "Sound_SFXVolume", originalEffectsVolume)
	end
	originalEffectsVolume = nil
end
local lastSoundPreviewAt = -1e9
local lastKosAlertByPlayerKey = {}
local function KitID(key)
	if not key or key == "None" then return end
	return SOUNDKIT and SOUNDKIT[key]
end
-- Play the configured (or given) kit at the slider volume. preview=true uses a short throttle.
function addon.PlayKOSSound(key, preview)
	key = key or addon.KOSSoundKey()
	if key == "None" then return end
	local kit = KitID(key)
	if not kit then return end
	local volumePercent = addon.KOSSoundVolume()
	if volumePercent <= 0 then return end
	local now = GetTime and GetTime() or 0
	if preview then
		if now - lastSoundPreviewAt < 0.35 then return end
		lastSoundPreviewAt = now
	end
	local volumeFraction = volumePercent / 100
	local played
	if C_Sound and C_Sound.PlaySoundWithOptions then
		local callSucceeded, success = pcall(C_Sound.PlaySoundWithOptions, {
			soundKitID = kit,
			forceNoDuplicates = true,
			volumeOverride = volumeFraction,
		})
		played = callSucceeded and success ~= false
	end
	if not played and PlaySound then
		-- Forever SoundDocumentation.lua: PlaySound(kit, uiSoundSubType, forceNoDuplicates, runFinishCallback, overridePriority, volumeOverride)
		local callSucceeded, success = pcall(PlaySound, kit, "SFX", false, false, nil, volumeFraction)
		played = callSucceeded and success ~= false
	end
	if played then return true end
	-- Fallback: scale the current SFX CVar, play, restore after 2s. Never leave it changed.
	if GetCVar and SetCVar and PlaySound then
		if originalEffectsVolume == nil then
			local callSucceeded, currentVolume = pcall(GetCVar, "Sound_SFXVolume")
			if callSucceeded then originalEffectsVolume = currentVolume end
		end
		local base = tonumber(originalEffectsVolume) or 1
		pcall(SetCVar, "Sound_SFXVolume", base * volumeFraction)
		pcall(PlaySound, kit, "SFX")
		if effectsVolumeRestoreHandle then effectsVolumeRestoreHandle:Cancel() end
		if C_Timer and C_Timer.After then
			effectsVolumeRestoreHandle = C_Timer.After(2, function()
				effectsVolumeRestoreHandle = nil
				addon.RestoreSoundVolume()
			end)
		end
		return true
	end
end
-- Same trigger as the nearby toast (canToast: nameplate or a group member's target). 60 s per player.
function addon.AlertKOS(key)
	if not key or addon.KOSSoundKey() == "None" then return end
	local now = GetTime and GetTime() or 0
	if now - (lastKosAlertByPlayerKey[key] or -1e9) < 60 then return end
	lastKosAlertByPlayerKey[key] = now
	addon.PlayKOSSound(nil, false)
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
function addon.EstimateListMemory()
	local bytes, n = 0, 0
	local ents = savedData and savedData.p
	if not ents then return 0, 0 end
	for key, entry in pairs(ents) do
		n = n + 1
		bytes = bytes + 40 -- entry table
		if type(key) == "string" then bytes = bytes + #key + 24 else bytes = bytes + 16 end
		if type(entry) == "table" then
			for i = 1, 16 do
				local value = entry[i]
				local tv = type(value)
				if tv == "string" then bytes = bytes + #value + 24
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
function addon.MemoryFooterLines(scanAddon)
	local bytes = addon.EstimateListMemory()
	local addon = "?"
	if scanAddon then
		if UpdateAddOnMemoryUsage then pcall(UpdateAddOnMemoryUsage) end
		local callSucceeded, kb = pcall(function()
			if C_AddOns and C_AddOns.GetAddOnMemoryUsage then
				return C_AddOns.GetAddOnMemoryUsage(addonName)
			end
			if GetAddOnMemoryUsage then return GetAddOnMemoryUsage(addonName) end
		end)
		if callSucceeded and type(kb) == "number" then addon = FmtMem(kb) end
	end
	return ("List memory: ~%s"):format(FmtMem(bytes / 1024)), ("Addon memory: %s"):format(addon)
end
function addon.MemoryFooter(scanAddon)
	return addon.MemoryFooterLines(scanAddon)
end

---------------------------------------------------------------------------
-- Proximity detection
---------------------------------------------------------------------------
local function Check(unit, canToast, nameplate, deferCull)
	CheckTargeting(unit)
	local key, fullName, guid, faction = addon.UnitKey(unit)
	if not fullName then return end
	local hostileFaction = OpposingFaction(faction)
	if hostileFaction and guid then Remember(guid, fullName, faction) end
	if unit == "target" and hostileFaction then lastHostileTarget.name, lastHostileTarget.t = fullName, GetTime() end
	if not key then return end
	StoreFaction(key, faction)
	local entry = savedData.p[key]
	if not entry then return end
	UnitTraits(unit, entry)
	addon.Seen(entry, true, deferCull)
	if nameplate and options.chatplates then addon.Announce(key) end -- shared strict 60 s per-player chat throttle
	-- KOS alert sound uses the same nearby trigger as the toast (nameplate / group target),
	-- with its own 60 s per-player throttle, independent of the visual toast.
	if canToast and entry[1] == KOS then addon.AlertKOS(key) end
	if options.toast[entry[1]] then
		local now = GetTime()
		if now - (lastToastByPlayerKey[key] or -1e9) >= options.thr then
			lastToastByPlayerKey[key] = now -- seeing them via target/mouseover also suppresses a toast for a while
			if canToast and addon.Toast then addon.Toast(entry) end
		end
	end
	return true
end

local activeNameplates = {}
local nameplateTicker

local function ScanNameplates()
	local sighted = false
	for unit in pairs(activeNameplates) do
		if Check(unit, true, true, true) then sighted = true end
	end
	if sighted then addon.CullRecents() end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local eventHandlers = {}

function eventHandlers.ADDON_LOADED(name)
	if name ~= addonName then return end
	eventFrame:UnregisterEvent("ADDON_LOADED")
	-- One-time import from legacy SavedVariables still declared in IFF.toc (names unchanged so an
	-- old file can load). Do not rename these globals; the import path depends on them.
	if IFFDB == nil and type(KillOnSightDB) == "table" then IFFDB = KillOnSightDB; Print("Imported your previous list.") end
	KillOnSightDB = nil
	if IFFCharDB == nil and type(KillOnSightCharDB) == "table" then IFFCharDB = KillOnSightCharDB end
	KillOnSightCharDB = nil
	IFFDB = IFFDB or {}
	savedData = IFFDB
	savedData.p = savedData.p or {}
	if next(savedData.p) == nil then savedData.v = 2 end
	Migrate()
	savedData.o = savedData.o or {}
	options = savedData.o
	local hadKosSound = options.kosSound ~= nil
	for k, value in pairs(DEFAULTS) do
		if options[k] == nil then
			if type(value) == "table" then options[k] = { unpack(value) } else options[k] = value end
		end
	end
	-- Old "Sound for KOS" checkbox: off means no alert sound.
	if not hadKosSound and options.sound == false then options.kosSound = "None" end
	options.sound = options.kosSound ~= "None"
	options.recentMax = addon.RecentMax()
	addon.CullRecents() -- once on load: drop last-seen on anything past the stored cap of 50
	IFFCharDB = IFFCharDB or {}
	addon.char = IFFCharDB
	for key, entry in pairs(savedData.p) do if entry[GUID_INDEX] then playerKeyByGUID[entry[GUID_INDEX]] = key end end
end

-- Extended scanning: group members' targets only (never /who or chat)
local groupTargetTokenByUnit = {}
function eventHandlers.UNIT_TARGET(unit)
	if not isReadable(unit) or type(unit) ~= "string" then return end
	CheckTargeting(unit, "UNIT_TARGET")
	if options.ext and (unit:find("^party%d$") or unit:find("^raid%d+$")) then
		local t = groupTargetTokenByUnit[unit]
		if not t then t = unit .. "target"; groupTargetTokenByUnit[unit] = t end
		Check(t, true) -- also updates targeting-you for that enemy
	end
end
function addon.ApplyExt()
	-- UNIT_TARGET stays registered: it also drives the Targeting You indicator
end

-- Re-read the player's faction tag (login, entering the world, or a late faction pick).
-- Same-faction entries are kept; any leftover Kill on Sight on a same-faction player is clamped to Hostile.
local function RefreshPlayer()
	local guid = UnitGUID("player")
	if isReadable(guid) then playerGUID = guid end
	local faction = UnitFactionGroup("player")
	if not PlayableFaction(faction) then faction = nil end
	local changed = faction ~= playerFaction
	playerFaction = faction
	if not changed or not savedData or not savedData.p then return end
	local clamped = false
	for key, entry in pairs(savedData.p) do
		local entryFaction = entry[FACTION_INDEX]
		if not entryFaction and entry[GUID_INDEX] then
			local callSucceeded, _, _, _, race = pcall(GetPlayerInfoByGUID, entry[GUID_INDEX])
			if callSucceeded and isReadable(race) then entryFaction = RaceFaction(race) end
		end
		if StoreFaction(key, entryFaction, entry) then clamped = true end
		if entry[GUID_INDEX] and not (entry[RACE_TOKEN_INDEX] and entry[SEX_INDEX] and entry[CLASS_TOKEN_INDEX]) then GUIDTraits(entry[GUID_INDEX], entry) end
	end
	if clamped and addon.Changed then addon.Changed() end
end

function eventHandlers.PLAYER_LOGIN()
	RefreshPlayer()
	addon.QueueGapFill() -- any leftover gaps (GUID not cached yet) fill a few per frame
	honorMessagePattern = BuildHonorPattern()
	for _, eventName in ipairs({ "PLAYER_DEAD", "PARTY_KILL", "CHAT_MSG_COMBAT_HONOR_GAIN", "NAME_PLATE_UNIT_ADDED",
		"NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "PLAYER_FOCUS_CHANGED",
		"PLAYER_ENTERING_WORLD", "UNIT_TARGET", "NEUTRAL_FACTION_SELECT_RESULT", "PLAYER_LOGOUT" }) do
		pcall(eventFrame.RegisterEvent, eventFrame, eventName)
	end
	if addon.InitUI then addon.InitUI() end
	if GetCVar and GetCVar("nameplateShowEnemies") == "0" then
		Print("Enemy nameplates are off, so nearby players can only be detected when you target or mouse over them. Turn them on with Shift+V (or Options > Nameplates).")
	end
end

function eventHandlers.PLAYER_ENTERING_WORLD()
	RefreshPlayer()
	addon.QueueGapFill() -- GUID cache is often warmer after entering the world
end
function eventHandlers.PLAYER_LOGOUT()
	if nameplateTicker then nameplateTicker:Cancel(); nameplateTicker = nil end
	if addon.RestoreSoundVolume then addon.RestoreSoundVolume() end
end

function eventHandlers.NEUTRAL_FACTION_SELECT_RESULT(success)
	if success == false then return end
	RefreshPlayer()
	addon.QueueGapFill()
	if addon.UpdateButton then addon.UpdateButton() end
end

function eventHandlers.PLAYER_DEAD()
	if not InWorld() then return end
	deathToken = deathToken + 1
	deathHandled = false
	local t = deathToken
	C_Timer.After(0.3, function() TryRecap(t) end)
	C_Timer.After(1.5, function() TryRecap(t) end)
	C_Timer.After(3.0, function() TryRecap(t, true) end)
end

function eventHandlers.PARTY_KILL(attackerGUID, targetGUID)
	if not isReadable(attackerGUID) or not isReadable(targetGUID) or attackerGUID ~= playerGUID then return end
	if type(targetGUID) ~= "string" or not targetGUID:find("^Player%-") or not InWorld() then return end
	OnIKilled(targetGUID)
end

local honorVictimQueue, honorFallbackScheduled = {}, false
local function RunHonorFallback()
	honorFallbackScheduled = false
	for i = 1, #honorVictimQueue do
		local value = honorVictimQueue[i]; honorVictimQueue[i] = nil
		HonorFallback(value)
	end
end
function eventHandlers.CHAT_MSG_COMBAT_HONOR_GAIN(text)
	if not honorMessagePattern or not isReadable(text) or IsInGroup() or not InWorld() then return end
	local victim = text:match(honorMessagePattern)
	if victim and victim ~= "" then
		honorVictimQueue[#honorVictimQueue + 1] = victim
		if not honorFallbackScheduled then
			honorFallbackScheduled = true
			C_Timer.After(1, RunHonorFallback) -- let PARTY_KILL win if it fires first
		end
	end
end

function eventHandlers.NAME_PLATE_UNIT_ADDED(unit)
	if not isReadable(unit) then return end
	activeNameplates[unit] = true
	if not nameplateTicker then
		nameplateTicker = C_Timer.NewTicker(1, ScanNameplates)
	end
	Check(unit, true, true)
end

function eventHandlers.NAME_PLATE_UNIT_REMOVED(unit)
	if not isReadable(unit) then return end
	activeNameplates[unit] = nil
	AimClear(unit, "plate-removed")
	if nameplateTicker and not next(activeNameplates) then
		nameplateTicker:Cancel()
		nameplateTicker = nil
	end
end
function eventHandlers.UPDATE_MOUSEOVER_UNIT() Check("mouseover", false) end
function eventHandlers.PLAYER_FOCUS_CHANGED() CheckTargeting("focus", "focus") end
function eventHandlers.PLAYER_TARGET_CHANGED()
	Check("target", false)
	local key = addon.UnitKey("target")
	if key then addon.Announce(key) end
	if addon.UpdateButton then addon.UpdateButton() end
end

eventFrame:SetScript("OnEvent", function(_, event, ...) eventHandlers[event](...) end)
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")

-- Wipe every listed player (designations, counters, notes, guild, sightings) but keep options and window positions.
function addon.NukeList()
	local n = 0
	for _ in pairs(savedData.p) do n = n + 1 end
	wipe(savedData.p)
	wipe(playerKeyByGUID)
	wipe(enemySightingsByGUID); enemySightingCount = 0
	wipe(lastToastByPlayerKey); wipe(lastKillCreditByPlayerKey)
	wipe(lastAnnouncementByPlayerKey); wipe(lastKosAlertByPlayerKey)
	wipe(honorVictimQueue); honorFallbackScheduled = false
	lastHostileTarget = { t = 0 }
	wipe(guidFillQueue); wipe(guidFillQueued); guidFillScheduled = false
	wipe(targetingPlayerKeyByUnit); wipe(targetingUnitCountByPlayerKey)
	if n == 0 then
		Print("The list is already empty.")
	else
		Print(n == 1 and "Wiped 1 player from the list." or ("Wiped %d players from the list."):format(n))
	end
	addon.Changed()
	return n
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local DESIGNATION_BY_WORD = { f = FRIENDLY, friendly = FRIENDLY, h = HOSTILE, hostile = HOSTILE, k = KOS, kos = KOS }

-- "Name Surname"
-- Returns key, nil (empty), or false (refused). Character names never contain digits, so a
-- trailing number (e.g. "/iff set Name Surname 5") is rejected instead of becoming part of the name.
function addon.AddByName(text, designation)
	text = text and strtrim(text) or ""
	if text == "" then return end
	if text:find("%d") then
		Print("Names can't contain numbers (kill counters can't be set by hand). Use: /iff add Name Surname [f|h|kos]")
		return false
	end
	local k = addon.Set(text, nil, designation)
	if k then -- typed the name of the current target: treat as a unit add (faction check + sighting)
		local _, tfull = addon.UnitKey("target")
		if tfull and Key(tfull) == k then return addon.SetUnit("target", designation) end
	end
	return k
end


-- Cheap: only runs when the player types /iff debug level (or faction). No extra events.
function addon.DebugLevel(unit)
	unit = unit or "target"
	Print("|cff88ccff[debug level]|r unit=" .. unit)
	if UnitLevel then
		local callSucceeded, level = pcall(UnitLevel, unit)
		local sec = level ~= nil and isSecretValue(level)
		Print("  UnitLevel ok=" .. tostring(callSucceeded) .. " secret=" .. tostring(not not sec)
			.. " raw=" .. (callSucceeded and not sec and tostring(level) or "?")
			.. (callSucceeded and not sec and type(level) == "number" and level < 0 and " (skull/??)" or ""))
	else
		Print("  UnitLevel is not available")
	end
	if unit == "player" then return end
	local key, fullName = addon.UnitKey(unit)
	local entry = key and savedData.p[key]
	Print("  stored=" .. (entry and (addon.LevelText(entry) ~= "" and addon.LevelText(entry) or "(none)") or (fullName and "not listed" or "no player")))
end

function addon.DebugCmd(rest)
	rest = strtrim(rest or "")
	if rest == "targeting" then
		addon.DebugTargeting()
		return
	end
	if rest == "kills" then
		traceKills = not traceKills
		Print("|cff88ccff[debug kills]|r tracing " .. (traceKills and "on" or "off") .. " (PARTY_KILL and honor-gain fallback)")
		local n = 0
		for i = 0, KILL_LOG_CAPACITY - 1 do
			local r = killLog[(nextKillLogIndex + i - 1 - 1) % KILL_LOG_CAPACITY + 1]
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
		traceDeaths = not traceDeaths
		Print("|cff88ccff[debug deaths]|r tracing " .. (traceDeaths and "on" or "off") .. " (death recap fields, secret status)")
		if deathLogCount == 0 then
			Print("  no recap parsed yet (enable tracing, then die in PvP)")
		else
			for i = 1, deathLogCount do Print("  " .. deathLog[i]) end
		end
		return
	end
	if rest == "faction" then
		Print("|cff88ccff[debug faction]|r yours=" .. tostring(playerFaction or "unknown/neutral"))
		local key, fullName, guid, faction = addon.UnitKey("target")
		if not fullName then
			Print("  no player targeted")
			return
		end
		local entry = key and savedData.p[key]
		local raceToken, localizedRaceName
		if UnitRace then
			local callSucceeded, loc, tok = pcall(UnitRace, "target")
			if callSucceeded then localizedRaceName, raceToken = loc, tok end
		end
		Print("  target=" .. tostring(fullName) .. " guid=" .. tostring(guid or "?")
			.. " UnitFactionGroup=" .. tostring(faction or "nil/secret"))
		Print("  UnitRace=" .. tostring(localizedRaceName or "?") .. " token=" .. tostring(raceToken or "?"))
		local mapped = raceToken and RaceFaction(raceToken)
		Print("  race-map faction=" .. (mapped ~= nil and tostring(mapped) or "nil (unknown or both-faction race, e.g. Skyborne)"))
		if entry then
			Print("  stored faction=" .. tostring(entry[FACTION_INDEX] or "nil")
				.. " EntryFaction=" .. tostring(addon.EntryFaction(entry) or "nil")
				.. " designation=" .. addon.DNAME[entry[1]]
				.. " level=" .. (addon.LevelText(entry) ~= "" and addon.LevelText(entry) or "nil"))
		else
			Print("  not on the list")
		end
		if (raceToken == "Skyborne" or (localizedRaceName and tostring(localizedRaceName):find("Skyborne"))) then
			Print("  Skyborne is on both factions; color and section use stored UnitFactionGroup, not the race token")
		end
		addon.DebugLevel("target")
		return
	end
	if rest == "level" then
		addon.DebugLevel("target")
		return
	end
	if rest == "guild" then
		local key, fullName = addon.UnitKey("target")
		Print("|cff88ccff[debug guild]|r target=" .. tostring(fullName or "none"))
		if GetGuildInfo then
			local callSucceeded, name = pcall(GetGuildInfo, "target")
			local sec = name ~= nil and isSecretValue(name)
			Print("  GetGuildInfo ok=" .. tostring(callSucceeded) .. " secret=" .. tostring(not not sec)
				.. " value=" .. (callSucceeded and not sec and tostring(name or "(empty)") or "?"))
		end
		local entry = key and savedData.p[key]
		Print("  stored=" .. tostring(entry and entry[GUILD_INDEX] or (entry and "(none)" or "not listed")))
		return
	end
	if rest == "gapfill" or rest == "gap" then
		Print("|cff88ccff[debug gapfill]|r entries with a GUID still missing race, gender, class or faction:")
		local n = 0
		for key, entry in pairs(savedData.p) do
			if entry[GUID_INDEX] and not (entry[RACE_TOKEN_INDEX] and entry[SEX_INDEX] and entry[CLASS_TOKEN_INDEX] and entry[FACTION_INDEX]) then
				n = n + 1
				Print("  " .. entry[DISPLAY_NAME_INDEX] .. " guid=" .. tostring(entry[GUID_INDEX])
					.. " race=" .. tostring(entry[RACE_TOKEN_INDEX] or "-")
					.. " sex=" .. tostring(entry[SEX_INDEX] or "-")
					.. " class=" .. tostring(entry[CLASS_TOKEN_INDEX] or "-")
					.. " fac=" .. tostring(entry[FACTION_INDEX] or "-"))
			end
		end
		if n == 0 then Print("  none (all GUID entries are complete, or no GUIDs stored)") end
		return
	end
	if rest == "recent" then
		Print("|cff88ccff[debug recent]|r click-to-target /targetexact on visible Recent rows:")
		if not addon.RecentShown or not addon.RecentShown() then
			Print("  Recent window is hidden")
			return
		end
		local dumped = 0
		if addon.DebugRecentRows then
			dumped = addon.DebugRecentRows()
		end
		if dumped == 0 then Print("  no visible rows") end
		return
	end
	if rest ~= "" then
		Print("Unknown debug command. See /iff help.")
		return
	end
	addon.debug = not addon.debug
	Print("Debug: " .. (addon.debug and "on - target someone to see why the button is shown/hidden; targeting-you changes also print; kill/death traces are recorded" or "off"))
	if addon.debug then
		if addon.UpdateButton then addon.UpdateButton() end
		addon.DebugTargeting()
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
	Print("/iff throttle <seconds> - repeat-toast delay per player (now " .. options.thr .. ")")
end

SLASH_IFF1 = "/iff"
function addon.SlashCmd(message) SlashCmdList.IFF(message) end
SlashCmdList.IFF = function(message)
	message = strtrim(message or "")
	local command, rest = message:match("^(%S*)%s*(.-)$")
	command = command:lower()
	if command == "" or command == "list" then
		addon.ToggleList()
	elseif command == "add" or command == "set" then
		local designation = HOSTILE
		local head, last = rest:match("^(.-)%s*(%S+)$")
		if last and DESIGNATION_BY_WORD[last:lower()] then designation = DESIGNATION_BY_WORD[last:lower()]; rest = head end
		local key
		if rest == "" then key = addon.SetUnit("target", designation) else key = addon.AddByName(rest, designation) end
		if key == nil then Print("Target a player or give a name.") end
	elseif command == "remove" or command == "del" then
		local key
		if rest == "" then key = addon.UnitKey("target") else key = addon.Find(rest) end
		if key and savedData.p[key] then addon.Set(nil, nil, nil, key) else Print("Not on the list.") end
	elseif command == "recent" then
		addon.RecentCmd(rest:lower())
	elseif command == "ext" then
		options.ext = not options.ext
		addon.ApplyExt()
		Print("Extended scanning (group members' targets): " .. (options.ext and "on" or "off"))
	elseif command == "toast" and DESIGNATION_BY_WORD[rest:lower()] then
		local designation = DESIGNATION_BY_WORD[rest:lower()]
		options.toast[designation] = not options.toast[designation]
		Print(("Toasts for %s: %s"):format(addon.DNAME[designation], options.toast[designation] and "on" or "off"))
	elseif command == "debug" then
		addon.DebugCmd(rest:lower())
	elseif command == "button" then
		addon.ButtonCmd(rest:lower())
	elseif command == "toastsize" or command == "buttonsize" then
		local percent = rest:lower() == "reset" and 100 or tonumber((rest:gsub("%%", "")))
		if percent then addon.SetScalePct(command == "toastsize" and "toast" or "button", percent)
		else Print("Usage: /iff " .. command .. " <50-200> (percent, or reset)") end
	elseif command == "chatplates" then
		options.chatplates = not options.chatplates
		Print("Chat message when a listed player's nameplate appears: " .. (options.chatplates and "on" or "off"))
	elseif command == "sound" then
		if addon.KOSSoundKey() ~= "None" then
			options.kosSoundPrev = options.kosSound
			options.kosSound = "None"
			options.sound = false
			Print("KOS alert sound: off")
		else
			options.kosSound = options.kosSoundPrev or "TELL_MESSAGE"
			options.sound = options.kosSound ~= "None"
			Print("KOS alert sound: " .. addon.KOSSoundLabel(options.kosSound))
		end
	elseif command == "auto" or command == "inst" then
		options[command] = not options[command]
		if command == "auto" then
			Print("Auto-add unlisted enemies I kill or who kill me: " .. (options.auto and "on" or "off"))
		else
			Print(command .. ": " .. (options[command] and "on" or "off"))
		end
	elseif command == "throttle" and tonumber(rest) then
		options.thr = math.max(10, tonumber(rest))
		Print("Throttle: " .. options.thr .. "s")
	else
		Help()
	end
end
