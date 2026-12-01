-- IFF (Identification Friend or Foe): target button, toast, tooltip line, unit-menu entries, list window, Recent window (all lazy).
local _, addon = ...
local isReadable = addon.ok
local FRIENDLY, HOSTILE, KOS = addon.FRIENDLY, addon.HOSTILE, addon.KOS
local LETTER = { "F", "H", "K" }
local YOU_TEXT = "< Targeting You >" -- literal; distinct red on Recent (after zone) and the main list
addon.YOU_TEXT = YOU_TEXT
local YOU_R, YOU_G, YOU_B = 1, 0.2, 0.2
-- Same path for the list portrait and the minimap button. Classic-era hunter Sniper Shot (scope/reticle).
local IFF_ICON = "Interface\\Icons\\Ability_Hunter_SniperShot"
addon.ICON = IFF_ICON
local function ApplyYouMark(fontString, on)
	if not fontString then return end
	if on then
		fontString:SetText(YOU_TEXT)
		fontString:SetTextColor(YOU_R, YOU_G, YOU_B)
		fontString:Show()
	else
		fontString:SetText("")
		fontString:Hide()
	end
end
-- Tooltip note lines keep stored newlines; wrap each line.
local function AddNoteLines(tooltip, note, r, g, b, prefix)
	if not note or note == "" or not tooltip then return end
	r, g, b = r or 0.65, g or 0.65, b or 0.65
	local first = true
	for line in (note .. "\n"):gmatch("(.-)\n") do
		if first then
			tooltip:AddLine((prefix or "Note: ") .. line, r, g, b, true)
			first = false
		else
			tooltip:AddLine(line, r, g, b, true)
		end
	end
end
local BACKDROP = { bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 }
local DEFAULT_TARGET_BUTTON_POSITION = { "TOP", "TOP", 0, -120 }       -- top-center, easy to find
local VALID_POINT = { TOP = true, BOTTOM = true, LEFT = true, RIGHT = true, CENTER = true,
	TOPLEFT = true, TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true }

local function Line(entry)
	local label = addon.Color(entry[1], addon.DLONG[entry[1]])
	if addon.HasCounters and not addon.HasCounters(entry) then return label end
	return ("%s  |cffccccccKills %d · Deaths %d|r"):format(label, entry[3], entry[2])
end

-- Place a frame from a saved {point, relPoint, x, y}; fall back to default if invalid or off-screen.
local function PlaceFrame(frame, position, default)
	frame:ClearAllPoints()
	local valid = type(position) == "table" and VALID_POINT[position[1]] and VALID_POINT[position[2]]
		and type(position[3]) == "number" and type(position[4]) == "number"
	if valid then
		frame:SetPoint(position[1], UIParent, position[2], position[3], position[4])
		local l, b, w, h = frame:GetLeft(), frame:GetBottom(), UIParent:GetWidth(), UIParent:GetHeight()
		if type(l) == "number" and type(w) == "number" and (l < -20 or b < -20 or l > w - 5 or b > h - 5) then valid = false end
		if not valid then frame:ClearAllPoints() end
	end
	if not valid then frame:SetPoint(default[1], UIParent, default[2], default[3], default[4]) end
	return valid
end

---------------------------------------------------------------------------
-- Designation menu entries (shared by target button, list rows, unit popup menus)
---------------------------------------------------------------------------
local function AllowKos(entry, faction)
	if faction and addon.SameFaction(faction) then return false end
	if entry and addon.EntryFaction and addon.SameFaction(addon.EntryFaction(entry)) then return false end
	return true
end
local function NextDesignation(entry)
	if not AllowKos(entry) then
		return entry[1] == FRIENDLY and HOSTILE or FRIENDLY
	end
	return entry[1] % 3 + 1
end
local function AddDesignationEntries(root, getDesignation, setDesignation, allowKos)
	local maxDesignation = (allowKos == false) and 2 or 3
	for designation = 1, maxDesignation do
		root:CreateRadio(addon.Color(designation, addon.DLONG[designation]), function() return getDesignation() == designation end, function() setDesignation(designation) end, designation)
	end
	if getDesignation() then root:CreateButton("Remove from list", function() setDesignation(nil) end) end
end

local function DesignationMenu(owner, title, getDesignation, setDesignation, allowKos)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(title)
		AddDesignationEntries(root, getDesignation, setDesignation, allowKos)
	end)
end

---------------------------------------------------------------------------
-- Target button (per-character: pos, always show, lock)
---------------------------------------------------------------------------
local targetButtonFrame, toastFrame -- target button row, nearby toast (both lazy)
local function TargetButtonSettings()
	local characterSettings = addon.char
	if characterSettings.posv ~= 2 then
		-- v1.0 default sat on top of the target frame portrait (TOPLEFT 430,-40): drop it
		local savedPosition = characterSettings.pos
		if savedPosition and savedPosition[1] == "TOPLEFT" and savedPosition[2] == "TOPLEFT" and savedPosition[3] == 430 and savedPosition[4] == -40 then characterSettings.pos = nil end
		characterSettings.posv = 2
	end
	characterSettings.btnOpt = characterSettings.btnOpt or { always = false, lock = false }
	return characterSettings, characterSettings.btnOpt
end

local function SavePos(frame)
	local anchorPoint, _, relativePoint, x, y = frame:GetPoint(1)
	addon.char.pos = { anchorPoint, relativePoint, x, y }
end

-- Target identity for the button row. Same-faction players are valid (F/H/- only).
local function TargetPlayer()
	local key, fullName, guid, faction = addon.UnitKey("target")
	return key, fullName, guid, faction
end


-- Target control: a row of four 22 px buttons in the original single-button style: F, H, K and "-" (remove).
-- The current designation is highlighted (colored border + tinted fill). Dragging any button moves the row.
local TARGET_BUTTON_SLOTS = { { d = FRIENDLY, t = "F" }, { d = HOSTILE, t = "H" }, { d = KOS, t = "K" }, { t = "-" } }
local TARGET_BUTTON_SIZE, TARGET_BUTTON_GAP = 22, 2

local function SubTip(self)
	local key, fullName, _, faction = TargetPlayer()
	local entry = key and addon.Entries()[key]
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
	GameTooltip:SetText(self.slot.d and addon.Color(self.slot.d, addon.DLONG[self.slot.d]) or "Remove from list")
	if fullName then
		GameTooltip:AddLine(fullName, 1, 1, 1)
		GameTooltip:AddLine(entry and Line(entry) or "|cff999999Not on your list|r")
		local info = entry and addon.TraitText(entry, true) or ""
		if info ~= "" then GameTooltip:AddLine(info) end
		if entry and addon.IsTargetingMe and addon.IsTargetingMe(key) then GameTooltip:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
		if entry and entry[addon.NOTE] then AddNoteLines(GameTooltip, entry[addon.NOTE]) end
		if self.slot.d == KOS and not AllowKos(entry, faction) then
			GameTooltip:AddLine("Same-faction players can be Friendly or Hostile, not Kill on Sight", 0.6, 0.6, 0.6)
		end
		if not self.slot.d and not entry then GameTooltip:AddLine("Not listed - nothing to remove", 0.6, 0.6, 0.6) end
		if entry then GameTooltip:AddLine("Right-click: edit note", 0.6, 0.6, 0.6) end
	else
		GameTooltip:AddLine("No player targeted. Left-click: open list", 0.6, 0.6, 0.6)
	end
	if not TargetButtonSettings().btnOpt.lock then GameTooltip:AddLine("Drag: move", 0.6, 0.6, 0.6) end
	GameTooltip:Show()
end

local function SubClick(self, button)
	if targetButtonFrame.moved then targetButtonFrame.moved = nil; return end
	if button == "RightButton" then
		-- Note editor only when this target is already on the list; otherwise do nothing.
		local key = select(1, TargetPlayer())
		if key and addon.Entries()[key] and addon.NotePopup then addon.NotePopup(key, self) end
		return
	end
	local key, fullName = TargetPlayer()
	if not fullName then addon.ToggleList(); return end           -- disabled row (no valid target): open the list
	if self.slot.d then
		addon.SetUnit("target", self.slot.d)                    -- faction check + sighting + Recent refresh
	elseif key then
		addon.SetUnit("target", nil)
	end
	if GameTooltip:IsOwned(self) then SubTip(self) end
end

