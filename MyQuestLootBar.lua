local addonName, ns = ...
local QuestLootBar = ns or {}

-- Konfiguration & Zustand
QuestLootBar.COLS = 5
QuestLootBar.MAX_DISTANCE = 0.25
QuestLootBar.showMonsters = true -- Standard: Kill-Ziele anzeigen
QuestLootBar.buttons = {}
QuestLootBar.isDragging = false
QuestLootBar.dragStartX = nil
QuestLootBar.dragStartY = nil
QuestLootBar.ticker = 0

-- Hauptframe erstellen
local frame = CreateFrame("Frame", "MyQuestLootBarFrame", UIParent)
frame:SetSize(210, 84)
frame:SetPoint("CENTER", 0, -180)
frame:SetMovable(true)
frame:SetClampedToScreen(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
QuestLootBar.frame = frame

function QuestLootBar:StartDrag()
    if not IsShiftKeyDown() then return end
    self.isDragging = true
    local x, y = self.frame:GetCenter()
    self.dragStartX, self.dragStartY = x, y
    self.frame:StartMoving()
end

function QuestLootBar:StopDrag()
    if not self.isDragging then return end
    self.frame:StopMovingOrSizing()
    self.isDragging = false
    self.dragStartX, self.dragStartY = nil, nil
end

frame:SetScript("OnDragStart", function() QuestLootBar:StartDrag() end)
frame:SetScript("OnDragStop", function() QuestLootBar:StopDrag() end)
frame:SetScript("OnHide", function() QuestLootBar:StopDrag() end)

-- Hilfsfunktionen
function QuestLootBar:NormalizeName(name)
    if not name then return nil end
    return name:lower():gsub("^%s+", ""):gsub("%s+$", "")
end

function QuestLootBar:GetItemNameSafe(itemID)
    if not itemID then return nil end
    if C_Item and C_Item.GetItemNameByID then
        local name = C_Item.GetItemNameByID(itemID)
        if name then return name end
    end
    if GetItemInfo then
        local name = GetItemInfo(itemID)
        if name then return name end
    end
    return nil
end

function QuestLootBar:GetItemTextureSafe(itemIdentifier, objType)
    -- Kill-Ziele bekommen ein klares Schaedel-Icon
    if objType == "monster" then
        return "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
    end

    if itemIdentifier then
        if C_Item and C_Item.GetItemIconByID then
            local icon = C_Item.GetItemIconByID(itemIdentifier)
            if icon then return icon end
        end
        if GetItemInfoInstant then
            local _, _, _, _, icon = GetItemInfoInstant(itemIdentifier)
            if icon then return icon end
        end
        if GetItemInfo then
            local _, _, _, _, _, _, _, _, _, texture = GetItemInfo(itemIdentifier)
            if texture then return texture end
        end
    end

    if objType == "object" then
        return "Interface\\Icons\\INV_Box_01"
    end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end

function QuestLootBar:GetQuestieObjectiveItemID(questID, objIndex, objType, itemName)
    if objType == "monster" then return nil end
    if not QuestieLoader or not QuestieLoader.ImportModule then return nil end
    local ok, QuestieDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    if not ok or not QuestieDB or not QuestieDB.GetQuest then return nil end

    local quest = QuestieDB.GetQuest(questID)
    if not quest or not quest.ObjectiveData then return nil end

    local targetName = self:NormalizeName(itemName)

    -- 1. Schneller Pfad: Index pruefen, aber gegen Namen/Typ absichern
    local direct = quest.ObjectiveData[objIndex]
    if direct and direct.Type == "item" and direct.Id then
        if not targetName then
            return direct.Id
        end
        local directName = self:NormalizeName(self:GetItemNameSafe(direct.Id))
        if directName == targetName then
            return direct.Id
        end
    end

    -- 2. Robuster Fallback: Alle ObjectiveData-Eintraege nach passendem Item durchsuchen
    for _, objData in ipairs(quest.ObjectiveData) do
        if objData.Type == "item" and objData.Id then
            if targetName then
                local candidateName = self:NormalizeName(self:GetItemNameSafe(objData.Id))
                if candidateName == targetName then
                    return objData.Id
                end
            elseif objType == "item" then
                return objData.Id
            end
        end
    end

    return nil
end

function QuestLootBar:IsQuestNearPlayerViaQuestie(questID, mapID, px, py)
    if not QuestieLoader or not QuestieLoader.ImportModule then return nil end

    local ok, QuestieDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    local ok2, ZoneDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "ZoneDB")
    if not ok or not QuestieDB or not QuestieDB.GetQuest then return nil end

    local quest = QuestieDB.GetQuest(questID)
    if not quest or not quest.ObjectiveData then return nil end

    local areaID = ZoneDB and ZoneDB.GetAreaIdByUiMapId and ZoneDB:GetAreaIdByUiMapId(mapID)
    if not areaID then return nil end

    local foundAnyCoordsInZone = false

    local function CheckSpawns(spawns)
        if not spawns or not spawns[areaID] then return false end
        for _, coord in ipairs(spawns[areaID]) do
            foundAnyCoordsInZone = true
            local sx = (coord[1] or 0) / 100
            local sy = (coord[2] or 0) / 100
            local dist = math.sqrt((px - sx)^2 + (py - sy)^2)
            if dist <= self.MAX_DISTANCE then
                return true
            end
        end
        return false
    end

    local function CheckNPCList(npcList)
        if not npcList or not QuestieDB.GetNPC then return false end
        for _, npcID in ipairs(npcList) do
            local npc = QuestieDB.GetNPC(npcID)
            if npc and CheckSpawns(npc.spawns) then
                return true
            end
        end
        return false
    end

    for _, objData in ipairs(quest.ObjectiveData) do
        if objData.Type == "item" and objData.Id and QuestieDB.GetItem then
            local item = QuestieDB.GetItem(objData.Id)
            if item then
                if CheckNPCList(item.npcDrops) then return true end
                if CheckNPCList(item.vendors) then return true end
                if item.objectDrops and QuestieDB.GetObject then
                    for _, objID in ipairs(item.objectDrops) do
                        local obj = QuestieDB.GetObject(objID)
                        if obj and CheckSpawns(obj.spawns) then return true end
                    end
                end
            end
        elseif objData.Type == "object" and objData.Id and QuestieDB.GetObject then
            local obj = QuestieDB.GetObject(objData.Id)
            if obj and CheckSpawns(obj.spawns) then return true end
        elseif objData.Type == "monster" and objData.Id and QuestieDB.GetNPC then
            local npc = QuestieDB.GetNPC(objData.Id)
            if npc and CheckSpawns(npc.spawns) then return true end
        end
    end

    if foundAnyCoordsInZone then
        return false
    end

    return nil
