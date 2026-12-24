local addonName, ns = ...
local QuestLootBar = ns or {}

-- ============================================================
-- Konfiguration & Zustand
-- ============================================================
QuestLootBar.COLS = 5
QuestLootBar.MAX_DISTANCE = 0.25
QuestLootBar.showMonsters = true
QuestLootBar.buttons = {}
QuestLootBar.isDragging = false
QuestLootBar.dragStartX = nil
QuestLootBar.dragStartY = nil
QuestLootBar.ticker = 0
QuestLootBar.TICKER_INTERVAL = 1.0

-- Cache fuer teure Questtext-Suche + Tracking offener Item-Loads
QuestLootBar.textCache = {}         -- [questID] = { result, zone, header }
QuestLootBar.pendingItemLoads = {}  -- [itemID] = true

-- Zielfilter: diese objectiveTypes werden nicht angezeigt
local HIDDEN_TYPES = {
    reputation = true,
    money      = true,
    log        = true,
    event      = true,
    aura       = true,
    -- explore  = true,  -- optional: Erkundungsziele ausblenden
    -- talk     = true,  -- optional: "Rede mit X"-Ziele ausblenden
}

-- ============================================================
-- Hauptframe
-- ============================================================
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

-- ============================================================
-- Hilfsfunktionen
-- ============================================================
function QuestLootBar:NormalizeName(name)
    if not name then return nil end
    return name:lower():gsub("^%s+", ""):gsub("%s+$", "")
end

-- Item-Name ueber C_Item holen; async nachladen wenn noch nicht verfuegbar
function QuestLootBar:GetItemNameSafe(itemID)
    if not itemID then return nil end
    if C_Item and C_Item.GetItemNameByID then
        local name = C_Item.GetItemNameByID(itemID)
        if name then return name end
    end
    if C_Item and C_Item.RequestLoadItemDataByID and not self.pendingItemLoads[itemID] then
        self.pendingItemLoads[itemID] = true
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    return nil
end

-- Icon bestimmen: Monster = Schaedel, Item = Item-Icon, Object = Box, sonst Fragezeichen
function QuestLootBar:GetItemTextureSafe(itemIdentifier, objType)
    if objType == "monster" then
        return "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
    end
    if itemIdentifier then
        if C_Item and C_Item.GetItemIconByID then
            local icon = C_Item.GetItemIconByID(itemIdentifier)
            if icon then return icon end
        end
        if C_Item and C_Item.GetItemInfoInstant then
            local ok, _, _, _, _, icon = pcall(C_Item.GetItemInfoInstant, itemIdentifier)
            if ok and icon then return icon end
        end
    end
    if objType == "object" then
        return "Interface\\Icons\\INV_Box_01"
    end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- Item-ID aus Item-Link im Zieltext extrahieren (Questie-unabhaengig)
function QuestLootBar:ExtractItemIDFromText(text)
    if not text then return nil end
    local itemID = text:match("|Hitem:(%d+)")
    if itemID then return tonumber(itemID) end
    return nil
end

-- Item-ID fuer ein Questziel ueber Questie ermitteln (optional, in pcall gekapselt)
function QuestLootBar:GetQuestieObjectiveItemID(questID, objIndex, objType, itemName)
    if objType == "monster" then return nil end
    if not QuestieLoader or not QuestieLoader.ImportModule then return nil end

    local ok, QuestieDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    if not ok or not QuestieDB or not QuestieDB.GetQuest then return nil end

    local ok2, quest = pcall(QuestieDB.GetQuest, questID)
    if not ok2 or not quest or not quest.ObjectiveData then return nil end

    local targetName = self:NormalizeName(itemName)

    local function MatchObjective(objData)
        if objData.Type ~= "item" or not objData.Id then return false end
        if not targetName then return objType == "item" end
        local candidateName = self:NormalizeName(self:GetItemNameSafe(objData.Id))
        return candidateName == targetName
    end

    -- 1. Schneller Pfad: Index pruefen
    local direct = quest.ObjectiveData[objIndex]
    if direct and MatchObjective(direct) then
        return direct.Id
    end

    -- 2. Robuster Fallback: alle ObjectiveData durchsuchen
    for _, objData in ipairs(quest.ObjectiveData) do
        if MatchObjective(objData) then
            return objData.Id
        end
    end

    return nil
end

