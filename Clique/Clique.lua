--[[---------------------------------------------------------------------------------
  Clique by Cladhaire <cladhaire@gmail.com>
----------------------------------------------------------------------------------]]

Clique = {Locals = {}}

assert(DongleStub, string.format("Clique requires DongleStub."))
DongleStub("Dongle-1.2"):New("Clique", Clique)
Clique.version = GetAddOnMetadata("Clique", "Version")
if Clique.version == "wowi:revision" then Clique.version = "SVN" end

local L = Clique.Locals

local legacyClickSets = {
    default = {"Default", "Стандартный", "Standard", "Por Defecto", "默认", "默認"},
    helpful = {"Helpful actions", "Помогающие действия", "Hilfreiche Aktionen", "Acciones de Ayuda", "对友方动作", "對友方動作"},
    harmful = {"Harmful actions", "Вредящие действия", "Schadhafte Aktionen", "Aciones de Daño", "对敌方动作", "對敵方動作"},
    ooc = {"Out of Combat", "Вне боя", "Außerhalb des Kampfes", "Fuera de Combate", "非战斗中动作", "非戰鬥中動作"},
}

function Clique:GetClickSetLabel(key)
    return L["CLICKSET_"..key:upper()]
end

local function bindingKey(set, entry)
    if type(entry) ~= "table" or type(entry.type) ~= "string" then return end
    local modifier = entry.modifier or ""
    if type(modifier) ~= "string" then return end
    modifier = modifier:lower():gsub("(%a)(%a*)%-", function(first, rest)
        return first:upper()..rest.."-"
    end)
    local prefix = set == "helpful" and "helpbutton" or set == "harmful" and "harmbutton" or ""
    local button = tostring(entry.button)
    local number = button:match("^"..prefix.."(%d+)$") or button:match("^(%d+)$")
    if not number then return end
    button = prefix..number
    return modifier..button, modifier, button
end

function Clique:SelectClickSets()
    self.profile, self.profileKey = self.db.profile, self.db.keys.profile
    local profile = self.profile
    local saved = profile.clicksets
    local conflicts = profile.clicksetConflicts or {}
    local previous = #conflicts
    self.clicksets = {}
    for _, set in ipairs({"default", "helpful", "harmful", "ooc"}) do
        local active = {}
        local function merge(name)
            local source = saved[name]
            if type(source) ~= "table" then return end
            local keys = {}
            for key in pairs(source) do table.insert(keys, key) end
            table.sort(keys, function(a, b)
                if type(a) ~= type(b) then return type(a) == "string" end
                return tostring(a) < tostring(b)
            end)
            for _, key in ipairs(keys) do
                local entry = source[key]
                local slot, modifier, button = bindingKey(set, entry)
                if slot and not active[slot] then
                    entry.modifier, entry.button = modifier, button
                    active[slot] = entry
                elseif not slot or active[slot] ~= entry then
                    table.insert(conflicts, {set = set, source = name, key = key, binding = entry})
                end
            end
            saved[name] = nil
        end
        merge(set)
        merge(self:GetClickSetLabel(set))
        for _, name in ipairs(legacyClickSets[set]) do merge(name) end
        saved[set] = active
        self.clicksets[set] = active
    end
    if #conflicts > previous then
        profile.clicksetConflicts = conflicts
        self:Print(L.CLICKSET_CONFLICT_NOTICE)
    end
    self.editSet = self.clicksets.default
    self:IdentifyBookSpells()
end

