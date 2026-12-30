--[[--------------------------------------------------------------------------
--  TomTom by Cladhaire <cladhaire@gmail.com>
----------------------------------------------------------------------------]]

-- Simple localization table for messages
local L = TomTomLocals
local Astrolabe = DongleStub("TomTom-Astrolabe-0.4")
local ldb = LibStub("LibDataBroker-1.1")

-- Speed up minimap updates
Astrolabe.MinimapUpdateTime = 0.1

-- Create the addon object
TomTom = {
	events = {},
	eventFrame = CreateFrame("Frame"),
	RegisterEvent = function(self, event, method)
		self.eventFrame:RegisterEvent(event)
		self.events[event] = method or event
	end,
	UnregisterEvent = function(self, event)
		self.eventFrame:UnregisterEvent(event)
		self.events[event] = nil
	end,
	version = GetAddOnMetadata("TomTom", "Version")
}

if TomTom.version == "wowi:revision" then TomTom.version = "SVN" end

TomTom.eventFrame:SetScript("OnEvent", function(self, event, ...)
	local method = TomTom.events[event]
	if method and TomTom[method] then
		TomTom[method](TomTom, event, ...)
	end
end)

TomTom:RegisterEvent("ADDON_LOADED")

-- Local definitions
local GetCurrentCursorPosition
local WorldMap_OnUpdate
local Block_OnClick,Block_OnUpdate,BlockOnEnter,BlockOnLeave
local Block_OnDragStart,Block_OnDragStop
local callbackTbl
local RoundCoords

local waypoints = {}

function TomTom:ADDON_LOADED(event, addon)
	if addon == "TomTom" then
		self:UnregisterEvent("ADDON_LOADED")
		self.defaults = {
			profile = {
				general = {
					confirmremoveall = true,
					announce = false,
					corpse_arrow = true,
				},
				block = {
					enable = true,
					accuracy = 2,
					bordercolor = {1, 0.8, 0, 0.8},
					bgcolor = {0, 0, 0, 0.4},
					lock = false,
					height = 30,
					width = 100,
					fontsize = 12,
				},
				mapcoords = {
					playerenable = true,
					playeraccuracy = 2,
					cursorenable = true,
					cursoraccuracy = 2,
				},
				arrow = {
					enable = true,
					goodcolor = {0, 1, 0},
					badcolor = {1, 0, 0},
					middlecolor = {1, 1, 0},
					arrival = 15,
					lock = false,
					noclick = false,
					showtta = true,
					autoqueue = true,
					menu = true,
					scale = 1.0,
					alpha = 1.0,
					title_width = 0,
					title_height = 0,
					title_scale = 1,
					title_alpha = 1,
					setclosest = true,
                    enablePing = false,
				},
				minimap = {
					enable = true,
					otherzone = true,
					tooltip = true,
					menu = true,
				},
				worldmap = {
					enable = true,
					tooltip = true,
					otherzone = true,
					clickcreate = true,
					menu = true,
					create_modifier = "C",
				},
				comm = {
					enable = true,
					prompt = false,
				},
				persistence = {
					cleardistance = 10,
					savewaypoints = true,
				},
				feeds = {
					coords = false,
					coords_throttle = 0.3,
					coords_accuracy = 2,
					arrow = false,
					arrow_throttle = 0.1,
				},
                poi = {
                    enable = true,
                    modifier = "C",
                    setClosest = false,
                },
			},
		}

		self.waydefaults = {
			profile = {
				["*"] = {},
			},
		}

		self.db = LibStub("AceDB-3.0"):New("TomTomDB", self.defaults, "Default")
		self.waydb = LibStub("AceDB-3.0"):New("TomTomWaypoints", self.waydefaults)

		self.db.RegisterCallback(self, "OnProfileChanged", "ReloadOptions")
		self.db.RegisterCallback(self, "OnProfileCopied", "ReloadOptions")
		self.db.RegisterCallback(self, "OnProfileReset", "ReloadOptions")
		self.waydb.RegisterCallback(self, "OnProfileChanged", "ReloadWaypoints")
		self.waydb.RegisterCallback(self, "OnProfileCopied", "ReloadWaypoints")
		self.waydb.RegisterCallback(self, "OnProfileReset", "ReloadWaypoints")

		self.tooltip = TomTomTooltip
        self.tooltip:SetFrameStrata("DIALOG")

		self.dropdown = CreateFrame("Frame", "TomTomDropdown", nil, "UIDropDownMenuTemplate")

		self.waypoints = waypoints
		self.waypointprofile = self.waydb.profile

		self:RegisterEvent("PLAYER_ENTERING_WORLD", "ZoneChanged")
		self:RegisterEvent("ZONE_CHANGED_NEW_AREA", "ZoneChanged")
		self:RegisterEvent("ZONE_CHANGED", "ZoneChanged")
		self:RegisterEvent("ZONE_CHANGED_INDOORS", "ZoneChanged")
		if RegisterAddonMessagePrefix then RegisterAddonMessagePrefix("TOMTOM2") end
		self:RegisterEvent("CHAT_MSG_ADDON")

		self:ReloadOptions()
		self:ReloadWaypoints()

		if self.db.profile.feeds.coords then
			-- Create a data feed for coordinates
			local feed_coords = ldb:NewDataObject("TomTom_Coords", {
				type = "data source",
				icon = "Interface\\Icons\\INV_Misc_Map_01",
				text = "",
			})

			local coordFeedFrame = CreateFrame("Frame")
			local throttle, counter = self.db.profile.feeds.coords_throttle, 0

			function TomTom:UpdateCoordFeedThrottle()
				throttle = self.db.profile.feeds.coords_throttle
			end

			coordFeedFrame:SetScript("OnUpdate", function(self, elapsed)
				counter = counter + elapsed
				if counter < throttle then
					return 
				end
				
				counter = 0
				local c,z,x,y = Astrolabe:GetCurrentPlayerPosition()
				local opt = TomTom.db.profile

				feed_coords.text = x and y and RoundCoords(x, y, opt.feeds.coords_accuracy) or "---"
			end)
		end
	end