-- Pruefen ob ein Questziel laut Questie in der Naehe des Spielers liegt
function QuestLootBar:IsQuestNearPlayerViaQuestie(questID, mapID, px, py)
    if not QuestieLoader or not QuestieLoader.ImportModule then return nil end

    local ok, QuestieDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    local ok2, ZoneDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "ZoneDB")
    if not ok or not QuestieDB or not QuestieDB.GetQuest then return nil end

    local ok3, quest = pcall(QuestieDB.GetQuest, questID)
    if not ok3 or not quest or not quest.ObjectiveData then return nil end

    local areaID
    if ZoneDB and ZoneDB.GetAreaIdByUiMapId then
        local okA, result = pcall(ZoneDB.GetAreaIdByUiMapId, ZoneDB, mapID)
        if okA then areaID = result end
    end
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
            local okN, npc = pcall(QuestieDB.GetNPC, npcID)
            if okN and npc and CheckSpawns(npc.spawns) then
                return true
            end
        end
        return false
    end

    for _, objData in ipairs(quest.ObjectiveData) do
        if objData.Type == "item" and objData.Id and QuestieDB.GetItem then
            local okI, item = pcall(QuestieDB.GetItem, objData.Id)
            if okI and item then
                if CheckNPCList(item.npcDrops) then return true end
                if CheckNPCList(item.vendors) then return true end
                if item.objectDrops and QuestieDB.GetObject then
                    for _, objID in ipairs(item.objectDrops) do
                        local okO, obj = pcall(QuestieDB.GetObject, objID)
                        if okO and obj and CheckSpawns(obj.spawns) then return true end
                    end
                end
            end
        elseif objData.Type == "object" and objData.Id and QuestieDB.GetObject then
            local okO, obj = pcall(QuestieDB.GetObject, objData.Id)
            if okO and obj and CheckSpawns(obj.spawns) then return true end
        elseif objData.Type == "monster" and objData.Id and QuestieDB.GetNPC then
            local okN, npc = pcall(QuestieDB.GetNPC, objData.Id)
            if okN and npc and CheckSpawns(npc.spawns) then return true end
        end
    end

    if foundAnyCoordsInZone then
        return false
    end

    return nil
end

-- Ist die Quest im aktuellen Gebiet relevant? (mit Cache fuer teure Textsuche)
function QuestLootBar:IsQuestInCurrentArea(questID, currentHeader, currentZone)
    local cached = self.textCache[questID]
    if cached and cached.zone == currentZone and cached.header == currentHeader then
        return cached.result
    end

    local function store(result)
        self.textCache[questID] = { result = result, zone = currentZone, header = currentHeader }
        return result
    end

    -- 1. Questie-Geodaten
    local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if mapID and C_Map.GetPlayerMapPosition then
        local pos = C_Map.GetPlayerMapPosition(mapID, "player")
        if pos then
            local nearViaQuestie = self:IsQuestNearPlayerViaQuestie(questID, mapID, pos.x, pos.y)
            if nearViaQuestie ~= nil then
                return store(nearViaQuestie)
            end
        end
    end

    -- 2. Kartenmarkierung
    if C_QuestLog and C_QuestLog.IsOnMap then
        local onMap, hasLocalPOI = C_QuestLog.IsOnMap(questID)
        if onMap or hasLocalPOI then return store(true) end
    end

    -- 3. Zonen-Header-Vergleich
    if currentHeader and currentZone and currentHeader ~= "" and currentZone ~= "" then
        if currentHeader == currentZone then return store(true) end
    end

    -- 4. Fallback: Questtext nach Zonen-/Subzonenname durchsuchen
    local result = false
    if currentZone ~= "" and C_QuestLog and C_QuestLog.SetSelectedQuest and GetQuestLogQuestText then
        local okText, desc, objText = pcall(function()
            local prevSelected = C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
            C_QuestLog.SetSelectedQuest(questID)
            local d, o = GetQuestLogQuestText()
            if prevSelected and prevSelected > 0 then
                C_QuestLog.SetSelectedQuest(prevSelected)
            end
            return d, o
        end)
        if okText then
            local subZone = GetSubZoneText() or ""
            local fullText = (desc or "") .. " " .. (objText or "")
            if fullText:find(currentZone, 1, true)
                or (subZone ~= "" and fullText:find(subZone, 1, true)) then
                result = true
            end
        end
    end

    return store(result)
end