function Clique:Enable()
	-- Grab the localisation header
	L = Clique.Locals
	self.ooc = {}

	self.defaults = {
		profile = {
			clicksets = {default = {}, harmful = {}, helpful = {}, ooc = {}},
			blacklist = {
			},
			tooltips = false,
		},
        char = {
            compactraid = true,
            switchSpec = false,
            downClick = false,
        },
	}

	self.db = self:InitializeDB("CliqueDB", self.defaults)
    self:SelectClickSets()

    self.initializing = true
    self.applied = {}
    self.freeDrivers = {}
    self.ccframes = ClickCastFrames or {}
    for frame, enabled in pairs(self.ccframes) do
        if not enabled then self.ccframes[frame] = nil end
    end
    ClickCastFrames = setmetatable({}, {
        __index = self.ccframes,
        __newindex = function(t, frame, enabled)
            if enabled then
                if self:RegisterFrame(frame) and self.compactFrames then
                    self.compactFrames[frame] = nil
                end
            else
                self:UnregisterFrame(frame)
            end
        end,
    })

    Clique:OptionsOnLoad()
    Clique:EnableFrames()

	-- Register for dongle events
	self:RegisterMessage("DONGLE_PROFILE_CHANGED")
	self:RegisterMessage("DONGLE_PROFILE_DELETED")
	self:RegisterMessage("DONGLE_PROFILE_RESET")
	self:RegisterMessage("DONGLE_PROFILE_COPIED")

	self:RegisterEvent("PLAYER_REGEN_ENABLED")

	self:RegisterEvent("LEARNED_SPELL_IN_TAB")
    self:RegisterEvent("PLAYER_TALENT_UPDATE")
    self:RegisterEvent("ADDON_LOADED")

    local talentFrame = CreateFrame("Frame")
    if talentFrame.RegisterCustomEvent then
        talentFrame:RegisterCustomEvent("PLAYER_TALENT_UPDATE_EX")
        talentFrame:SetScript("OnEvent", function() self:PLAYER_TALENT_UPDATE() end)
    end

    -- Change to correct profile based on talent spec
    self.silentProfile = true
    self:PLAYER_TALENT_UPDATE()
    self.silentProfile = nil
    self.initializing = nil
    self:UpdateClicks()

	GameTooltip:HookScript("OnTooltipSetUnit", function()
		Clique:AddTooltipLines()
	end)

	-- Create our slash command
	self.cmd = self:InitializeSlashCommand("Clique commands", "CLIQUE", "clique")
	self.cmd:RegisterSlashHandler("debug - Enables extra messages for debugging purposes", "debug", "ShowAttributes")
	self.cmd:InjectDBCommands(self.db, "copy", "delete", "list", "reset", "set")
	self.cmd:RegisterSlashHandler("tooltip - Enables binding lists in tooltips.", "tooltip", "ToggleTooltip")
	self.cmd:RegisterSlashHandler("showbindings - Shows a window that contains the current bindings", "showbindings", "ShowBindings")

	-- Place the Clique tab
	self:LEARNED_SPELL_IN_TAB()

    -- Register the arena frames, if they're already loaded
    if IsAddOnLoaded("Blizzard_ArenaUI") then
        self:EnableArenaFrames()
    end
end

local function registerCompactFrame(self, frame)
    if not frame then return end
    if frame.disableMouse then
        if self.compactFrames[frame] then self:UnregisterFrame(frame) end
    elseif self.compactFrames[frame] or self.ccframes[frame] == nil then
        if self:RegisterFrame(frame) then self.compactFrames[frame] = true end
    end
end

function Clique:Toggle_BlizzCompactUnitFrames(toggle)
    if not toggle then
        for frame in pairs(self.compactFrames) do
            self:UnregisterFrame(frame)
        end
        return
    end

    local index = 1
    while true do
        local frame = _G["CompactRaidFrame"..index]
        if not frame then break end
        registerCompactFrame(self, frame)
        index = index + 1
    end
    for i = 1, MEMBERS_PER_RAID_GROUP do
        registerCompactFrame(self, _G["CompactPartyFrameMember"..i])
        registerCompactFrame(self, _G["CompactPartyFramePet"..i])
        registerCompactFrame(self, _G["CompactArenaFrameMember"..i])
        registerCompactFrame(self, _G["CompactArenaFramePet"..i])
        for group = 1, NUM_RAID_GROUPS do
            registerCompactFrame(self, _G["CompactRaidGroup"..group.."Member"..i])
        end
    end
end

function Clique:Enable_BlizzCompactUnitFrames()
    self.compactFrames = {}
    self:Toggle_BlizzCompactUnitFrames(self.db.char.compactraid)
    hooksecurefunc("CompactUnitFrame_SetUpFrame", function(frame)
        if self.db.char.compactraid then
            registerCompactFrame(self, frame)
        end
    end)
end