end

function TomTom:ReloadOptions()
	-- This handles the reloading of all options
	self.profile = self.db.profile

	self:ShowHideWorldCoords()
	self:ShowHideCoordBlock()
	self:ShowHideCrazyArrow()
	self:EnableDisablePOIIntegration()
	self:RefreshCorpseArrow()
	self:RefreshWaypoints()
end

local restoring = {}

local function rememberEntry(data, zone, entry)
	data.savedEntries = data.savedEntries or {}
	local keys = data.savedEntries[zone] or {}
	data.savedEntries[zone] = keys
	keys[entry] = true
end

function TomTom:ReloadWaypoints()
	StaticPopup_Hide("TOMTOM_REMOVE_ALL_CONFIRM")
	if self.dropdown then
		self.dropdown.uid = nil
		if UIDROPDOWNMENU_OPEN_MENU == self.dropdown then CloseDropDownMenus() end
	end
	for uid in pairs(waypoints) do
		if type(uid) == "number" then self:ClearWaypoint(uid) end
	end
	waypoints = {}
	self.waypoints = waypoints
	self.waypointprofile = self.waydb.profile
	for zone, data in pairs(self.waypointprofile) do
		local c, z = self:GetCZ(zone)
		if c and z and type(data) == "table" then
			for _, waypoint in ipairs(data) do
				if type(waypoint) == "string" then
					local coord, title = waypoint:match("^(%d+):(.*)$")
					local x, y = self:GetXY(coord)
					if x and y then
						if not title:match("[^ \t\r\n]") then title = nil end
						local uid = self:AddZWaypoint(c, z, x*100, y*100, title, restoring, nil, nil, nil, true)
						if uid then rememberEntry(waypoints[uid], zone, waypoint) end
					end
				end
			end
		end
	end
	if self.RefreshQuestWaypoint then self:RefreshQuestWaypoint(true) end
	if self.RefreshCorpseArrow then self:RefreshCorpseArrow() end
end

function TomTom:ZoneChanged()
	self:ShowHideCoordBlock()
	self:ShowHideWorldCoords()
	self:RefreshWaypoints()
	self:ShowHideCrazyArrow()
end

local function worldCoords(frame)
	local options = TomTom.profile.mapcoords
	frame.Player:SetShown(options.playerenable)
	frame.Cursor:SetShown(options.cursorenable)
	frame:SetShown(options.playerenable or options.cursorenable)
end

function TomTom:ShowHideWorldCoords()
	local map = WorldMapFrame
	if not map or not map.ScrollContainer or not map.GetCanvas or not map:GetCanvas() then
		self:RegisterEvent("ADDON_LOADED", "WorldMapLoaded")
		return
	end
	if self.worldMap ~= map then
		self.worldMap = map
		self:AttachMap(map)
		self:AttachWorldPins(map)
		local frame = CreateFrame("Frame", nil, map)
		frame:SetSize(1, 1)
		frame:SetPoint("TOP", map.ScrollContainer, "TOP", 0, -10)
		frame:SetFrameLevel(map.ScrollContainer:GetFrameLevel() + 30)
		frame.Player = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		frame.Cursor = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		frame.Player:SetPoint("RIGHT", frame, "CENTER", -10, 0)
		frame.Cursor:SetPoint("LEFT", frame, "CENTER", 10, 0)
		frame:SetScript("OnUpdate", WorldMap_OnUpdate)
		self.worldCoords = frame
	end
	worldCoords(self.worldCoords)
end

function TomTom:WorldMapLoaded()
	if WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.GetCanvas and WorldMapFrame:GetCanvas() then
		self:UnregisterEvent("ADDON_LOADED")
		self:ShowHideWorldCoords()
	end
end