function QuestLootBar:OpenQuestInLog(questID)
    if not questID then return end

    -- 1. Quest auf der Karte aktiv hervorheben (braun -> gelb)
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
        pcall(C_SuperTrack.SetSuperTrackedQuestID, questID)
    elseif SetSuperTrackedQuestID then
        pcall(SetSuperTrackedQuestID, questID)
    end

    -- 2. Quest im Questlog auswaehlen
    if C_QuestLog and C_QuestLog.SetSelectedQuest then
        C_QuestLog.SetSelectedQuest(questID)
    end

    -- 3. Karte/Questdetails oeffnen
    if QuestMapFrame_OpenToQuestDetails then
        QuestMapFrame_OpenToQuestDetails(questID)
    elseif ToggleQuestLog then
        ToggleQuestLog()
    end
end

-- ============================================================
-- Button-Verwaltung
-- ============================================================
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

        -- Typ-Label und Farbe je nach Zieltyp
        local typeLabel, r, g, b = "Ziel", 0.8, 0.8, 0.8
        if btnSelf.objType == "monster" then
            typeLabel, r, g, b = "Gegner (Kill-Ziel)", 1, 0.4, 0.4
        elseif btnSelf.objType == "item" then
            typeLabel, r, g, b = "Item", 1, 0.82, 0
        elseif btnSelf.objType == "object" then
            typeLabel, r, g, b = "Objekt", 0.7, 0.9, 1
        end
        GameTooltip:AddLine("Typ: " .. typeLabel, r, g, b)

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
            btn.count:SetTextColor(1, 0.35, 0.35)  -- rot fuer Kills
        else
            btn.count:SetTextColor(1, 0.82, 0)     -- gold fuer Items/Objekte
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

-- ============================================================
-- Update: alle sichtbaren Questziele einsammeln und Buttons bauen
-- ============================================================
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
                            -- Forever-API liefert zwei Felder:
                            --   obj.type         = "monster" / "item" / "object"  (fuer Icon & Farbe)
                            --   obj.objectiveType = "kill" / "collect" / ...      (fuer Filter)
                            local objType       = obj.type or obj.objectiveType
                            local objectiveType = obj.objectiveType or obj.type
                            local isMonster     = (objType == "monster" or objectiveType == "kill")

                            local showThis = obj.text
                                and not HIDDEN_TYPES[objType]
                                and not HIDDEN_TYPES[objectiveType]
                                and (not isMonster or self.showMonsters)

                            if showThis then
                                local itemName = obj.text:match("^(.-):%s*%d+%s*/%s*%d+$") or obj.text
                                local cur = obj.numFulfilled or 0
                                local req = obj.numRequired or 1

                                -- finished ist in Forever die primaere Quelle
                                local isDone = obj.finished == true

                                -- Item-ID: erst Link im Text, dann Questie
                                local itemID = self:ExtractItemIDFromText(obj.text)
                                    or self:GetQuestieObjectiveItemID(info.questID, oIndex, objType, itemName)

                                shown = self:AddObjectiveButton(
                                    shown, info.questID, itemName, itemID,
                                    objType, info.title, cur, req, isDone
                                )
                            end
                        end
                    end
                end
            end
        end
    end
end

-- ============================================================
-- Events & Ticker
-- ============================================================
frame:SetScript("OnUpdate", function(_, elapsed)
    if QuestLootBar.isDragging then return end
    QuestLootBar.ticker = QuestLootBar.ticker + elapsed
    if QuestLootBar.ticker >= QuestLootBar.TICKER_INTERVAL then
        QuestLootBar.ticker = 0
        QuestLootBar:Update()
    end
end)

frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("QUEST_LOG_UPDATE")
frame:RegisterEvent("BAG_UPDATE")
frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
frame:RegisterEvent("QUEST_ACCEPTED")
frame:RegisterEvent("QUEST_TURNED_IN")
frame:RegisterEvent("QUEST_WATCH_UPDATE")

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "QUEST_LOG_UPDATE" then
        -- Questlog hat sich geaendert -> gecachte Textsuche verwerfen
        QuestLootBar.textCache = {}
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- Item-Daten sind jetzt geladen -> ausstehende Requests entfernen
        local itemID = ...
        if itemID then
            QuestLootBar.pendingItemLoads[itemID] = nil
        end
    end
    QuestLootBar:Update()
end)

-- ============================================================
-- Slash-Command: /qlb kills
-- ============================================================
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