function Clique:EnableFrames()
    local tbl = {
		PlayerFrame,
		PetFrame,
		PartyMemberFrame1,
		PartyMemberFrame2,
		PartyMemberFrame3,
		PartyMemberFrame4,
		PartyMemberFrame1PetFrame,
		PartyMemberFrame2PetFrame,
		PartyMemberFrame3PetFrame,
		PartyMemberFrame4PetFrame,
		TargetFrame,
		TargetFrameToT,
		FocusFrame,
        FocusFrameToT,
        Boss1TargetFrame,
        Boss2TargetFrame,
        Boss3TargetFrame,
        Boss4TargetFrame,
        Boss5TargetFrame,
    }

    for i,frame in pairs(tbl) do
		ClickCastFrames[frame] = true
    end

	self:Enable_BlizzCompactUnitFrames()
end

local function verifiedSpellID(slot, name, rank)
    local kind, id = GetSpellBookItemInfo(slot, BOOKTYPE_SPELL)
    if kind ~= "SPELL" or type(id) ~= "number" or id <= 0 then return end
    local actual, level = GetSpellInfo(id)
    if actual == name and (level or "") == (rank or "") then return id end
end

local function rememberSpell(entry, id)
    if id then
        entry.bookSpell = {id = id, name = entry.arg1, rank = entry.arg2 or false, locale = GetLocale()}
    end
end

function Clique:GetBindingArguments(entry)
    local saved = entry.bookSpell
    if entry.type == "spell" and not entry.arg3 and not entry.petSpell and type(saved) == "table" and saved.name == entry.arg1
        and saved.rank == (entry.arg2 or false) and saved.locale ~= GetLocale() and type(saved.id) == "number" and saved.id > 0 then
        local name, rank = GetSpellInfo(saved.id)
        if name and name ~= "" and (not entry.arg2 or (rank and rank ~= "")) then
            return name, entry.arg2 and rank or nil
        end
    end
    return entry.arg1, entry.arg2
end

function Clique:IdentifyBookSpells()
    local needed = {}
    for _, set in pairs(self.clicksets) do
        for _, entry in pairs(set) do
            if entry.type == "spell" and not entry.arg3 and not entry.petSpell and not entry.bookSpell and type(entry.arg1) == "string" then
                local name = entry.arg1
                needed[name] = needed[name] or {}
                table.insert(needed[name], entry)
            end
        end
    end
    if not next(needed) then return end
    local candidates = {}
    for tab = 1, GetNumSpellTabs() do
        local _, _, offset, count = GetSpellTabInfo(tab)
        if offset and count then
            for slot = offset + 1, offset + count do
                local name, rank = GetSpellBookItemName(slot, BOOKTYPE_SPELL)
                if needed[name] then
                    local id = verifiedSpellID(slot, name, rank)
                    if id then
                        for _, entry in ipairs(needed[name]) do
                            if not entry.arg2 or entry.arg2 == rank or
                                (tonumber(entry.arg2) and L.CAST_FORMAT:format(name,entry.arg2) == name.."("..(rank or "")..")") then
                                if candidates[entry] == nil then candidates[entry] = id
                                elseif candidates[entry] ~= id then candidates[entry] = false end
                            end
                        end
                    end
                end
            end
        end
    end
    for entry, id in pairs(candidates) do rememberSpell(entry, id) end
end

function Clique:GetBookSpell(button)
    local book = SpellBookFrame.bookType
    if book ~= BOOKTYPE_SPELL and book ~= BOOKTYPE_PET then return end
    local slot, kind = SpellBook_GetSpellBookSlot(button)
    if not slot or slot < 1 then return end
    kind = kind or GetSpellBookItemInfo(slot, book)
    if kind ~= "SPELL" and kind ~= "PETACTION" then return end
    local name, rank = GetSpellBookItemName(slot, book)
    if not name or name == "" then return end
    local id = book == BOOKTYPE_SPELL and verifiedSpellID(slot, name, rank)
    if rank == "" or SpellBookFrame.selectedSkillLineHighestRankOnly or not GetCVarBool("ShowAllSpellRanks") then
        rank = nil
    end
    return slot, name, rank, id, book == BOOKTYPE_PET or kind == "PETACTION"
end