end

function QuestLootBar:IsQuestInCurrentArea(questID, currentHeader, currentZone)
    local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if mapID and C_Map.GetPlayerMapPosition then
        local pos = C_Map.GetPlayerMapPosition(mapID, "player")
        if pos then
            local nearViaQuestie = self:IsQuestNearPlayerViaQuestie(questID, mapID, pos.x, pos.y)
            if nearViaQuestie ~= nil then
                return nearViaQuestie
            end
        end
    end

    if C_QuestLog and C_QuestLog.IsOnMap then
        local onMap, hasLocalPOI = C_QuestLog.IsOnMap(questID)
        if onMap or hasLocalPOI then return true end
    end

    if currentHeader and currentZone and currentHeader ~= "" and currentZone ~= "" then
        if currentHeader == currentZone then return true end
    end

    -- Fallback fuer zonenuebergreifende Quests: Questtext durchsuchen
    if currentZone ~= "" and C_QuestLog and C_QuestLog.SetSelectedQuest and GetQuestLogQuestText then
        local prevSelected = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
        C_QuestLog.SetSelectedQuest(questID)
        local desc, objText = GetQuestLogQuestText()
        if prevSelected and prevSelected > 0 then
            C_QuestLog.SetSelectedQuest(prevSelected)
        end
        local subZone = GetSubZoneText() or ""
        local fullText = (desc or "") .. " " .. (objText or "")
        if fullText:find(currentZone, 1, true) or (subZone ~= "" and fullText:find(subZone, 1, true)) then
            return true
        end
    end

    return false
end

function QuestLootBar:OpenQuestInLog(questID)
    if not questID then return end
    if C_QuestLog and C_QuestLog.SetSelectedQuest then
        C_QuestLog.SetSelectedQuest(questID)
    end
    if QuestMapFrame_OpenToQuestDetails then
        QuestMapFrame_OpenToQuestDetails(questID)
    elseif ToggleQuestLog then
        ToggleQuestLog()
    end
end