function TomTom:ShowHideCoordBlock()
	-- Bail out if we're not supposed to be showing this frame
	if self.profile.block.enable then
		-- Create the frame if it doesn't exist
		if not TomTomBlock then
			-- Create the coordinate display
			TomTomBlock = CreateFrame("Button", "TomTomBlock", UIParent)
			TomTomBlock:SetWidth(120)
			TomTomBlock:SetHeight(32)
			TomTomBlock:SetToplevel(1)
			TomTomBlock:SetFrameStrata("LOW")
			TomTomBlock:SetMovable(true)
			TomTomBlock:EnableMouse(true)
			TomTomBlock:SetClampedToScreen(true)
			TomTomBlock:RegisterForDrag("LeftButton")
			TomTomBlock:RegisterForClicks("RightButtonUp")
			TomTomBlock:SetPoint("TOP", Minimap, "BOTTOM", -20, -10)

			TomTomBlock.Text = TomTomBlock:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			TomTomBlock.Text:SetJustifyH("CENTER")
			TomTomBlock.Text:SetPoint("CENTER", 0, 0)

			TomTomBlock:SetBackdrop({
				bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
				edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
				edgeSize = 16,
				insets = {left = 4, right = 4, top = 4, bottom = 4},
			})
			TomTomBlock:SetBackdropColor(0,0,0,0.4)
			TomTomBlock:SetBackdropBorderColor(1,0.8,0,0.8)

			-- Set behavior scripts
			TomTomBlock:SetScript("OnUpdate", Block_OnUpdate)
			TomTomBlock:SetScript("OnClick", Block_OnClick)
			TomTomBlock:SetScript("OnEnter", Block_OnEnter)
			TomTomBlock:SetScript("OnLeave", Block_OnLeave)
			TomTomBlock:SetScript("OnDragStop", Block_OnDragStop)
			TomTomBlock:SetScript("OnDragStart", Block_OnDragStart)
		end
		-- Show the frame
		TomTomBlock:Show()

		local opt = self.profile.block

		-- Update the backdrop color, and border color
		TomTomBlock:SetBackdropColor(unpack(opt.bgcolor))
		TomTomBlock:SetBackdropBorderColor(unpack(opt.bordercolor))

		-- Update the height and width
		TomTomBlock:SetHeight(opt.height)
		TomTomBlock:SetWidth(opt.width)

		-- Update the font size
		local font,height = TomTomBlock.Text:GetFont()
		TomTomBlock.Text:SetFont(font, opt.fontsize, select(3, TomTomBlock.Text:GetFont()))

	elseif TomTomBlock then
		TomTomBlock:Hide()
	end
end

-- Hook the WorldMap OnClick
local world_click_verify = {
	["A"] = function() return IsAltKeyDown() end,
	["C"] = function() return IsControlKeyDown() end,
	["S"] = function() return IsShiftKeyDown() end,
}

function TomTom:ModifierDown(modifier)
	if not modifier or not modifier:match("^[ACS]+$") then return false end
	for key, fn in pairs(world_click_verify) do
		if (not not modifier:find(key, 1, true)) ~= (not not fn()) then return false end
	end
	return true
end

local function placeWaypoint(map, button, x, y)
	local opt = TomTom.profile.worldmap
	if button ~= "RightButton" or not opt.clickcreate or not TomTom:ModifierDown(opt.create_modifier) then return false end
	local area = Astrolabe:GetMapByID(map:GetMapID())
	if not area or not x or not y then return false end
	return TomTom:AddZWaypoint(area.c, area.z, x*100, y*100) ~= nil
end

function TomTom:AttachMap(map)
	if map.AddCanvasClickHandler then
		map:AddCanvasClickHandler(placeWaypoint, 95)
	else
		local start
		map.ScrollContainer:HookScript("OnMouseDown", function(_, button)
			start = nil
			if button == "RightButton" then
				local x, y = GetCurrentCursorPosition()
				if x and y then start = {id = map:GetMapID(), x = x, y = y} end
			end
		end)
		map.ScrollContainer:HookScript("OnMouseUp", function(_, button)
			local clicked = start
			start = nil
			if clicked and clicked.id == map:GetMapID() then
				local x, y = GetCurrentCursorPosition()
				if x and y and math.abs(clicked.x - x) < 0.003 and math.abs(clicked.y - y) < 0.003 then
					placeWaypoint(map, button, x, y)
				end
			end
		end)
	end
	self:AttachQuestPins(map)
end

--  Dropdown menu code
-------------------------------------------------------------------]]--

function TomTom:RequestRemoveAll()
	if not self.profile.general.confirmremoveall then
		self.waydb:ResetProfile()
		return
	end
	local request = {list = waypoints, settings = self.waydb.profile, entries = {}}
	for uid, data in pairs(waypoints) do
		if type(uid) == "number" then request.entries[uid] = data end
	end
	StaticPopup_Show("TOMTOM_REMOVE_ALL_CONFIRM", nil, nil, request)
end

StaticPopupDialogs["TOMTOM_REMOVE_ALL_CONFIRM"] = {
	text = L["Are you sure you would like to remove ALL TomTom waypoints?"],
	button1 = L["Yes"],
	button2 = L["No"],
	OnAccept = function(_, request)
		if not request or request.list ~= waypoints or request.settings ~= TomTom.waydb.profile then return end
		for uid, data in pairs(waypoints) do
			if type(uid) == "number" and request.entries[uid] ~= data then return end
		end
		for uid, data in pairs(request.entries) do
			if waypoints[uid] ~= data then return end
		end
		TomTom.waydb:ResetProfile()
	end,
	timeout = 30,
	whileDead = 1,
	hideOnEscape = 1,
}