local function CreateTargetButton()
	local buttonSettings = TargetButtonSettings()
	targetButtonFrame = CreateFrame("Frame", "IFFTargetButton", UIParent)
	targetButtonFrame:SetSize(#TARGET_BUTTON_SLOTS * TARGET_BUTTON_SIZE + (#TARGET_BUTTON_SLOTS - 1) * TARGET_BUTTON_GAP, TARGET_BUTTON_SIZE)
	targetButtonFrame:SetFrameStrata("MEDIUM")
	targetButtonFrame:SetClampedToScreen(true)
	targetButtonFrame:SetScale((buttonSettings.btnOpt.scale or 100) / 100)
	targetButtonFrame:SetMovable(true)
	PlaceFrame(targetButtonFrame, buttonSettings.pos, DEFAULT_TARGET_BUTTON_POSITION)
	targetButtonFrame.subs = {}
	for i, slot in ipairs(TARGET_BUTTON_SLOTS) do
		local button = CreateFrame("Button", "IFFTargetButton" .. (slot.d and slot.t or "R"), targetButtonFrame, "BackdropTemplate")
		button.slot = slot
		button:SetSize(TARGET_BUTTON_SIZE, TARGET_BUTTON_SIZE)
		button:SetPoint("LEFT", (i - 1) * (TARGET_BUTTON_SIZE + TARGET_BUTTON_GAP), 0)
		button:SetBackdrop(BACKDROP)
		button:SetBackdropColor(0.05, 0.05, 0.05, 0.85)
		button:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
		button.text = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		button.text:SetPoint("CENTER", 0, 0)
		button.text:SetText(slot.t)
		if slot.d then local col = addon.DRGB[slot.d]; button.text:SetTextColor(col[1], col[2], col[3])
		else button.text:SetTextColor(0.85, 0.85, 0.85) end
		button:RegisterForDrag("LeftButton")
		button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		button:SetScript("OnMouseDown", function() targetButtonFrame.moved = nil end)
		button:SetScript("OnDragStart", function()
			if TargetButtonSettings().btnOpt.lock then return end
			targetButtonFrame.moved = true; targetButtonFrame:StartMoving()
		end)
		button:SetScript("OnDragStop", function() targetButtonFrame:StopMovingOrSizing(); SavePos(targetButtonFrame) end)
		button:SetScript("OnClick", SubClick)
		button:SetScript("OnEnter", SubTip)
		button:SetScript("OnLeave", GameTooltip_Hide)
		targetButtonFrame.subs[i] = button
	end
end

local function Debug(message) if addon.debug then addon.Print("|cff88ccff[debug]|r " .. message) end end

function addon.UpdateButton()
	local _, bo = TargetButtonSettings()
	if not addon.Opts().btn then
		if targetButtonFrame then targetButtonFrame:Hide() end
		Debug("target buttons hidden: turned off (/iff button)")
		return
	end
	local key, fullName, _, faction = TargetPlayer()
	if not fullName and not bo.always then
		if targetButtonFrame then targetButtonFrame:Hide() end
		Debug("target buttons hidden for current target: no usable player")
		return
	end
	if not targetButtonFrame then CreateTargetButton() end
	local entry = key and addon.Entries()[key]
	local currentDesignation = entry and entry[1]
	local hideKos = fullName and not AllowKos(entry, faction)
	local shown = 0
	for _, button in ipairs(targetButtonFrame.subs) do
		local designation = button.slot.d
		if designation == KOS and hideKos then
			button:Hide()
		else
			shown = shown + 1
			button:Show()
			button:ClearAllPoints()
			button:SetPoint("LEFT", (shown - 1) * (TARGET_BUTTON_SIZE + TARGET_BUTTON_GAP), 0)
			if designation and designation == currentDesignation then -- current designation: colored border + tinted fill
				local col = addon.DRGB[designation]
				button:SetBackdropBorderColor(col[1], col[2], col[3], 1)
				button:SetBackdropColor(col[1] * 0.35, col[2] * 0.35, col[3] * 0.35, 0.95)
			else
				button:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
				button:SetBackdropColor(0.05, 0.05, 0.05, 0.85)
			end
			if not designation then button:SetAlpha(entry and 1 or 0.35) end -- "-" dim when there is nothing to remove
		end
	end
	if shown > 0 then targetButtonFrame:SetSize(shown * TARGET_BUTTON_SIZE + (shown - 1) * TARGET_BUTTON_GAP, TARGET_BUTTON_SIZE) end
	targetButtonFrame:SetAlpha(fullName and 1 or 0.45) -- dimmed with "always show" and no player targeted
	targetButtonFrame:Show()
	if addon.debug then
		local l, top = targetButtonFrame:GetLeft(), targetButtonFrame:GetTop()
		Debug(("target buttons shown (%s): %s, current=%s at x=%s y=%s, visible=%s, strata=%s"):format(
			fullName and "player target" or "always show, disabled", fullName or "none", currentDesignation and LETTER[currentDesignation] or "none",
			type(l) == "number" and floor(l) or "?", type(top) == "number" and floor(top) or "?", tostring(targetButtonFrame:IsVisible()), tostring(targetButtonFrame:GetFrameStrata())))
	end
end

-- Sizes: toast (account-wide, opts.toastScale) and target buttons (per character, btnOpt.scale); 50-200 %, 10 % steps.
function addon.SetScalePct(which, percent)
	percent = tonumber(percent)
	if not percent then return end
	percent = math.max(50, math.min(200, floor(percent / 10 + 0.5) * 10))
	if which == "toast" then
		addon.Opts().toastScale = percent
		if toastFrame then toastFrame:SetScale(percent / 100) end
		addon.Print(("Toast size: %d%%"):format(percent))
	else
		local _, bo = TargetButtonSettings()
		bo.scale = percent
		if targetButtonFrame then targetButtonFrame:SetScale(percent / 100) end
		addon.Print(("Target button size: %d%%"):format(percent))
	end
end

function addon.ButtonCmd(arg)
	local buttonSettings, bo = TargetButtonSettings()
	local options = addon.Opts()
	if arg == "reset" then
		buttonSettings.pos = nil
		if targetButtonFrame then PlaceFrame(targetButtonFrame, nil, DEFAULT_TARGET_BUTTON_POSITION) end
		addon.Print("Target buttons moved back to top-center.")
	elseif arg == "always" then
		bo.always = not bo.always
		addon.Print("Target buttons always shown: " .. (bo.always and "on" or "off"))
	elseif arg == "lock" then
		bo.lock = not bo.lock
		addon.Print("Target buttons position " .. (bo.lock and "locked" or "unlocked"))
	else
		options.btn = not options.btn
		addon.Print("Target buttons: " .. (options.btn and "on" or "off"))
	end
	addon.UpdateButton()
end

---------------------------------------------------------------------------
-- Unit right-click menus (Menu.ModifyMenu; Blizzard_Menu/Menu.lua:2767)
---------------------------------------------------------------------------
local UNIT_MENUS = { "MENU_UNIT_ENEMY_PLAYER", "MENU_UNIT_PLAYER", "MENU_UNIT_PARTY", "MENU_UNIT_RAID_PLAYER",
	"MENU_UNIT_FOCUS", "MENU_UNIT_FRIEND" }

local function OnUnitMenu(_, root, contextData)
	if type(contextData) ~= "table" then return end
	local unit, fullName, guid, key, faction = contextData.unit, nil, nil, nil, nil
	if not (isReadable(unit) and type(unit) == "string") then unit = nil end
	if unit then
		key, fullName, guid, faction = addon.UnitKey(unit)              -- non-players / secret identity -> no entries
	else
		local firstName, surname = contextData.name, contextData.surname   -- chat/roster menus: name only
		if isReadable(firstName) and type(firstName) == "string" and firstName ~= "" then
			fullName = (isReadable(surname) and type(surname) == "string" and surname ~= "") and (firstName .. " " .. surname) or firstName
			key = addon.Find(fullName)
		end
	end
	if not fullName then return end
	local function getDesignation() local entry = addon.Entries()[addon.Find(fullName) or key or ""]; return entry and entry[1] end
	local function setDesignation(d)
		if unit and d then addon.SetUnit(unit, d, fullName, guid, faction, addon.Find(fullName) or key) -- records a sighting too
		else addon.Set(fullName, guid, d, addon.Find(fullName) or key, faction) end
	end
	root:CreateDivider()
	local sub = root:CreateButton("|cffff5555IFF|r")
	local entry = key and addon.Entries()[key]
	AddDesignationEntries(sub, getDesignation, setDesignation, AllowKos(entry, faction))
end

---------------------------------------------------------------------------
-- Toast: one small line, fades out, no OnUpdate
---------------------------------------------------------------------------
function addon.Toast(entry)
	if not toastFrame then
		toastFrame = CreateFrame("Frame", nil, UIParent)
		toastFrame:SetSize(400, 20)
		toastFrame:SetPoint("TOP", UIParent, "TOP", 0, -150) -- just below the target button's default spot
		toastFrame:SetFrameStrata("HIGH")
		toastFrame:SetScale((addon.Opts().toastScale or 100) / 100)
		toastFrame.text = toastFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		toastFrame.text:SetPoint("CENTER")
		toastFrame.text:SetShadowOffset(1, -1)
		toastFrame.anim = toastFrame:CreateAnimationGroup()
		local a = toastFrame.anim:CreateAnimation("Alpha")
		a:SetFromAlpha(1); a:SetToAlpha(0); a:SetStartDelay(3.5); a:SetDuration(1.5)
		toastFrame.anim:SetScript("OnFinished", function() toastFrame:Hide() end)
		toastFrame:EnableMouse(false)
	end
	local kos = entry[1] == KOS
	toastFrame.text:SetFontObject(kos and "GameFontNormal" or "GameFontNormalSmall")
	local extra = (entry[2] > 0 and (not addon.HasCounters or addon.HasCounters(entry))) and (" |cffaaaaaa(Deaths %d)|r"):format(entry[2]) or ""
	toastFrame.text:SetText(("%s nearby: %s%s"):format(addon.Color(entry[1], addon.DNAME[entry[1]]), addon.DisplayName(entry), extra))
	toastFrame.anim:Stop()
	toastFrame:SetAlpha(1)
	toastFrame:Show()
	toastFrame.anim:Play()
end

---------------------------------------------------------------------------
-- Unit tooltip line
---------------------------------------------------------------------------
local function OnTooltipUnit(tooltip)
	if tooltip ~= GameTooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
	local callSucceeded, _, unit = pcall(tooltip.GetUnit, tooltip)
	if not callSucceeded or not isReadable(unit) or not unit then return end
	local key = addon.UnitKey(unit)
	local entry = key and addon.Entries()[key]
	if entry then
		tooltip:AddLine(Line(entry))
		if addon.IsTargetingMe and addon.IsTargetingMe(key) then tooltip:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
		if entry[addon.NOTE] then AddNoteLines(tooltip, entry[addon.NOTE]) end
	end
end

---------------------------------------------------------------------------
-- List window (built on first open). Counters are read-only.
---------------------------------------------------------------------------
local listWindow, listDataPool = nil, {}
-- Column layout, recomputed from content on each refresh (see Layout). No truncation: the window grows, then horizontal-scrolls if it would exceed the screen.
local PAD, GAP = 8, 4
local LIST_BOX_LEFT, LIST_BOX_TOP, LIST_BOX_RIGHT, LIST_BOX_BOTTOM = 12, -88, -30, 40 -- scroll box insets in the list window
local listLayout = { ver = 0 }
local HEAD = { name = "Name", race = "Race", class = "Class", level = "Level", guild = "Guild", status = "Status", kills = "Kills", deaths = "Deaths" }

local function RowRace(entry, plain)
	local text
	local race = addon.EntryRaceName(entry)
	if race then text = race
	elseif entry[addon.FAC] then text = ""
	else return "|cff888888?|r"
	end
	if plain or text == "" then return text end
	local hex = addon.FactionHex and addon.FactionHex(addon.EntryFaction and addon.EntryFaction(entry))
	if hex then return "|cff" .. hex .. text .. "|r" end
	return text
end
local function RowClass(entry)
	if not entry[addon.CLASS] then return "" end
	local className = addon.ClassName(entry[addon.CLASS], entry[addon.SEX])
	local classColor = RAID_CLASS_COLORS and RAID_CLASS_COLORS[entry[addon.CLASS]]
	return (classColor and classColor.colorStr) and ("|c" .. classColor.colorStr .. className .. "|r") or className
end

local function RowLevel(entry)
	return addon.LevelText and addon.LevelText(entry) or ""
end
local GENDER_ICON_SIZE, GENDER_ICON_GAP = 12, 2 -- gender icon size and gap from race text, in the Race column
-- Center the race text and gender icon together as one unit in the Race column.
local function PlaceRaceCluster(row)
	if not row.race then return end
	row.race:ClearAllPoints()
	if row.g then row.g:ClearAllPoints() end
	if row.gt then row.gt:ClearAllPoints() end
	local colX, colW = listLayout.race or 0, listLayout.raceW or 0
	local iconOn = row.g and row.g.IsShown and row.g:IsShown()
	local gtText = row.gt and row.gt.GetText and row.gt:GetText() or ""
	local gtOn = gtText ~= ""
	local iconW = (iconOn or gtOn) and GENDER_ICON_SIZE or 0
	if iconW > 0 then
		local tw = 0
		if row.race.GetStringWidth then tw = math.ceil(row.race:GetStringWidth() or 0) end
		if tw < 1 then tw = 8 end
		local total = iconW + GENDER_ICON_GAP + tw
		local start = colX + math.max(0, (colW - total) / 2)
		if iconOn then
			row.g:SetPoint("LEFT", start, 0)
		elseif row.gt then
			row.gt:SetPoint("LEFT", start, 0)
			row.gt:SetWidth(iconW)
		end
		row.race:SetJustifyH("LEFT")
		row.race:SetPoint("LEFT", start + iconW + GENDER_ICON_GAP, 0)
		row.race:SetWidth(math.max(tw, 4))
	else
		row.race:SetJustifyH("CENTER")
		row.race:SetPoint("LEFT", colX, 0)
		row.race:SetWidth(colW)
	end
end
local function PlaceRow(row)
	row.name:ClearAllPoints(); row.name:SetPoint("LEFT", listLayout.name, 0); row.name:SetWidth(listLayout.nameW)
	if row.name.SetJustifyH then row.name:SetJustifyH("LEFT") end
	row.ty:ClearAllPoints()
	if (listLayout.youW or 0) > 0 then
		row.ty:SetPoint("LEFT", listLayout.you, 0); row.ty:SetWidth(listLayout.youW)
	end
	row.class:ClearAllPoints(); row.class:SetPoint("LEFT", listLayout.class, 0); row.class:SetWidth(listLayout.classW)
	if row.class.SetJustifyH then row.class:SetJustifyH("CENTER") end
	if row.level then
		row.level:ClearAllPoints(); row.level:SetPoint("LEFT", listLayout.level, 0); row.level:SetWidth(listLayout.levelW or 0)
		if row.level.SetJustifyH then row.level:SetJustifyH("CENTER") end
	end
	row.guild:ClearAllPoints(); row.guild:SetPoint("LEFT", listLayout.guild, 0); row.guild:SetWidth(listLayout.guildW)
	if row.guild.SetJustifyH then row.guild:SetJustifyH("CENTER") end
	row.d:ClearAllPoints(); row.d:SetPoint("LEFT", listLayout.status, 0); row.d:SetWidth(listLayout.statusW)
	row.ik:ClearAllPoints(); row.ik:SetPoint("LEFT", listLayout.kills, 0); row.ik:SetWidth(listLayout.killsW)
	row.km:ClearAllPoints(); row.km:SetPoint("LEFT", listLayout.deaths, 0); row.km:SetWidth(listLayout.deathsW)
	PlaceRaceCluster(row)
	row.lv = listLayout.ver
end

local function NameTip(row)
	local entry = addon.Entries()[row.key]
	local you = addon.IsTargetingMe and addon.IsTargetingMe(row.key)
	if not entry or not (row.name:IsTruncated() or (row.guild and row.guild:IsTruncated()) or entry[addon.NOTE] or you) then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(entry[4])
	local info = addon.TraitText(entry, true)
	if info ~= "" then GameTooltip:AddLine(info) end
	if entry[addon.GUILD] then GameTooltip:AddLine(entry[addon.GUILD], 0.65, 0.65, 0.65) end
	if you then GameTooltip:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
	if entry[addon.NOTE] then AddNoteLines(GameTooltip, entry[addon.NOTE]) end
	GameTooltip:Show()
end

-- Note popup (built on first use): multiline paragraph, max NOTE_MAX chars. Enter is a line break; Save stores the note; Escape cancels; empty clears.
local notePopup
local function UpdateNoteCount()
	if not notePopup or not notePopup.count or not notePopup.eb then return end
	local characterCount = #(notePopup.eb:GetText() or "")
	notePopup.count:SetText(characterCount .. "/" .. addon.NOTE_MAX)
end
local function SaveNote()
	if not notePopup or not notePopup.key then return end
	addon.SetNote(notePopup.key, notePopup.eb:GetText())
	notePopup:Hide()
end
local function NotePopup(key, anchor)
	local entry = addon.Entries()[key]
	if not entry then return end
	if not notePopup then
		notePopup = CreateFrame("Frame", "IFFNotePopup", UIParent, "BackdropTemplate")
		notePopup:SetSize(320, 170)
		notePopup:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		notePopup:SetBackdropColor(0, 0, 0, 0.95)
		notePopup:SetFrameStrata("FULLSCREEN_DIALOG"); notePopup:SetClampedToScreen(true); notePopup:EnableMouse(true)
		notePopup.title = notePopup:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		notePopup.title:SetPoint("TOPLEFT", 10, -8)
		local scroll
		local isReadable, frame = pcall(CreateFrame, "ScrollFrame", "IFFNoteScroll", notePopup, "InputScrollFrameTemplate")
		if isReadable then scroll = frame end
		if not scroll then
			scroll = CreateFrame("ScrollFrame", "IFFNoteScroll", notePopup)
		end
		scroll:SetSize(292, 80)
		scroll:SetPoint("TOPLEFT", 14, -26)
		scroll.maxLetters = addon.NOTE_MAX
		scroll.hideCharCount = true
		if InputScrollFrame_OnLoad then pcall(InputScrollFrame_OnLoad, scroll) end
		local eb = scroll.EditBox
		if type(eb) ~= "table" then eb = nil end
		if not eb then
			eb = CreateFrame("EditBox", "IFFNoteEdit", scroll)
			eb:SetMultiLine(true)
			eb:SetAutoFocus(false)
			if scroll.SetScrollChild then scroll:SetScrollChild(eb) end
			eb:SetSize(276, 80)
			eb:SetPoint("TOPLEFT", 0, 0)
		end
		eb:SetMultiLine(true)
		eb:SetMaxLetters(addon.NOTE_MAX)
		eb:SetAutoFocus(false)
		-- Enter inserts a line break (default multiline behavior); do not save on Enter.
		eb:SetScript("OnEscapePressed", function() notePopup:Hide() end)
		eb:SetScript("OnTextChanged", function(self)
			if InputScrollFrame_OnTextChanged then pcall(InputScrollFrame_OnTextChanged, self) end
			UpdateNoteCount()
		end)
		notePopup.scroll, notePopup.eb = scroll, eb
		local save = CreateFrame("Button", "IFFNoteSave", notePopup, "UIPanelButtonTemplate")
		save:SetSize(60, 20)
		save:SetPoint("BOTTOMRIGHT", -12, 10)
		save:SetText("Save")
		save:SetScript("OnClick", SaveNote)
		notePopup.save = save
		local hint = notePopup:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		hint:SetPoint("BOTTOMLEFT", 10, 8); hint:SetText("Enter: new line  ·  Save: save  ·  Esc: cancel  ·  empty clears")
		notePopup.count = notePopup:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		notePopup.count:SetPoint("BOTTOMLEFT", 10, 22)
		notePopup:SetScript("OnHide", function(self) if self.eb and self.eb.ClearFocus then self.eb:ClearFocus() end; self.key = nil end)
	end
	notePopup.key = key
	notePopup.title:SetText("Note: " .. entry[4])
	notePopup:ClearAllPoints()
	notePopup:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -2)
	notePopup.eb:SetText(entry[addon.NOTE] or "")
	UpdateNoteCount()
	notePopup:Show()
	notePopup.eb:SetFocus()
	if notePopup.eb.HighlightText then notePopup.eb:HighlightText() end