function Clique:SpellBookButtonPressed(frame, button)
    if InCombatLockdown() then return end
    local parent = frame:GetParent()
    local slot, name, rank, id, petSpell = self:GetBookSpell(parent)
    if not slot then return end
    if parent.isPassive or IsPassiveSpell(slot, SpellBookFrame.bookType) then
        StaticPopup_Show("CLIQUE_PASSIVE_SKILL")
        return
    end
    if not parent:IsEnabled() then return end
    local texture = GetSpellBookItemTexture(slot, SpellBookFrame.bookType)

    local type = "spell"

	if self.editSet == self.clicksets.harmful then
		button = string.format("%s%d", "harmbutton", self:GetButtonNumber(button))
	elseif self.editSet == self.clicksets.helpful then
		button = string.format("%s%d", "helpbutton", self:GetButtonNumber(button))
	else
		button = self:GetButtonNumber(button)
	end

    -- Build the structure
    local t = {
		["button"] = button,
		["modifier"] = self:GetModifierText(),
		["texture"] = texture,
		["type"] = type,
		["arg1"] = name,
		["arg2"] = rank,
    }

    local key = t.modifier .. t.button

    if self:CheckBinding(key) then
		StaticPopup_Show("CLIQUE_BINDING_PROBLEM")
	return
    end

    if petSpell then t.petSpell = true else rememberSpell(t, id) end
    self.editSet[key] = t
    self:ListScrollUpdate()
	self:UpdateClicks()
end

local function canBind(frame)
    return type(frame) == "table" and frame.GetName and frame.GetAttribute and frame.SetAttribute
        and frame.IsProtected and frame.RegisterForClicks and not (frame.IsForbidden and frame:IsForbidden())
end

local function addBinding(attributes, entry)
    local prefix = string.lower(entry.modifier or "")
    local button = tostring(entry.button)
    if not tonumber(button) then
        local side, number = button:match("^(%a+)button(%d+)$")
        if side ~= "help" and side ~= "harm" then return end
        attributes[prefix..button] = side..number
        button = "-"..side..number
    end

    local action = entry.type
    local function set(name, value)
        attributes[prefix..name..button] = value
    end
    set("type", action)
    if action == "actionbar" or action == "action" or action == "pet" then
        set("action", entry.arg1)
        if action ~= "actionbar" then set("unit", entry.arg2) end
    elseif action == "spell" then
        local spell, rank = Clique:GetBindingArguments(entry)
        if entry.arg3 then
            set("target-bag", entry.arg2)
            set("target-slot", entry.arg3)
        elseif tonumber(rank) then
            spell = L.CAST_FORMAT:format(spell, rank)
        elseif rank and rank ~= "" then
            spell = string.format("%s(%s)", spell, rank)
        end
        set("spell", spell)
        set("target-item", entry.arg4)
        set("unit", entry.arg5)
    elseif action == "item" then
        set("bag", entry.arg1)
        set("slot", entry.arg2)
        set("item", entry.arg3 or "")
        set("unit", entry.arg4)
    elseif action == "macro" then
        if entry.arg1 then
            set("macro", entry.arg1)
        elseif entry.arg2 then
            set("macro", "")
            set("macrotext", tostring(entry.arg2):gsub("%f[%w]target%s*=%s*clique%f[%W]", "target=mouseover"))
        end
    elseif action == "target" or action == "focus" or action == "assist" then
        set("unit", entry.arg1)
    elseif action == "click" then
        local target = _G[entry.arg1]
        if type(target) == "table" and target.Click and target.IsForbidden and not target:IsForbidden() then
            set("clickbutton", target)
        else
            set("type", "")
        end
    end
end

local function attributeMap(...)
    local attributes = {}
    for i = 1, select("#", ...) do
        for _, entry in pairs(select(i, ...)) do
            addBinding(attributes, entry)
        end
    end
    return attributes
end

local switchBindings = [[
    local frame = self:GetFrameRef("button")
    if frame and (newstate == "combat" or newstate == "ooc") then
        for i = 1, self:GetAttribute("count") do
            frame:SetAttribute(self:GetAttribute("key"..i), self:GetAttribute(newstate..i))
        end
    end
]]

local function clearBindings(self, frame)
    local active = self.applied[frame]
    if not active then return end
    local driver = active.driver
    if driver then
        UnregisterStateDriver(driver, "clique")
        driver:SetAttribute("frameref-button", nil)
        for i = 1, driver:GetAttribute("count") do
            driver:SetAttribute("key"..i, nil)
            driver:SetAttribute("combat"..i, nil)
            driver:SetAttribute("ooc"..i, nil)
        end
        driver:SetAttribute("count", 0)
        table.insert(self.freeDrivers, driver)
    end
    if canBind(frame) then
        for key in pairs(active.keys) do
            local value = frame:GetAttribute(key)
            if value == active.outside[key] or value == active.during[key] then
                frame:SetAttribute(key, active.original[key])
            end
        end
        if active.down then frame:RegisterForClicks("AnyUp") end
    end
    self.applied[frame] = nil