local dropdown_info = {
	-- Define level one elements here
	[1] = {
		{ -- Title
			text = L["Waypoint Options"],
			isTitle = 1,
		},
		{
			-- set as crazy arrow
			text = L["Set as waypoint arrow"],
			func = function()
				local uid = TomTom.dropdown.uid
				local data = waypoints[uid]
				if not data then return end
				TomTom:SetCrazyArrow(uid, TomTom.profile.arrow.arrival, data.title or L["TomTom waypoint"])
			end,
		},
		{
			-- Send waypoint
			text = L["Send waypoint to"],
			hasArrow = true,
			value = "send",
		},
		{ -- Remove waypoint
			text = L["Remove waypoint"],
			func = function()
				local uid = TomTom.dropdown.uid
				local data = waypoints[uid]
				TomTom:RemoveWaypoint(uid)
				--TomTom:PrintF("Removing waypoint %0.2f, %0.2f in %s", data.x, data.y, data.zone) 
			end,
		},
		{ -- Remove all waypoints from this zone
			text = L["Remove all waypoints from this zone"],
			func = function()
				local uid = TomTom.dropdown.uid
				local data = waypoints[uid]
				if not data then return end
				for uid in pairs(waypoints[data.zone]) do
					TomTom:RemoveWaypoint(uid)
				end
			end,
		},
		{ -- Remove ALL waypoints
			text = L["Remove all waypoints"],
			func = function()
				if waypoints[TomTom.dropdown.uid] then TomTom:RequestRemoveAll() end
			end,
		},
		{ -- Save this waypoint
			text = L["Save this waypoint between sessions"],
			checked = function()
				return TomTom:UIDIsSaved(TomTom.dropdown.uid)
			end,
			func = function()
				local uid = TomTom.dropdown.uid
				TomTom:SetWaypointSaved(uid, not TomTom:UIDIsSaved(uid))
			end,
		},
	},
	[2] = {
		send = {
			{
				-- Title
				text = L["Waypoint communication"],
				isTitle = true,
			},
			{
				-- Party
				text = L["Send to party"],
				func = function()
					TomTom:SendWaypoint(TomTom.dropdown.uid, "PARTY")
				end
			},
			{
				-- Raid
				text = L["Send to raid"],
				func = function()
					TomTom:SendWaypoint(TomTom.dropdown.uid, "RAID")
				end
			},
			{
				-- Battleground
				text = L["Send to battleground"],
				func = function()
					TomTom:SendWaypoint(TomTom.dropdown.uid, "INSTANCE_CHAT")
				end
			},
			{
				-- Guild
				text = L["Send to guild"],
				func = function()
					TomTom:SendWaypoint(TomTom.dropdown.uid, "GUILD")
				end
			},
		},
	},
}

local function init_dropdown(self, level)
	-- Make sure level is set to 1, if not supplied
	level = level or 1

	-- Get the current level from the info table
	local info = dropdown_info[level]

	-- If a value has been set, try to find it at the current level
	if level > 1 and UIDROPDOWNMENU_MENU_VALUE then
		if info and info[UIDROPDOWNMENU_MENU_VALUE] then
			info = info[UIDROPDOWNMENU_MENU_VALUE]
		end
	end

	-- Add the buttons to the menu
	if not info then return end
	for idx,entry in ipairs(info) do
		if type(entry.checked) == "function" then
			-- Make this button dynamic
			local new = {}
			for k,v in pairs(entry) do new[k] = v end
			new.checked = new.checked()
			entry = new
		else
			entry.checked = nil
		end

		UIDropDownMenu_AddButton(entry, level)
	end
end

function TomTom:InitializeDropdown(uid)
	self.dropdown.uid = uid
	UIDropDownMenu_Initialize(self.dropdown, init_dropdown)
end

function TomTom:UIDIsSaved(uid)
	local data = type(uid) == "number" and waypoints[uid]
	if not data or not data.savedEntries then return false end
	for zone, keys in pairs(data.savedEntries) do
		local list = rawget(self.waypointprofile, zone)
		if type(list) == "table" then
			for _, entry in ipairs(list) do
				if keys[entry] then return true end
			end
		end
	end
	return false
end

function TomTom:SetWaypointSaved(uid, save)
	local data = type(uid) == "number" and waypoints[uid]
	if not data then return end
	if save then
		for other in pairs(waypoints[data.zone]) do
			local point = waypoints[other]
			if point and point.coord == data.coord and point.title == data.title and self:UIDIsSaved(other) then return end
		end
		local list = self.waypointprofile[data.zone]
		if type(list) ~= "table" then return end
		local key = string.format("%d:%s", data.coord, data.title or "")
		rememberEntry(data, data.zone, key)
		if not self:UIDIsSaved(uid) then table.insert(list, key) end
	elseif data.savedEntries then
		for zone, keys in pairs(data.savedEntries) do
			local list = rawget(self.waypointprofile, zone)
			if type(list) == "table" then
				for i = #list, 1, -1 do
					if keys[list[i]] then table.remove(list, i) end
				end
			end
		end
		data.savedEntries = nil
	end
