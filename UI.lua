-- IFF (Identification Friend or Foe): target button, toast, tooltip line, unit-menu entries, list window, Recent window (all lazy).
local _, ns = ...
local ok = ns.ok
local FRIENDLY, HOSTILE, KOS = ns.FRIENDLY, ns.HOSTILE, ns.KOS
local LETTER = { "F", "H", "K" }
local YOU_TEXT = "< Targeting You >" -- literal; distinct red on Recent (after zone) and the main list
ns.YOU_TEXT = YOU_TEXT
local YOU_R, YOU_G, YOU_B = 1, 0.2, 0.2
-- Same path for the list portrait and the minimap button. Classic-era hunter Sniper Shot (scope/reticle).
local IFF_ICON = "Interface\\Icons\\Ability_Hunter_SniperShot"
ns.ICON = IFF_ICON
local function ApplyYouMark(fs, on)
	if not fs then return end
	if on then
		fs:SetText(YOU_TEXT)
		fs:SetTextColor(YOU_R, YOU_G, YOU_B)
		fs:Show()
	else
		fs:SetText("")
		fs:Hide()
	end
end
-- Tooltip note lines keep stored newlines; wrap each line.
local function AddNoteLines(tt, note, r, g, b, prefix)
	if not note or note == "" or not tt then return end
	r, g, b = r or 0.65, g or 0.65, b or 0.65
	local first = true
	for line in (note .. "\n"):gmatch("(.-)\n") do
		if first then
			tt:AddLine((prefix or "Note: ") .. line, r, g, b, true)
			first = false
		else
			tt:AddLine(line, r, g, b, true)
		end
	end
end
local BACKDROP = { bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 }
local BTN_DEFAULT = { "TOP", "TOP", 0, -120 }       -- top-center, easy to find
local VALID_POINT = { TOP = true, BOTTOM = true, LEFT = true, RIGHT = true, CENTER = true,
	TOPLEFT = true, TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true }

local function Line(e)
	local label = ns.Color(e[1], ns.DLONG[e[1]])
	if ns.HasCounters and not ns.HasCounters(e) then return label end
	return ("%s  |cffccccccKills %d · Deaths %d|r"):format(label, e[3], e[2])
end

-- Place a frame from a saved {point, relPoint, x, y}; fall back to default if invalid or off-screen.
local function PlaceFrame(frame, pos, default)
	frame:ClearAllPoints()
	local valid = type(pos) == "table" and VALID_POINT[pos[1]] and VALID_POINT[pos[2]]
		and type(pos[3]) == "number" and type(pos[4]) == "number"
	if valid then
		frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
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
local function AllowKos(e, fac)
	if fac and ns.SameFaction(fac) then return false end
	if e and ns.EntryFaction and ns.SameFaction(ns.EntryFaction(e)) then return false end
	return true
end
local function NextDesignation(e)
	if not AllowKos(e) then
		return e[1] == FRIENDLY and HOSTILE or FRIENDLY
	end
	return e[1] % 3 + 1
end
local function AddDesignationEntries(root, getD, setD, allowKos)
	local maxD = (allowKos == false) and 2 or 3
	for d = 1, maxD do
		root:CreateRadio(ns.Color(d, ns.DLONG[d]), function() return getD() == d end, function() setD(d) end, d)
	end
	if getD() then root:CreateButton("Remove from list", function() setD(nil) end) end
end

local function DesignationMenu(owner, title, getD, setD, allowKos)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(title)
		AddDesignationEntries(root, getD, setD, allowKos)
	end)
end

---------------------------------------------------------------------------
-- Target button (per-character: pos, always show, lock)
---------------------------------------------------------------------------
local btn, toast -- target button row, nearby toast (both lazy)
local function BC()
	local c = ns.char
	if c.posv ~= 2 then
		-- v1.0 default sat on top of the target frame portrait (TOPLEFT 430,-40): drop it
		local p = c.pos
		if p and p[1] == "TOPLEFT" and p[2] == "TOPLEFT" and p[3] == 430 and p[4] == -40 then c.pos = nil end
		c.posv = 2
	end
	c.btnOpt = c.btnOpt or { always = false, lock = false }
	return c, c.btnOpt
end

local function SavePos(frame)
	local p, _, rp, x, y = frame:GetPoint(1)
	ns.char.pos = { p, rp, x, y }
end

-- Target identity for the button row. Same-faction players are valid (F/H/- only).
local function TargetPlayer()
	local key, full, guid, fac = ns.UnitKey("target")
	return key, full, guid, fac
end


-- Target control: a row of four 22 px buttons in the original single-button style: F, H, K and "-" (remove).
-- The current designation is highlighted (colored border + tinted fill). Dragging any button moves the row.
local SLOTS = { { d = FRIENDLY, t = "F" }, { d = HOSTILE, t = "H" }, { d = KOS, t = "K" }, { t = "-" } }
local BS, BGAP = 22, 2

local function SubTip(self)
	local key, full, _, fac = TargetPlayer()
	local e = key and ns.Entries()[key]
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
	GameTooltip:SetText(self.slot.d and ns.Color(self.slot.d, ns.DLONG[self.slot.d]) or "Remove from list")
	if full then
		GameTooltip:AddLine(full, 1, 1, 1)
		GameTooltip:AddLine(e and Line(e) or "|cff999999Not on your list|r")
		local info = e and ns.TraitText(e, true) or ""
		if info ~= "" then GameTooltip:AddLine(info) end
		if e and ns.IsTargetingMe and ns.IsTargetingMe(key) then GameTooltip:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
		if e and e[ns.NOTE] then AddNoteLines(GameTooltip, e[ns.NOTE]) end
		if self.slot.d == KOS and not AllowKos(e, fac) then
			GameTooltip:AddLine("Same-faction players can be Friendly or Hostile, not Kill on Sight", 0.6, 0.6, 0.6)
		end
		if not self.slot.d and not e then GameTooltip:AddLine("Not listed - nothing to remove", 0.6, 0.6, 0.6) end
		if e then GameTooltip:AddLine("Right-click: edit note", 0.6, 0.6, 0.6) end
	else
		GameTooltip:AddLine("No player targeted. Left-click: open list", 0.6, 0.6, 0.6)
	end
	if not BC().btnOpt.lock then GameTooltip:AddLine("Drag: move", 0.6, 0.6, 0.6) end
	GameTooltip:Show()
end

local function SubClick(self, button)
	if btn.moved then btn.moved = nil; return end
	if button == "RightButton" then
		-- Note editor only when this target is already on the list; otherwise do nothing.
		local key = select(1, TargetPlayer())
		if key and ns.Entries()[key] and ns.NotePopup then ns.NotePopup(key, self) end
		return
	end
	local key, full = TargetPlayer()
	if not full then ns.ToggleList(); return end           -- disabled row (no valid target): open the list
	if self.slot.d then
		ns.SetUnit("target", self.slot.d)                    -- faction check + sighting + Recent refresh
	elseif key then
		ns.SetUnit("target", nil)
	end
	if GameTooltip:IsOwned(self) then SubTip(self) end
end

