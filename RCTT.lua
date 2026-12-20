-- RCTT (Right Click to Target and Trade): "Target" and "Trade" in the right-click menu on a name in chat.
--
-- Targeting is protected, so an ordinary menu button can't do it. The menu gets normal
-- "Target"/"Trade" entries, and an invisible secure button (SecureActionButtonTemplate,
-- running a /targetexact macro) is laid exactly over each entry, so the click lands on
-- the secure button. Same trick Spy uses for its target rows. Out of combat only.

local ADDON = "RCTT"
local MENUS = { "FRIEND", "CHAT_ROSTER", "COMMUNITIES_GUILD_MEMBER", "COMMUNITIES_WOW_MEMBER" }

local debugLog = {}
local function note(msg)
	table.insert(debugLog, 1, date("%H:%M:%S ") .. msg)
	debugLog[12] = nil
end

local function report(where, err)
	note(where .. " error: " .. tostring(err))
	DEFAULT_CHAT_FRAME:AddMessage("|cffff6060RCTT|r " .. where .. ": " .. tostring(err))
end

-- Forever names are "First Surname"; for other players the client may hand the surname
-- where the realm would be ("First-Surname"). Try the forms Spy found to work, each only
-- while nothing is targeted yet.
local function targetMacro(name)
	local first, second = name:match("^([^%-]+)%-(.+)$")
	if not first then
		first, second = name:match("^(%S+)%s+(.+)$")
	end
	if not first then
		return "/cleartarget\n/targetexact " .. name
	end
	return table.concat({
		"/cleartarget",
		"/targetexact " .. first .. " " .. second,
		"/targetexact [noexists] " .. first .. "-" .. second,
		"/targetexact [noexists] " .. first,
		"/target [noexists] " .. first .. " " .. second,
	}, "\n")
end

local function closeMenus()
	if Menu and Menu.GetManager then
		local manager = Menu.GetManager()
		if manager and manager.CloseMenus then
			pcall(manager.CloseMenus, manager)
		end
	end
end

-- Secure overlay buttons ------------------------------------------------------------

local overlays = {}

local function actsOnThisEdge(down)
	local ok, onDown = pcall(C_CVar.GetCVarBool, "ActionButtonUseKeyDown")
	return (down and true or false) == ((ok and onDown) and true or false)
end

local function postClick(self, mouse, down)
	if mouse ~= "LeftButton" or not actsOnThisEdge(down) then
		return
	end
	local ok, err = pcall(function()
		local got = UnitExists("target") and UnitName("target") or "nothing"
		note(("%s %s -> target is %s"):format(self.action, tostring(self.playerName), tostring(got)))
		if self.action == "Trade" then
			if UnitExists("target") and UnitIsPlayer("target") and not UnitIsUnit("target", "player") then
				InitiateTrade("target")
			else
				DEFAULT_CHAT_FRAME:AddMessage("|cffffd200RCTT|r couldn't find " .. tostring(self.playerName) .. " nearby to trade.")
			end
		elseif not UnitExists("target") then
			DEFAULT_CHAT_FRAME:AddMessage("|cffffd200RCTT|r couldn't find " .. tostring(self.playerName) .. " nearby.")
		end
	end)
	if not ok then
		report("click", err)
	end
	C_Timer.After(0, closeMenus)
end

local function hideOverlay(b)
	if b:IsShown() and not InCombatLockdown() then
		b:Hide()
	end
	b.entry = nil
end

local function getOverlay(action)
	if overlays[action] or InCombatLockdown() then
		return overlays[action]
	end
	local b = CreateFrame("Button", ADDON .. action .. "Button", UIParent, "SecureActionButtonTemplate")
	b.action = action
	b:RegisterForClicks("LeftButtonDown", "LeftButtonUp")
	b:SetAttribute("type1", "macro")
	b:SetFrameStrata("TOOLTIP")
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.15)
	b:SetScript("PostClick", postClick)
	-- Follow the menu entry it covers; go away when the menu closes.
	b:SetScript("OnUpdate", function(self)
		local entry = self.entry
		if not entry or not entry:IsVisible() then
			hideOverlay(self)
		end
	end)
	b:Hide()
	overlays[action] = b
	return b
end

local function placeOverlay(action, entry, name)
	if InCombatLockdown() then
		return
	end
	local b = getOverlay(action)
	if not b then
		return
	end
	local left, bottom, width, height = entry:GetRect()
	if not (left and bottom and width and height) or width <= 0 then
		hideOverlay(b)
		return
	end
	local factor = (entry:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
	b:SetAttribute("macrotext", targetMacro(name))
	b.playerName = name
	b.entry = entry
	b:ClearAllPoints()
	b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * factor, bottom * factor)
	b:SetSize(width * factor, height * factor)
	b:Show()
end

-- Hide before combat locks secure frames.
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:SetScript("OnEvent", function()
	for _, b in pairs(overlays) do
		hideOverlay(b)
	end
end)

-- Menu entries ------------------------------------------------------------------------

local function playerName(contextData)
	if type(contextData) ~= "table" then
		return nil
	end
	local name = contextData.name
	if type(name) ~= "string" or name == "" then
		return nil
	end
	local server = contextData.server
	if type(server) == "string" and server ~= "" and not name:find("-", 1, true) then
		name = name .. "-" .. server
	end
	return name
end

local function addEntry(description, action, name)
	local entry = description:CreateButton(action, function()
		-- Only reached if the overlay wasn't there (e.g. menu opened in combat).
		DEFAULT_CHAT_FRAME:AddMessage("|cffffd200RCTT|r " .. action .. " only works out of combat.")
	end)
	entry:AddInitializer(function(frame)
		C_Timer.After(0, function()
			local ok, err = pcall(placeOverlay, action, frame, name)
			if not ok then
				report("place " .. action, err)
			end
		end)
	end)
end

local function modify(which)
	return function(owner, description, contextData)
		local ok, err = pcall(function()
			local name = playerName(contextData)
			note(("menu %s opened, name=%s"):format(which, tostring(name)))
			if not name or InCombatLockdown() then
				return
			end
			if UnitName("player") == name then
				return
			end
			description:CreateDivider()
			addEntry(description, "Target", name)
			addEntry(description, "Trade", name)
		end)
		if not ok then
			report("menu " .. which, err)
		end
	end
end

if Menu and Menu.ModifyMenu then
	for _, which in ipairs(MENUS) do
		local ok, err = pcall(Menu.ModifyMenu, "MENU_UNIT_" .. which, modify(which))
		if not ok then
			note("ModifyMenu " .. which .. " failed: " .. tostring(err))
		end
	end
else
	note("no Menu.ModifyMenu in this client")
end

SLASH_RCTT1 = "/rctt"
SlashCmdList.RCTT = function()
	DEFAULT_CHAT_FRAME:AddMessage("|cffffd200RCTT|r recent events:")
	if #debugLog == 0 then
		DEFAULT_CHAT_FRAME:AddMessage("  (none yet: right-click a name in chat first)")
	end
	for _, line in ipairs(debugLog) do
		DEFAULT_CHAT_FRAME:AddMessage("  " .. line)
	end
end
