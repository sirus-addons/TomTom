--[[-------------------------------------------------------------------------
--  Simple module for TomTom that creates a waypoint for your corse
--  if you happen to die.  No humor, no frills, just straightforward
--  corpse arrow.  Based on code written and adapted by Yssarill.
-------------------------------------------------------------------------]]--

local L = TomTomLocals
local Astrolabe = DongleStub("TomTom-Astrolabe-0.4")
local eventFrame = CreateFrame("Frame")
local deathMap, deathX, deathY, corpseUID
local elapsedTime, attempts
eventFrame:Hide()

local function clearCorpse()
    if corpseUID and not TomTom:UIDIsSaved(corpseUID) then TomTom:RemoveWaypoint(corpseUID) end
    corpseUID = nil
    eventFrame:Hide()
end

local function corpsePosition()
    local current = Astrolabe:GetMapByID(C_Map.GetBestMapForUnit("player"))
    local map = deathMap or current
    if not map then return end
    local pos = C_DeathInfo.GetCorpseMapPosition(map.id)
    if not pos and not deathMap and map.parent and map.parent > 0 then
        map = Astrolabe:GetMapByID(map.parent)
        pos = map and C_DeathInfo.GetCorpseMapPosition(map.id)
    end
    if pos then
        local x, y = pos:GetXY()
        if TomTom:GetCoord(x, y) and (x ~= 0 or y ~= 0) then return map, x, y end
    end
    return deathMap, deathX, deathY
end

function TomTom:RefreshCorpseArrow()
    if not self.profile then return end
    if not self.profile.general.corpse_arrow or not UnitIsDeadOrGhost("player") or IsInInstance() then
        deathMap, deathX, deathY = nil, nil, nil
        clearCorpse()
        return
    end
    elapsedTime, attempts = 0, 0
    eventFrame:Show()
end

eventFrame:SetScript("OnUpdate", function(self, elapsed)
    elapsedTime = elapsedTime + elapsed
    if elapsedTime < 0.5 then return end
    elapsedTime, attempts = 0, attempts + 1
    if attempts >= 12 then self:Hide() end
    if not UnitIsDeadOrGhost("player") or IsInInstance() then TomTom:RefreshCorpseArrow() return end
    local map, x, y = corpsePosition()
    if not map or not TomTom:GetCoord(x, y) then return end
    self:Hide()
    local title = L["My Corpse"]
    local exists, uid = TomTom:WaypointExists(map.c, map.z, x*100, y*100, title)
    if exists and uid == corpseUID then return end
    clearCorpse()
    if exists then
        TomTom:SetCrazyArrow(uid, TomTom.profile.arrow.arrival, title)
    else
        corpseUID = TomTom:AddZWaypoint(map.c, map.z, x*100, y*100, title, false, true, true, nil, true, true)
    end
end)

eventFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_DEAD" then
        local c, z, x, y = Astrolabe:GetCurrentPlayerPosition()
        deathMap, deathX, deathY = Astrolabe:GetMap(c, z), x, y
    elseif event == "PLAYER_UNGHOST" then
        deathMap, deathX, deathY = nil, nil, nil
        clearCorpse()
        return
    end
    TomTom:RefreshCorpseArrow()
end)
for _, event in ipairs({"PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_ENTERING_WORLD", "CORPSE_POSITION_UPDATE"}) do
    eventFrame:RegisterEvent(event)
end