end

local channels = {PARTY = true, RAID = true, INSTANCE_CHAT = true, GUILD = true}
function TomTom:SendWaypoint(uid, channel)
	local data = type(uid) == "number" and waypoints[uid]
	if not data or not channels[channel] or not SendAddonMessage then return end
	if channel == "RAID" and not IsInRaid() or channel == "PARTY" and not IsInGroup()
		or channel == "INSTANCE_CHAT" and not IsInGroup(LE_PARTY_CATEGORY_INSTANCE)
		or channel == "GUILD" and not IsInGuild() then return end
	local msg = string.format("%s:%d:%s", data.zone, data.coord, data.title or "")
	if #msg <= 247 and not msg:find("[%z\001-\031\127|]") then SendAddonMessage("TOMTOM2", msg, channel) end
end

local function acceptWaypoint(request)
	if not request or not TomTom.profile.comm.enable then return end
	local map, x, y = request.area, request.x, request.y
	if TomTom:WaypointExists(map.c, map.z, x, y, request.title) then return end
	if TomTom:AddZWaypoint(map.c, map.z, x, y, request.title, nil, nil, nil, nil, true) then
		ChatFrame1:AddMessage(string.format(L["|cffffff78TomTom|r: Added '%s' (sent from %s) to zone %s"], request.title, request.sender, map.name))
	end
end

StaticPopupDialogs["TOMTOM_RECEIVE_WAYPOINT"] = {
	text = "%s",
	button1 = L["Yes"],
	button2 = L["No"],
	OnAccept = function(self, request) acceptWaypoint(request or self.data) end,
	timeout = 30,
	whileDead = 1,
	hideOnEscape = 1,
}

function TomTom:CHAT_MSG_ADDON(event, prefix, data, channel, sender)
	if prefix ~= "TOMTOM2" or not self.profile.comm.enable or not channels[channel] then return end
	if type(sender) ~= "string" or sender == "" or sender:match("^[^-]+") == UnitName("player") then return end
	if type(data) ~= "string" or #data > 247 or data:find("[%z\001-\031\127|]") then return end
	local zone, coord, title = data:match("^([^:]+):(%d+):(.*)$")
	local area = zone and Astrolabe:GetMapByFile(zone)
	local x, y = self:GetXY(coord)
	if not area or not x or not y then return end
	if not title:match("[^ \t\r\n]") then title = string.format(L["Waypoint from %s"], sender) end
	local request = {area = area, x = x*100, y = y*100, title = title, sender = sender}
	if self.profile.comm.prompt then
		local label = string.format("%s\n%s\n%s (%.2f, %.2f)", string.format(L["Waypoint from %s"], sender), title, area.name, request.x, request.y)
		StaticPopup_Show("TOMTOM_RECEIVE_WAYPOINT", label, nil, request)
	else
		acceptWaypoint(request)
	end
end

--[[-------------------------------------------------------------------
--  Define callback functions 
-------------------------------------------------------------------]]--
local function _minimap_onclick(event, uid, self, button)
	if TomTom.db.profile.minimap.menu then
		TomTom:InitializeDropdown(uid)
		ToggleDropDownMenu(1, nil, TomTom.dropdown, "cursor", 0, 0)
	end
end

local function _world_onclick(event, uid, self, button)
	if TomTom.db.profile.worldmap.menu then
		TomTom:InitializeDropdown(uid)
		ToggleDropDownMenu(1, nil, TomTom.dropdown, "cursor", 0, 0)
	end
end

local function _both_tooltip_show(event, tooltip, uid, dist)
	local data = waypoints[uid]

	if not data then return end
	tooltip:SetText(data.title or L["TomTom waypoint"])
	if dist and tonumber(dist) then
		tooltip:AddLine(string.format(L["%s yards away"], math.floor(dist)), 1, 1, 1)
	else
		tooltip:AddLine(L["Unknown distance"])
	end
	tooltip:AddLine(string.format(L["%s (%.2f, %.2f)"], data.name or data.zone, data.x, data.y), 0.7, 0.7, 0.7)
	tooltip:Show()
end

local function _minimap_tooltip_show(event, tooltip, uid, dist)
	if not TomTom.db.profile.minimap.tooltip then 
		tooltip:Hide()
		return false
	end
	return _both_tooltip_show(event, tooltip, uid, dist)
end

local function _world_tooltip_show(event, tooltip, uid, dist)
	if not TomTom.db.profile.worldmap.tooltip then
		tooltip:Hide()
		return false
	end
	return _both_tooltip_show(event, tooltip, uid, dist)
end