local function CreateTargetButton()
	local c = BC()
	btn = CreateFrame("Frame", "IFFTargetButton", UIParent)
	btn:SetSize(#SLOTS * BS + (#SLOTS - 1) * BGAP, BS)
	btn:SetFrameStrata("MEDIUM")
	btn:SetClampedToScreen(true)
	btn:SetScale((c.btnOpt.scale or 100) / 100)
	btn:SetMovable(true)
	PlaceFrame(btn, c.pos, BTN_DEFAULT)
	btn.subs = {}
	for i, slot in ipairs(SLOTS) do
		local b = CreateFrame("Button", "IFFTargetButton" .. (slot.d and slot.t or "R"), btn, "BackdropTemplate")
		b.slot = slot
		b:SetSize(BS, BS)
		b:SetPoint("LEFT", (i - 1) * (BS + BGAP), 0)
		b:SetBackdrop(BACKDROP)
		b:SetBackdropColor(0.05, 0.05, 0.05, 0.85)
		b:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.text:SetPoint("CENTER", 0, 0)
		b.text:SetText(slot.t)
		if slot.d then local col = ns.DRGB[slot.d]; b.text:SetTextColor(col[1], col[2], col[3])
		else b.text:SetTextColor(0.85, 0.85, 0.85) end
		b:RegisterForDrag("LeftButton")
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnMouseDown", function() btn.moved = nil end)
		b:SetScript("OnDragStart", function()
			if BC().btnOpt.lock then return end
			btn.moved = true; btn:StartMoving()
		end)
		b:SetScript("OnDragStop", function() btn:StopMovingOrSizing(); SavePos(btn) end)
		b:SetScript("OnClick", SubClick)
		b:SetScript("OnEnter", SubTip)
		b:SetScript("OnLeave", GameTooltip_Hide)
		btn.subs[i] = b
	end
end

local function Debug(msg) if ns.debug then ns.Print("|cff88ccff[debug]|r " .. msg) end end

function ns.UpdateButton()
	local _, bo = BC()
	if not ns.Opts().btn then
		if btn then btn:Hide() end
		Debug("target buttons hidden: turned off (/iff button)")
		return
	end
	local key, full, _, fac = TargetPlayer()
	if not full and not bo.always then
		if btn then btn:Hide() end
		Debug("target buttons hidden for current target: no usable player")
		return
	end
	if not btn then CreateTargetButton() end
	local e = key and ns.Entries()[key]
	local cur = e and e[1]
	local hideK = full and not AllowKos(e, fac)
	local shown = 0
	for _, b in ipairs(btn.subs) do
		local d = b.slot.d
		if d == KOS and hideK then
			b:Hide()
		else
			shown = shown + 1
			b:Show()
			b:ClearAllPoints()
			b:SetPoint("LEFT", (shown - 1) * (BS + BGAP), 0)
			if d and d == cur then -- current designation: colored border + tinted fill
				local col = ns.DRGB[d]
				b:SetBackdropBorderColor(col[1], col[2], col[3], 1)
				b:SetBackdropColor(col[1] * 0.35, col[2] * 0.35, col[3] * 0.35, 0.95)
			else
				b:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
				b:SetBackdropColor(0.05, 0.05, 0.05, 0.85)
			end
			if not d then b:SetAlpha(e and 1 or 0.35) end -- "-" dim when there is nothing to remove
		end
	end
	if shown > 0 then btn:SetSize(shown * BS + (shown - 1) * BGAP, BS) end
	btn:SetAlpha(full and 1 or 0.45) -- dimmed with "always show" and no player targeted
	btn:Show()
	if ns.debug then
		local l, top = btn:GetLeft(), btn:GetTop()
		Debug(("target buttons shown (%s): %s, current=%s at x=%s y=%s, visible=%s, strata=%s"):format(
			full and "player target" or "always show, disabled", full or "none", cur and LETTER[cur] or "none",
			type(l) == "number" and floor(l) or "?", type(top) == "number" and floor(top) or "?", tostring(btn:IsVisible()), tostring(btn:GetFrameStrata())))
	end
end

-- Sizes: toast (account-wide, opts.toastScale) and target buttons (per character, btnOpt.scale); 50-200 %, 10 % steps.
function ns.SetScalePct(which, pct)
	pct = tonumber(pct)
	if not pct then return end
	pct = math.max(50, math.min(200, floor(pct / 10 + 0.5) * 10))
	if which == "toast" then
		ns.Opts().toastScale = pct
		if toast then toast:SetScale(pct / 100) end
		ns.Print(("Toast size: %d%%"):format(pct))
	else
		local _, bo = BC()
		bo.scale = pct
		if btn then btn:SetScale(pct / 100) end
		ns.Print(("Target button size: %d%%"):format(pct))
	end
end

function ns.ButtonCmd(arg)
	local c, bo = BC()
	local o = ns.Opts()
	if arg == "reset" then
		c.pos = nil
		if btn then PlaceFrame(btn, nil, BTN_DEFAULT) end
		ns.Print("Target buttons moved back to top-center.")
	elseif arg == "always" then
		bo.always = not bo.always
		ns.Print("Target buttons always shown: " .. (bo.always and "on" or "off"))
	elseif arg == "lock" then
		bo.lock = not bo.lock
		ns.Print("Target buttons position " .. (bo.lock and "locked" or "unlocked"))
	else
		o.btn = not o.btn
		ns.Print("Target buttons: " .. (o.btn and "on" or "off"))
	end
	ns.UpdateButton()
end

---------------------------------------------------------------------------
-- Unit right-click menus (Menu.ModifyMenu; Blizzard_Menu/Menu.lua:2767)
---------------------------------------------------------------------------
local UNIT_MENUS = { "MENU_UNIT_ENEMY_PLAYER", "MENU_UNIT_PLAYER", "MENU_UNIT_PARTY", "MENU_UNIT_RAID_PLAYER",
	"MENU_UNIT_FOCUS", "MENU_UNIT_FRIEND" }

local function OnUnitMenu(_, root, contextData)
	if type(contextData) ~= "table" then return end
	local unit, full, guid, key, fac = contextData.unit, nil, nil, nil, nil
	if not (ok(unit) and type(unit) == "string") then unit = nil end
	if unit then
		key, full, guid, fac = ns.UnitKey(unit)              -- non-players / secret identity -> no entries
	else
		local n, s = contextData.name, contextData.surname   -- chat/roster menus: name only
		if ok(n) and type(n) == "string" and n ~= "" then
			full = (ok(s) and type(s) == "string" and s ~= "") and (n .. " " .. s) or n
			key = ns.Find(full)
		end
	end
	if not full then return end
	local function getD() local e = ns.Entries()[ns.Find(full) or key or ""]; return e and e[1] end
	local function setD(d)
		if unit and d then ns.SetUnit(unit, d, full, guid, fac, ns.Find(full) or key) -- records a sighting too
		else ns.Set(full, guid, d, ns.Find(full) or key, fac) end
	end
	root:CreateDivider()
	local sub = root:CreateButton("|cffff5555IFF|r")
	local e = key and ns.Entries()[key]
	AddDesignationEntries(sub, getD, setD, AllowKos(e, fac))
end

---------------------------------------------------------------------------
-- Toast: one small line, fades out, no OnUpdate
---------------------------------------------------------------------------
function ns.Toast(e)
	if not toast then
		toast = CreateFrame("Frame", nil, UIParent)
		toast:SetSize(400, 20)
		toast:SetPoint("TOP", UIParent, "TOP", 0, -150) -- just below the target button's default spot
		toast:SetFrameStrata("HIGH")
		toast:SetScale((ns.Opts().toastScale or 100) / 100)
		toast.text = toast:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		toast.text:SetPoint("CENTER")
		toast.text:SetShadowOffset(1, -1)
		toast.anim = toast:CreateAnimationGroup()
		local a = toast.anim:CreateAnimation("Alpha")
		a:SetFromAlpha(1); a:SetToAlpha(0); a:SetStartDelay(3.5); a:SetDuration(1.5)
		toast.anim:SetScript("OnFinished", function() toast:Hide() end)
		toast:EnableMouse(false)
	end
	local kos = e[1] == KOS
	toast.text:SetFontObject(kos and "GameFontNormal" or "GameFontNormalSmall")
	local extra = (e[2] > 0 and (not ns.HasCounters or ns.HasCounters(e))) and (" |cffaaaaaa(Deaths %d)|r"):format(e[2]) or ""
	toast.text:SetText(("%s nearby: %s%s"):format(ns.Color(e[1], ns.DNAME[e[1]]), ns.DisplayName(e), extra))
	toast.anim:Stop()
	toast:SetAlpha(1)
	toast:Show()
	toast.anim:Play()
end

---------------------------------------------------------------------------
-- Unit tooltip line
---------------------------------------------------------------------------
local function OnTooltipUnit(tt)
	if tt ~= GameTooltip or (tt.IsForbidden and tt:IsForbidden()) then return end
	local okc, _, unit = pcall(tt.GetUnit, tt)
	if not okc or not ok(unit) or not unit then return end
	local key = ns.UnitKey(unit)
	local e = key and ns.Entries()[key]
	if e then
		tt:AddLine(Line(e))
		if ns.IsTargetingMe and ns.IsTargetingMe(key) then tt:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
		if e[ns.NOTE] then AddNoteLines(tt, e[ns.NOTE]) end
	end
end

---------------------------------------------------------------------------
-- List window (built on first open). Counters are read-only.
---------------------------------------------------------------------------
local list, pool = nil, {}
-- Column layout, recomputed from content on each refresh (see Layout). No truncation: the window grows, then horizontal-scrolls if it would exceed the screen.
local PAD, GAP = 8, 4
local LIST_BOX_L, LIST_BOX_TOP, LIST_BOX_R, LIST_BOX_B = 12, -88, -30, 40 -- scroll box insets in the list window
local L = { ver = 0 }
local HEAD = { name = "Name", race = "Race", class = "Class", level = "Level", guild = "Guild", status = "Status", kills = "Kills", deaths = "Deaths" }

local function RowRace(e, plain)
	local text
	if e[ns.RACE] then text = ns.RaceShort(e[ns.RACE])
	elseif e[ns.FAC] then text = ""
	else return "|cff888888?|r"
	end
	if plain or text == "" then return text end
	local hex = ns.FactionHex and ns.FactionHex(ns.EntryFaction and ns.EntryFaction(e))
	if hex then return "|cff" .. hex .. text .. "|r" end
	return text
end
local function RowClass(e)
	if not e[ns.CLASS] then return "" end
	local c = ns.ClassName(e[ns.CLASS], e[ns.SEX])
	local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[e[ns.CLASS]]
	return (col and col.colorStr) and ("|c" .. col.colorStr .. c .. "|r") or c
end

local function RowLevel(e)
	return ns.LevelText and ns.LevelText(e) or ""
end
local GICON, GGAP = 12, 2 -- gender icon size and gap from race text, in the Race column
-- Center the race text and gender icon together as one unit in the Race column.
local function PlaceRaceCluster(row)
	if not row.race then return end
	row.race:ClearAllPoints()
	if row.g then row.g:ClearAllPoints() end
	if row.gt then row.gt:ClearAllPoints() end
	local colX, colW = L.race or 0, L.raceW or 0
	local iconOn = row.g and row.g.IsShown and row.g:IsShown()
	local gtText = row.gt and row.gt.GetText and row.gt:GetText() or ""
	local gtOn = gtText ~= ""
	local iconW = (iconOn or gtOn) and GICON or 0
	if iconW > 0 then
		local tw = 0
		if row.race.GetStringWidth then tw = math.ceil(row.race:GetStringWidth() or 0) end
		if tw < 1 then tw = 8 end
		local total = iconW + GGAP + tw
		local start = colX + math.max(0, (colW - total) / 2)
		if iconOn then
			row.g:SetPoint("LEFT", start, 0)
		elseif row.gt then
			row.gt:SetPoint("LEFT", start, 0)
			row.gt:SetWidth(iconW)
		end
		row.race:SetJustifyH("LEFT")
		row.race:SetPoint("LEFT", start + iconW + GGAP, 0)
		row.race:SetWidth(math.max(tw, 4))
	else
		row.race:SetJustifyH("CENTER")
		row.race:SetPoint("LEFT", colX, 0)
		row.race:SetWidth(colW)
	end
end
local function PlaceRow(row)
	row.name:ClearAllPoints(); row.name:SetPoint("LEFT", L.name, 0); row.name:SetWidth(L.nameW)
	if row.name.SetJustifyH then row.name:SetJustifyH("LEFT") end
	row.ty:ClearAllPoints()
	if (L.youW or 0) > 0 then
		row.ty:SetPoint("LEFT", L.you, 0); row.ty:SetWidth(L.youW)
	end
	row.class:ClearAllPoints(); row.class:SetPoint("LEFT", L.class, 0); row.class:SetWidth(L.classW)
	if row.class.SetJustifyH then row.class:SetJustifyH("CENTER") end
	if row.level then
		row.level:ClearAllPoints(); row.level:SetPoint("LEFT", L.level, 0); row.level:SetWidth(L.levelW or 0)
		if row.level.SetJustifyH then row.level:SetJustifyH("CENTER") end
	end
	row.guild:ClearAllPoints(); row.guild:SetPoint("LEFT", L.guild, 0); row.guild:SetWidth(L.guildW)
	if row.guild.SetJustifyH then row.guild:SetJustifyH("CENTER") end
	row.d:ClearAllPoints(); row.d:SetPoint("LEFT", L.status, 0); row.d:SetWidth(L.statusW)
	row.ik:ClearAllPoints(); row.ik:SetPoint("LEFT", L.kills, 0); row.ik:SetWidth(L.killsW)
	row.km:ClearAllPoints(); row.km:SetPoint("LEFT", L.deaths, 0); row.km:SetWidth(L.deathsW)
	PlaceRaceCluster(row)
	row.lv = L.ver
end

local function NameTip(row)
	local e = ns.Entries()[row.key]
	local you = ns.IsTargetingMe and ns.IsTargetingMe(row.key)
	if not e or not (row.name:IsTruncated() or (row.guild and row.guild:IsTruncated()) or e[ns.NOTE] or you) then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(e[4])
	local info = ns.TraitText(e, true)
	if info ~= "" then GameTooltip:AddLine(info) end
	if e[ns.GUILD] then GameTooltip:AddLine(e[ns.GUILD], 0.65, 0.65, 0.65) end
	if you then GameTooltip:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
	if e[ns.NOTE] then AddNoteLines(GameTooltip, e[ns.NOTE]) end
	GameTooltip:Show()
end

-- Note popup (built on first use): multiline paragraph, max NOTE_MAX chars. Enter is a line break; Save stores the note; Escape cancels; empty clears.
local notePop
local function UpdateNoteCount()
	if not notePop or not notePop.count or not notePop.eb then return end
	local n = #(notePop.eb:GetText() or "")
	notePop.count:SetText(n .. "/" .. ns.NOTE_MAX)
end
local function SaveNote()
	if not notePop or not notePop.key then return end
	ns.SetNote(notePop.key, notePop.eb:GetText())
	notePop:Hide()
end
local function NotePopup(key, anchor)
	local e = ns.Entries()[key]
	if not e then return end
	if not notePop then
		notePop = CreateFrame("Frame", "IFFNotePopup", UIParent, "BackdropTemplate")
		notePop:SetSize(320, 170)
		notePop:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		notePop:SetBackdropColor(0, 0, 0, 0.95)
		notePop:SetFrameStrata("FULLSCREEN_DIALOG"); notePop:SetClampedToScreen(true); notePop:EnableMouse(true)
		notePop.title = notePop:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		notePop.title:SetPoint("TOPLEFT", 10, -8)
		local scroll
		local ok, frame = pcall(CreateFrame, "ScrollFrame", "IFFNoteScroll", notePop, "InputScrollFrameTemplate")
		if ok then scroll = frame end
		if not scroll then
			scroll = CreateFrame("ScrollFrame", "IFFNoteScroll", notePop)
		end
		scroll:SetSize(292, 80)
		scroll:SetPoint("TOPLEFT", 14, -26)
		scroll.maxLetters = ns.NOTE_MAX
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
		eb:SetMaxLetters(ns.NOTE_MAX)
		eb:SetAutoFocus(false)
		-- Enter inserts a line break (default multiline behavior); do not save on Enter.
		eb:SetScript("OnEscapePressed", function() notePop:Hide() end)
		eb:SetScript("OnTextChanged", function(self)
			if InputScrollFrame_OnTextChanged then pcall(InputScrollFrame_OnTextChanged, self) end
			UpdateNoteCount()
		end)
		notePop.scroll, notePop.eb = scroll, eb
		local save = CreateFrame("Button", "IFFNoteSave", notePop, "UIPanelButtonTemplate")
		save:SetSize(60, 20)
		save:SetPoint("BOTTOMRIGHT", -12, 10)
		save:SetText("Save")
		save:SetScript("OnClick", SaveNote)
		notePop.save = save
		local hint = notePop:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		hint:SetPoint("BOTTOMLEFT", 10, 8); hint:SetText("Enter: new line  ·  Save: save  ·  Esc: cancel  ·  empty clears")
		notePop.count = notePop:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		notePop.count:SetPoint("BOTTOMLEFT", 10, 22)
		notePop:SetScript("OnHide", function(self) if self.eb and self.eb.ClearFocus then self.eb:ClearFocus() end; self.key = nil end)
	end
	notePop.key = key
	notePop.title:SetText("Note: " .. e[4])
	notePop:ClearAllPoints()
	notePop:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -2)
	notePop.eb:SetText(e[ns.NOTE] or "")
	UpdateNoteCount()
	notePop:Show()
	notePop.eb:SetFocus()
	if notePop.eb.HighlightText then notePop.eb:HighlightText() end