end

local function applyBindings(self, frame)
    local active = {keys = {}, original = {}, outside = {}, during = {}, down = self.db.char.downClick}
    self.applied[frame] = active
    frame:RegisterForClicks(active.down and "AnyDown" or "AnyUp")
    local combat, ooc = self.combatAttributes, self.oocAttributes
    for key in pairs(combat) do active.keys[key] = true end
    for key in pairs(ooc) do active.keys[key] = true end
    local menu = frame:GetAttribute("*type2")
    if active.down and menu == "menu" then
        active.keys["*type2"] = true
        menu = "togglemenu"
    end

    local count = 0
    for key in pairs(active.keys) do
        local original = frame:GetAttribute(key)
        active.original[key] = original
        local during, outside = combat[key], ooc[key]
        if during == nil then during = original end
        if outside == nil then outside = original end
        if menu == "togglemenu" or menu == "toggleraidmenu" then
            if key:match("type%-?%a*%d+$") then
                if during == "menu" then during = menu end
                if outside == "menu" then outside = menu end
            end
        end
        if type(during) == "table" or type(outside) == "table" then
            during = during or outside
            outside = outside or during
        elseif during ~= outside and frame:IsProtected() then
            if not active.driver then
                active.driver = table.remove(self.freeDrivers) or CreateFrame("Frame", nil, UIParent, "SecureHandlerStateTemplate")
                active.driver:SetAttribute("_onstate-clique", switchBindings)
                SecureHandlerSetFrameRef(active.driver, "button", frame)
            end
            count = count + 1
            active.driver:SetAttribute("key"..count, key)
            active.driver:SetAttribute("combat"..count, during)
            active.driver:SetAttribute("ooc"..count, outside)
        end
        active.during[key], active.outside[key] = during, outside
        frame:SetAttribute(key, outside)
    end
    local phase = frame:GetAttribute("useOnKeyDown")
    local down = not not active.down
    if phase ~= nil and phase ~= down then
        active.keys.useOnKeyDown = true
        active.original.useOnKeyDown = phase
        active.during.useOnKeyDown, active.outside.useOnKeyDown = down, down
        frame:SetAttribute("useOnKeyDown", down)
    end
    if active.driver then
        active.driver:SetAttribute("count", count)
        RegisterStateDriver(active.driver, "clique", "[combat] combat; ooc")
    end
end

function Clique:RefreshBindings(frame)
    if self.initializing then return end
    if InCombatLockdown() then
        self.pending = true
        return
    end
    if frame then
        clearBindings(self, frame)
        if self.ccframes[frame] and canBind(frame) then applyBindings(self, frame) end
    else
        self.pending = nil
        for button in pairs(self.applied) do clearBindings(self, button) end
        for button in pairs(self.ccframes) do
            if canBind(button) then
                local enabled = not self.profile.blacklist[button:GetName()]
                self.ccframes[button] = enabled
                if enabled then applyBindings(self, button) end
            else
                self.ccframes[button] = nil
            end
        end
    end
    if CliqueTextListFrame and CliqueTextListFrame:IsVisible() then self:TextListScrollUpdate() end
end

function Clique:RegisterFrame(frame)
    if not canBind(frame) then return end
    self.ccframes[frame] = not self.profile.blacklist[frame:GetName()]
    self:RefreshBindings(frame)
    return true
end

function Clique:UnregisterFrame(frame)
    if self.ccframes[frame] == nil then return end
    self.ccframes[frame] = nil
    self.compactFrames[frame] = nil
    self:RefreshBindings(frame)
end

function Clique:PLAYER_REGEN_ENABLED()
    if self.pending then
        self:RefreshBindings()
        self:UpdateTooltip()
    end
    if self.pendingTab then self:LEARNED_SPELL_IN_TAB() end
    if self.pendingProfile then self:RefreshProfileView() end
end