local function _both_tooltip_update(event, tooltip, uid, dist)
	local line = tooltip.lines[2] or _G["TomTomTooltipTextLeft2"]
	if not line then return end
	if dist and tonumber(dist) then
		line:SetFormattedText(L["%s yards away"], math.floor(dist), 1, 1, 1)
	else
		line:SetText(L["Unknown distance"])
	end
end

local function _both_clear_distance(event, uid, range, distance, lastdistance)
	if not UnitOnTaxi("player") then
		TomTom:RemoveWaypoint(uid)
	end
end

local function _both_ping_arrival(event, uid, range, distance, lastdistance)
    if TomTom.profile.arrow.enablePing then
        PlaySoundFile("Interface\\AddOns\\TomTom\\Media\\ping.mp3")
    end
end

function TomTom:RemoveWaypoint(uid)
	if type(uid) ~= "number" then return end
	self:SetWaypointSaved(uid, false)
	self:ClearWaypoint(uid)
end

-- TODO: Make this not suck
function TomTom:AddWaypoint(x, y, desc, persistent, minimap, world, silent)
	if type(desc) == "number" and (persistent == nil or type(persistent) == "table") then
		return self:AddMFWaypoint(x, 0, y, desc, persistent)
	end
	local c, z = Astrolabe:GetCurrentPlayerPosition()
	if not c or not z then return end
	return self:AddZWaypoint(c, z, x, y, desc, persistent, minimap, world, nil, silent)
end

function TomTom:AddZWaypoint(c, z, x, y, desc, persistent, minimap, world, custom_callbacks, silent, crazy, arrivaldistance, cleardistance)
	local area = Astrolabe:GetMap(c, z)
	if not area or type(x) ~= "number" or type(y) ~= "number" then return end
	local coord = self:GetCoord(x / 100, y / 100)
	if not coord or desc and type(desc) ~= "string" then return end
	if desc == "" then desc = nil end
	arrivaldistance = tonumber(arrivaldistance) or self.profile.arrow.arrival
	cleardistance = tonumber(cleardistance) or self.profile.persistence.cleardistance
	local callbacks = custom_callbacks
	if callbacks and type(callbacks) ~= "table" then return end
	if not callbacks then
		callbacks = {
			minimap = {
				onclick = _minimap_onclick,
				tooltip_show = _minimap_tooltip_show,
				tooltip_update = _both_tooltip_update,
			},
			world = {
				onclick = _world_onclick,
				tooltip_show = _world_tooltip_show,
				tooltip_update = _both_tooltip_update,
			},
			distance = {},
		}
		if cleardistance > 0 and cleardistance == arrivaldistance then
			callbacks.distance[cleardistance] = function(...)
				_both_clear_distance(...)
				_both_ping_arrival(...)
			end
		else
			if cleardistance > 0 then callbacks.distance[cleardistance] = _both_clear_distance end
			if arrivaldistance > 0 then callbacks.distance[arrivaldistance] = _both_ping_arrival end
		end
	end


	-- Default values
	if persistent == nil then persistent = self.profile.persistence.savewaypoints end
	if crazy == nil then crazy = self.profile.arrow.autoqueue end

	local zone = area.file

	-- Ensure there isn't already a waypoint at this location
	if waypoints[zone] then
		for uid in pairs(waypoints[zone]) do
			local data = waypoints[uid]
			if data and data.title == desc and data.coord == coord and (data.savedEntries ~= nil) == not not persistent then
				if crazy then self:SetCrazyArrow(uid, arrivaldistance, desc) end
				return uid
			end
		end
	end

	local uid = self:SetWaypoint(c,z,x/100,y/100, callbacks, minimap, world)
	if not uid then return end
	waypoints[uid] = {
		title = desc,
		coord = coord,
		x = x,
		y = y,
		zone = zone,
		name = area.name,
		mapID = area.id,
	}
	if crazy then self:SetCrazyArrow(uid, arrivaldistance, desc) end

	if not waypoints[zone] then
		waypoints[zone] = {}
	end

	waypoints[zone][uid] = true

	if persistent and persistent ~= restoring then self:SetWaypointSaved(uid, true) end

	if not silent and self.profile.general.announce then
		local ctxt = RoundCoords(x/100, y/100, 2)
        local msg = string.format(L["|cffffff78TomTom:|r Added a waypoint (%s%s%s) in %s"], desc and desc or "", desc and " - " or "", ctxt, area.name)
		ChatFrame1:AddMessage(msg)
	end

	return uid
end

function TomTom:WaypointExists(c, z, x, y, desc)
	local zone = self:GetMapFile(c, z)
	if desc == "" then desc = nil end
	if not zone or not waypoints[zone] or type(x) ~= "number" or type(y) ~= "number" then return false end
	local coord = self:GetCoord(x / 100, y / 100)
	for uid in pairs(waypoints[zone]) do
		local data = waypoints[uid]
		if data and data.coord == coord and data.title == desc then return true, uid end
	end
	return false
end