end
ns.NotePopup = NotePopup

local NOTE_TEX = "Interface/FriendsFrame/UI-FriendsFrame-Note" -- Blizzard_FriendsFrame/Camelot/FriendsFrame.xml:863
local function NoteTip(self)
	local e = ns.Entries()[self:GetParent().key]
	if not e then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	if e[ns.NOTE] then
		GameTooltip:SetText("Note", 1, 0.82, 0)
		AddNoteLines(GameTooltip, e[ns.NOTE], 1, 1, 1, "")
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
		row.g:SetSize(GICON, GICON)
		row.d = CreateFrame("Button", nil, row)
		row.d:SetHeight(16)
		row.d:SetNormalFontObject("GameFontNormalSmall")
		row.d:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row.d:SetScript("OnClick", function(self, button)
			local key = row.key
			local e = ns.Entries()[key]
			if not e then return end
			if button == "RightButton" then
				DesignationMenu(self, e[4], function() local x = ns.Entries()[key]; return x and x[1] end,
					function(d) ns.Set(nil, nil, d, key) end, AllowKos(e))
			else
				ns.Set(nil, nil, NextDesignation(e), key)
			end
		end)
		row.ik, row.km = FS("CENTER"), FS("CENTER") -- Kills, Deaths (read-only)
		row.x = CreateFrame("Button", nil, row)
		row.x:SetSize(16, 16); row.x:SetPoint("RIGHT", -6, 0)
		row.x:SetNormalFontObject("GameFontRedSmall"); row.x:SetText("x")
		row.x:SetScript("OnClick", function() ns.Set(nil, nil, nil, row.key) end)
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
		for _, fs in ipairs({ row.name, row.race, row.class, row.level, row.guild, row.ty, row.gt, row.ik, row.km }) do
			if fs then fs:SetText(""); fs:Hide() end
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
		for _, fs in ipairs({ row.name, row.race, row.class, row.level, row.guild, row.ty, row.gt, row.ik, row.km }) do
			if fs then fs:Show() end
		end
		if row.d then row.d:Show() end
		if row.x then row.x:Show() end
		if row.note then row.note:Show() end
		row:SetScript("OnEnter", NameTip)
		row:SetScript("OnLeave", GameTooltip_Hide)
	end
	if row.lv ~= L.ver then PlaceRow(row) end
	local e = ns.Entries()[data.key]
	if not e then return end
	row.key = data.key
	row.name:SetText(e[4])
	ApplyYouMark(row.ty, ns.IsTargetingMe and ns.IsTargetingMe(data.key))
	row.race:SetText(RowRace(e))
	row.class:SetText(RowClass(e))
	if row.level then row.level:SetText(RowLevel(e)) end
	row.guild:SetText(e[ns.GUILD] or "")
	if ns.ApplyGenderIcon and ns.ApplyGenderIcon(row.g, e[ns.SEX]) then
		if row.gt then row.gt:SetText("") end
	else
		if row.g then row.g:Hide() end
		local _, _, _, _, hex = ns.GenderInfo and ns.GenderInfo(e[ns.SEX])
		if row.gt then row.gt:SetText(hex and ("|c" .. hex .. e[ns.SEX] .. "|r") or "") end
	end
	PlaceRaceCluster(row)
	row.d:SetText(ns.Color(e[1], ns.DNAME[e[1]]))
	if ns.HasCounters and not ns.HasCounters(e) then
		row.ik:SetText("|cff888888-|r"); row.km:SetText("|cff888888-|r")
	else
		row.ik:SetText(e[3]); row.km:SetText(e[2])
	end
	row.note:SetAlpha(e[ns.NOTE] and 1 or 0.3) -- bright when a note exists, dim when empty
	row.hl:SetShown(data.i % 2 == 0)
end

-- Measure content and compute column x/width. Each column is the widest current cell or its header,
-- plus small padding — no theoretical name/guild floors. Window is at least MIN_W and is clamped to
-- the screen; horizontal scroll is only used when real content is wider than the screen.
local MIN_W = 570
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
	h:SetPoint("TOPLEFT", list.cols or list, "TOPLEFT", x, -4)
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
	if not list or not list.cols then return end
	local innerNeed, clipW = L.innerNeed, L.clipW
	if not innerNeed or not clipW then return end
	if innerNeed > clipW + 0.5 then
		L.hScroll = true
		local maxOff = innerNeed - clipW
		list.hOff = math.max(0, math.min(list.hOff or 0, maxOff))
		list.cols:ClearAllPoints()
		list.cols:SetWidth(innerNeed)
		list.cols:SetPoint("TOPLEFT", -list.hOff, 0)
		list.cols:SetPoint("BOTTOMLEFT", -list.hOff, 0)
		if list.hBar then
			list.hBar:Show()
			local thumb = list.hBar.thumb
			if thumb then
				local trackW = list.hBar:GetWidth() or clipW
				if type(trackW) ~= "number" or trackW <= 0 then trackW = clipW end
				local thumbW = math.max(16, math.floor(trackW * clipW / innerNeed))
				local x = math.floor((trackW - thumbW) * list.hOff / maxOff)
				thumb:ClearAllPoints()
				thumb:SetPoint("LEFT", list.hBar, "LEFT", x, 0)
				thumb:SetWidth(thumbW)
			end
		end
	else
		L.hScroll = false
		list.hOff = 0
		list.cols:ClearAllPoints()
		list.cols:SetWidth(clipW)
		list.cols:SetPoint("TOPLEFT", 0, 0)
		list.cols:SetPoint("BOTTOMLEFT", 0, 0)
		if list.hBar then list.hBar:Hide() end
	end
end
function ns.ListMetrics()
	return L