function Clique:UpdateClicks()
    local sets = self.clicksets
    local default, help, harm = sets.default, sets.helpful, sets.harmful
    local ooc = sets.ooc
    local taken = {}
    table.wipe(self.ooc)
    for _, entry in pairs(ooc) do
        taken[string.lower(entry.modifier or "")..entry.button] = true
        table.insert(self.ooc, entry)
    end
    for _, set in ipairs({default, help, harm}) do
        for _, entry in pairs(set) do
            local number = tostring(entry.button):match("%d+$")
            if number and not taken[string.lower(entry.modifier or "")..number] then
                table.insert(self.ooc, entry)
            end
        end
    end
    self.combatAttributes = attributeMap(default, help, harm)
    self.oocAttributes = attributeMap(self.ooc)
    for _, entry in pairs(ooc) do
        if entry.type == "click" then
            local prefix, number = string.lower(entry.modifier or ""), tostring(entry.button)
            local key = prefix.."clickbutton"..number
            local target = self.oocAttributes[key]
            if target and self.combatAttributes[key] and self.combatAttributes[key] ~= target then
                local name = target:GetName()
                if name and name:match("^[%w_]+$") and number:match("^%d+$") then
                    local buttons = {"LeftButton", "RightButton", "MiddleButton"}
                    self.oocAttributes[prefix.."type"..number] = "macro"
                    self.oocAttributes[prefix.."macrotext"..number] = "/click "..name.." "..(buttons[tonumber(number)] or "Button"..number)
                    self.oocAttributes[prefix.."macro"..number] = ""
                    self.oocAttributes[key] = self.combatAttributes[key]
                end
            end
        end
    end
    self:RefreshBindings()
    if not self.pending then self:UpdateTooltip() end
end

function Clique:RefreshProfileView()
    if InCombatLockdown() then
        self.pendingProfile = true
        return
    end
    self.pendingProfile = nil
    if not CliqueFrame then return end
    self.textlistSelected = nil
    self.listSelected = 0
    if self.editEntry or CliqueCustomFrame:IsShown() then
        self:ButtonOnClick(CliqueCustomButtonCancel)
    end
    CliqueFrame.title:SetText("Clique v. " .. Clique.version .. " - " .. tostring(self.profileKey))
    self:DropDown_OnShow(CliqueDropDown)
    self:TextListScrollUpdate()
    if CliqueOptionsFrame:IsVisible() then
        CliqueOptionsFrame:RefreshOptions()
    end
end

function Clique:LoadProfile()
    self:SelectClickSets()
    self:UpdateClicks()
    self:RefreshProfileView()
end

function Clique:DONGLE_PROFILE_CHANGED(event, db, parent, svname, profileKey)
    if db ~= self.db then return end
    if not self.silentProfile then self:PrintF(L.PROFILE_CHANGED, profileKey) end
    self:LoadProfile()
end

function Clique:DONGLE_PROFILE_RESET(event, db, parent, svname, profileKey)
    if db ~= self.db then return end
    self:LoadProfile()
    self:PrintF(L.PROFILE_RESET, profileKey)
end

function Clique:DONGLE_PROFILE_DELETED(event, db, parent, svname, profileKey)
	if db == self.db then
		self:PrintF(L.PROFILE_DELETED, profileKey)

        for k, v in pairs(self.db.char) do
            if type(k) == "string" and k:match("^profile_%d+$") and v == profileKey then
                self.db.char[k] = self.db.keys.profile
            end
        end
		self.textlistSelected = nil
		self:TextListScrollUpdate()
		self:ListScrollUpdate()
	end
end

function Clique:DONGLE_PROFILE_COPIED(event, db)
    if db == self.db then self:LoadProfile() end
end

function Clique:ShowAttributes()
	self:Print("Enabled enhanced debugging.")
	if not self.attributesHooked then
		self.attributesHooked = true
		PlayerFrame:HookScript("OnAttributeChanged", function(...) self:Print(...) end)
	end
	self:UnregisterFrame(PlayerFrame)
	self:RegisterFrame(PlayerFrame)
end

local tt_ooc = {}
local tt_help = {}
local tt_harm = {}
local tt_default = {}

