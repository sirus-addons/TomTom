local Astrolabe = DongleStub("TomTom-Astrolabe-0.4")
local tracker, pending = CreateFrame("Frame"), CreateFrame("Frame")
local autoUID, autoMap, autoQuest, autoCoord
pending:Hide()

local function questTitle(id)
    local index = GetQuestLogIndexByID(id)
    return index and index > 0 and GetQuestLogTitle(index) or (QUESTS or "Quest") .. " #" .. id
end

local function canSetPoint(button)
    local options = TomTom.profile and TomTom.profile.poi
    return options and options.enable and button == "RightButton" and TomTom:ModifierDown(options.modifier)
end

local function addQuest(id, mapID, x, y)
    if not id or not mapID then return end
    if not x or not y then
        for _, info in ipairs(C_QuestLog.GetQuestsOnMap(mapID) or {}) do
            if info.questID == id then x, y = info.x, info.y break end
        end
        if not x and C_QuestLog.GetNextWaypointForMap then
            x, y = C_QuestLog.GetNextWaypointForMap(id, mapID)
        end
    end
    if not TomTom:GetCoord(x, y) then return end
    return TomTom:AddMFWaypoint(mapID, 0, x, y, {title = questTitle(id)})
end

local function clickPin(map, action, button)
    if action ~= MapCanvasMixin.MouseAction.Click or not canSetPoint(button) then return end
    local pin = GetMouseFocus()
    for i = 1, 5 do
        if not pin or pin == map then return end
        if pin.GetQuestID and pin.GetMap and pin:GetMap() == map and pin.GetPosition then
            return addQuest(pin:GetQuestID(), map:GetMapID(), pin:GetPosition()) ~= nil
        end
        pin = pin:GetParent()
    end
end

function TomTom:AttachQuestPins(map)
    if map.AddGlobalPinMouseActionHandler and MapCanvasMixin and MapCanvasMixin.MouseAction then
        map:AddGlobalPinMouseActionHandler(clickPin, 95)
    end
end

local function clickTracker(button, mouse)
    if canSetPoint(mouse) and button.GetQuestID and button:IsMouseOver() then
        addQuest(button:GetQuestID(), C_Map.GetBestMapForUnit("player"))
    end
end

local function attachTracker()
    local owner = QuestObjectiveTracker and QuestObjectiveTracker.ContentsFrame
    if not owner or not owner.CallOnCreateFunction then return end
    tracker:UnregisterEvent("ADDON_LOADED")
    if owner.buttonPool then
        for button in owner.buttonPool:EnumerateActive() do
            button:HookScript("OnMouseUp", clickTracker)
        end
    end
    hooksecurefunc(owner, "CallOnCreateFunction", function(_, button)
        button:HookScript("OnMouseUp", clickTracker)
    end)
    return true
end

local function closestQuest()
    if not TomTom.profile.poi.setClosest or UnitIsDeadOrGhost("player") then return end
    local c, z, x, y = Astrolabe:GetCurrentPlayerPosition()
    local area = Astrolabe:GetMap(c, z)
    if not area then return end
    local selected = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID()
    local nearest, distance
    for _, info in ipairs(C_QuestLog.GetQuestsOnMap(area.id) or {}) do
        local id = info.questID
        local index = id and GetQuestLogIndexByID(id)
        if index and index > 0 and (id == selected or QuestUtils_IsQuestWatched and QuestUtils_IsQuestWatched(id)
            or IsQuestWatched and IsQuestWatched(index)) and TomTom:GetCoord(info.x, info.y) then
            local dist = Astrolabe:ComputeDistance(c, z, x, y, c, z, info.x, info.y)
            if dist and (not distance or dist < distance) then nearest, distance = info, dist end
        end
    end
    if nearest then return area, nearest.questID, nearest.x, nearest.y end
end

function TomTom:RefreshQuestWaypoint(force)
    pending:Hide()
    local area, id, x, y = closestQuest()
    local coord = id and self:GetCoord(x, y)
    if not force and autoMap == area and autoQuest == id and autoCoord == coord then return end
    if autoUID and not self:UIDIsSaved(autoUID) then self:RemoveWaypoint(autoUID) end
    autoUID, autoMap, autoQuest, autoCoord = nil, area, id, coord
    if not id then return end
    local title = questTitle(id)
    if not self:WaypointExists(area.c, area.z, x*100, y*100, title) then
        autoUID = self:AddZWaypoint(area.c, area.z, x*100, y*100, title, false, nil, nil, nil, true, true)
    end
end

pending:SetScript("OnUpdate", function() TomTom:RefreshQuestWaypoint() end)
tracker:SetScript("OnEvent", function(_, event)
    if event == "ADDON_LOADED" then attachTracker() else pending:Show() end
end)
if not attachTracker() then tracker:RegisterEvent("ADDON_LOADED") end

function TomTom:EnableDisablePOIIntegration()
    for _, event in ipairs({"QUEST_LOG_UPDATE", "SUPER_TRACKING_CHANGED", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_UNGHOST"}) do
        if self.profile.poi.setClosest then tracker:RegisterEvent(event) else tracker:UnregisterEvent(event) end
    end
    pending:Show()
end