end
local function Layout(keys)
	local m = list.measure
	local function W(t) m:SetText(t); return math.ceil(m:GetStringWidth() or 0) end
	local nameW, raceW, classW, levelW, guildW = W(HEAD.name), W(HEAD.race), W(HEAD.class), W(HEAD.level), W(HEAD.guild)
	local ents = ns.Entries()
	for i = 1, #keys do
		local rec = keys[i]
		if rec and rec.key and not rec.header then
			local e = ents[rec.key]
			if e then
				nameW = math.max(nameW, W(e[4]))
				local rw = W(RowRace(e, true))
				if e[ns.SEX] then rw = rw + GICON + GGAP end
				raceW = math.max(raceW, rw)
				classW = math.max(classW, W(RowClass(e)))
				local lv = RowLevel(e)
				if lv ~= "" then levelW = math.max(levelW, W(lv)) end
				if e[ns.GUILD] then guildW = math.max(guildW, W(e[ns.GUILD])) end
			end
		end
	end
	nameW, raceW, classW, levelW, guildW = nameW + CELL_PAD, raceW + CELL_PAD, classW + CELL_PAD, levelW + CELL_PAD, guildW + CELL_PAD
	local youW = 0
	for i = 1, #keys do
		local rec = keys[i]
		if rec and rec.key and not rec.header and ns.IsTargetingMe and ns.IsTargetingMe(rec.key) then
			youW = math.max(youW, W(YOU_TEXT))
		end
	end
	if youW > 0 then youW = youW + CELL_PAD end
	local statusW, killsW, deathsW, xW = 60, math.max(34, W(HEAD.kills) + CELL_PAD), math.max(40, W(HEAD.deaths) + CELL_PAD), 16 + 3 + 14 -- x + note
	local fixed = 6 + (youW > 0 and (youW + PAD) or 0) + PAD + raceW + PAD + classW + PAD + levelW + PAD + guildW + PAD + statusW + PAD + killsW + deathsW + PAD + xW + 8
	local frameExtra = LIST_BOX_L - LIST_BOX_R + 2 -- box insets (left, right incl. scrollbar)
	local needed = fixed + nameW + frameExtra
	local width = math.max(needed, MIN_W)
	local screenMax = ScreenMax()
	if screenMax then width = math.min(width, screenMax) end
	local clipW = width - frameExtra
	local innerNeed = fixed + nameW
	if clipW > innerNeed then
		nameW = nameW + (clipW - innerNeed)
		innerNeed = clipW
	end
	local x = 6
	local nl = { name = x }
	x = x + nameW + PAD; nl.you = x
	x = x + youW + (youW > 0 and PAD or 0); nl.race = x
	x = x + raceW + PAD; nl.class = x
	x = x + classW + PAD; nl.level = x
	x = x + levelW + PAD; nl.guild = x
	x = x + guildW + PAD; nl.status = x
	x = x + statusW + PAD; nl.kills = x
	x = x + killsW; nl.deaths = x
	nl.nameW, nl.youW, nl.raceW, nl.classW, nl.levelW, nl.guildW, nl.statusW, nl.killsW, nl.deathsW = nameW, youW, raceW, classW, levelW, guildW, statusW, killsW, deathsW
	nl.gender, nl.genderW = nil, nil -- gender lives in the Race column now
	nl.contentW, nl.frameW, nl.screenMax, nl.innerNeed, nl.clipW, nl.minW = needed, width, screenMax, innerNeed, clipW, MIN_W
	local changed = false
	for k, v in pairs(nl) do if L[k] ~= v then changed = true; L[k] = v end end
	if changed then
		L.ver = L.ver + 1
		list:SetWidth(width)
		local H = list.heads
		PlaceHead(H.name, L.name, L.nameW)
		PlaceHead(H.race, L.race, L.raceW)
		PlaceHead(H.class, L.class, L.classW)
		PlaceHead(H.level, L.level, L.levelW)
		PlaceHead(H.guild, L.guild, L.guildW)
		PlaceHead(H.status, L.status, L.statusW)
		PlaceHead(H.kills, L.kills, L.killsW)
		PlaceHead(H.deaths, L.deaths, L.deathsW)
	end
	ApplyHScroll()
	return changed
end