function Clique:UpdateTooltip()
	local ooc = self.ooc
	local default = self.clicksets.default
	local harm = self.clicksets.harmful
	local help = self.clicksets.helpful

	for k,v in pairs(tt_ooc) do tt_ooc[k] = nil end
	for k,v in pairs(tt_help) do tt_help[k] = nil end
	for k,v in pairs(tt_harm) do tt_harm[k] = nil end
	for k,v in pairs(tt_default) do tt_default[k] = nil end

	-- Build the ooc lines, which includes both helpful and harmful
	for k,v in pairs(ooc) do
		local button = self:GetButtonText(v.button)
		local mod = string.format("%s%s", v.modifier or "", button)
		local action = string.format("%s (%s)", self:GetBindingArguments(v) or "", v.type)
		table.insert(tt_ooc, {mod = mod, action = action})
	end

	-- Build the default lines
	for k,v in pairs(default) do
		local button = self:GetButtonText(v.button)
		local mod = string.format("%s%s", v.modifier or "", button)
		local action = string.format("%s (%s)", self:GetBindingArguments(v) or "", v.type)
		table.insert(tt_default, {mod = mod, action = action})
	end

	-- Build the harm lines
	for k,v in pairs(harm) do
		local button = self:GetButtonText(v.button)
		local mod = string.format("%s%s", v.modifier or "", button)
		local action = string.format("%s (%s)", self:GetBindingArguments(v) or "", v.type)
		table.insert(tt_harm, {mod = mod, action = action})
	end

	-- Build the help lines
	for k,v in pairs(help) do
		local button = self:GetButtonText(v.button)
		local mod = string.format("%s%s", v.modifier or "", button)
		local action = string.format("%s (%s)", self:GetBindingArguments(v) or "", v.type)
		table.insert(tt_help, {mod = mod, action = action})
	end

	local function sort(a,b)
		return a.mod < b.mod
	end

	table.sort(tt_ooc, sort)
	table.sort(tt_default, sort)
	table.sort(tt_harm, sort)
	table.sort(tt_help, sort)
end

function Clique:AddTooltipLines()
	if not self.profile.tooltips then return end

	local frame = GetMouseFocus()
	if not frame then return end
    while frame and not self.ccframes[frame] do
        if frame:IsForbidden() then return end
        frame = frame:GetParent()
    end
    if not frame then return end

	-- Add a buffer line
	GameTooltip:AddLine(" ")
	if InCombatLockdown() then
		if #tt_default ~= 0 then
			GameTooltip:AddLine(L.CLICKSET_DEFAULT)
			for k,v in ipairs(tt_default) do
				GameTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
			end
		end

		if #tt_help ~= 0 and not UnitCanAttack("player", "mouseover") then
			GameTooltip:AddLine(L.CLICKSET_HELPFUL)
			for k,v in ipairs(tt_help) do
				GameTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
			end
		end

		if #tt_harm ~= 0 and UnitCanAttack("player", "mouseover") then
			GameTooltip:AddLine(L.CLICKSET_HARMFUL)
			for k,v in ipairs(tt_harm) do
				GameTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
			end
		end
	else
		if #tt_ooc ~= 0 then
			GameTooltip:AddLine(L.CLICKSET_OOC)
			for k,v in ipairs(tt_ooc) do
				GameTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
			end
		end
	end
end

function Clique:ToggleTooltip()
	self.profile.tooltips = not self.profile.tooltips
	self:PrintF("Listing of bindings in tooltips has been %s",
	self.profile.tooltips and "Enabled" or "Disabled")
end

