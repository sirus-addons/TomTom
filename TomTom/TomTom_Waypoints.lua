--[[--------------------------------------------------------------------------
--  TomTom - A navigational assistant for World of Warcraft
--
--  This file contains the internal implementation of TomTom's waypoints.
--  None of these functions should be called directly by addons if they want
--  the waypoints to obey normal TomTom options and behavior.  In otherwords
--  don't call TomTom:SetWaypoint() or TomTom:ClearWaypoint(), use the public
--  TomTom:AddZWaypoint() and TomTom:RemoveWaypoint() instead.
----------------------------------------------------------------------------]]

-- Import Astrolabe for locations
local Astrolabe = DongleStub("TomTom-Astrolabe-0.4")

-- Create a tooltip to be used when mousing over waypoints
local tooltip = CreateFrame("GameTooltip", "TomTomTooltip", UIParent, "GameTooltipTemplate")
do
	-- Set the the tooltip's lines
	local i = 1
	tooltip.lines = {}
	repeat
		local line = getglobal("TomTomTooltipTextLeft"..i)
		if line then
			tooltip.lines[i] = line
		end
		i = i + 1
	until not line
end

-- Store a reference to the minimap parent
local minimapParent = Minimap

-- Create a local table used as a frame pool
local pool = {}
local all_points = {}

-- Create a mapping from uniqueID to waypoint
local getuid,resolveuid
do
	local uidmap = {}
	local uid = 0
	function getuid(obj)
		-- Ensure the object doesn't already have a uid mapping

		-- Establish the new mapping
		uid = uid + 1

		uidmap[uid] = obj

		return uid
	end

	function resolveuid(uid, remove)
		-- Return the object that corresponds to the UID
		local obj = uidmap[uid]

		if remove then
			uidmap[uid] = nil
		end

		return obj
	end
end

-- Local declarations
local Minimap_OnEnter, Minimap_OnLeave, Minimap_OnClick
local World_OnEnter, World_OnLeave, World_OnClick
local tooltip_uid, tooltip_callbacks

local square_half = math.sqrt(0.5)
local rad_135 = math.rad(135)

local function rotateArrow(self)
	if self.disabled then return end

	local angle = Astrolabe:GetDirectionToIcon(self)
	if not angle then return end
	angle = angle + rad_135

	if GetCVar("rotateMinimap") == "1" then
		--local cring = MiniMapCompassRing:GetFacing()
		local cring = GetPlayerFacing() or 0
		angle = angle - cring
	end

	local sin,cos = math.sin(angle) * square_half, math.cos(angle) * square_half
	self.arrow:SetTexCoord(0.5-sin, 0.5+cos, 0.5+cos, 0.5+sin, 0.5-cos, 0.5-sin, 0.5+sin, 0.5-cos)
end

function TomTom:ReparentMinimap(minimap)
    minimapParent = minimap
    for idx, waypoint in ipairs(all_points) do
        waypoint:SetParent(minimap)
    end
    Astrolabe:CalculateMinimapIconPositions()
end


local overlay, previousMap, previousScale, previousWidth, previousHeight
local active = {}
local tracker = CreateFrame("Frame", nil, UIParent)
tracker:Hide()

local function placeWorld(point)
	local pin = point.worldmap
	if overlay and overlay:IsVisible() and not pin.disabled then
		Astrolabe:PlaceIconOnWorldMap(overlay, pin, point.c, point.z, point.x, point.y)
	else
		pin:Hide()
	end
end

local function refreshOverlay(self, elapsed)
	self.elapsed = (self.elapsed or 0) + (elapsed or 0)
	if elapsed and self.elapsed < 0.05 then return end
	self.elapsed = 0
	local id = WorldMapFrame:GetMapID()
	local scale, width, height = self:GetEffectiveScale(), self:GetWidth(), self:GetHeight()
	if elapsed and previousMap == id and previousScale == scale and previousWidth == width and previousHeight == height then return end
	previousMap, previousScale, previousWidth, previousHeight = id, scale, width, height
	for point in pairs(active) do placeWorld(point) end
end

function TomTom:AttachWorldPins(map)
	if not overlay then
		overlay = CreateFrame("Frame", "TomTomMapOverlay", map:GetCanvas())
		overlay:EnableMouse(false)
		overlay:SetScript("OnUpdate", refreshOverlay)
		overlay:SetScript("OnShow", function(frame) refreshOverlay(frame) end)
	else
		overlay:SetParent(map:GetCanvas())
	end
	overlay:SetAllPoints(map:GetCanvas())
	overlay:SetFrameLevel(map:GetCanvas():GetFrameLevel() + 10)
	for point in pairs(active) do point.worldmap:SetParent(overlay) end
	refreshOverlay(overlay)