end
addon.NotePopup = NotePopup

local NOTE_TEX = "Interface/FriendsFrame/UI-FriendsFrame-Note" -- Blizzard_FriendsFrame/Camelot/FriendsFrame.xml:863
local function NoteTip(self)
	local entry = addon.Entries()[self:GetParent().key]
	if not entry then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	if entry[addon.NOTE] then
		GameTooltip:SetText("Note", 1, 0.82, 0)
		AddNoteLines(GameTooltip, entry[addon.NOTE], 1, 1, 1, "")
		GameTooltip:AddLine("Click to edit", 0.6, 0.6, 0.6)
	else
		GameTooltip:SetText("Add note")
	end
	GameTooltip:Show()
end

local function InitRow(row, data)
	if not row.made then
		row.made = true
		local function FS(justify)
			local f = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			f:SetJustifyH(justify); f:SetWordWrap(false)
			return f
		end
		row.name, row.race, row.class, row.level, row.guild = FS("LEFT"), FS("CENTER"), FS("CENTER"), FS("CENTER"), FS("CENTER")
		row.ty = FS("LEFT") -- "< Targeting You >" after the name, content-sized
		row.ty:SetTextColor(YOU_R, YOU_G, YOU_B)
		row.gt = FS("CENTER")                       -- text fallback for the gender icon (sits in the Race column)
		row.g = row:CreateTexture(nil, "OVERLAY")   -- gender icon, shown beside race text
		row.g:SetSize(GENDER_ICON_SIZE, GENDER_ICON_SIZE)
		row.d = CreateFrame("Button", nil, row)
		row.d:SetHeight(16)
		row.d:SetNormalFontObject("GameFontNormalSmall")
		row.d:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row.d:SetScript("OnClick", function(self, button)
			local key = row.key
			local entry = addon.Entries()[key]
			if not entry then return end
			if button == "RightButton" then
				DesignationMenu(self, entry[4], function() local x = addon.Entries()[key]; return x and x[1] end,
					function(d) addon.Set(nil, nil, d, key) end, AllowKos(entry))
			else
				addon.Set(nil, nil, NextDesignation(entry), key)
			end
		end)
		row.ik, row.km = FS("CENTER"), FS("CENTER") -- Kills, Deaths (read-only)
		row.x = CreateFrame("Button", nil, row)
		row.x:SetSize(16, 16); row.x:SetPoint("RIGHT", -6, 0)
		row.x:SetNormalFontObject("GameFontRedSmall"); row.x:SetText("x")
		row.x:SetScript("OnClick", function() addon.Set(nil, nil, nil, row.key) end)
		row.note = CreateFrame("Button", nil, row)
		row.note:SetSize(14, 12); row.note:SetPoint("RIGHT", row.x, "LEFT", -3, 0)
		row.note:SetNormalTexture(NOTE_TEX)
		local nt = row.note:GetNormalTexture(); if nt then nt:SetVertexColor(1, 0.82, 0) end -- gold, as in the friends list
		row.note:SetScript("OnClick", function(self) NotePopup(row.key, self) end)
		row.note:SetScript("OnEnter", NoteTip)
		row.note:SetScript("OnLeave", GameTooltip_Hide)
		local hl = row:CreateTexture(nil, "BACKGROUND"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.04)
		row.hl = hl
		row:SetScript("OnEnter", NameTip)
		row:SetScript("OnLeave", GameTooltip_Hide)
		row.banner = row:CreateTexture(nil, "BACKGROUND")
		row.banner:SetAllPoints()
		row.banner:SetColorTexture(0.12, 0.10, 0.06, 0.85)
		row.banner:Hide()
		row.sect = FS("LEFT")
		row.sect:SetPoint("LEFT", 8, 0)
		row.sect:SetPoint("RIGHT", -8, 0)
		row.sect:Hide()
	end
	if data.header then
		row.isHeader, row.key = true, nil
		for _, fontString in ipairs({ row.name, row.race, row.class, row.level, row.guild, row.ty, row.gt, row.ik, row.km }) do
			if fontString then fontString:SetText(""); fontString:Hide() end
		end
		if row.g then row.g:Hide() end
		if row.d then row.d:Hide() end
		if row.x then row.x:Hide() end
		if row.note then row.note:Hide() end
		if row.hl then row.hl:Hide() end
		if row.banner then row.banner:Show() end
		if row.sect then
			row.sect:SetText(data.title or "")
			row.sect:Show()
		end
		row:SetScript("OnEnter", nil)
		return
	end
	if row.isHeader then
		row.isHeader = false
		if row.banner then row.banner:Hide() end
		if row.sect then row.sect:Hide(); row.sect:SetText("") end
		for _, fontString in ipairs({ row.name, row.race, row.class, row.level, row.guild, row.ty, row.gt, row.ik, row.km }) do
			if fontString then fontString:Show() end
		end
		if row.d then row.d:Show() end
		if row.x then row.x:Show() end
		if row.note then row.note:Show() end
		row:SetScript("OnEnter", NameTip)
		row:SetScript("OnLeave", GameTooltip_Hide)
	end
	if row.lv ~= listLayout.ver then PlaceRow(row) end
	local entry = addon.Entries()[data.key]
	if not entry then return end
	row.key = data.key
	row.name:SetText(entry[4])
	ApplyYouMark(row.ty, addon.IsTargetingMe and addon.IsTargetingMe(data.key))
	row.race:SetText(RowRace(entry))
	row.class:SetText(RowClass(entry))
	if row.level then row.level:SetText(RowLevel(entry)) end
	row.guild:SetText(entry[addon.GUILD] or "")
	if addon.ApplyGenderIcon and addon.ApplyGenderIcon(row.g, entry[addon.SEX]) then
		if row.gt then row.gt:SetText("") end
	else
		if row.g then row.g:Hide() end
		local _, _, _, _, hex = addon.GenderInfo and addon.GenderInfo(entry[addon.SEX])
		if row.gt then row.gt:SetText(hex and ("|c" .. hex .. entry[addon.SEX] .. "|r") or "") end
	end
	PlaceRaceCluster(row)
	row.d:SetText(addon.Color(entry[1], addon.DNAME[entry[1]]))
	if addon.HasCounters and not addon.HasCounters(entry) then
		row.ik:SetText("|cff888888-|r"); row.km:SetText("|cff888888-|r")
	else
		row.ik:SetText(entry[3]); row.km:SetText(entry[2])
	end
	row.note:SetAlpha(entry[addon.NOTE] and 1 or 0.3) -- bright when a note exists, dim when empty
	row.hl:SetShown(data.i % 2 == 0)
end

-- Measure content and compute column x/width. Each column is the widest current cell or its header,
-- plus small padding — no theoretical name/guild floors. Window is at least MIN_W and is clamped to
-- the screen; horizontal scroll is only used when real content is wider than the screen.
local MIN_LIST_WIDTH = 570
local CELL_PAD = 6
local function ScreenMax()
	local uiW = UIParent and UIParent.GetWidth and UIParent:GetWidth()
	if type(uiW) == "number" and uiW > 0 then
		return math.max(200, uiW - 80)
	end
end
local function PlaceHead(h, x, w)
	if not h then return end
	h:ClearAllPoints()
	h:SetPoint("TOPLEFT", listWindow.cols or listWindow, "TOPLEFT", x, -4)
	if h.SetSize then h:SetSize(w, 18) end
	local label = h.label or h
	if label.SetJustifyH then label:SetJustifyH("CENTER") end
	if label.SetWidth then label:SetWidth(w) end
	if h.label and label.SetPoint then
		label:ClearAllPoints()
		label:SetPoint("CENTER")
	end
end
local function ApplyHScroll()
	if not listWindow or not listWindow.cols then return end
	local contentWidth, viewportWidth = listLayout.innerNeed, listLayout.clipW
	if not contentWidth or not viewportWidth then return end
	if contentWidth > viewportWidth + 0.5 then
		listLayout.hScroll = true
		local maxOff = contentWidth - viewportWidth
		listWindow.hOff = math.max(0, math.min(listWindow.hOff or 0, maxOff))
		listWindow.cols:ClearAllPoints()
		listWindow.cols:SetWidth(contentWidth)
		listWindow.cols:SetPoint("TOPLEFT", -listWindow.hOff, 0)
		listWindow.cols:SetPoint("BOTTOMLEFT", -listWindow.hOff, 0)
		if listWindow.hBar then
			listWindow.hBar:Show()
			local thumb = listWindow.hBar.thumb
			if thumb then
				local trackW = listWindow.hBar:GetWidth() or viewportWidth
				if type(trackW) ~= "number" or trackW <= 0 then trackW = viewportWidth end
				local thumbW = math.max(16, math.floor(trackW * viewportWidth / contentWidth))
				local x = math.floor((trackW - thumbW) * listWindow.hOff / maxOff)
				thumb:ClearAllPoints()
				thumb:SetPoint("LEFT", listWindow.hBar, "LEFT", x, 0)
				thumb:SetWidth(thumbW)
			end
		end
	else
		listLayout.hScroll = false
		listWindow.hOff = 0
		listWindow.cols:ClearAllPoints()
		listWindow.cols:SetWidth(viewportWidth)
		listWindow.cols:SetPoint("TOPLEFT", 0, 0)
		listWindow.cols:SetPoint("BOTTOMLEFT", 0, 0)
		if listWindow.hBar then listWindow.hBar:Hide() end
	end