function Clique:ShowBindings()
	if not CliqueTooltip then
		CliqueTooltip = CreateFrame("GameTooltip", "CliqueTooltip", UIParent, "GameTooltipTemplate")
		CliqueTooltip:SetPoint("CENTER", 0, 0)
		CliqueTooltip.close = CreateFrame("Button", nil, CliqueTooltip)
		CliqueTooltip.close:SetHeight(32)
		CliqueTooltip.close:SetWidth(32)
		CliqueTooltip.close:SetPoint("TOPRIGHT", 1, 0)
		CliqueTooltip.close:SetScript("OnClick", function()
			CliqueTooltip:Hide()
		end)
		CliqueTooltip.close:SetNormalTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Up")
		CliqueTooltip.close:SetPushedTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Down")
		CliqueTooltip.close:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight")

		CliqueTooltip:EnableMouse()
		CliqueTooltip:SetMovable()
		CliqueTooltip:SetPadding(16)
		CliqueTooltip:SetBackdropBorderColor(TOOLTIP_DEFAULT_COLOR.r, TOOLTIP_DEFAULT_COLOR.g, TOOLTIP_DEFAULT_COLOR.b);
		CliqueTooltip:SetBackdropColor(TOOLTIP_DEFAULT_BACKGROUND_COLOR.r, TOOLTIP_DEFAULT_BACKGROUND_COLOR.g, TOOLTIP_DEFAULT_BACKGROUND_COLOR.b);

		CliqueTooltip:RegisterForDrag("LeftButton")
		CliqueTooltip:SetScript("OnDragStart", function(self)
			self:StartMoving()
		end)
		CliqueTooltip:SetScript("OnDragStop", function(self)
			self:StopMovingOrSizing()
			ValidateFramePosition(self)
		end)
		CliqueTooltip:SetOwner(UIParent, "ANCHOR_PRESERVE")
	end

	if not CliqueTooltip:IsShown() then
		CliqueTooltip:SetOwner(UIParent, "ANCHOR_PRESERVE")
	end

	-- Actually fill it with the bindings
	CliqueTooltip:SetText(L.CLIQUE_BINDINGS)

	if #tt_default > 0 then
		CliqueTooltip:AddLine(" ")
		CliqueTooltip:AddLine(L.CLICKSET_DEFAULT)
		for k,v in ipairs(tt_default) do
			CliqueTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
		end
	end

	if #tt_help > 0 then
		CliqueTooltip:AddLine(" ")
		CliqueTooltip:AddLine(L.CLICKSET_HELPFUL)
		for k,v in ipairs(tt_help) do
			CliqueTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
		end
	end

	if #tt_harm > 0 then
		CliqueTooltip:AddLine(" ")
		CliqueTooltip:AddLine(L.CLICKSET_HARMFUL)
		for k,v in ipairs(tt_harm) do
			CliqueTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
		end
	end

	if #tt_ooc > 0 then
		CliqueTooltip:AddLine(" ")
		CliqueTooltip:AddLine(L.CLICKSET_OOC)
		for k,v in ipairs(tt_ooc) do
			CliqueTooltip:AddDoubleLine(v.mod, v.action, 1, 1, 1, 1, 1, 1)
		end
	end

    if self.profile.clicksetConflicts then
        CliqueTooltip:AddLine(" ")
        CliqueTooltip:AddLine(L.CLICKSET_CONFLICTS)
        for _, conflict in ipairs(self.profile.clicksetConflicts) do
            local entry = conflict.binding
            if type(entry) == "table" and type(entry.type) == "string" then
                local label = self:GetClickSetLabel(conflict.set) or conflict.source
                local key = tostring(entry.modifier or "")..self:GetButtonText(tostring(entry.button or ""))
                local name = self:GetBindingArguments(entry)
                CliqueTooltip:AddDoubleLine(label.."  "..key, tostring(name or "").." ("..entry.type..")", 1, 1, 1, 1, 1, 1)
            end
        end
    end
    CliqueTooltip:Show()
end

function Clique:PLAYER_TALENT_UPDATE()
    self.numTalentGroups = C_Talent.GetNumTalentGroups() or 0
    local group = C_Talent.GetActiveTalentGroup()
    if self.bookGroup ~= group then
        self.bookGroup = group
        if not self.initializing then self:IdentifyBookSpells() end
    end
    if not self.db.char.switchSpec or not group or group < 1 or group > self.numTalentGroups then
        self.talentGroup = nil
        return
    end
    if self.talentGroup == group then return end
    self.talentGroup = group
    local key = "profile_"..group
    if not self.db.char[key] then self.db.char[key] = self.db.keys.profile end
    if self.db.keys.profile ~= self.db.char[key] then
        if not self.silentProfile then self:Print(L.TALENT_SWITCH) end
        self.db:SetProfile(self.db.char[key])
    end
end

function Clique:SetClickType()
    self:RefreshBindings()
end

function Clique:EnableArenaFrames()
    local arenaFrames = {
        ArenaEnemyFrame1,
        ArenaEnemyFrame2,
        ArenaEnemyFrame3,
        ArenaEnemyFrame4,
        ArenaEnemyFrame5,
    }

    for idx,frame in pairs(arenaFrames) do
        ClickCastFrames[frame] = true
    end
end

function Clique:ADDON_LOADED(event, addon)
    if addon == "Blizzard_ArenaUI" then
        self:EnableArenaFrames()
    end
end