function QuestLootBar:GetOrCreateButton(index)
    if self.buttons[index] then return self.buttons[index] end

    local btn = CreateFrame("Frame", nil, self.frame)
    btn:SetSize(38, 38)

    local row = math.floor((index - 1) / self.COLS)
    local col = (index - 1) % self.COLS
    btn:SetPoint("TOPLEFT", col * 42, -row * 42)

    btn.icon = btn:CreateTexture(nil, "ARTWORK")
    btn.icon:SetAllPoints()

    btn.count = btn:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    btn.count:SetPoint("BOTTOMRIGHT", -2, 2)

    -- Dragging laeuft zentral ueber den Hauptframe; Icons trennen Klick und Shift-Drag
    btn:EnableMouse(true)
    btn:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" and IsShiftKeyDown() then
            QuestLootBar:StartDrag()
        end
    end)

    btn:SetScript("OnMouseUp", function(btnSelf, button)
        if button ~= "LeftButton" then return end

        if QuestLootBar.isDragging then
            QuestLootBar:StopDrag()
            return
        end

        if not IsShiftKeyDown() then
            QuestLootBar:OpenQuestInLog(btnSelf.questID)
        end
    end)

    btn:SetScript("OnEnter", function(btnSelf)
        if not btnSelf.itemName then return end
        GameTooltip:SetOwner(btnSelf, "ANCHOR_TOP")
        GameTooltip:AddLine(btnSelf.itemName, 1, 1, 1)
        GameTooltip:AddLine("Quest: " .. (btnSelf.questTitle or ""), 1, 0.82, 0)
        if btnSelf.objType == "monster" then
            GameTooltip:AddLine("Typ: Gegner (Kill-Ziel)", 1, 0.4, 0.4)
        end
        if btnSelf.isFinished then
            GameTooltip:AddLine("Fortschritt: " .. (btnSelf.progressText or "") .. " (Fertig)", 0.2, 1, 0.2)
        else
            GameTooltip:AddLine("Fortschritt: " .. (btnSelf.progressText or ""), 0.8, 0.8, 0.8)
        end
        GameTooltip:AddLine("Linksklick: Questlog oeffnen", 0.5, 0.8, 1)
        GameTooltip:AddLine("Shift + Linksklick halten: Verschieben", 0.5, 0.8, 1)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    self.buttons[index] = btn
    return btn
end

function QuestLootBar:AddObjectiveButton(shown, questID, itemName, itemID, objType, title, cur, req, isFinished)
    shown = shown + 1
    local btn = self:GetOrCreateButton(shown)
    local texture = self:GetItemTextureSafe(itemID or itemName, objType)

    btn.icon:SetTexture(texture)
    btn.count:SetText(cur .. "/" .. req)

    if isFinished then
        btn:SetAlpha(0.35)
        btn.icon:SetDesaturated(true)
        btn.count:SetTextColor(0.2, 1, 0.2)
    else
        btn:SetAlpha(1.0)
        btn.icon:SetDesaturated(false)
        if objType == "monster" then
            btn.count:SetTextColor(1, 0.35, 0.35) -- Rot/Orange fuer Kills
        else
            btn.count:SetTextColor(1, 0.82, 0) -- Gold fuer Items/Objekte
        end
    end

    btn.questID = questID
    btn.objType = objType
    btn.itemName = itemName
    btn.questTitle = title
    btn.progressText = cur .. " / " .. req
    btn.isFinished = isFinished
    btn:Show()
    return shown
end

function QuestLootBar:Update()
    if self.isDragging then return end

    for _, btn in ipairs(self.buttons) do
        btn:Hide()
    end

    local shown = 0
    local currentZone = GetRealZoneText() or ""
    local currentHeader = ""

    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
        local numEntries = C_QuestLog.GetNumQuestLogEntries()
        for qIndex = 1, numEntries do
            local info = C_QuestLog.GetInfo(qIndex)
            if info then
                if info.isHeader then
                    currentHeader = info.title or ""
                elseif info.questID and self:IsQuestInCurrentArea(info.questID, currentHeader, currentZone) then
                    local objectives = C_QuestLog.GetQuestObjectives(info.questID)
                    if objectives then
                        for oIndex, obj in ipairs(objectives) do
                            local isMonster = (obj.type == "monster")
                            local showThis = obj.text and obj.type ~= "reputation" and obj.type ~= "money" and (not isMonster or self.showMonsters)
                            if showThis then
                                local itemName = obj.text:match("^(.-):%s*%d+%s*/%s*%d+$") or obj.text
                                local cur = obj.numFulfilled or 0
                                local req = obj.numRequired or 1
                                local isDone = obj.finished or (cur >= req)
                                local itemID = self:GetQuestieObjectiveItemID(info.questID, oIndex, obj.type, itemName)
                                shown = self:AddObjectiveButton(shown, info.questID, itemName, itemID, obj.type, info.title, cur, req, isDone)
                            end
                        end
                    end
                end
            end
        end
    end
end

-- Events & Update-Ticker
frame:SetScript("OnUpdate", function(_, elapsed)
    if QuestLootBar.isDragging then return end
    QuestLootBar.ticker = QuestLootBar.ticker + elapsed
    if QuestLootBar.ticker >= 2 then
        QuestLootBar.ticker = 0
        QuestLootBar:Update()
    end
end)

frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("QUEST_LOG_UPDATE")
frame:RegisterEvent("BAG_UPDATE")
frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
frame:SetScript("OnEvent", function() QuestLootBar:Update() end)

-- Slash-Command: /qlb kills
SLASH_QUESTLOOTBAR1 = "/qlb"
SlashCmdList["QUESTLOOTBAR"] = function(msg)
    local cmd = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if cmd == "kills" or cmd == "monster" or cmd == "mobs" then
        QuestLootBar.showMonsters = not QuestLootBar.showMonsters
        local state = QuestLootBar.showMonsters and "AN" or "AUS"
        print("|cff33ff99QuestLootBar:|r Kill-Ziele sind jetzt " .. state)
        QuestLootBar:Update()
    else
        print("|cff33ff99QuestLootBar:|r Nutze |cffffff00/qlb kills|r um Kill-Ziele ein-/auszuschalten.")
    end
end