end
function addon.ListMetrics()
	return listLayout
end
local function Layout(keys)
	local m = listWindow.measure
	local function MeasureTextWidth(t) m:SetText(t); return math.ceil(m:GetStringWidth() or 0) end
	local nameWidth, raceWidth, classWidth, levelWidth, guildWidth = MeasureTextWidth(HEAD.name), MeasureTextWidth(HEAD.race), MeasureTextWidth(HEAD.class), MeasureTextWidth(HEAD.level), MeasureTextWidth(HEAD.guild)
	local entries = addon.Entries()
	for i = 1, #keys do
		local rowData = keys[i]
		if rowData and rowData.key and not rowData.header then
			local entry = entries[rowData.key]
			if entry then
				nameWidth = math.max(nameWidth, MeasureTextWidth(entry[4]))
				local raceTextWidth = MeasureTextWidth(RowRace(entry, true))
				if entry[addon.SEX] then raceTextWidth = raceTextWidth + GENDER_ICON_SIZE + GENDER_ICON_GAP end
				raceWidth = math.max(raceWidth, raceTextWidth)
				classWidth = math.max(classWidth, MeasureTextWidth(RowClass(entry)))
				local levelText = RowLevel(entry)
				if levelText ~= "" then levelWidth = math.max(levelWidth, MeasureTextWidth(levelText)) end
				if entry[addon.GUILD] then guildWidth = math.max(guildWidth, MeasureTextWidth(entry[addon.GUILD])) end
			end
		end
	end
	nameWidth, raceWidth, classWidth, levelWidth, guildWidth = nameWidth + CELL_PAD, raceWidth + CELL_PAD, classWidth + CELL_PAD, levelWidth + CELL_PAD, guildWidth + CELL_PAD
	local targetingYouWidth = 0
	for i = 1, #keys do
		local rowData = keys[i]
		if rowData and rowData.key and not rowData.header and addon.IsTargetingMe and addon.IsTargetingMe(rowData.key) then
			targetingYouWidth = math.max(targetingYouWidth, MeasureTextWidth(YOU_TEXT))
		end
	end
	if targetingYouWidth > 0 then targetingYouWidth = targetingYouWidth + CELL_PAD end
	local statusWidth, killsWidth, deathsWidth, actionButtonsWidth = 60, math.max(34, MeasureTextWidth(HEAD.kills) + CELL_PAD), math.max(40, MeasureTextWidth(HEAD.deaths) + CELL_PAD), 16 + 3 + 14 -- x + note
	local fixed = 6 + (targetingYouWidth > 0 and (targetingYouWidth + PAD) or 0) + PAD + raceWidth + PAD + classWidth + PAD + levelWidth + PAD + guildWidth + PAD + statusWidth + PAD + killsWidth + deathsWidth + PAD + actionButtonsWidth + 8
	local frameInsetsWidth = LIST_BOX_LEFT - LIST_BOX_RIGHT + 2 -- box insets (left, right incl. scrollbar)
	local needed = fixed + nameWidth + frameInsetsWidth
	local width = math.max(needed, MIN_LIST_WIDTH)
	local screenMax = ScreenMax()
	if screenMax then width = math.min(width, screenMax) end
	local viewportWidth = width - frameInsetsWidth
	local contentWidth = fixed + nameWidth
	if viewportWidth > contentWidth then
		nameWidth = nameWidth + (viewportWidth - contentWidth)
		contentWidth = viewportWidth
	end
	local x = 6
	local measuredLayout = { name = x }
	x = x + nameWidth + PAD; measuredLayout.you = x
	x = x + targetingYouWidth + (targetingYouWidth > 0 and PAD or 0); measuredLayout.race = x
	x = x + raceWidth + PAD; measuredLayout.class = x
	x = x + classWidth + PAD; measuredLayout.level = x
	x = x + levelWidth + PAD; measuredLayout.guild = x
	x = x + guildWidth + PAD; measuredLayout.status = x
	x = x + statusWidth + PAD; measuredLayout.kills = x
	x = x + killsWidth; measuredLayout.deaths = x
	measuredLayout.nameW, measuredLayout.youW, measuredLayout.raceW, measuredLayout.classW, measuredLayout.levelW, measuredLayout.guildW, measuredLayout.statusW, measuredLayout.killsW, measuredLayout.deathsW = nameWidth, targetingYouWidth, raceWidth, classWidth, levelWidth, guildWidth, statusWidth, killsWidth, deathsWidth
	measuredLayout.gender, measuredLayout.genderW = nil, nil -- gender lives in the Race column now
	measuredLayout.contentW, measuredLayout.frameW, measuredLayout.screenMax, measuredLayout.innerNeed, measuredLayout.clipW, measuredLayout.minW = needed, width, screenMax, contentWidth, viewportWidth, MIN_LIST_WIDTH
	local changed = false
	for k, v in pairs(measuredLayout) do if listLayout[k] ~= v then changed = true; listLayout[k] = v end end
	if changed then
		listLayout.ver = listLayout.ver + 1
		listWindow:SetWidth(width)
		local columnHeaders = listWindow.heads
		PlaceHead(columnHeaders.name, listLayout.name, listLayout.nameW)
		PlaceHead(columnHeaders.race, listLayout.race, listLayout.raceW)
		PlaceHead(columnHeaders.class, listLayout.class, listLayout.classW)
		PlaceHead(columnHeaders.level, listLayout.level, listLayout.levelW)
		PlaceHead(columnHeaders.guild, listLayout.guild, listLayout.guildW)
		PlaceHead(columnHeaders.status, listLayout.status, listLayout.statusW)
		PlaceHead(columnHeaders.kills, listLayout.kills, listLayout.killsW)
		PlaceHead(columnHeaders.deaths, listLayout.deaths, listLayout.deathsW)
	end
	ApplyHScroll()
	return changed
end


-- Confirm wiping every stored player. Accept is disabled until the user types NUKE. Escape/Cancel aborts.
function addon.ShowNukeConfirm()
	local n = 0
	for _ in pairs(addon.Entries()) do n = n + 1 end
	if n == 0 then
		addon.Print("The list is already empty.")
		return
	end
	StaticPopupDialogs = StaticPopupDialogs or {}
	if not StaticPopupDialogs["IFF_NUKE_LIST"] then
		StaticPopupDialogs["IFF_NUKE_LIST"] = {
			text = "You are about to delete %s from your IFF list.\n\n|cffff2020This cannot be undone.|r\n\nType NUKE in the box below to enable Accept.",
			button1 = ACCEPT or "Accept",
			button2 = CANCEL or "Cancel",
			hasEditBox = true,
			maxLetters = 16,
			hideOnEscape = true,
			timeout = 0,
			whileDead = true,
			exclusive = true,
			OnShow = function(self)
				local eb = self.EditBox or self.editBox
				if eb then
					if eb.SetText then eb:SetText("") end
					if eb.SetFocus then eb:SetFocus() end
				end
				local acceptButton = self.button1 or self.Button1
				if acceptButton and acceptButton.Disable then acceptButton:Disable() end
			end,
			OnAccept = function(self)
				local eb = self.EditBox or self.editBox
				local typed = strtrim(string.upper((eb and eb.GetText and eb:GetText()) or ""))
				if typed ~= "NUKE" then return false end
				addon.NukeList()
			end,
			EditBoxOnTextChanged = function(self)
				local popup = self.GetParent and self:GetParent()
				if type(popup) ~= "table" then popup = self end
				local typed = strtrim(string.upper((self.GetText and self:GetText()) or ""))
				local acceptButton = popup and (popup.button1 or popup.Button1)
				if type(acceptButton) ~= "table" then acceptButton = nil end
				if acceptButton then
					if typed == "NUKE" then
						if acceptButton.Enable then acceptButton:Enable() end
					else
						if acceptButton.Disable then acceptButton:Disable() end
					end
				end
			end,
			EditBoxOnEnterPressed = function(self)
				local typed = strtrim(string.upper((self.GetText and self:GetText()) or ""))
				if typed == "NUKE" then
					addon.NukeList()
					if StaticPopup_Hide then StaticPopup_Hide("IFF_NUKE_LIST") end
				end
			end,
			EditBoxOnEscapePressed = function(self)
				if StaticPopup_Hide then StaticPopup_Hide("IFF_NUKE_LIST") end
			end,
			OnCancel = function() end,
		}
	end
	if StaticPopup_Show then
		StaticPopup_Show("IFF_NUKE_LIST", n == 1 and "1 player" or (n .. " players"))
	end
end