function TomTom:AddMFWaypoint(mapID, mapFloor, x, y, options)
	local map = Astrolabe:GetMapByID(mapID)
	if not map or not self:GetCoord(x, y) then return end
	options = options or {}
	if type(options) ~= "table" then return end
	local persistent = options.persistent
	if options.ephemeral then persistent = false end
	return self:AddZWaypoint(map.c, map.z, x*100, y*100, options.title, persistent, options.minimap,
		options.world, options.callbacks, options.silent, options.crazy, options.arrivaldistance, options.cleardistance)
end

function TomTom:WaypointMFExists(mapID, mapFloor, x, y, desc)
	local map = Astrolabe:GetMapByID(mapID)
	if not map or not self:GetCoord(x, y) then return false end
	return self:WaypointExists(map.c, map.z, x*100, y*100, desc)
end

function TomTom:SetCustomWaypoint(c, z, x, y, callback, minimap, world, silent)
	return self:AddZWaypoint(c, z, x, y, nil, false, minimap, world, callback, silent)
end

function TomTom:GetMapFile(c, z)
	local area = Astrolabe:GetMap(c, z)
	return area and area.file
end

function TomTom:GetCZ(file)
	local area = Astrolabe:GetMapByFile(file)
	if area then return area.c, area.z end
end

function TomTom:GetCoord(x, y)
	if type(x) ~= "number" or type(y) ~= "number" or not (x >= 0 and x <= 1 and y >= 0 and y <= 1) then return end
	local xi, yi = floor(x * 10000 + 0.5), floor(y * 10000 + 0.5)
	if yi == 10000 then return 100010000 + xi end
	return xi * 10000 + yi
end

function TomTom:GetXY(id)
	id = tonumber(id)
	if not id or id < 0 or id > 100020000 or id ~= floor(id) then return end
	if id >= 100010000 then return (id - 100010000) / 10000, 1 end
	return floor(id / 10000) / 10000, (id % 10000) / 10000
end

do
	function GetCurrentCursorPosition()
		local map = TomTom.worldMap
		if not map or not map.ScrollContainer:IsMouseOver() then return end
		local x, y
		if map.GetNormalizedCursorPosition then
			x, y = map:GetNormalizedCursorPosition()
		elseif map.ScrollContainer.GetNormalizedCursorPosition then
			x, y = map.ScrollContainer:GetNormalizedCursorPosition()
		end
		if x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then return x, y end
	end

	local coord_fmt = "%%.%df, %%.%df"
	function RoundCoords(x,y,prec)
		local fmt = coord_fmt:format(prec, prec)
		return fmt:format(x*100, y*100)
	end

	function WorldMap_OnUpdate(self, elapsed)
		self.elapsed = (self.elapsed or 0) + elapsed
		if self.elapsed < 0.05 then return end
		self.elapsed = 0
		local mapID = TomTom.worldMap:GetMapID()
		local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
		local opt = TomTom.profile.mapcoords
		local x, y
		if pos then x, y = pos:GetXY() end
		self.Player:SetText(L["Player Coordinates"] .. ": " .. (x and y and RoundCoords(x, y, opt.playeraccuracy) or "---"))
		x, y = GetCurrentCursorPosition()
		self.Cursor:SetText(L["Cursor Coordinates"] .. ": " .. (x and y and RoundCoords(x, y, opt.cursoraccuracy) or "---"))
	end
end

do 
	function Block_OnUpdate(self, elapsed)
		self.elapsed = (self.elapsed or 0) + elapsed
		if self.elapsed < 0.1 then return end
		self.elapsed = 0
		local c,z,x,y = Astrolabe:GetCurrentPlayerPosition()
		self.Text:SetText(x and y and RoundCoords(x, y, TomTom.profile.block.accuracy) or "---")
	end

	function Block_OnDragStart(self, button, down)
		if not TomTom.db.profile.block.lock then
			self:StartMoving()
		end
	end

	function Block_OnDragStop(self, button, down)
		self:StopMovingOrSizing()
	end

    function Block_OnClick(self, button, down) 
        local c,z,x,y = Astrolabe:GetCurrentPlayerPosition() 
		local area = Astrolabe:GetMap(c, z)
		local zone = area and area.name
		if not zone or not x or not y then return end
        local desc = format("%s: %.2f, %.2f", zone, x*100, y*100) 
        TomTom:AddZWaypoint(c, z, x*100, y*100, desc) 
    end 
end

local function usage()
	ChatFrame1:AddMessage(L["|cffffff78TomTom |r/way |cffffff78Usage:|r"])
	ChatFrame1:AddMessage(L["|cffffff78/way <x> <y> [desc]|r - Adds a waypoint at x,y with descrtiption desc"])
	ChatFrame1:AddMessage(L["|cffffff78/way <zone> <x> <y> [desc]|r - Adds a waypoint at x,y in zone with description desc"])
	ChatFrame1:AddMessage(L["|cffffff78/way #<mapID> <x> <y> [desc]|r - Add a waypoint by map ID"])
	ChatFrame1:AddMessage(L["|cffffff78/way reset all|r - Resets all waypoints"])
	ChatFrame1:AddMessage(L["|cffffff78/way reset <zone>|r - Resets all waypoints in zone"])