end

local function refreshPoint(point, current)
	local minimap, worldmap = point.minimap, point.worldmap
	local mini, world = TomTom.profile.minimap, TomTom.profile.worldmap
	local area = Astrolabe:GetMap(point.c, point.z)
	local same = area and area.id == current
	minimap.disabled = point.hideMini or point.show_minimap == false or not mini.enable or not (mini.otherzone or same)
	worldmap.disabled = point.hideWorld or point.show_world == false or not world.enable or not (world.otherzone or same)
	minimap:EnableMouse(not minimap.disabled)
	if minimap.disabled then
		minimap:Hide()
		minimap.icon:Hide()
		minimap.arrow:Hide()
	end
	placeWorld(point)
end

function TomTom:RefreshWaypoints()
	local current = C_Map.GetBestMapForUnit("player")
	tracker.mapID = current
	for point in pairs(active) do refreshPoint(point, current) end
end

function TomTom:SetWaypoint(c, z, x, y, callbacks, show_minimap, show_world)
	if not Astrolabe:GetMap(c, z) or not self:GetCoord(x, y) then return end
	local point = table.remove(pool)

	if not point then
		point = {}

		local minimap = CreateFrame("Button", nil, minimapParent)
		minimap:SetHeight(20)
		minimap:SetWidth(20)
		minimap:RegisterForClicks("RightButtonUp")

        -- Add to the "All points" table so we can reparent easily
        table.insert(all_points, minimap)

		minimap.icon = minimap:CreateTexture(nil, "BACKGROUND")
		minimap.icon:SetTexture("Interface\\AddOns\\TomTom\\Images\\GoldGreenDot")
		minimap.icon:SetPoint("CENTER", 0, 0)
		minimap.icon:SetHeight(12)
		minimap.icon:SetWidth(12)

		minimap.arrow = minimap:CreateTexture(nil, "BACKGROUND")
		minimap.arrow:SetTexture("Interface\\AddOns\\TomTom\\Images\\MinimapArrow-Green")
		minimap.arrow:SetPoint("CENTER", 0 ,0)
		minimap.arrow:SetHeight(40)
		minimap.arrow:SetWidth(40)
		minimap.arrow:Hide()

		-- Add the behavior scripts 
		minimap:SetScript("OnEnter", Minimap_OnEnter)
		minimap:SetScript("OnLeave", Minimap_OnLeave)
		minimap:SetScript("OnClick", Minimap_OnClick)
		local worldmap = CreateFrame("Button", nil, overlay or UIParent)
		worldmap:Hide()
		worldmap:SetHeight(12)
		worldmap:SetWidth(12)
		worldmap:RegisterForClicks("RightButtonUp")
		worldmap.icon = worldmap:CreateTexture(nil, "ARTWORK")
		worldmap.icon:SetAllPoints()
		worldmap.icon:SetTexture("Interface\\AddOns\\TomTom\\Images\\GoldGreenDot")

		worldmap:SetScript("OnEnter", World_OnEnter)
		worldmap:SetScript("OnLeave", World_OnLeave)
		worldmap:SetScript("OnClick", World_OnClick)

		point.worldmap = worldmap
		point.minimap = minimap
	end

	point.c = c
	point.z = z
	point.x = x
	point.y = y
	point.show_world = show_world
	point.show_minimap = show_minimap
	point.callbacks = callbacks
	point.worldmap.callbacks = callbacks and callbacks.world
	point.minimap.callbacks = callbacks and callbacks.minimap

	-- Process the callbacks table to put distances in a consumable format
	if callbacks and type(callbacks.distance) == "table" then
		point.dlist = {}

		for k,v in pairs(callbacks.distance) do
			if type(k) == "number" and type(v) == "function" then table.insert(point.dlist, k) end
		end

		table.sort(point.dlist)
	end

	-- Link the actual frames back to the waypoint object
	point.minimap.point = point
	point.worldmap.point = point
	point.uid = getuid(point)
	point.hideMini, point.hideWorld, point.lastdist = nil, nil, nil
	point.worldmap:SetParent(overlay or UIParent)
	point.minimap.icon:Hide()
	point.minimap.arrow:Hide()
	active[point] = true
	refreshPoint(point, C_Map.GetBestMapForUnit("player"))
	Astrolabe:PlaceIconOnMinimap(point.minimap, c, z, x, y)
	tracker:Show()
	return point.uid
end

function TomTom:IsValidWaypoint(uid)
	local obj = resolveuid(uid, false)
	return obj and true or false
end