local function OptionsMenu(owner)
	local o = addon.Opts()
	local _, bo = TargetButtonSettings()
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Toast when nearby")
		for designation = 1, 3 do
			root:CreateCheckbox(addon.Color(designation, addon.DNAME[designation]), function() return o.toast[designation] end, function() o.toast[designation] = not o.toast[designation] end)
		end
		root:CreateDivider()
		-- KOS nearby alert sound: list of default-UI kits, plus None. Selecting one previews it.
		do
			local function SoundKey() return addon.KOSSoundKey and addon.KOSSoundKey() or (o.kosSound or "TELL_MESSAGE") end
			local function SoundLabel() return addon.KOSSoundLabel and addon.KOSSoundLabel(SoundKey()) or "Whisper" end
			local snd = root:CreateButton("KOS alert sound: " .. SoundLabel())
			for _, rec in ipairs(addon.KOS_SOUNDS or { { key = "None", label = "None" }, { key = "TELL_MESSAGE", label = "Whisper" } }) do
				snd:CreateRadio(rec.label, function() return SoundKey() == rec.key end, function()
					o.kosSound = rec.key
					o.sound = rec.key ~= "None"
					if rec.key ~= "None" and addon.PlayKOSSound then addon.PlayKOSSound(rec.key, true) end
				end, rec.key)
			end
			-- Volume slider 0-100%. A 10% radio list is also offered if a slider can't be embedded.
			local volBtn = root:CreateButton("KOS alert volume: " .. (addon.KOSSoundVolume and addon.KOSSoundVolume() or o.kosSoundVol or 100) .. "%")
			-- Embedded slider uses the menu compositor's AttachFontString / AttachTemplate only.
			-- CreateFontString / CreateTexture / etc. are disallowed on menu element frames
			-- (Blizzard_Menu/Compositor.lua). 10% radios below always work if a slider can't be attached.
			if volBtn.CreateFrame then
				local slot = volBtn:CreateFrame()
				if slot and slot.AddInitializer then
					slot:AddInitializer(function(frame)
						if not frame.AttachFontString then return end
						local label = frame:AttachFontString()
						if label.SetFontObject then label:SetFontObject("GameFontHighlightSmall") end
						label:SetPoint("TOPLEFT", 8, -2)
						local function SetLabel(v) label:SetText("Volume: " .. v .. "%") end
						SetLabel(addon.KOSSoundVolume and addon.KOSSoundVolume() or 100)
						-- AttachTemplate keeps the slider in the compositor pool; do not CreateFrame onto the menu frame.
						local slider = frame.AttachTemplate and frame:AttachTemplate("UISliderTemplate")
						if not slider then return 220, 20 end
						slider:SetPoint("TOPLEFT", 8, -18)
						slider:SetSize(200, 16)
						if slider.SetMinMaxValues then slider:SetMinMaxValues(0, 100) end
						if slider.SetValueStep then slider:SetValueStep(1) end
						if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
						if slider.SetValue then slider:SetValue(addon.KOSSoundVolume and addon.KOSSoundVolume() or 100) end
						local function Commit(v, preview)
							v = math.max(0, math.min(100, math.floor((v or 0) + 0.5)))
							o.kosSoundVol = v
							SetLabel(v)
							if preview and addon.PlayKOSSound then addon.PlayKOSSound(nil, true) end
						end
						slider:SetScript("OnValueChanged", function(self, value)
							Commit(value, true)
						end)
						slider:SetScript("OnMouseUp", function(self)
							Commit(self:GetValue() or o.kosSoundVol, true)
						end)
						return 220, 40
					end)
				end
			end
			for percent = 0, 100, 10 do
				volBtn:CreateRadio(percent .. "%", function() return (addon.KOSSoundVolume and addon.KOSSoundVolume() or 0) == percent end, function()
					o.kosSoundVol = percent
					if addon.PlayKOSSound then addon.PlayKOSSound(nil, true) end
				end, percent)
			end
		end
		root:CreateCheckbox("Auto-add unlisted enemies I kill or who kill me", function() return o.auto end, function() o.auto = not o.auto end)
		root:CreateCheckbox("Count kills in instances/BGs", function() return o.inst end, function() o.inst = not o.inst end)
		root:CreateDivider()
		root:CreateCheckbox("Show target button", function() return o.btn end, function() addon.ButtonCmd("") end)
		root:CreateCheckbox("Always show buttons", function() return bo.always end, function() addon.ButtonCmd("always") end)
		root:CreateCheckbox("Lock button position", function() return bo.lock end, function() addon.ButtonCmd("lock") end)
		root:CreateButton("Reset button position", function() addon.ButtonCmd("reset") end)
		root:CreateDivider()
		root:CreateCheckbox("Recent Players window", addon.RecentShown, function() addon.RecentCmd("") end)
		root:CreateCheckbox("Recent: include Friendly", function() return o.recentF end, function() o.recentF = not o.recentF; addon.RefreshRecent() end)
		do
			local function MaxN() return addon.RecentMax and addon.RecentMax() or 25 end
			local maxBtn = root:CreateButton("Recent max entries: " .. MaxN())
			for _, n in ipairs(addon.RECENT_MAX_CHOICES or { 10, 25, 50 }) do
				maxBtn:CreateRadio(tostring(n), function() return MaxN() == n end, function()
					o.recentMax = n
					if addon.RefreshRecent then addon.RefreshRecent() end
				end, n)
			end
		end
		root:CreateCheckbox("Extended scanning (group targets)", function() return o.ext end, function() o.ext = not o.ext; addon.ApplyExt() end)
		root:CreateCheckbox("Chat message on nearby nameplate", function() return o.chatplates end, function() addon.SlashCmd("chatplates") end)
		root:CreateCheckbox("Split list by faction", function() return o.splitList end, function()
			o.splitList = not o.splitList
			if addon.RefreshList then addon.RefreshList() end
		end)
		root:CreateDivider()
		root:CreateCheckbox("Minimap button", function() return o.minimap end, function()
			o.minimap = not o.minimap
			addon.UpdateMinimapButton()
		end)
		root:CreateCheckbox("Lock minimap button", function() return o.minimapLock end, function()
			o.minimapLock = not o.minimapLock
		end)
		root:CreateDivider()
		root:CreateTitle("Size")
		local function SizeMenu(label, get, set)
			local sub = root:CreateButton(("%s: %d%%"):format(label, get()))
			for percent = 50, 200, 10 do
				sub:CreateRadio(percent .. "%", function() return get() == percent end, function() set(percent) end)
			end
			sub:CreateDivider()
			sub:CreateButton("Reset to 100%", function() set(100) end)
		end
		SizeMenu("Toast size", function() return o.toastScale end, function(p) addon.SetScalePct("toast", p) end)
		SizeMenu("Target button size", function() return bo.scale or 100 end, function(p) addon.SetScalePct("button", p) end)
		root:CreateDivider()
		local dz = root:CreateButton("Danger Zone")
		dz:CreateButton("Nuke the List...", function() addon.ShowNukeConfirm() end)
		root:CreateDivider()
		-- Memory footer: refresh only while this menu is open (UpdateAddOnMemoryUsage is costly).
		do
			local memTicker
			local function StopMem()
				if memTicker then memTicker:Cancel(); memTicker = nil end
			end
			local function Lines()
				if addon.MemoryFooterLines then return addon.MemoryFooterLines(true) end
				return "List memory: ~?", "Addon memory: ?"
			end
			-- Two short lines (not one long "Memory: list · addon" string). AttachFontString
			-- defaults to width 150 and MaxLines 1, which clipped the old single line; we
			-- measure each string and return that width so the menu can size to it.
			local function AttachLine(frame)
				if not (frame and frame.AttachFontString) then return end
				local fontString = frame:AttachFontString()
				if fontString.SetFontObject then fontString:SetFontObject("GameFontDisableSmall") end
				if fontString.SetMaxLines then fontString:SetMaxLines(1) end
				if fontString.SetWordWrap then fontString:SetWordWrap(false) end
				if fontString.SetJustifyH then fontString:SetJustifyH("LEFT") end
				return fontString
			end
			local function Measure(fontString)
				if not fontString then return 0 end
				local w
				if fontString.GetUnboundedStringWidth then w = fontString:GetUnboundedStringWidth() end
				if type(w) ~= "number" or w <= 0 then
					-- Don't let the compositor's default 150-px width clip GetStringWidth.
					if fontString.SetWidth then fontString:SetWidth(1024) end
					w = fontString.GetStringWidth and fontString:GetStringWidth()
				end
				if type(w) ~= "number" or w <= 0 then return 0 end
				return math.ceil(w)
			end
			local function Apply(listFS, addonFS)
				local a, b = Lines()
				listFS:SetText(a or "")
				addonFS:SetText(b or "")
				local w = math.max(Measure(listFS), Measure(addonFS))
				if w > 0 then
					listFS:SetWidth(w)
					addonFS:SetWidth(w)
				end
				local lineH = 14
				if listFS.SetHeight then listFS:SetHeight(lineH); addonFS:SetHeight(lineH) end
				-- pad 8 on the left; 2 px between lines
				return w + 8, lineH + 2 + lineH
			end
			if root.CreateFrame then
				local slot = root:CreateFrame()
				if slot and slot.AddInitializer then
					slot:AddInitializer(function(frame, _, menu)
						local listFS, addonFS = AttachLine(frame), AttachLine(frame)
						if not listFS or not addonFS then return end
						listFS:SetPoint("TOPLEFT", 8, 0)
						addonFS:SetPoint("TOPLEFT", listFS, "BOTTOMLEFT", 0, -2)
						local width, height = Apply(listFS, addonFS)
						StopMem()
						if C_Timer and C_Timer.NewTicker then
							memTicker = C_Timer.NewTicker(2, function()
								Apply(listFS, addonFS)
							end)
						end
						if menu and menu.SetClosedCallback then
							menu:SetClosedCallback(StopMem)
						else
							frame:SetScript("OnHide", StopMem)
						end
						return width, height
					end)
				else
					local a, b = Lines()
					root:CreateTitle(a)
					root:CreateTitle(b)
				end
			else
				local a, b = Lines()
				root:CreateTitle(a)
				root:CreateTitle(b)
			end
		end
	end)
end

-- Main list window: Blizzard's PortraitFrameBaseTemplate (the template Forever's CharacterFrame uses,
-- Blizzard_UIPanels_Game/Camelot/CharacterFrame.xml:403) for the gold nine-slice border, portrait ring, title bar
-- and red close button; the column header bar uses the character sheet's section banner atlas "UI-Character-Info-Title".
local function BuildList()
	listWindow = CreateFrame("Frame", "IFFList", UIParent, "PortraitFrameBaseTemplate")
	listWindow:Hide()
	listWindow:SetSize(570, 380); listWindow:SetPoint("CENTER")
	listWindow:SetFrameStrata("DIALOG"); listWindow:SetToplevel(true); listWindow:SetClampedToScreen(true)
	listWindow:EnableMouse(true); listWindow:SetMovable(true); listWindow:RegisterForDrag("LeftButton")
	listWindow:SetScript("OnDragStart", listWindow.StartMoving); listWindow:SetScript("OnDragStop", listWindow.StopMovingOrSizing)
	listWindow:SetScript("OnShow", function()
		if addon.QueueGapFill then addon.QueueGapFill() end -- GUID gap-fill when the list opens
		addon.RefreshList()
	end)
	tinsert(UISpecialFrames, "IFFList")

	local bg = listWindow:CreateTexture(nil, "BACKGROUND", nil, -6) -- dark, slightly transparent panel
	bg:SetPoint("TOPLEFT", 2, -2); bg:SetPoint("BOTTOMRIGHT", -2, 2)
	bg:SetColorTexture(0.02, 0.02, 0.03, 0.78)
	-- Same icon as the minimap button. SetPortraitToTexture applies the circular portrait mask.
	if listWindow.GetPortrait and SetPortraitToTexture then
		SetPortraitToTexture(listWindow:GetPortrait(), IFF_ICON)
	elseif listWindow.SetPortraitToAsset then
		listWindow:SetPortraitToAsset(IFF_ICON)
	elseif listWindow.SetPortraitTextureRaw then
		listWindow:SetPortraitTextureRaw(IFF_ICON)
	end
	if listWindow.SetTitle then listWindow:SetTitle("IFF") end
	CreateFrame("Button", nil, listWindow, "UIPanelCloseButtonDefaultAnchors")

	listWindow.count = listWindow:CreateFontString(nil, "OVERLAY", "GameFontNormal") -- gold subtitle, right of the portrait
	listWindow.count:SetPoint("TOPLEFT", 66, -32)
	local sub = listWindow:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	sub:SetPoint("TOPLEFT", listWindow.count, "BOTTOMLEFT", 0, -2); sub:SetText("Identification Friend or Foe")

	local banner = listWindow:CreateTexture(nil, "ARTWORK")
	banner:SetAtlas("UI-Character-Info-Title")
	banner:SetPoint("TOPLEFT", LIST_BOX_LEFT - 2, LIST_BOX_TOP + 24); banner:SetPoint("TOPRIGHT", LIST_BOX_RIGHT + 10, LIST_BOX_TOP + 24)
	banner:SetHeight(22)

	-- Clip holds the header+row column strip; if the strip is wider than the screen, it horizontal-scrolls.
	local clip = CreateFrame("Frame", "IFFListClip", listWindow)
	clip:SetPoint("TOPLEFT", LIST_BOX_LEFT, LIST_BOX_TOP + 24)
	clip:SetPoint("BOTTOMRIGHT", LIST_BOX_RIGHT, LIST_BOX_BOTTOM)
	pcall(function() clip:SetClipsChildren(true) end)
	listWindow.clip = clip
	local cols = CreateFrame("Frame", "IFFListCols", clip)
	cols:SetPoint("TOPLEFT", 0, 0)
	cols:SetPoint("BOTTOMLEFT", 0, 0)
	listWindow.cols = cols
	listWindow.hOff = 0

	listWindow.heads = {}
	for k, label in pairs(HEAD) do
		local b = CreateFrame("Button", "IFFListHead" .. k, cols)
		b:SetHeight(18)
		b.col, b.base = k, label
		b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") -- gold, centered
		b.label:SetText(label)
		b.label:SetJustifyH("CENTER")
		b.label:SetPoint("CENTER")
		b:SetScript("OnClick", function() addon.CycleListSort(k) end)
		b:RegisterForClicks("LeftButtonUp")
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("Sort by " .. label)
			GameTooltip:AddLine("Click: A-Z / Z-A / default", 0.6, 0.6, 0.6)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
		listWindow.heads[k] = b
	end
	listWindow.measure = cols:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") -- hidden; measures column text
	listWindow.measure:Hide()

	local box = CreateFrame("Frame", nil, cols, "WowScrollBoxList")
	box:SetPoint("TOPLEFT", 0, -22)
	box:SetPoint("BOTTOMRIGHT", 0, 0)
	local bar = CreateFrame("EventFrame", nil, listWindow, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", clip, "TOPRIGHT", 8, -22)
	bar:SetPoint("BOTTOMLEFT", clip, "BOTTOMRIGHT", 8, 0)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(20)
	view:SetElementInitializer("Button", InitRow)
	ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
	listWindow.box = box

	local hBar = CreateFrame("Frame", "IFFListHBar", listWindow)
	hBar:SetHeight(8)
	hBar:SetPoint("BOTTOMLEFT", listWindow, "BOTTOMLEFT", LIST_BOX_LEFT, 32)
	hBar:SetPoint("BOTTOMRIGHT", listWindow, "BOTTOMRIGHT", LIST_BOX_RIGHT, 32)
	hBar:EnableMouse(true)
	hBar:EnableMouseWheel(true)
	local hTrack = hBar:CreateTexture(nil, "BACKGROUND")
	hTrack:SetAllPoints(); hTrack:SetColorTexture(1, 1, 1, 0.08)
	local hThumb = hBar:CreateTexture(nil, "ARTWORK")
	hThumb:SetColorTexture(1, 1, 1, 0.4); hThumb:SetHeight(8)
	hBar.thumb = hThumb
	hBar:SetScript("OnMouseWheel", function(_, delta)
		if not listLayout.hScroll then return end
		listWindow.hOff = (listWindow.hOff or 0) - delta * 40
		ApplyHScroll()
	end)
	hBar:Hide()
	listWindow.hBar = hBar
	if clip.EnableMouseWheel then
		clip:EnableMouseWheel(true)
		clip:SetScript("OnMouseWheel", function(_, delta)
			if listLayout.hScroll and IsShiftKeyDown and IsShiftKeyDown() then
				listWindow.hOff = (listWindow.hOff or 0) - delta * 40
				ApplyHScroll()
			end
		end)
	end

	local add = CreateFrame("EditBox", nil, listWindow, "InputBoxTemplate")
	add:SetSize(170, 18); add:SetPoint("BOTTOMLEFT", 16, 10); add:SetAutoFocus(false)
	local hint = add:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("LEFT", 2, 0); hint:SetText("Name Surname")
	add:SetScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)
	local function DoAdd()
		addon.AddByName(add:GetText(), HOSTILE)
		add:SetText(""); add:ClearFocus()
	end
	add:SetScript("OnEnterPressed", DoAdd)
	add:SetScript("OnEscapePressed", add.ClearFocus)
	local addBtn = CreateFrame("Button", nil, listWindow, "UIPanelButtonTemplate")
	addBtn:SetSize(50, 20); addBtn:SetPoint("LEFT", add, "RIGHT", 6, 0); addBtn:SetText("Add")
	addBtn:SetScript("OnClick", DoAdd)
	local opt = CreateFrame("Button", nil, listWindow, "UIPanelButtonTemplate")
	opt:SetSize(70, 20); opt:SetPoint("BOTTOMRIGHT", -12, 9); opt:SetText("Options")
	opt:SetScript("OnClick", OptionsMenu)
	addon.OptionsMenu = OptionsMenu