end

local utf8lower = utf8 and utf8.lower or strlower or string.lower

local function zoneKey(name)
	return (utf8lower(name):gsub("[^%w\128-\255]", ""))
end

local function findZone(name)
	local key = zoneKey(name)
	local matches, rank = {}, 0
	local id = name:match("^#(%d+)$")
	if id then
		local area = Astrolabe.Maps[tonumber(id)]
		if area then return area end
	elseif key ~= "" then
		for _, area in pairs(Astrolabe.Maps) do
			local zone = zoneKey(area.name)
			local file = zoneKey(area.file)
			local priority
			if zone == key or file == key then
				priority = 2
			elseif area.kind == 3 and zone:find(key, 1, true) then
				priority = 1
			end
			if priority and priority >= rank then
				if priority > rank then matches, rank = {}, priority end
				table.insert(matches, area)
			end
		end
	end
	if #matches == 1 then return matches[1] end
	if #matches > 1 and #matches <= 5 then
		local choices = {}
		for _, area in ipairs(matches) do
			table.insert(choices, area.name .. " (#" .. area.id .. ")")
		end
		table.sort(choices)
		ChatFrame1:AddMessage(string.format(L["Found multiple matches for zone '%s'.  Did you mean: %s"], name, table.concat(choices, ", ")))
	else
		ChatFrame1:AddMessage(string.format(L["Found %d possible matches for zone %s.  Please be more specific"], #matches, name))
	end
end


function TomTom:GetClosestWaypoint()
	local c,z,x,y = Astrolabe:GetCurrentPlayerPosition()
	local zone = TomTom:GetMapFile(c, z)
	local closest_uid = nil
	local closest_dist = nil
	if waypoints[zone] then
		for uid in pairs(waypoints[zone]) do
			local dist,x,y = TomTom:GetDistanceToWaypoint(uid)
			if (dist and closest_dist == nil) or (dist and dist < closest_dist) then
				closest_dist = dist
				closest_uid = uid
			end
		end
	end
	if closest_dist then
		return closest_uid
	end
end

function TomTom:SetClosestWaypoint()
	local uid = self:GetClosestWaypoint()
	if uid then
		local data = waypoints[uid]
		TomTom:SetCrazyArrow(uid, TomTom.profile.arrow.arrival, data.title)
	end
end

SLASH_TOMTOM_CLOSEST_WAYPOINT1 = "/cway"
SLASH_TOMTOM_CLOSEST_WAYPOINT2 = "/closestway"
SlashCmdList["TOMTOM_CLOSEST_WAYPOINT"] = function(msg)
	TomTom:SetClosestWaypoint()
end

SLASH_TOMTOM_WAYBACK1 = "/wayb"
SLASH_TOMTOM_WAYBACK2 = "/wayback"
SlashCmdList["TOMTOM_WAYBACK"] = function(msg)
	local backc,backz,backx,backy = Astrolabe:GetCurrentPlayerPosition()
	if backx and backy then TomTom:AddZWaypoint(backc, backz, backx*100, backy*100, L["Wayback"]) end
end

SLASH_TOMTOM_WAY1 = "/way"
SLASH_TOMTOM_WAY2 = "/tway"
SLASH_TOMTOM_WAY3 = "/tomtomway"
local function coordinate(token)
	if not token then return end
	local value = token:match("^(%d+[.,]?%d*)%%?[,;]?$")
	if value then return tonumber((value:gsub(",", "."))) end
end

SlashCmdList["TOMTOM_WAY"] = function(msg)
	local tokens = {}
	for token in msg:gmatch("[^ \t\r\n]+") do table.insert(tokens, token) end
	if not tokens[1] then return usage() end
	if tokens[1]:lower() == "reset" then
		if not tokens[2] then return usage() end
		if #tokens == 2 and tokens[2]:lower() == "all" then
			TomTom:RequestRemoveAll()
			return
		end
		local area = findZone(table.concat(tokens, " ", 2))
		if not area then return end
		local list = waypoints[area.file]
		if not list or not next(list) then
			ChatFrame1:AddMessage(L["There were no waypoints to remove in %s"]:format(area.name))
			return
		end
		for uid in pairs(list) do TomTom:RemoveWaypoint(uid) end
		return
	end
	local x, y, start, after
	for index, token in ipairs(tokens) do
		x, y = coordinate(token), coordinate(tokens[index+1])
		if x and y then
			start, after = index, index + 2
			break
		end
		local a, b = token:match("^(%d+%.?%d*)[,;](%d+%.?%d*)$")
		if a and b then
			x, y, start, after = tonumber(a), tonumber(b), index, index + 1
			break
		end
	end
	if not start or x > 100 or y > 100 then return usage() end
	local desc = tokens[after] and table.concat(tokens, " ", after)
	if start == 1 then
		TomTom:AddWaypoint(x, y, desc)
	else
		local area = findZone(table.concat(tokens, " ", 1, start-1))
		if area then TomTom:AddZWaypoint(area.c, area.z, x, y, desc) end
	end
end