-- Confirm wiping every stored player. Accept is disabled until the user types NUKE. Escape/Cancel aborts.
function ns.ShowNukeConfirm()
	local n = 0
	for _ in pairs(ns.Entries()) do n = n + 1 end
	if n == 0 then
		ns.Print("The list is already empty.")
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
				local btn = self.button1 or self.Button1
				if btn and btn.Disable then btn:Disable() end
			end,
			OnAccept = function(self)
				local eb = self.EditBox or self.editBox
				local typed = strtrim(string.upper((eb and eb.GetText and eb:GetText()) or ""))
				if typed ~= "NUKE" then return false end
				ns.NukeList()
			end,
			EditBoxOnTextChanged = function(self)
				local popup = self.GetParent and self:GetParent()
				if type(popup) ~= "table" then popup = self end
				local typed = strtrim(string.upper((self.GetText and self:GetText()) or ""))
				local btn = popup and (popup.button1 or popup.Button1)
				if type(btn) ~= "table" then btn = nil end
				if btn then
					if typed == "NUKE" then
						if btn.Enable then btn:Enable() end
					else
						if btn.Disable then btn:Disable() end
					end
				end
			end,
			EditBoxOnEnterPressed = function(self)
				local typed = strtrim(string.upper((self.GetText and self:GetText()) or ""))
				if typed == "NUKE" then
					ns.NukeList()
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
	local o = ns.Opts()
	local _, bo = BC()
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Toast when nearby")
		for d = 1, 3 do
			root:CreateCheckbox(ns.Color(d, ns.DNAME[d]), function() return o.toast[d] end, function() o.toast[d] = not o.toast[d] end)
		end
		root:CreateDivider()
		-- KOS nearby alert sound: list of default-UI kits, plus None. Selecting one previews it.
		do
			local function SoundKey() return ns.KOSSoundKey and ns.KOSSoundKey() or (o.kosSound or "TELL_MESSAGE") end
			local function SoundLabel() return ns.KOSSoundLabel and ns.KOSSoundLabel(SoundKey()) or "Whisper" end
			local snd = root:CreateButton("KOS alert sound: " .. SoundLabel())
			for _, rec in ipairs(ns.KOS_SOUNDS or { { key = "None", label = "None" }, { key = "TELL_MESSAGE", label = "Whisper" } }) do
				snd:CreateRadio(rec.label, function() return SoundKey() == rec.key end, function()
					o.kosSound = rec.key
					o.sound = rec.key ~= "None"
					if rec.key ~= "None" and ns.PlayKOSSound then ns.PlayKOSSound(rec.key, true) end
				end, rec.key)
			end
			-- Volume slider 0-100%. A 10% radio list is also offered if a slider can't be embedded.
			local volBtn = root:CreateButton("KOS alert volume: " .. (ns.KOSSoundVolume and ns.KOSSoundVolume() or o.kosSoundVol or 100) .. "%")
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
						SetLabel(ns.KOSSoundVolume and ns.KOSSoundVolume() or 100)
						-- AttachTemplate keeps the slider in the compositor pool; do not CreateFrame onto the menu frame.
						local slider = frame.AttachTemplate and frame:AttachTemplate("UISliderTemplate")
						if not slider then return 220, 20 end
						slider:SetPoint("TOPLEFT", 8, -18)
						slider:SetSize(200, 16)
						if slider.SetMinMaxValues then slider:SetMinMaxValues(0, 100) end
						if slider.SetValueStep then slider:SetValueStep(1) end
						if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
						if slider.SetValue then slider:SetValue(ns.KOSSoundVolume and ns.KOSSoundVolume() or 100) end
						local function Commit(v, preview)
							v = math.max(0, math.min(100, math.floor((v or 0) + 0.5)))
							o.kosSoundVol = v
							SetLabel(v)
							if preview and ns.PlayKOSSound then ns.PlayKOSSound(nil, true) end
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
			for pct = 0, 100, 10 do
				volBtn:CreateRadio(pct .. "%", function() return (ns.KOSSoundVolume and ns.KOSSoundVolume() or 0) == pct end, function()
					o.kosSoundVol = pct
					if ns.PlayKOSSound then ns.PlayKOSSound(nil, true) end
				end, pct)
			end
		end
		root:CreateCheckbox("Auto-add unlisted enemies I kill or who kill me", function() return o.auto end, function() o.auto = not o.auto end)
		root:CreateCheckbox("Count kills in instances/BGs", function() return o.inst end, function() o.inst = not o.inst end)
		root:CreateDivider()
		root:CreateCheckbox("Show target button", function() return o.btn end, function() ns.ButtonCmd("") end)
		root:CreateCheckbox("Always show buttons", function() return bo.always end, function() ns.ButtonCmd("always") end)
		root:CreateCheckbox("Lock button position", function() return bo.lock end, function() ns.ButtonCmd("lock") end)
		root:CreateButton("Reset button position", function() ns.ButtonCmd("reset") end)
		root:CreateDivider()
		root:CreateCheckbox("Recent Players window", ns.RecentShown, function() ns.RecentCmd("") end)
		root:CreateCheckbox("Recent: include Friendly", function() return o.recentF end, function() o.recentF = not o.recentF; ns.RefreshRecent() end)
		do
			local function MaxN() return ns.RecentMax and ns.RecentMax() or 25 end
			local maxBtn = root:CreateButton("Recent max entries: " .. MaxN())
			for _, n in ipairs(ns.RECENT_MAX_CHOICES or { 10, 25, 50 }) do
				maxBtn:CreateRadio(tostring(n), function() return MaxN() == n end, function()
					o.recentMax = n
					if ns.RefreshRecent then ns.RefreshRecent() end
				end, n)
			end
		end
		root:CreateCheckbox("Extended scanning (group targets)", function() return o.ext end, function() o.ext = not o.ext; ns.ApplyExt() end)
		root:CreateCheckbox("Chat message on nearby nameplate", function() return o.chatplates end, function() ns.SlashCmd("chatplates") end)
		root:CreateCheckbox("Split list by faction", function() return o.splitList end, function()
			o.splitList = not o.splitList
			if ns.RefreshList then ns.RefreshList() end
		end)
		root:CreateDivider()
		root:CreateCheckbox("Minimap button", function() return o.minimap end, function()
			o.minimap = not o.minimap
			ns.UpdateMinimapButton()
		end)
		root:CreateCheckbox("Lock minimap button", function() return o.minimapLock end, function()
			o.minimapLock = not o.minimapLock
		end)
		root:CreateDivider()
		root:CreateTitle("Size")
		local function SizeMenu(label, get, set)
			local sub = root:CreateButton(("%s: %d%%"):format(label, get()))
			for pct = 50, 200, 10 do
				sub:CreateRadio(pct .. "%", function() return get() == pct end, function() set(pct) end)
			end
			sub:CreateDivider()
			sub:CreateButton("Reset to 100%", function() set(100) end)
		end
		SizeMenu("Toast size", function() return o.toastScale end, function(p) ns.SetScalePct("toast", p) end)
		SizeMenu("Target button size", function() return bo.scale or 100 end, function(p) ns.SetScalePct("button", p) end)
		root:CreateDivider()
		local dz = root:CreateButton("Danger Zone")
		dz:CreateButton("Nuke the List...", function() ns.ShowNukeConfirm() end)
		root:CreateDivider()
		-- Memory footer: refresh only while this menu is open (UpdateAddOnMemoryUsage is costly).
		do
			local memTicker
			local function StopMem()
				if memTicker then memTicker:Cancel(); memTicker = nil end
			end
			local function Lines()
				if ns.MemoryFooterLines then return ns.MemoryFooterLines(true) end
				return "List memory: ~?", "Addon memory: ?"
			end
			-- Two short lines (not one long "Memory: list · addon" string). AttachFontString
			-- defaults to width 150 and MaxLines 1, which clipped the old single line; we
			-- measure each string and return that width so the menu can size to it.
			local function AttachLine(frame)
				if not (frame and frame.AttachFontString) then return end
				local fs = frame:AttachFontString()
				if fs.SetFontObject then fs:SetFontObject("GameFontDisableSmall") end
				if fs.SetMaxLines then fs:SetMaxLines(1) end
				if fs.SetWordWrap then fs:SetWordWrap(false) end
				if fs.SetJustifyH then fs:SetJustifyH("LEFT") end
				return fs
			end
			local function Measure(fs)
				if not fs then return 0 end
				local w
				if fs.GetUnboundedStringWidth then w = fs:GetUnboundedStringWidth() end
				if type(w) ~= "number" or w <= 0 then
					-- Don't let the compositor's default 150-px width clip GetStringWidth.
					if fs.SetWidth then fs:SetWidth(1024) end
					w = fs.GetStringWidth and fs:GetStringWidth()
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
	list = CreateFrame("Frame", "IFFList", UIParent, "PortraitFrameBaseTemplate")
	list:Hide()
	list:SetSize(570, 380); list:SetPoint("CENTER")
	list:SetFrameStrata("DIALOG"); list:SetToplevel(true); list:SetClampedToScreen(true)
	list:EnableMouse(true); list:SetMovable(true); list:RegisterForDrag("LeftButton")
	list:SetScript("OnDragStart", list.StartMoving); list:SetScript("OnDragStop", list.StopMovingOrSizing)
	list:SetScript("OnShow", function()
		if ns.QueueGapFill then ns.QueueGapFill() end -- GUID gap-fill when the list opens
		ns.RefreshList()
	end)
	tinsert(UISpecialFrames, "IFFList")

	local bg = list:CreateTexture(nil, "BACKGROUND", nil, -6) -- dark, slightly transparent panel
	bg:SetPoint("TOPLEFT", 2, -2); bg:SetPoint("BOTTOMRIGHT", -2, 2)
	bg:SetColorTexture(0.02, 0.02, 0.03, 0.78)
	-- Same icon as the minimap button. SetPortraitToTexture applies the circular portrait mask.
	if list.GetPortrait and SetPortraitToTexture then
		SetPortraitToTexture(list:GetPortrait(), IFF_ICON)
	elseif list.SetPortraitToAsset then
		list:SetPortraitToAsset(IFF_ICON)
	elseif list.SetPortraitTextureRaw then
		list:SetPortraitTextureRaw(IFF_ICON)
	end
	if list.SetTitle then list:SetTitle("IFF") end
	CreateFrame("Button", nil, list, "UIPanelCloseButtonDefaultAnchors")

	list.count = list:CreateFontString(nil, "OVERLAY", "GameFontNormal") -- gold subtitle, right of the portrait
	list.count:SetPoint("TOPLEFT", 66, -32)
	local sub = list:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	sub:SetPoint("TOPLEFT", list.count, "BOTTOMLEFT", 0, -2); sub:SetText("Identification Friend or Foe")

	local banner = list:CreateTexture(nil, "ARTWORK")
	banner:SetAtlas("UI-Character-Info-Title")
	banner:SetPoint("TOPLEFT", LIST_BOX_L - 2, LIST_BOX_TOP + 24); banner:SetPoint("TOPRIGHT", LIST_BOX_R + 10, LIST_BOX_TOP + 24)
	banner:SetHeight(22)

	-- Clip holds the header+row column strip; if the strip is wider than the screen, it horizontal-scrolls.
	local clip = CreateFrame("Frame", "IFFListClip", list)
	clip:SetPoint("TOPLEFT", LIST_BOX_L, LIST_BOX_TOP + 24)
	clip:SetPoint("BOTTOMRIGHT", LIST_BOX_R, LIST_BOX_B)
	pcall(function() clip:SetClipsChildren(true) end)
	list.clip = clip
	local cols = CreateFrame("Frame", "IFFListCols", clip)
	cols:SetPoint("TOPLEFT", 0, 0)
	cols:SetPoint("BOTTOMLEFT", 0, 0)
	list.cols = cols
	list.hOff = 0

	list.heads = {}
	for k, label in pairs(HEAD) do
		local b = CreateFrame("Button", "IFFListHead" .. k, cols)
		b:SetHeight(18)
		b.col, b.base = k, label
		b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") -- gold, centered
		b.label:SetText(label)
		b.label:SetJustifyH("CENTER")
		b.label:SetPoint("CENTER")
		b:SetScript("OnClick", function() ns.CycleListSort(k) end)
		b:RegisterForClicks("LeftButtonUp")
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("Sort by " .. label)
			GameTooltip:AddLine("Click: A-Z / Z-A / default", 0.6, 0.6, 0.6)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
		list.heads[k] = b
	end
	list.measure = cols:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") -- hidden; measures column text
	list.measure:Hide()

	local box = CreateFrame("Frame", nil, cols, "WowScrollBoxList")
	box:SetPoint("TOPLEFT", 0, -22)
	box:SetPoint("BOTTOMRIGHT", 0, 0)
	local bar = CreateFrame("EventFrame", nil, list, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", clip, "TOPRIGHT", 8, -22)
	bar:SetPoint("BOTTOMLEFT", clip, "BOTTOMRIGHT", 8, 0)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(20)
	view:SetElementInitializer("Button", InitRow)
	ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
	list.box = box

	local hBar = CreateFrame("Frame", "IFFListHBar", list)
	hBar:SetHeight(8)
	hBar:SetPoint("BOTTOMLEFT", list, "BOTTOMLEFT", LIST_BOX_L, 32)
	hBar:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", LIST_BOX_R, 32)
	hBar:EnableMouse(true)
	hBar:EnableMouseWheel(true)
	local hTrack = hBar:CreateTexture(nil, "BACKGROUND")
	hTrack:SetAllPoints(); hTrack:SetColorTexture(1, 1, 1, 0.08)
	local hThumb = hBar:CreateTexture(nil, "ARTWORK")
	hThumb:SetColorTexture(1, 1, 1, 0.4); hThumb:SetHeight(8)
	hBar.thumb = hThumb
	hBar:SetScript("OnMouseWheel", function(_, delta)
		if not L.hScroll then return end
		list.hOff = (list.hOff or 0) - delta * 40
		ApplyHScroll()
	end)
	hBar:Hide()
	list.hBar = hBar
	if clip.EnableMouseWheel then
		clip:EnableMouseWheel(true)
		clip:SetScript("OnMouseWheel", function(_, delta)
			if L.hScroll and IsShiftKeyDown and IsShiftKeyDown() then
				list.hOff = (list.hOff or 0) - delta * 40
				ApplyHScroll()
			end
		end)
	end

	local add = CreateFrame("EditBox", nil, list, "InputBoxTemplate")
	add:SetSize(170, 18); add:SetPoint("BOTTOMLEFT", 16, 10); add:SetAutoFocus(false)
	local hint = add:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("LEFT", 2, 0); hint:SetText("Name Surname")
	add:SetScript("OnTextChanged", function(self) hint:SetShown(self:GetText() == "") end)
	local function DoAdd()
		ns.AddByName(add:GetText(), HOSTILE)
		add:SetText(""); add:ClearFocus()
	end
	add:SetScript("OnEnterPressed", DoAdd)
	add:SetScript("OnEscapePressed", add.ClearFocus)
	local addBtn = CreateFrame("Button", nil, list, "UIPanelButtonTemplate")
	addBtn:SetSize(50, 20); addBtn:SetPoint("LEFT", add, "RIGHT", 6, 0); addBtn:SetText("Add")
	addBtn:SetScript("OnClick", DoAdd)
	local opt = CreateFrame("Button", nil, list, "UIPanelButtonTemplate")
	opt:SetSize(70, 20); opt:SetPoint("BOTTOMRIGHT", -12, 9); opt:SetText("Options")
	opt:SetScript("OnClick", OptionsMenu)
	ns.OptionsMenu = OptionsMenu
end

-- Session-only column sort: nil = default (status KOS>Hostile>Friendly, then name).
-- 1st click ascending, 2nd descending, 3rd back to default. Secondary key is always name (then key).
local sortCol, sortDir = nil, 0 -- dir 1 = asc, -1 = desc
local listOut, secOpp, secSame, secUnk, hdrPool = {}, {}, {}, {}, {}
local function Decorate(r)
	local e = ns.Entries()[r.key]
	r._n = e[4]:lower()
	r._race = (e[ns.RACE] and ns.RaceShort(e[ns.RACE]) or ""):lower()
	r._class = (e[ns.CLASS] and (ns.ClassName(e[ns.CLASS], e[ns.SEX]) or e[ns.CLASS]) or ""):lower()
	r._guild = (e[ns.GUILD] or ""):lower()
	do
		local lv = e[ns.LEVEL]
		if lv == nil then r._level = 10000
		elseif type(lv) == "number" and lv < 0 then r._level = 9999
		else r._level = lv end
	end
	r._d, r._kills, r._deaths = e[1], e[3], e[2]
	r._dash = ns.HasCounters and not ns.HasCounters(e) or false
end
local function SortRows(a, b)
	if not sortCol then
		if a._d ~= b._d then return a._d > b._d end
		if a._n ~= b._n then return a._n < b._n end
		return a.key < b.key
	end
	-- Same-faction Kills/Deaths are dashes: they always sort after numeric values.
	if (sortCol == "kills" or sortCol == "deaths") and a._dash ~= b._dash then
		return not a._dash
	end
	local va, vb
	if sortCol == "name" then va, vb = a._n, b._n
	elseif sortCol == "race" then va, vb = a._race, b._race
	elseif sortCol == "class" then va, vb = a._class, b._class
	elseif sortCol == "level" then va, vb = a._level, b._level
	elseif sortCol == "guild" then va, vb = a._guild, b._guild
	elseif sortCol == "status" then va, vb = a._d, b._d
	elseif sortCol == "kills" then va, vb = a._kills, b._kills
	elseif sortCol == "deaths" then va, vb = a._deaths, b._deaths
	else va, vb = a._n, b._n end
	if va == vb then
		if a._n ~= b._n then return a._n < b._n end
		return a.key < b.key
	end
	if sortDir < 0 then return va > vb end
	return va < vb
end
local function UpdateSortArrows()
	if not list or not list.heads then return end
	for k, b in pairs(list.heads) do
		local label = b.base or (HEAD[k] or k)
		if sortCol == k then
			label = label .. (sortDir < 0 and " v" or " ^")
		end
		if b.label then b.label:SetText(label) else b:SetText(label) end
	end
end
function ns.CycleListSort(col)
	if sortCol ~= col then
		sortCol, sortDir = col, 1
	elseif sortDir == 1 then
		sortDir = -1
	else
		sortCol, sortDir = nil, 0
	end
	if list and list:IsShown() then ns.RefreshList() end
end
function ns.ListSortState()
	return sortCol, sortDir
end
local function TakePool(n, key)
	local r = pool[n] or {}
	pool[n] = r
	r.header, r.title, r.fac, r.count = nil, nil, nil, nil
	r.key = key
	return r
end
local function TakeHeader(hn, title, fac, count)
	local r = hdrPool[hn] or {}
	hdrPool[hn] = r
	r.header, r.title, r.fac, r.count, r.key = true, title, fac, count, nil
	return r
end
local function SectionTitle(fac, count)
	if not fac then
		return "|cff888888Unknown|r  (" .. count .. ")"
	end
	local colored = ns.FactionColored and ns.FactionColored(fac) or fac
	return colored .. "  (" .. count .. ")"
end
local function SortGroup(t)
	for i = 1, #t do Decorate(t[i]) end
	if #t > 1 then table.sort(t, SortRows) end
end
local function AppendSection(out, group, fac)
	if #group == 0 then return end
	-- If a group has mixed faction tags, still one banner: use fac if provided, else the shared tag.
	if not fac then
		local seenFac
		for i = 1, #group do
			local e = ns.Entries()[group[i].key]
			local f = e and ns.EntryFaction and ns.EntryFaction(e)
			if f then
				if seenFac and f ~= seenFac then seenFac = false; break end
				seenFac = f
			end
		end
		fac = seenFac ~= false and seenFac or nil
	end
	out[#out + 1] = TakeHeader(#out + 1, SectionTitle(fac, #group), fac, #group)
	for i = 1, #group do out[#out + 1] = group[i] end
end

function ns.RefreshList()
	if not list or not list:IsShown() then return end
	local ents = ns.Entries()
	wipe(listOut); wipe(secOpp); wipe(secSame); wipe(secUnk)
	local n, pn = 0, 0
	local split = ns.Opts() and ns.Opts().splitList
	for key in pairs(ents) do
		pn = pn + 1
		local r = TakePool(pn, key)
		if split then
			local fac = ns.EntryFaction and ns.EntryFaction(ents[key])
			if not fac then
				secUnk[#secUnk + 1] = r
			elseif ns.SameFaction(fac) then
				secSame[#secSame + 1] = r
			else
				secOpp[#secOpp + 1] = r
			end
		else
			listOut[#listOut + 1] = r
		end
	end
	if split then
		SortGroup(secOpp); SortGroup(secSame); SortGroup(secUnk)
		-- Opposing first, then same, then unknown. Banner uses the actual faction name.
		local oppFac = secOpp[1] and ns.EntryFaction and ns.EntryFaction(ents[secOpp[1].key])
		local sameFac = secSame[1] and ns.EntryFaction and ns.EntryFaction(ents[secSame[1].key])
		AppendSection(listOut, secOpp, oppFac)
		AppendSection(listOut, secSame, sameFac)
		AppendSection(listOut, secUnk, nil)
	else
		SortGroup(listOut)
	end
	for i = 1, #listOut do listOut[i].i = i end
	list.count:SetText(pn == 1 and "1 player" or (pn .. " players"))
	UpdateSortArrows()
	Layout(listOut)
	list.box:SetDataProvider(CreateDataProvider(listOut), ScrollBoxConstants.RetainScrollPosition)
end

function ns.ToggleList()
	if not list then BuildList() end
	list:SetShown(not list:IsShown())
end


---------------------------------------------------------------------------
-- Minimap button (self-contained; no LibDBIcon). Same icon as the list portrait.
-- Sits on the minimap rim; drag moves it around the circumference. Angle is saved in IFFDB.o.
---------------------------------------------------------------------------
local mm
local function MinimapParent()
	return (_G and _G.Minimap) or Minimap
end
function ns.UpdateMinimapButtonPos()
	if not mm then return end
	local parent = MinimapParent()
	if not parent then return end
	if mm.SetParent and mm.GetParent and mm:GetParent() ~= parent then mm:SetParent(parent) end
	local o = ns.Opts()
	local angle = math.rad((o and o.minimapAngle) or 225)
	local w = parent.GetWidth and parent:GetWidth()
	local h = parent.GetHeight and parent:GetHeight()
	if type(w) ~= "number" or w <= 0 then w = 140 end
	if type(h) ~= "number" or h <= 0 then h = 140 end
	local r = (math.min(w, h) / 2) + 5
	mm:ClearAllPoints()
	mm:SetPoint("CENTER", parent, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end
local function BuildMinimapButton()
	if mm then return end
	local parent = MinimapParent() or UIParent
	mm = CreateFrame("Button", "IFFMinimapButton", parent)
	mm:SetSize(32, 32)
	mm:SetFrameStrata("MEDIUM")
	if parent.GetFrameLevel then
		mm:SetFrameLevel((parent:GetFrameLevel() or 0) + 8)
	end
	mm:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	mm:RegisterForDrag("LeftButton")
	mm:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
	local bg = mm:CreateTexture(nil, "BACKGROUND")
	bg:SetSize(25, 25)
	bg:SetPoint("TOPLEFT", 3, -4)
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	mm.bg = bg
	local icon = mm:CreateTexture(nil, "ARTWORK")
	icon:SetSize(20, 20)
	icon:SetPoint("TOPLEFT", 7, -6)
	if SetPortraitToTexture then
		SetPortraitToTexture(icon, IFF_ICON)
	else
		icon:SetTexture(IFF_ICON)
		if icon.SetTexCoord then icon:SetTexCoord(0.075, 0.925, 0.075, 0.925) end
	end
	mm.icon = icon
	local border = mm:CreateTexture(nil, "OVERLAY")
	border:SetSize(54, 54)
	border:SetPoint("TOPLEFT")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	mm.border = border
	mm:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Identification Friend or Foe")
		GameTooltip:AddLine("Left-click: open list", 1, 1, 1)
		GameTooltip:AddLine("Right-click: options", 1, 1, 1)
		local o = ns.Opts()
		if o and not o.minimapLock then
			GameTooltip:AddLine("Drag: move around the minimap", 0.6, 0.6, 0.6)
		end
		GameTooltip:Show()
	end)
	mm:SetScript("OnLeave", GameTooltip_Hide)
	mm:SetScript("OnClick", function(self, button)
		if self.moved then self.moved = nil; return end
		if button == "RightButton" then
			OptionsMenu(self)
		else
			ns.ToggleList()
		end
	end)
	mm:SetScript("OnDragStart", function(self)
		local o = ns.Opts()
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
			ns.Opts().minimapAngle = angle
			self.moved = true
			ns.UpdateMinimapButtonPos()
		end)
	end)
	mm:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	ns.UpdateMinimapButtonPos()
end
function ns.UpdateMinimapButton()
	local o = ns.Opts()
	if not o or o.minimap == false then
		if mm then mm:Hide() end
		return
	end
	if not mm then BuildMinimapButton() end
	ns.UpdateMinimapButtonPos()
	mm:Show()
end
function ns.MinimapButton()
	return mm
end

function ns.InitUI()
	if TooltipDataProcessor and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, OnTooltipUnit)
	end
	if Menu and Menu.ModifyMenu then
		for _, tag in ipairs(UNIT_MENUS) do Menu.ModifyMenu(tag, OnUnitMenu) end
	end
	ns.UpdateButton()
	ns.UpdateMinimapButton()
	if ns.char.recent and ns.char.recent.shown then ns.ShowRecent(true) end
end

---------------------------------------------------------------------------
-- Recent Players window (lazy; 30s ticker only while shown)
---------------------------------------------------------------------------
local recent, ticker
local rtmp = {}
local ROW_H, TOP_PAD = 14, 20
local MAX_ROWS = floor((520 - TOP_PAD - 4) / ROW_H) -- rows for the largest allowed height (resize bound 520)

-- Rows are SecureActionButtonTemplate buttons (Blizzard_FrameXML/SecureTemplates.xml:4) so a left-click can run
-- "/targetexact Name Surname" (a secure slash command, Blizzard_ChatFrameBase/Shared/SlashCommands.lua:489).
-- Secure attributes, Show/Hide, mouse and layout of these rows (and of the window that holds them) can't be changed
-- in combat, so all such changes are done out of combat; in combat, changes are queued for PLAYER_REGEN_ENABLED.
local pending = {}            -- deferred work: show = true/false, lock = true, refresh = true
local regen
local function InCombat() return InCombatLockdown() end

local function RC()
	local c = ns.char.recent
	if not c then c = { shown = false, lock = false, click = false }; ns.char.recent = c end
	return c
end

local function Defer(what, value)
	pending[what] = value == nil and true or value
	if not regen then
		regen = CreateFrame("Frame")
		regen:SetScript("OnEvent", function(self)
			self:UnregisterEvent("PLAYER_REGEN_ENABLED")
			local p = pending; pending = {}
			if p.show ~= nil then ns.ShowRecent(p.show) end
			if p.lock and recent and ns.ApplyRecentLock then ns.ApplyRecentLock() end
			ns.RefreshRecent()
		end)
	end
	regen:RegisterEvent("PLAYER_REGEN_ENABLED")
end

local function Ago(t)
	local d = time() - t
	if d < 60 then return "now" elseif d < 3600 then return floor(d / 60) .. "m"
	elseif d < 86400 then return floor(d / 3600) .. "h" end
	return floor(d / 86400) .. "d"
end

local function SaveRecent()
	local c = RC()
	local p, _, rp, x, y = recent:GetPoint(1)
	c.p, c.rp, c.x, c.y = p, rp, x, y
	c.w, c.h = recent:GetSize()
end

local function ApplyLock()
	if InCombat() then Defer("lock"); return end
	local c = RC()
	local through = c.lock and c.click
	recent.grip:SetShown(not c.lock)
	recent:SetBackdropBorderColor(1, 1, 1, c.lock and 0 or 0.25)
	recent:EnableMouse(not through)
	recent:EnableMouseWheel(not through) -- click-through: no wheel capture either (camera zoom keeps working)
	if recent.head then recent.head:EnableMouse(not through) end -- click-through: header click disabled too
	for i = 1, #recent.rows do recent.rows[i]:EnableMouse(not through) end -- click-through: rows can't target
end
ns.ApplyRecentLock = ApplyLock

local function RecentMenu(owner)
	local c, o = RC(), ns.Opts()
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Recent Players")
		root:CreateCheckbox("Lock", function() return c.lock end, function() c.lock = not c.lock; ApplyLock() end)
		root:CreateCheckbox("Click-through when locked", function() return c.click end, function() c.click = not c.click; ApplyLock() end)
		root:CreateCheckbox("Include Friendly", function() return o.recentF end, function() o.recentF = not o.recentF; ns.RefreshRecent() end)
		do
			local function MaxN() return ns.RecentMax and ns.RecentMax() or 25 end
			local maxBtn = root:CreateButton("Recent max entries: " .. MaxN())
			for _, n in ipairs(ns.RECENT_MAX_CHOICES or { 10, 25, 50 }) do
				maxBtn:CreateRadio(tostring(n), function() return MaxN() == n end, function()
					o.recentMax = n
					if ns.RefreshRecent then ns.RefreshRecent() end
				end, n)
			end
		end
		root:CreateButton("Hide", function() ns.ShowRecent(false) end)
	end)
end

local function SetStale(stale)
	if recent.stale == stale then return end
	recent.stale = stale
	local a = stale and 0.4 or 1
	for i = 1, #recent.rows do
		local r = recent.rows[i]
		r.n:SetAlpha(a); r.t:SetAlpha(a)
		if r.z then r.z:SetAlpha(a) end
		if r.ci then r.ci:SetAlpha(a) end

		if r.lvl then r.lvl:SetAlpha(a) end
	end
	recent.title:SetText(stale and "Recent |cffff5555(in combat - updates after)|r" or "Recent")
end

local function RowTooltip(self)
	if not self.e then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(ns.Color(self.e[1], self.full))
	local info = ns.TraitText(self.e, true)
	GameTooltip:AddLine(Line(self.e))
	if info ~= "" then GameTooltip:AddLine(info) end
	if ns.IsTargetingMe and self.e and ns.IsTargetingMe(ns.Key(self.full)) then GameTooltip:AddLine(YOU_TEXT, YOU_R, YOU_G, YOU_B) end
	if self.e[ns.NOTE] then AddNoteLines(GameTooltip, self.e[ns.NOTE]) end
	GameTooltip:AddLine("Click to target", 1, 1, 1)
	if recent.stale then GameTooltip:AddLine("List changed in combat - rows update after combat", 1, 0.4, 0.4) end
	GameTooltip:AddLine("Right-click: window menu", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- Built only out of combat (never creates secure frames in combat).
local function CreateRows()
	for i = 1, MAX_ROWS do
		local r = CreateFrame("Button", "IFFRecentRow" .. i, recent, "SecureActionButtonTemplate")
		r:SetHeight(ROW_H)
		r:SetPoint("TOPLEFT", 2, -TOP_PAD - (i - 1) * ROW_H)
		r:SetPoint("TOPRIGHT", -5, -TOP_PAD - (i - 1) * ROW_H) -- room for the slim scroll indicator
		-- Left button only ("type1"); right-click has no secure action and opens the window menu instead.
		r:SetAttribute("type1", "macro")
		-- Pin to key-up: otherwise SecureActionButton_ShouldUseOnKeyDown falls back to the ActionButtonUseKeyDown CVar
		-- (SecureTemplates.lua:792-800) and an Up-only registration would never fire when that CVar is on.
		r:SetAttribute("useOnKeyDown", false)
		r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		r:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
		local hl = r:GetHighlightTexture(); if hl then hl:SetVertexColor(1, 1, 1, 0.08) end
		-- 12 px class icon, left of the name (row is 14 px). Hidden when class is unknown.
		r.ci = r:CreateTexture(nil, "OVERLAY")
		r.ci:SetSize(12, 12)
		r.ci:SetPoint("LEFT", 2, 0)
		r.ci:Hide()
		-- Small level to the right of the class icon, before the name. Low-profile grey.
		r.lvl = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		r.lvl:SetJustifyH("CENTER")
		r.n = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.n:SetPoint("LEFT", 16, 0)
		r.n:SetJustifyH("LEFT"); r.n:SetWordWrap(false)
		r.z = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall") -- zone, or "< Targeting You >" in red
		r.z:SetJustifyH("LEFT"); r.z:SetWordWrap(false)
		r.t = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		r.t:SetJustifyH("RIGHT"); r.t:SetWordWrap(false)
		r:HookScript("OnClick", function(self, button) if button == "RightButton" then RecentMenu(self) end end)
		r:HookScript("OnEnter", RowTooltip)
		r:HookScript("OnLeave", GameTooltip_Hide)
		r:Hide()
		recent.rows[i] = r
	end
end

-- Shared column grid: class icon | level (small, right of icon) | name (left) | zone (left, shared x) | time (right-aligned, fixed width).
-- "< Targeting You >" replaces the zone text on that row (in red); it does not add a column.
-- Zone column width is the max of the widest zone and of that phrase, when anyone is targeting you.
-- Recent name suffix: " (A)" / " (H)" with white parentheses and faction-colored letter.
-- Same Alliance blue / Horde red as the list Race column. Omitted when faction is unknown.
function ns.RecentFactionTag(e)
	local fac = ns.EntryFaction and ns.EntryFaction(e)
	if fac ~= "Alliance" and fac ~= "Horde" then return "" end
	local letter = (fac == "Alliance") and "A" or "H"
	local hex = ns.FactionHex and ns.FactionHex(fac)
	if not hex then return " (" .. letter .. ")" end
	return " |cffffffff(|r|cff" .. hex .. letter .. "|r|cffffffff)|r"
end
local RL = { nameW = 40, zoneW = 40, timeW = 24, zoneX = 16, gap = 6, need = 200 }
function ns.RecentMetrics()
	return RL
end
function ns.RecentDisplayCount()
	return rtmp and #rtmp or 0
end
local function RecentMeasure()
	if not recent.measure then
		recent.measure = recent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		recent.measure:Hide()
	end
	local function W(s)
		recent.measure:SetText(s or "")
		return math.ceil(recent.measure:GetStringWidth() or 0)
	end
	local nameW, zoneW, levelW, anyLevel = 0, 0, 0, false
	local timeW = math.max(W("59m"), W("23h"), W("99d"), W("now"))
	local anyYou = false
	for i = 1, #rtmp do
		local e = rtmp[i]
		local full = ns.DisplayName(e)
		-- Include the faction tag in the name column so the grid stays aligned.
		nameW = math.max(nameW, W(full .. ((ns.RecentFactionTag and ns.RecentFactionTag(e)) or "")))
		if e[ns.ZONE] and e[ns.ZONE] ~= "" then zoneW = math.max(zoneW, W(e[ns.ZONE])) end
		timeW = math.max(timeW, W(Ago(e[ns.SEEN])))
		local lv = ns.LevelText and ns.LevelText(e) or ""
		if lv ~= "" then anyLevel = true; levelW = math.max(levelW, W(lv)) end
		if ns.IsTargetingMe and ns.IsTargetingMe(ns.Key(full)) then anyYou = true end
	end
	if anyYou then zoneW = math.max(zoneW, W(YOU_TEXT)) end
	if anyLevel then levelW = math.max(levelW, W("??")) end
	nameW = math.max(nameW, 20)
	zoneW = math.max(zoneW, 20)
	timeW = math.max(timeW, 16)
	local GAP = 6
	local nameX = 16
	if levelW > 0 then
		nameX = 2 + 12 + 2 + levelW + 3 -- icon + pad + level + small gap
	end
	RL.nameW, RL.zoneW, RL.timeW, RL.gap, RL.levelW, RL.nameX = nameW, zoneW, timeW, GAP, levelW, nameX
	RL.levelX = (levelW > 0) and (2 + 12 + 2) or 0
	RL.zoneX = nameX + nameW + GAP
	-- icon slot (LEFT 2, 12 px) [+ level] + name + gap + zone + gap + time + right pad (scroll)
	RL.need = nameX + nameW + GAP + zoneW + GAP + timeW + 8
	return RL
end
local function LayoutRecentRow(r)
	if r.lvl then
		if (RL.levelW or 0) > 0 then
			r.lvl:ClearAllPoints()
			r.lvl:SetPoint("LEFT", RL.levelX, 0)
			r.lvl:SetWidth(RL.levelW)
			r.lvl:SetJustifyH("CENTER")
			r.lvl:Show()
		else
			r.lvl:SetText("")
			r.lvl:Hide()
		end
	end
	r.n:ClearAllPoints()
	r.n:SetPoint("LEFT", RL.nameX or 16, 0)
	r.n:SetWidth(RL.nameW)
	r.n:SetJustifyH("LEFT")
	if r.z then
		r.z:ClearAllPoints()
		r.z:SetPoint("LEFT", RL.zoneX, 0)
		r.z:SetWidth(RL.zoneW)
		r.z:SetJustifyH("LEFT")
	end
	r.t:ClearAllPoints()
	r.t:SetPoint("RIGHT", -4, 0)
	r.t:SetWidth(RL.timeW)
	r.t:SetJustifyH("RIGHT")
end
local function ApplyRecentYou(r, on)
	if not r.z then return end
	if on then
		r.z:SetText(YOU_TEXT)
		r.z:SetTextColor(YOU_R, YOU_G, YOU_B)
	else
		r.z:SetText((r.e and r.e[ns.ZONE]) or "")
		r.z:SetTextColor(0.5, 0.5, 0.5)
	end
end
local function SortSeen(a, b) return a[ns.SEEN] > b[ns.SEEN] end

function ns.RefreshRecent()
	if not recent or not recent:IsShown() then return end
	local inclF = ns.Opts().recentF
	wipe(rtmp)
	for _, e in pairs(ns.Entries()) do
		if e[ns.SEEN] and (e[1] ~= FRIENDLY or inclF) then rtmp[#rtmp + 1] = e end
	end
	table.sort(rtmp, SortSeen)
	local maxN = ns.RecentMax and ns.RecentMax() or 25
	if #rtmp > maxN then
		for i = #rtmp, maxN + 1, -1 do rtmp[i] = nil end
	end
	RecentMeasure()
	local _, h = recent:GetSize()
	local fit = math.min(MAX_ROWS, math.max(0, floor((h - TOP_PAD - 4) / ROW_H)))
	local rows = recent.rows
	local off = recent.offset or 0
	if InCombat() then
		-- Names/targets stay frozen in combat; only time text updates. If the rows no longer match, dim them.
		local changed = false
		for i = 1, #rows do
			local r = rows[i]
			local want = i <= fit and rtmp[off + i] or nil
			if r.e ~= want or (r.e and ns.Entries()[ns.Key(r.full)] ~= r.e) then changed = true end
			if r.e and r.e[ns.SEEN] then r.t:SetText(Ago(r.e[ns.SEEN])) end
			local k = r.full and ns.Key(r.full)
			ApplyRecentYou(r, k and ns.IsTargetingMe and ns.IsTargetingMe(k))
			LayoutRecentRow(r)
		end
		if changed then SetStale(true); Defer("refresh") end
		return
	end
	-- scroll offset (only ever applied here, out of combat)
	local maxOff = math.max(0, #rtmp - fit)
	if off > maxOff then off = maxOff end
	recent.offset = off
	for i = 1, #rows do
		local r = rows[i]
		local e = i <= fit and rtmp[off + i] or nil
		r.e = e
		if e then
			r.full = ns.DisplayName(e)
			r:SetAttribute("macrotext", "/targetexact " .. r.full:gsub("[\r\n;]", ""))
			r.n:SetText(ns.Color(e[1], r.full) .. ((ns.RecentFactionTag and ns.RecentFactionTag(e)) or ""))
			if r.z then r.z:SetText(e[ns.ZONE] or "") end
			r.t:SetText(Ago(e[ns.SEEN]))
			if ns.ApplyClassIcon then ns.ApplyClassIcon(r.ci, e[ns.CLASS]) end
			if r.lvl then r.lvl:SetText(ns.LevelText and ns.LevelText(e) or "") end
			ApplyRecentYou(r, ns.IsTargetingMe and ns.IsTargetingMe(ns.Key(r.full)))
			LayoutRecentRow(r)
			r:Show()
		else
			r.full = nil
			r:SetAttribute("macrotext", nil)
			if r.ci then r.ci:Hide() end
			if r.lvl then r.lvl:SetText(""); r.lvl:Hide() end
			ApplyRecentYou(r, false)
			r:Hide()
		end
	end
	-- Width follows the column grid (icon + name + zone + time). Height stays user-resizable.
	if not InCombat() then
		local need = RL.need
		local w = select(1, recent:GetSize())
		if type(need) == "number" and need > 0 and (type(w) ~= "number" or math.abs(w - need) > 0.5) then
			recent:SetWidth(need)
		end
		if recent.SetResizeBounds and type(need) == "number" then
			recent:SetResizeBounds(math.min(140, need), 60, math.max(420, need), 520)
		end
	end
	SetStale(false)
	recent.empty:SetShown(#rtmp == 0)
	-- slim, non-interactive scroll indicator; hidden when everything fits
	local bar = recent.sbar
	if maxOff > 0 and fit > 0 then
		local trackH = fit * ROW_H
		local thumbH = math.max(8, floor(trackH * fit / #rtmp))
		local y = floor((trackH - thumbH) * off / maxOff)
		bar.thumb:ClearAllPoints()
		bar.thumb:SetPoint("TOPRIGHT", recent, "TOPRIGHT", -1, -TOP_PAD - y)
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
	recent.offset = math.max(0, (recent.offset or 0) - delta)
	ns.RefreshRecent()
end

local function BuildRecent()
	local c = RC()
	recent = CreateFrame("Frame", "IFFRecent", UIParent, "BackdropTemplate")
	recent:Hide()
	recent.rows = {}
	recent:SetBackdrop(BACKDROP)
	recent:SetBackdropColor(0, 0, 0, 0.35)
	recent:SetSize(c.w or 200, c.h or 120)
	recent:SetClampedToScreen(true)
	PlaceFrame(recent, c.p and { c.p, c.rp, c.x, c.y } or nil, { "TOP", "TOP", 0, -175 })
	recent:SetMovable(true); recent:SetResizable(true)
	recent:SetResizeBounds(140, 60, 420, 520)
	recent:RegisterForDrag("LeftButton") -- drag by the title bar / empty space (rows are click-to-target)
	recent:SetScript("OnDragStart", function(self) if not RC().lock and not InCombat() then self:StartMoving() end end)
	recent:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SaveRecent() end)
	recent:SetScript("OnMouseUp", function(self, button) if button == "RightButton" then RecentMenu(self) end end)
	recent:SetScript("OnSizeChanged", function() ns.RefreshRecent() end)
	recent:SetScript("OnShow", function()
		ns.RefreshRecent()
		if not ticker then ticker = C_Timer.NewTicker(30, ns.RefreshRecent) end
	end)
	recent:SetScript("OnHide", function() if ticker then ticker:Cancel(); ticker = nil end end)
	recent.title = recent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	recent.title:SetPoint("TOPLEFT", 6, -5); recent.title:SetText("Recent"); recent.title:SetAlpha(0.7)
	-- Header strip: left-click toggles the main list (an unprotected window, so this works in combat too);
	-- drag moves the Recent window (out of combat only); right-click opens the window menu.
	local head = CreateFrame("Button", nil, recent)
	head:SetPoint("TOPLEFT", 0, 0); head:SetPoint("TOPRIGHT", 0, 0); head:SetHeight(TOP_PAD - 2)
	head:SetFrameLevel(recent:GetFrameLevel() + 3)
	head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnMouseDown", function(self) self.moved = nil end)
	head:SetScript("OnDragStart", function(self)
		if RC().lock or InCombat() then return end
		self.moved = true; recent:StartMoving()
	end)
	head:SetScript("OnDragStop", function() recent:StopMovingOrSizing(); SaveRecent() end)
	head:SetScript("OnClick", function(self, button)
		if self.moved then self.moved = nil; return end
		if button == "RightButton" then RecentMenu(self) else ns.ToggleList() end
	end)
	head:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Click to open IFF list")
		GameTooltip:AddLine("Right-click: menu" .. (RC().lock and "" or " · Drag: move"), 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	head:SetScript("OnLeave", GameTooltip_Hide)
	recent.head = head
	recent.empty = recent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	recent.empty:SetPoint("TOPLEFT", 6, -TOP_PAD); recent.empty:SetText("No sightings yet")
	local grip = CreateFrame("Button", nil, recent)
	grip:SetSize(14, 14); grip:SetPoint("BOTTOMRIGHT", -1, 1)
	grip:SetFrameLevel(recent:GetFrameLevel() + 5)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetScript("OnMouseDown", function() if not InCombat() then recent:StartSizing("BOTTOMRIGHT") end end)
	grip:SetScript("OnMouseUp", function() recent:StopMovingOrSizing(); SaveRecent(); ns.RefreshRecent() end)
	recent.grip = grip
	recent.offset = 0
	recent.sbar = {}
	recent.sbar.track = recent:CreateTexture(nil, "ARTWORK")
	recent.sbar.track:SetColorTexture(1, 1, 1, 0.06); recent.sbar.track:SetWidth(3)
	recent.sbar.track:SetPoint("TOPRIGHT", -1, -TOP_PAD)
	recent.sbar.thumb = recent:CreateTexture(nil, "OVERLAY")
	recent.sbar.thumb:SetColorTexture(1, 1, 1, 0.35); recent.sbar.thumb:SetWidth(3)
	recent.sbar.track:Hide(); recent.sbar.thumb:Hide()
	recent:EnableMouseWheel(true)
	recent:SetScript("OnMouseWheel", OnRecentWheel)
	CreateRows()
	recent.stale = nil
	SetStale(false)
	ApplyLock()
	recent:Hide()
end

function ns.DebugRecentRows()
	if not recent or not recent.rows then return 0 end
	local n = 0
	for i = 1, #recent.rows do
		local r = recent.rows[i]
		if r and r:IsShown() and r.full then
			n = n + 1
			local macro = r.GetAttribute and r:GetAttribute("macrotext")
			ns.Print("|cff88ccff[debug recent]|r " .. r.full .. "  " .. tostring(macro or "(no macro)"))
		end
	end
	return n
end
function ns.RecentShown() return recent ~= nil and recent:IsShown() end

function ns.ShowRecent(show)
	RC().shown = show
	if InCombat() then -- the window holds secure rows: build/show/hide only out of combat
		Defer("show", show)
		ns.Print("Recent window will " .. (show and "open" or "close") .. " after combat.")
		return
	end
	if show then
		if not recent then BuildRecent() end
		recent:Show()
	elseif recent then
		recent:Hide()
	end
end

function ns.RecentCmd(arg)
	local c = RC()
	if arg == "lock" then
		c.lock = not c.lock; if recent then ApplyLock() end
		ns.Print("Recent window " .. (c.lock and "locked" or "unlocked"))
	elseif arg == "click" then
		c.click = not c.click; if recent then ApplyLock() end
		ns.Print("Recent window click-through when locked: " .. (c.click and "on" or "off"))
	elseif arg == "friendly" then
		local o = ns.Opts(); o.recentF = not o.recentF; ns.RefreshRecent()
		ns.Print("Recent window includes Friendly: " .. (o.recentF and "on" or "off"))
	else
		local cur = ns.RecentShown()
		if pending.show ~= nil then cur = pending.show end
		local want = not cur
		ns.ShowRecent(want)
	end
end