end

-- Session-only column sort: nil = default (status KOS>Hostile>Friendly, then name).
-- 1st click ascending, 2nd descending, 3rd back to default. Secondary key is always name (then key).
local sortColumn, sortDirection = nil, 0 -- dir 1 = asc, -1 = desc
local displayList, opposingSection, sameFactionSection, unknownFactionSection, sectionHeaderPool = {}, {}, {}, {}, {}
local function Decorate(rowData)
	local entry = addon.Entries()[rowData.key]
	rowData._n = entry[4]:lower()
	rowData._race = (addon.EntryRaceName(entry) or ""):lower()
	rowData._class = (entry[addon.CLASS] and (addon.ClassName(entry[addon.CLASS], entry[addon.SEX]) or entry[addon.CLASS]) or ""):lower()
	rowData._guild = (entry[addon.GUILD] or ""):lower()
	do
		local lv = entry[addon.LEVEL]
		if lv == nil then rowData._level = 10000
		elseif type(lv) == "number" and lv < 0 then rowData._level = 9999
		else rowData._level = lv end
	end
	rowData._d, rowData._kills, rowData._deaths = entry[1], entry[3], entry[2]
	rowData._dash = addon.HasCounters and not addon.HasCounters(entry) or false
end
local function SortRows(a, b)
	if not sortColumn then
		if a._d ~= b._d then return a._d > b._d end
		if a._n ~= b._n then return a._n < b._n end
		return a.key < b.key
	end
	-- Same-faction Kills/Deaths are dashes: they always sort after numeric values.
	if (sortColumn == "kills" or sortColumn == "deaths") and a._dash ~= b._dash then
		return not a._dash
	end
	local va, vb
	if sortColumn == "name" then va, vb = a._n, b._n
	elseif sortColumn == "race" then va, vb = a._race, b._race
	elseif sortColumn == "class" then va, vb = a._class, b._class
	elseif sortColumn == "level" then va, vb = a._level, b._level
	elseif sortColumn == "guild" then va, vb = a._guild, b._guild
	elseif sortColumn == "status" then va, vb = a._d, b._d
	elseif sortColumn == "kills" then va, vb = a._kills, b._kills
	elseif sortColumn == "deaths" then va, vb = a._deaths, b._deaths
	else va, vb = a._n, b._n end
	if va == vb then
		if a._n ~= b._n then return a._n < b._n end
		return a.key < b.key
	end
	if sortDirection < 0 then return va > vb end
	return va < vb
end
local function UpdateSortArrows()
	if not listWindow or not listWindow.heads then return end
	for k, b in pairs(listWindow.heads) do
		local label = b.base or (HEAD[k] or k)
		if sortColumn == k then
			label = label .. (sortDirection < 0 and " v" or " ^")
		end
		if b.label then b.label:SetText(label) else b:SetText(label) end
	end
end
function addon.CycleListSort(col)
	if sortColumn ~= col then
		sortColumn, sortDirection = col, 1
	elseif sortDirection == 1 then
		sortDirection = -1
	else
		sortColumn, sortDirection = nil, 0
	end
	if listWindow and listWindow:IsShown() then addon.RefreshList() end
end
function addon.ListSortState()
	return sortColumn, sortDirection
end
local function TakePool(n, key)
	local rowData = listDataPool[n] or {}
	listDataPool[n] = rowData
	rowData.header, rowData.title, rowData.fac, rowData.count = nil, nil, nil, nil
	rowData.key = key
	return rowData
end
local function TakeHeader(hn, title, faction, count)
	local rowData = sectionHeaderPool[hn] or {}
	sectionHeaderPool[hn] = rowData
	rowData.header, rowData.title, rowData.fac, rowData.count, rowData.key = true, title, faction, count, nil
	return rowData
end
local function SectionTitle(faction, count)
	if not faction then
		return "|cff888888Unknown|r  (" .. count .. ")"
	end
	local colored = addon.FactionColored and addon.FactionColored(faction) or faction
	return colored .. "  (" .. count .. ")"
end
local function SortGroup(t)
	for i = 1, #t do Decorate(t[i]) end
	if #t > 1 then table.sort(t, SortRows) end