function TomTom:HideWaypoint(uid, minimap, worldmap)
	local point = resolveuid(uid)
	if not point then return end
	if minimap then point.hideMini = true end
	if worldmap then point.hideWorld = true end
	refreshPoint(point, C_Map.GetBestMapForUnit("player"))
end

function TomTom:ShowWaypoint(uid)
	local point = resolveuid(uid)
	if not point then return end
	point.hideMini, point.hideWorld = nil, nil
	refreshPoint(point, C_Map.GetBestMapForUnit("player"))
end

function TomTom:ClearWaypoint(uid)
	if type(uid) ~= "number" then return end
	local data = self.waypoints and self.waypoints[uid]
	if data then
		local zone = self.waypoints[data.zone]
		if zone then zone[uid] = nil end
		self.waypoints[uid] = nil
	end
	local point = resolveuid(uid, true)
	if point then
		active[point] = nil
		if not next(active) then tracker:Hide() end
		if tooltip_uid == uid then Minimap_OnLeave() end
		Astrolabe:RemoveIconFromMinimap(point.minimap)
		point.minimap:Hide()
		point.worldmap:Hide()

		-- Clear our handles to the callback tables
		point.callbacks = nil
		point.minimap.callbacks = nil
		point.worldmap.callbacks = nil

		-- Clear disabled flags
		point.minimap.disabled = nil
		point.worldmap.disabled = nil

		point.dlist = nil
		point.uid = nil
		table.insert(pool, point)
	end
end

function TomTom:GetDistanceToWaypoint(uid)
	local point = resolveuid(uid)
	if point then return Astrolabe:GetDistanceToIcon(point.minimap) end
end

function TomTom:GetDirectionToWaypoint(uid)
	local point = resolveuid(uid)
	return point and Astrolabe:GetDirectionToIcon(point.minimap)
end

do

	local function tooltip_onupdate(self, elapsed)
		if tooltip_callbacks and tooltip_callbacks.tooltip_update then
			local dist,x,y = TomTom:GetDistanceToWaypoint(tooltip_uid)
			tooltip_callbacks.tooltip_update("tooltip_update", tooltip, tooltip_uid, dist)
		end
	end

	function Minimap_OnClick(self, button)
		local data = self.callbacks

		if data and data.onclick then
			data.onclick("onclick", self.point.uid, self, button)
		end
	end

	function Minimap_OnEnter(self, motion)
		local data = self.callbacks

		if data and data.tooltip_show then
			local uid = self.point.uid
			local dist,x,y = TomTom:GetDistanceToWaypoint(uid)

			tooltip_uid = uid
			tooltip_callbacks = data

			-- Parent to UIParent, unless it's hidden
			if UIParent:IsVisible() then
				tooltip:SetParent(UIParent)
			else
				tooltip:SetParent(self)
			end

			tooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")

			if data.tooltip_show("tooltip_show", tooltip, uid, dist) == false then
				Minimap_OnLeave()
				return
			end
			tooltip:Show()

			-- Set the update script if there is one
			if data.tooltip_update then
				tooltip:SetScript("OnUpdate", tooltip_onupdate)
			else
				tooltip:SetScript("OnUpdate", nil)
			end
		end
	end

	function Minimap_OnLeave(self, motion)
		tooltip_uid,tooltip_callbacks = nil,nil
		tooltip:SetScript("OnUpdate", nil)
		tooltip:Hide()
	end

	World_OnEnter = Minimap_OnEnter
	World_OnLeave = Minimap_OnLeave
	World_OnClick = Minimap_OnClick

end

local function updatePoint(point)
	local minimap = point.minimap
	local dist = Astrolabe:GetDistanceToIcon(minimap)
	if not dist or IsInInstance() then
		point.lastdist = nil
		return
	end
	if not minimap.disabled then
		local edge = Astrolabe:IsIconOnEdge(minimap)
		minimap.icon:SetShown(not edge)
		minimap.arrow:SetShown(not not edge)
		if edge then rotateArrow(minimap) end
	end
	local list, last = point.dlist, point.lastdist
	point.lastdist = dist
	if not list or not last then return end
	local uid = point.uid
	for i = #list, 1, -1 do
		local range = list[i]
		if last > range and dist <= range then
			local callback = point.callbacks.distance[range]
			if callback then callback("distance", uid, range, dist, last) end
			if point.uid ~= uid then return end
		end
	end
end

tracker:SetScript("OnUpdate", function(self, elapsed)
	self.elapsed = (self.elapsed or 0) + elapsed
	if self.elapsed < 0.1 then return end
	self.elapsed = 0
	if self.mapID ~= C_Map.GetBestMapForUnit("player") then
		TomTom:RefreshWaypoints()
		TomTom:ShowHideCrazyArrow()
	end
	for point in pairs(active) do updatePoint(point) end
end)