end
local function AppendSection(out, group, faction)
	if #group == 0 then return end
	-- If a group has mixed faction tags, still one banner: use fac if provided, else the shared tag.
	if not faction then
		local seenFac
		for i = 1, #group do
			local entry = addon.Entries()[group[i].key]
			local f = entry and addon.EntryFaction and addon.EntryFaction(entry)
			if f then
				if seenFac and f ~= seenFac then seenFac = false; break end
				seenFac = f
			end
		end
		faction = seenFac ~= false and seenFac or nil
	end
	out[#out + 1] = TakeHeader(#out + 1, SectionTitle(faction, #group), faction, #group)
	for i = 1, #group do out[#out + 1] = group[i] end
end

function addon.RefreshList()
	if not listWindow or not listWindow:IsShown() then return end
	local ents = addon.Entries()
	wipe(displayList); wipe(opposingSection); wipe(sameFactionSection); wipe(unknownFactionSection)
	local visibleRows, usedDataRows = 0, 0
	local split = addon.Opts() and addon.Opts().splitList
	for key in pairs(ents) do
		usedDataRows = usedDataRows + 1
		local rowData = TakePool(usedDataRows, key)
		if split then
			local faction = addon.EntryFaction and addon.EntryFaction(ents[key])
			if not faction then
				unknownFactionSection[#unknownFactionSection + 1] = rowData
			elseif addon.SameFaction(faction) then
				sameFactionSection[#sameFactionSection + 1] = rowData
			else
				opposingSection[#opposingSection + 1] = rowData
			end
		else
			displayList[#displayList + 1] = rowData
		end
	end
	if split then
		SortGroup(opposingSection); SortGroup(sameFactionSection); SortGroup(unknownFactionSection)
		-- Opposing first, then same, then unknown. Banner uses the actual faction name.
		local oppFac = opposingSection[1] and addon.EntryFaction and addon.EntryFaction(ents[opposingSection[1].key])
		local sameFac = sameFactionSection[1] and addon.EntryFaction and addon.EntryFaction(ents[sameFactionSection[1].key])
		AppendSection(displayList, opposingSection, oppFac)
		AppendSection(displayList, sameFactionSection, sameFac)
		AppendSection(displayList, unknownFactionSection, nil)
	else
		SortGroup(displayList)
	end
	for i = 1, #displayList do displayList[i].i = i end
	listWindow.count:SetText(usedDataRows == 1 and "1 player" or (usedDataRows .. " players"))
	UpdateSortArrows()
	Layout(displayList)
	listWindow.box:SetDataProvider(CreateDataProvider(displayList), ScrollBoxConstants.RetainScrollPosition)
end

function addon.ToggleList()
	if not listWindow then BuildList() end
	listWindow:SetShown(not listWindow:IsShown())
end


---------------------------------------------------------------------------
-- Minimap button (self-contained; no LibDBIcon). Same icon as the list portrait.
-- Sits on the minimap rim; drag moves it around the circumference. Angle is saved in IFFDB.o.
---------------------------------------------------------------------------
local minimapButton
local function MinimapParent()
	return (_G and _G.Minimap) or Minimap
end
function addon.UpdateMinimapButtonPos()
	if not minimapButton then return end
	local parent = MinimapParent()
	if not parent then return end
	if minimapButton.SetParent and minimapButton.GetParent and minimapButton:GetParent() ~= parent then minimapButton:SetParent(parent) end
	local o = addon.Opts()
	local angle = math.rad((o and o.minimapAngle) or 225)
	local parentWidth = parent.GetWidth and parent:GetWidth()
	local parentHeight = parent.GetHeight and parent:GetHeight()
	if type(parentWidth) ~= "number" or parentWidth <= 0 then parentWidth = 140 end
	if type(parentHeight) ~= "number" or parentHeight <= 0 then parentHeight = 140 end
	local radius = (math.min(parentWidth, parentHeight) / 2) + 5
	minimapButton:ClearAllPoints()
	minimapButton:SetPoint("CENTER", parent, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end
local function BuildMinimapButton()
	if minimapButton then return end
	local parent = MinimapParent() or UIParent
	minimapButton = CreateFrame("Button", "IFFMinimapButton", parent)
	minimapButton:SetSize(32, 32)
	minimapButton:SetFrameStrata("MEDIUM")
	if parent.GetFrameLevel then
		minimapButton:SetFrameLevel((parent:GetFrameLevel() or 0) + 8)
	end
	minimapButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	minimapButton:RegisterForDrag("LeftButton")
	minimapButton:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
	local bg = minimapButton:CreateTexture(nil, "BACKGROUND")
	bg:SetSize(25, 25)
	bg:SetPoint("TOPLEFT", 3, -4)
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	minimapButton.bg = bg
	local icon = minimapButton:CreateTexture(nil, "ARTWORK")
	icon:SetSize(20, 20)
	icon:SetPoint("TOPLEFT", 7, -6)
	if SetPortraitToTexture then
		SetPortraitToTexture(icon, IFF_ICON)
	else
		icon:SetTexture(IFF_ICON)
		if icon.SetTexCoord then icon:SetTexCoord(0.075, 0.925, 0.075, 0.925) end
	end
	minimapButton.icon = icon
	local border = minimapButton:CreateTexture(nil, "OVERLAY")
	border:SetSize(54, 54)
	border:SetPoint("TOPLEFT")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	minimapButton.border = border
	minimapButton:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Identification Friend or Foe")
		GameTooltip:AddLine("Left-click: open list", 1, 1, 1)
		GameTooltip:AddLine("Right-click: options", 1, 1, 1)
		local o = addon.Opts()
		if o and not o.minimapLock then
			GameTooltip:AddLine("Drag: move around the minimap", 0.6, 0.6, 0.6)
		end
		GameTooltip:Show()
	end)
	minimapButton:SetScript("OnLeave", GameTooltip_Hide)
	minimapButton:SetScript("OnClick", function(self, button)
		if self.moved then self.moved = nil; return end
		if button == "RightButton" then
			OptionsMenu(self)
		else
			addon.ToggleList()
		end
	end)
	minimapButton:SetScript("OnDragStart", function(self)
		local o = addon.Opts()
		if o and o.minimapLock then return end
		self.moved = nil
		self:SetScript("OnUpdate", function(self)
			local parent = MinimapParent()
			if not parent or not GetCursorPosition or not parent.GetCenter then return end
			local mx, my = parent:GetCenter()
			if type(mx) ~= "number" or type(my) ~= "number" then return end
			local cx, cy = GetCursorPosition()
			local scale = (parent.GetEffectiveScale and parent:GetEffectiveScale()) or 1
			if type(cx) ~= "number" or type(scale) ~= "number" or scale == 0 then return end
			cx, cy = cx / scale, cy / scale
			local angle = math.deg(math.atan2(cy - my, cx - mx))
			addon.Opts().minimapAngle = angle
			self.moved = true
			addon.UpdateMinimapButtonPos()
		end)
	end)
	minimapButton:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	addon.UpdateMinimapButtonPos()
end
function addon.UpdateMinimapButton()
	local o = addon.Opts()
	if not o or o.minimap == false then
		if minimapButton then minimapButton:Hide() end
		return
	end
	if not minimapButton then BuildMinimapButton() end
	addon.UpdateMinimapButtonPos()
	minimapButton:Show()
end
function addon.MinimapButton()
	return minimapButton
end

function addon.InitUI()
	if TooltipDataProcessor and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, OnTooltipUnit)
	end
	if Menu and Menu.ModifyMenu then
		for _, tag in ipairs(UNIT_MENUS) do Menu.ModifyMenu(tag, OnUnitMenu) end
	end
	addon.UpdateButton()
	addon.UpdateMinimapButton()
	if addon.char.recent and addon.char.recent.shown then addon.ShowRecent(true) end
end

---------------------------------------------------------------------------
-- Recent Players window (lazy; 30s ticker only while shown)
---------------------------------------------------------------------------
local recentWindow, recentRefreshTicker
local recentEntries = {}
local RECENT_ROW_HEIGHT, RECENT_TOP_PADDING = 14, 20
local MAX_RECENT_ROWS = floor((520 - RECENT_TOP_PADDING - 4) / RECENT_ROW_HEIGHT) -- rows for the largest allowed height (resize bound 520)

-- Rows are SecureActionButtonTemplate buttons (Blizzard_FrameXML/SecureTemplates.xml:4) so a left-click can run
-- "/targetexact Name Surname" (a secure slash command, Blizzard_ChatFrameBase/Shared/SlashCommands.lua:489).
-- Secure attributes, Show/Hide, mouse and layout of these rows (and of the window that holds them) can't be changed
-- in combat, so all such changes are done out of combat; in combat, changes are queued for PLAYER_REGEN_ENABLED.
local deferredRecentChanges = {}            -- deferred work: show = true/false, lock = true, refresh = true
local combatEndFrame
local function InCombat() return InCombatLockdown() end

local function RecentSettings()
	local recentSettings = addon.char.recent
	if not recentSettings then recentSettings = { shown = false, lock = false, click = false }; addon.char.recent = recentSettings end
	return recentSettings
end

local function Defer(what, value)
	deferredRecentChanges[what] = value == nil and true or value
	if not combatEndFrame then
		combatEndFrame = CreateFrame("Frame")
		combatEndFrame:SetScript("OnEvent", function(self)
			self:UnregisterEvent("PLAYER_REGEN_ENABLED")
			local queuedChanges = deferredRecentChanges; deferredRecentChanges = {}
			if queuedChanges.show ~= nil then addon.ShowRecent(queuedChanges.show) end
			if queuedChanges.lock and recentWindow and addon.ApplyRecentLock then addon.ApplyRecentLock() end
			addon.RefreshRecent()
		end)
	end
	combatEndFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
end

local function Ago(timestamp)
	local elapsedSeconds = time() - timestamp
	if elapsedSeconds < 60 then return "now" elseif elapsedSeconds < 3600 then return floor(elapsedSeconds / 60) .. "m"
	elseif elapsedSeconds < 86400 then return floor(elapsedSeconds / 3600) .. "h" end
	return floor(elapsedSeconds / 86400) .. "d"
end

local function SaveRecent()
	local recentSettings = RecentSettings()
	local anchorPoint, _, relativePoint, x, y = recentWindow:GetPoint(1)
	recentSettings.p, recentSettings.rp, recentSettings.x, recentSettings.y = anchorPoint, relativePoint, x, y
	recentSettings.w, recentSettings.h = recentWindow:GetSize()
end

local function ApplyLock()
	if InCombat() then Defer("lock"); return end
	local recentSettings = RecentSettings()
	local through = recentSettings.lock and recentSettings.click
	recentWindow.grip:SetShown(not recentSettings.lock)
	recentWindow:SetBackdropBorderColor(1, 1, 1, recentSettings.lock and 0 or 0.25)
	recentWindow:EnableMouse(not through)
	recentWindow:EnableMouseWheel(not through) -- click-through: no wheel capture either (camera zoom keeps working)
	if recentWindow.head then recentWindow.head:EnableMouse(not through) end -- click-through: header click disabled too
	for i = 1, #recentWindow.rows do recentWindow.rows[i]:EnableMouse(not through) end -- click-through: rows can't target
end
addon.ApplyRecentLock = ApplyLock

local function RecentMenu(owner)
	local recentSettings, options = RecentSettings(), addon.Opts()
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Recent Players")
		root:CreateCheckbox("Lock", function() return recentSettings.lock end, function() recentSettings.lock = not recentSettings.lock; ApplyLock() end)
		root:CreateCheckbox("Click-through when locked", function() return recentSettings.click end, function() recentSettings.click = not recentSettings.click; ApplyLock() end)
		root:CreateCheckbox("Include Friendly", function() return options.recentF end, function() options.recentF = not options.recentF; addon.RefreshRecent() end)
		do
			local function MaxN() return addon.RecentMax and addon.RecentMax() or 25 end
			local maxBtn = root:CreateButton("Recent max entries: " .. MaxN())
			for _, n in ipairs(addon.RECENT_MAX_CHOICES or { 10, 25, 50 }) do
				maxBtn:CreateRadio(tostring(n), function() return MaxN() == n end, function()
					options.recentMax = n
					if addon.RefreshRecent then addon.RefreshRecent() end
				end, n)
			end
		end
		root:CreateButton("Hide", function() addon.ShowRecent(false) end)
	end)
end

local function SetStale(stale)
	if recentWindow.stale == stale then return end
	recentWindow.stale = stale
	local a = stale and 0.4 or 1
	for i = 1, #recentWindow.rows do
		local row = recentWindow.rows[i]
		row.n:SetAlpha(a); row.t:SetAlpha(a)
		if row.z then row.z:SetAlpha(a) end
		if row.ci then row.ci:SetAlpha(a) end

		if row.lvl then row.lvl:SetAlpha(a) end
	end
	recentWindow.title:SetText(stale and "Recent |cffff5555(in combat - updates after)|r" or "Recent")
end

local function RowTooltip(self)
	if not self.e then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(addon.Color(self.e[1], self.full))
	local info = addon.TraitText(self.e, true)
	GameTooltip:AddLine(Line(self.e))
	if info ~= "" then GameTooltip:AddLine(info) end
	if addon.IsTargetingMe and self.e and addon.IsTargetingMe(addon.Key(self.full)) then GameTooltip:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
	if self.e[addon.NOTE] then AddNoteLines(GameTooltip, self.e[addon.NOTE]) end
	GameTooltip:AddLine("Click to target", 1, 1, 1)
	if recentWindow.stale then GameTooltip:AddLine("List changed in combat - rows update after combat", 1, 0.4, 0.4) end
	GameTooltip:AddLine("Right-click: window menu", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- Built only out of combat (never creates secure frames in combat).
local function CreateRows()
	for i = 1, MAX_RECENT_ROWS do
		local row = CreateFrame("Button", "IFFRecentRow" .. i, recentWindow, "SecureActionButtonTemplate")
		row:SetHeight(RECENT_ROW_HEIGHT)
		row:SetPoint("TOPLEFT", 2, -RECENT_TOP_PADDING - (i - 1) * RECENT_ROW_HEIGHT)
		row:SetPoint("TOPRIGHT", -5, -RECENT_TOP_PADDING - (i - 1) * RECENT_ROW_HEIGHT) -- room for the slim scroll indicator
		-- Left button only ("type1"); right-click has no secure action and opens the window menu instead.
		row:SetAttribute("type1", "macro")
		-- Pin to key-up: otherwise SecureActionButton_ShouldUseOnKeyDown falls back to the ActionButtonUseKeyDown CVar
		-- (SecureTemplates.lua:792-800) and an Up-only registration would never fire when that CVar is on.
		row:SetAttribute("useOnKeyDown", false)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
		local hl = row:GetHighlightTexture(); if hl then hl:SetVertexColor(1, 1, 1, 0.08) end
		-- 12 px class icon, left of the name (row is 14 px). Hidden when class is unknown.
		row.ci = row:CreateTexture(nil, "OVERLAY")
		row.ci:SetSize(12, 12)
		row.ci:SetPoint("LEFT", 2, 0)
		row.ci:Hide()
		-- Small level to the right of the class icon, before the name. Low-profile grey.
		row.lvl = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.lvl:SetJustifyH("CENTER")
		row.n = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.n:SetPoint("LEFT", 16, 0)
		row.n:SetJustifyH("LEFT"); row.n:SetWordWrap(false)
		row.z = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall") -- zone, or "< Targeting You >" in red
		row.z:SetJustifyH("LEFT"); row.z:SetWordWrap(false)
		row.t = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.t:SetJustifyH("RIGHT"); row.t:SetWordWrap(false)
		row:HookScript("OnClick", function(self, button) if button == "RightButton" then RecentMenu(self) end end)
		row:HookScript("OnEnter", RowTooltip)
		row:HookScript("OnLeave", GameTooltip_Hide)
		row:Hide()
		recentWindow.rows[i] = row
	end
end

-- Shared column grid: class icon | level (small, right of icon) | name (left) | zone (left, shared x) | time (right-aligned, fixed width).
-- "< Targeting You >" replaces the zone text on that row (in red); it does not add a column.
-- Zone column width is the max of the widest zone and of that phrase, when anyone is targeting you.
-- Recent name suffix: " (A)" / " (H)" with white parentheses and faction-colored letter.
-- Same Alliance blue / Horde red as the list Race column. Omitted when faction is unknown.
function addon.RecentFactionTag(entry)
	local faction = addon.EntryFaction and addon.EntryFaction(entry)
	if faction ~= "Alliance" and faction ~= "Horde" then return "" end
	local letter = (faction == "Alliance") and "A" or "H"
	local hex = addon.FactionHex and addon.FactionHex(faction)
	if not hex then return " (" .. letter .. ")" end
	return " |cffffffff(|r|cff" .. hex .. letter .. "|r|cffffffff)|r"
end
local recentLayout = { nameW = 40, zoneW = 40, timeW = 24, zoneX = 16, gap = 6, need = 200 }
function addon.RecentMetrics()
	return recentLayout
end
function addon.RecentDisplayCount()
	return recentEntries and #recentEntries or 0
end
local function RecentMeasure()
	if not recentWindow.measure then
		recentWindow.measure = recentWindow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		recentWindow.measure:Hide()
	end
	local function MeasureTextWidth(s)
		recentWindow.measure:SetText(s or "")
		return math.ceil(recentWindow.measure:GetStringWidth() or 0)
	end
	local nameWidth, zoneWidth, levelWidth, anyLevel = 0, 0, 0, false
	local timeWidth = math.max(MeasureTextWidth("59m"), MeasureTextWidth("23h"), MeasureTextWidth("99d"), MeasureTextWidth("now"))
	local anyYou = false
	for i = 1, #recentEntries do
		local entry = recentEntries[i]
		local fullName = addon.DisplayName(entry)
		-- Include the faction tag in the name column so the grid stays aligned.
		nameWidth = math.max(nameWidth, MeasureTextWidth(fullName .. ((addon.RecentFactionTag and addon.RecentFactionTag(entry)) or "")))
		if entry[addon.ZONE] and entry[addon.ZONE] ~= "" then zoneWidth = math.max(zoneWidth, MeasureTextWidth(entry[addon.ZONE])) end
		timeWidth = math.max(timeWidth, MeasureTextWidth(Ago(entry[addon.SEEN])))
		local levelText = addon.LevelText and addon.LevelText(entry) or ""
		if levelText ~= "" then anyLevel = true; levelWidth = math.max(levelWidth, MeasureTextWidth(levelText)) end
		if addon.IsTargetingMe and addon.IsTargetingMe(addon.Key(fullName)) then anyYou = true end
	end
	if anyYou then zoneWidth = math.max(zoneWidth, MeasureTextWidth(YOU_TEXT)) end
	if anyLevel then levelWidth = math.max(levelWidth, MeasureTextWidth("??")) end
	nameWidth = math.max(nameWidth, 20)
	zoneWidth = math.max(zoneWidth, 20)
	timeWidth = math.max(timeWidth, 16)
	local GAP = 6
	local nameX = 16
	if levelWidth > 0 then
		nameX = 2 + 12 + 2 + levelWidth + 3 -- icon + pad + level + small gap
	end
	recentLayout.nameW, recentLayout.zoneW, recentLayout.timeW, recentLayout.gap, recentLayout.levelW, recentLayout.nameX = nameWidth, zoneWidth, timeWidth, GAP, levelWidth, nameX
	recentLayout.levelX = (levelWidth > 0) and (2 + 12 + 2) or 0
	recentLayout.zoneX = nameX + nameWidth + GAP
	-- icon slot (LEFT 2, 12 px) [+ level] + name + gap + zone + gap + time + right pad (scroll)
	recentLayout.need = nameX + nameWidth + GAP + zoneWidth + GAP + timeWidth + 8
	return recentLayout
end
local function LayoutRecentRow(row)
	if row.lvl then
		if (recentLayout.levelW or 0) > 0 then
			row.lvl:ClearAllPoints()
			row.lvl:SetPoint("LEFT", recentLayout.levelX, 0)
			row.lvl:SetWidth(recentLayout.levelW)
			row.lvl:SetJustifyH("CENTER")
			row.lvl:Show()
		else
			row.lvl:SetText("")
			row.lvl:Hide()
		end
	end
	row.n:ClearAllPoints()
	row.n:SetPoint("LEFT", recentLayout.nameX or 16, 0)
	row.n:SetWidth(recentLayout.nameW)
	row.n:SetJustifyH("LEFT")
	if row.z then
		row.z:ClearAllPoints()
		row.z:SetPoint("LEFT", recentLayout.zoneX, 0)
		row.z:SetWidth(recentLayout.zoneW)
		row.z:SetJustifyH("LEFT")
	end
	row.t:ClearAllPoints()
	row.t:SetPoint("RIGHT", -4, 0)
	row.t:SetWidth(recentLayout.timeW)
	row.t:SetJustifyH("RIGHT")
end
local function ApplyRecentYou(row, on)
	if not row.z then return end
	if on then
		row.z:SetText(YOU_TEXT)
		row.z:SetTextColor(YOU_R, YOU_G, YOU_B)
	else
		row.z:SetText((row.e and row.e[addon.ZONE]) or "")
		row.z:SetTextColor(0.5, 0.5, 0.5)
	end
end
local function SortSeen(a, b) return a[addon.SEEN] > b[addon.SEEN] end

function addon.RefreshRecent()
	if not recentWindow or not recentWindow:IsShown() then return end
	local includeFriendly = addon.Opts().recentF
	wipe(recentEntries)
	for _, entry in pairs(addon.Entries()) do
		if entry[addon.SEEN] and (entry[1] ~= FRIENDLY or includeFriendly) then recentEntries[#recentEntries + 1] = entry end
	end
	table.sort(recentEntries, SortSeen)
	local maxEntries = addon.RecentMax and addon.RecentMax() or 25
	if #recentEntries > maxEntries then
		for i = #recentEntries, maxEntries + 1, -1 do recentEntries[i] = nil end
	end
	RecentMeasure()
	local _, h = recentWindow:GetSize()
	local visibleRowCount = math.min(MAX_RECENT_ROWS, math.max(0, floor((h - RECENT_TOP_PADDING - 4) / RECENT_ROW_HEIGHT)))
	local rows = recentWindow.rows
	local rowOffset = recentWindow.offset or 0
	if InCombat() then
		-- Names/targets stay frozen in combat; only time text updates. If the rows no longer match, dim them.
		local changed = false
		for i = 1, #rows do
			local row = rows[i]
			local want = i <= visibleRowCount and recentEntries[rowOffset + i] or nil
			if row.e ~= want or (row.e and addon.Entries()[addon.Key(row.full)] ~= row.e) then changed = true end
			if row.e and row.e[addon.SEEN] then row.t:SetText(Ago(row.e[addon.SEEN])) end
			local k = row.full and addon.Key(row.full)
			ApplyRecentYou(row, k and addon.IsTargetingMe and addon.IsTargetingMe(k))
			LayoutRecentRow(row)
		end
		if changed then SetStale(true); Defer("refresh") end
		return
	end
	-- scroll offset (only ever applied here, out of combat)
	local maxOff = math.max(0, #recentEntries - visibleRowCount)
	if rowOffset > maxOff then rowOffset = maxOff end
	recentWindow.offset = rowOffset
	for i = 1, #rows do
		local row = rows[i]
		local entry = i <= visibleRowCount and recentEntries[rowOffset + i] or nil
		row.e = entry
		if entry then
			row.full = addon.DisplayName(entry)
			row:SetAttribute("macrotext", "/targetexact " .. row.full:gsub("[\r\n;]", ""))
			row.n:SetText(addon.Color(entry[1], row.full) .. ((addon.RecentFactionTag and addon.RecentFactionTag(entry)) or ""))
			if row.z then row.z:SetText(entry[addon.ZONE] or "") end
			row.t:SetText(Ago(entry[addon.SEEN]))
			if addon.ApplyClassIcon then addon.ApplyClassIcon(row.ci, entry[addon.CLASS]) end
			if row.lvl then row.lvl:SetText(addon.LevelText and addon.LevelText(entry) or "") end
			ApplyRecentYou(row, addon.IsTargetingMe and addon.IsTargetingMe(addon.Key(row.full)))
			LayoutRecentRow(row)
			row:Show()
		else
			row.full = nil
			row:SetAttribute("macrotext", nil)
			if row.ci then row.ci:Hide() end
			if row.lvl then row.lvl:SetText(""); row.lvl:Hide() end
			ApplyRecentYou(row, false)
			row:Hide()
		end
	end
	-- Width follows the column grid (icon + name + zone + time). Height stays user-resizable.
	if not InCombat() then
		local need = recentLayout.need
		local w = select(1, recentWindow:GetSize())
		if type(need) == "number" and need > 0 and (type(w) ~= "number" or math.abs(w - need) > 0.5) then
			recentWindow:SetWidth(need)
		end
		if recentWindow.SetResizeBounds and type(need) == "number" then
			recentWindow:SetResizeBounds(math.min(140, need), 60, math.max(420, need), 520)
		end
	end
	SetStale(false)
	recentWindow.empty:SetShown(#recentEntries == 0)
	-- slim, non-interactive scroll indicator; hidden when everything fits
	local bar = recentWindow.sbar
	if maxOff > 0 and visibleRowCount > 0 then
		local trackH = visibleRowCount * RECENT_ROW_HEIGHT
		local thumbH = math.max(8, floor(trackH * visibleRowCount / #recentEntries))
		local y = floor((trackH - thumbH) * rowOffset / maxOff)
		bar.thumb:ClearAllPoints()
		bar.thumb:SetPoint("TOPRIGHT", recentWindow, "TOPRIGHT", -1, -RECENT_TOP_PADDING - y)
		bar.thumb:SetHeight(thumbH)
		bar.track:SetHeight(trackH)
		bar.track:Show(); bar.thumb:Show()
	else
		bar.track:Hide(); bar.thumb:Hide()
	end
end

-- Mouse wheel scrolls out of combat only: scrolling reassigns the rows' /targetexact, which can't change in combat.
local function OnRecentWheel(_, delta)
	if InCombat() then return end
	recentWindow.offset = math.max(0, (recentWindow.offset or 0) - delta)
	addon.RefreshRecent()
end

local function BuildRecent()
	local recentSettings = RecentSettings()
	recentWindow = CreateFrame("Frame", "IFFRecent", UIParent, "BackdropTemplate")
	recentWindow:Hide()
	recentWindow.rows = {}
	recentWindow:SetBackdrop(BACKDROP)
	recentWindow:SetBackdropColor(0, 0, 0, 0.35)
	recentWindow:SetSize(recentSettings.w or 200, recentSettings.h or 120)
	recentWindow:SetClampedToScreen(true)
	PlaceFrame(recentWindow, recentSettings.p and { recentSettings.p, recentSettings.rp, recentSettings.x, recentSettings.y } or nil, { "TOP", "TOP", 0, -175 })
	recentWindow:SetMovable(true); recentWindow:SetResizable(true)
	recentWindow:SetResizeBounds(140, 60, 420, 520)
	recentWindow:RegisterForDrag("LeftButton") -- drag by the title bar / empty space (rows are click-to-target)
	recentWindow:SetScript("OnDragStart", function(self) if not RecentSettings().lock and not InCombat() then self:StartMoving() end end)
	recentWindow:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SaveRecent() end)
	recentWindow:SetScript("OnMouseUp", function(self, button) if button == "RightButton" then RecentMenu(self) end end)
	recentWindow:SetScript("OnSizeChanged", function() addon.RefreshRecent() end)
	recentWindow:SetScript("OnShow", function()
		addon.RefreshRecent()
		if not recentRefreshTicker then recentRefreshTicker = C_Timer.NewTicker(30, addon.RefreshRecent) end
	end)
	recentWindow:SetScript("OnHide", function() if recentRefreshTicker then recentRefreshTicker:Cancel(); recentRefreshTicker = nil end end)
	recentWindow.title = recentWindow:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	recentWindow.title:SetPoint("TOPLEFT", 6, -5); recentWindow.title:SetText("Recent"); recentWindow.title:SetAlpha(0.7)
	-- Header strip: left-click toggles the main list (an unprotected window, so this works in combat too);
	-- drag moves the Recent window (out of combat only); right-click opens the window menu.
	local head = CreateFrame("Button", nil, recentWindow)
	head:SetPoint("TOPLEFT", 0, 0); head:SetPoint("TOPRIGHT", 0, 0); head:SetHeight(RECENT_TOP_PADDING - 2)
	head:SetFrameLevel(recentWindow:GetFrameLevel() + 3)
	head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnMouseDown", function(self) self.moved = nil end)
	head:SetScript("OnDragStart", function(self)
		if RecentSettings().lock or InCombat() then return end
		self.moved = true; recentWindow:StartMoving()
	end)
	head:SetScript("OnDragStop", function() recentWindow:StopMovingOrSizing(); SaveRecent() end)
	head:SetScript("OnClick", function(self, button)
		if self.moved then self.moved = nil; return end
		if button == "RightButton" then RecentMenu(self) else addon.ToggleList() end
	end)
	head:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Click to open IFF list")
		GameTooltip:AddLine("Right-click: menu" .. (RecentSettings().lock and "" or " · Drag: move"), 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	head:SetScript("OnLeave", GameTooltip_Hide)
	recentWindow.head = head
	recentWindow.empty = recentWindow:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	recentWindow.empty:SetPoint("TOPLEFT", 6, -RECENT_TOP_PADDING); recentWindow.empty:SetText("No sightings yet")
	local grip = CreateFrame("Button", nil, recentWindow)
	grip:SetSize(14, 14); grip:SetPoint("BOTTOMRIGHT", -1, 1)
	grip:SetFrameLevel(recentWindow:GetFrameLevel() + 5)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetScript("OnMouseDown", function() if not InCombat() then recentWindow:StartSizing("BOTTOMRIGHT") end end)
	grip:SetScript("OnMouseUp", function() recentWindow:StopMovingOrSizing(); SaveRecent(); addon.RefreshRecent() end)
	recentWindow.grip = grip
	recentWindow.offset = 0
	recentWindow.sbar = {}
	recentWindow.sbar.track = recentWindow:CreateTexture(nil, "ARTWORK")
	recentWindow.sbar.track:SetColorTexture(1, 1, 1, 0.06); recentWindow.sbar.track:SetWidth(3)
	recentWindow.sbar.track:SetPoint("TOPRIGHT", -1, -RECENT_TOP_PADDING)
	recentWindow.sbar.thumb = recentWindow:CreateTexture(nil, "OVERLAY")
	recentWindow.sbar.thumb:SetColorTexture(1, 1, 1, 0.35); recentWindow.sbar.thumb:SetWidth(3)
	recentWindow.sbar.track:Hide(); recentWindow.sbar.thumb:Hide()
	recentWindow:EnableMouseWheel(true)
	recentWindow:SetScript("OnMouseWheel", OnRecentWheel)
	CreateRows()
	recentWindow.stale = nil
	SetStale(false)
	ApplyLock()
	recentWindow:Hide()
end

function addon.DebugRecentRows()
	if not recentWindow or not recentWindow.rows then return 0 end
	local visibleRows = 0
	for i = 1, #recentWindow.rows do
		local row = recentWindow.rows[i]
		if row and row:IsShown() and row.full then
			visibleRows = visibleRows + 1
			local macro = row.GetAttribute and row:GetAttribute("macrotext")
			addon.Print("|cff88ccff[debug recent]|r " .. row.full .. "  " .. tostring(macro or "(no macro)"))
		end
	end
	return visibleRows
end
function addon.RecentShown() return recentWindow ~= nil and recentWindow:IsShown() end

function addon.ShowRecent(show)
	RecentSettings().shown = show
	if InCombat() then -- the window holds secure rows: build/show/hide only out of combat
		Defer("show", show)
		addon.Print("Recent window will " .. (show and "open" or "close") .. " after combat.")
		return
	end
	if show then
		if not recentWindow then BuildRecent() end
		recentWindow:Show()
	elseif recentWindow then
		recentWindow:Hide()
	end
end

function addon.RecentCmd(arg)
	local recentSettings = RecentSettings()
	if arg == "lock" then
		recentSettings.lock = not recentSettings.lock; if recentWindow then ApplyLock() end
		addon.Print("Recent window " .. (recentSettings.lock and "locked" or "unlocked"))
	elseif arg == "click" then
		recentSettings.click = not recentSettings.click; if recentWindow then ApplyLock() end
		addon.Print("Recent window click-through when locked: " .. (recentSettings.click and "on" or "off"))
	elseif arg == "friendly" then
		local o = addon.Opts(); o.recentF = not o.recentF; addon.RefreshRecent()
		addon.Print("Recent window includes Friendly: " .. (o.recentF and "on" or "off"))
	else
		local cur = addon.RecentShown()
		if deferredRecentChanges.show ~= nil then cur = deferredRecentChanges.show end
		local want = not cur
		addon.ShowRecent(want)
	end
end
