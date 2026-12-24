local addonName = ...

-- ============================================================
-- QuestLootBar Class
-- ============================================================
local QuestLootBar = {}
QuestLootBar.__index = QuestLootBar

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

function QuestLootBar:New(name)
    local self = setmetatable({
        addonName = name or addonName,
        COLS = 5,
        MAX_DISTANCE = 0.25,
        showMonsters = true,
        buttons = {},
        isDragging = false,
        dragStartX = nil,
        dragStartY = nil,
        ticker = 0,
        TICKER_INTERVAL = 1.0,
        textCache = {},
        pendingItemLoads = {},
        -- NEU: Flag für nachgeholte Updates nach Combat
        queuedUpdate = false,
        -- Debug
        debugQuestID = nil,
        debugOnce = {},
    }, QuestLootBar)

    self:CreateUI()
    self:RegisterEvents()
    return self
end

function QuestLootBar:LoadDB()
    MyQuestLootBarDB = MyQuestLootBarDB or {}
    local db = MyQuestLootBarDB

    if db.showMonsters ~= nil then
        self.showMonsters = db.showMonsters
    end

    if db.point then
        self.frame:ClearAllPoints()
        self.frame:SetPoint(db.point, UIParent, db.relPoint or db.point, db.x or 0, db.y or -180)
    end
end

function QuestLootBar:SaveDB()
    MyQuestLootBarDB = MyQuestLootBarDB or {}
    local point, _, relPoint, x, y = self.frame:GetPoint(1)
    if point then
        MyQuestLootBarDB.point = point
        MyQuestLootBarDB.relPoint = relPoint or point
        MyQuestLootBarDB.x = x or 0
        MyQuestLootBarDB.y = y or -180
    end
    MyQuestLootBarDB.showMonsters = self.showMonsters
end

function QuestLootBar:CreateUI()
    local frame = CreateFrame("Frame", "MyQuestLootBarFrame", UIParent)
    frame:SetSize(210, 84)
    frame:SetPoint("CENTER", 0, -180)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    self.frame = frame

    frame:SetScript("OnDragStart", function() self:StartDrag() end)
    frame:SetScript("OnDragStop", function() self:StopDrag() end)
    frame:SetScript("OnHide", function() self:StopDrag() end)
end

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
    self:SaveDB()
end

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
    if C_Item and C_Item.RequestLoadItemDataByID and not self.pendingItemLoads[itemID] then
        self.pendingItemLoads[itemID] = true
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    return nil
end

-- NEU: Akzeptiert Item-ID (number) oder Item-Name (string) und liefert die itemID.
-- Nutzt C_Item.GetItemInfoInstant, das in Retail auch Namen akzeptiert.
function QuestLootBar:ResolveItemID(identifier)
    if not identifier then return nil end
    if type(identifier) == "number" then return identifier end

    if C_Item and C_Item.GetItemInfoInstant then
        local ok, itemID = pcall(C_Item.GetItemInfoInstant, identifier)
        if ok and itemID then return itemID end
    end
    return nil
end

function QuestLootBar:GetItemTextureSafe(itemIdentifier, objType)
    if objType == "monster" then
        return "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
    end
    if itemIdentifier then
        if C_Item and C_Item.GetItemIconByID and type(itemIdentifier) == "number" then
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

function QuestLootBar:ExtractItemIDFromText(text)
    if not text then return nil end
    local itemID = text:match("|Hitem:(%d+)")
    if itemID then return tonumber(itemID) end
    return nil
end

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

    local direct = quest.ObjectiveData[objIndex]
    if direct and MatchObjective(direct) then
        return direct.Id
    end

    for _, objData in ipairs(quest.ObjectiveData) do
        if MatchObjective(objData) then
            return objData.Id
        end
    end

    return nil
end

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

function QuestLootBar:IsQuestInCurrentArea(questID, currentHeader, currentZone)
    local cached = self.textCache[questID]
    if cached and cached.zone == currentZone and cached.header == currentHeader then
        return cached.result
    end

    local function store(result)
        self.textCache[questID] = { result = result, zone = currentZone, header = currentHeader }
        return result
    end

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

    if C_QuestLog and C_QuestLog.IsOnMap then
        local onMap, hasLocalPOI = C_QuestLog.IsOnMap(questID)
        if onMap or hasLocalPOI then return store(true) end
    end

    if currentHeader and currentZone and currentHeader ~= "" and currentZone ~= "" then
        if currentHeader == currentZone then return store(true) end
    end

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

-- ============================================================
-- NEU / GEÄNDERT: OpenQuestInLog – reduzierte Version (Test 1)
-- ============================================================
-- C_SuperTrack.SetSuperTrackedQuestID wird BEWUSST NICHT aufgerufen.
-- Dieser Aufruf ist der Haupt-Taint-Verursacher in Retail (Questie hat
-- ihn aus demselben Grund aus "Forever"-Builds entfernt).
-- Blizzards natives UI setzt die Super-Track-Markierung ohnehin korrekt,
-- wenn der Nutzer die Quest im Questlog selbst anklickt.
--
-- Falls der GetAuraDataByIndex-Fehler mit dieser Version ZURÜCKKOMMT:
--   Test 2: C_QuestLog.SetSelectedQuest entfernen, nur
--           QuestMapFrame_OpenToQuestDetails aufrufen
--   Test 3: Nur ToggleQuestLog aufrufen (Karte öffnet ohne Vorauswahl)
-- ============================================================
function QuestLootBar:OpenQuestInLog(questID)
    if not questID then return end

    -- Test 1: SetSelectedQuest + QuestMapFrame_OpenToQuestDetails
    if C_QuestLog and C_QuestLog.SetSelectedQuest then
        pcall(C_QuestLog.SetSelectedQuest, questID)
    end

    if QuestMapFrame_OpenToQuestDetails then
        pcall(QuestMapFrame_OpenToQuestDetails, questID)
    elseif ToggleQuestLog then
        pcall(ToggleQuestLog)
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

    btn:EnableMouse(true)

    btn:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" and IsShiftKeyDown() then
            self:StartDrag()
        end
    end)

    -- GEÄNDERT: Linksklick öffnet wieder das Questlog (reduzierte Version)
    btn:SetScript("OnMouseUp", function(btnSelf, button)
        if button ~= "LeftButton" then return end
        if self.isDragging then
            self:StopDrag()
            return
        end
        if not IsShiftKeyDown() then
            self:OpenQuestInLog(btnSelf.questID)
        end
    end)

    btn:SetScript("OnEnter", function(btnSelf)
        if not btnSelf.itemName then return end
        GameTooltip:SetOwner(btnSelf, "ANCHOR_TOP")
        GameTooltip:AddLine(btnSelf.itemName, 1, 1, 1)
        GameTooltip:AddLine("Quest: " .. (btnSelf.questTitle or ""), 1, 0.82, 0)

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
            btn.count:SetTextColor(1, 0.35, 0.35)
        else
            btn.count:SetTextColor(1, 0.82, 0)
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
-- Update-Kette (umgebaut, flacher)
-- ============================================================

-- Prüft, ob ein einzelnes Zielobjekt angezeigt werden soll
function QuestLootBar:IsObjectiveVisible(obj)
    if not obj or not obj.text then return false end

    local objType       = obj.type or obj.objectiveType
    local objectiveType = obj.objectiveType or obj.type

    if HIDDEN_TYPES[objType] or HIDDEN_TYPES[objectiveType] then
        return false
    end

    local isMonster = (objType == "monster" or objectiveType == "kill")
    if isMonster and not self.showMonsters then
        return false
    end

    return true
end

-- Baut aus einem einzelnen Zielobjekt einen Button (oder aktualisiert ihn)
function QuestLootBar:AddObjectiveFromData(shown, questID, questTitle, oIndex, obj)
    local objType  = obj.type or obj.objectiveType
    local itemName = obj.text:match("^(.-):%s*%d+%s*/%s*%d+$") or obj.text
    local cur      = obj.numFulfilled or 0
    local req      = obj.numRequired or 1
    local isDone   = obj.finished == true

    local idFromText    = self:ExtractItemIDFromText(obj.text)
    local idFromQuestie = idFromText or
        self:GetQuestieObjectiveItemID(questID, oIndex, objType, itemName)
    local idFromName    = idFromQuestie or
        self:ResolveItemID(itemName)
    local itemID = idFromName

    -- ===== Debug =====
    if self.debugQuestID and questID == self.debugQuestID then
        local key = questID .. ":" .. tostring(oIndex)
        if not self.debugOnce[key] then
            self.debugOnce[key] = true
            print("|cff00ffffQLB-Debug|r questID=" .. questID
                .. " oIndex=" .. oIndex)
            print("  obj.text      = " .. tostring(obj.text))
            print("  itemName      = " .. tostring(itemName))
            print("  objType       = " .. tostring(obj.type)
                .. " / objectiveType=" .. tostring(obj.objectiveType))
            print("  idFromText    = " .. tostring(idFromText))
            print("  idFromQuestie = " .. tostring(idFromQuestie))
            print("  idFromName    = " .. tostring(idFromName))
            print("  -> itemID     = " .. tostring(itemID))
            print("  -> texture    = "
                .. tostring(self:GetItemTextureSafe(itemID or itemName, objType)))
        end
    end
    -- ===== /Debug =====

    return self:AddObjectiveButton(
        shown, questID, itemName, itemID,
        objType, questTitle, cur, req, isDone
    )
end

-- Fügt alle sichtbaren Ziele einer Quest hinzu
function QuestLootBar:AddObjectivesFromQuest(shown, questID, questTitle)
    local objectives = C_QuestLog.GetQuestObjectives(questID)
    if not objectives then return shown end

    for oIndex, obj in ipairs(objectives) do
        if self:IsObjectiveVisible(obj) then
            shown = self:AddObjectiveFromData(shown, questID, questTitle, oIndex, obj)
        end
    end
    return shown
end

-- Verarbeitet einen einzelnen Quest-Log-Eintrag (Header oder Quest)
-- Gibt (shown, currentHeader) zurück, damit der Header-Kontext erhalten bleibt
function QuestLootBar:ProcessQuestLogEntry(shown, info, currentHeader, currentZone)
    if not info then
        return shown, currentHeader
    end

    if info.isHeader then
        return shown, info.title or ""
    end

    if not info.questID then
        return shown, currentHeader
    end

    if not self:IsQuestInCurrentArea(info.questID, currentHeader, currentZone) then
        return shown, currentHeader
    end

    shown = self:AddObjectivesFromQuest(shown, info.questID, info.title)
    return shown, currentHeader
end

-- Schlanker Einstiegspunkt
function QuestLootBar:Update()
    if self.isDragging then return end

    -- NEU: Im Combat-Lockdown keine Updates.
    -- Aura-Daten können im Kampf als "Secret Values" markiert sein;
    -- Lesezugriffe aus tainted Code würden dann crashen.
    if InCombatLockdown() then
        self.queuedUpdate = true
        return
    end

    for _, btn in ipairs(self.buttons) do
        btn:Hide()
    end

    if not (C_QuestLog and C_QuestLog.GetNumQuestLogEntries) then
        return
    end

    local shown         = 0
    local currentZone   = GetRealZoneText() or ""
    local currentHeader = ""
    local numEntries    = C_QuestLog.GetNumQuestLogEntries()

    for qIndex = 1, numEntries do
        local info = C_QuestLog.GetInfo(qIndex)
        shown, currentHeader =
            self:ProcessQuestLogEntry(shown, info, currentHeader, currentZone)
    end
end

-- ============================================================
-- Events & Slash
-- ============================================================

function QuestLootBar:RegisterEvents()
    self.frame:SetScript("OnUpdate", function(_, elapsed)
        if self.isDragging then return end
        -- NEU: Kein Ticker-Update während Combat
        if InCombatLockdown() then return end
        self.ticker = self.ticker + elapsed
        if self.ticker >= self.TICKER_INTERVAL then
            self.ticker = 0
            self:Update()
        end
    end)

    self.frame:RegisterEvent("ADDON_LOADED")
    self.frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    self.frame:RegisterEvent("QUEST_LOG_UPDATE")
    self.frame:RegisterEvent("BAG_UPDATE")
    self.frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    self.frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    self.frame:RegisterEvent("QUEST_ACCEPTED")
    self.frame:RegisterEvent("QUEST_TURNED_IN")
    self.frame:RegisterEvent("QUEST_WATCH_UPDATE")
    -- NEU: Event für nachgeholte Updates nach Combat-Ende
    self.frame:RegisterEvent("PLAYER_REGEN_ENABLED")

    self.frame:SetScript("OnEvent", function(f, event, arg1)
        if event == "ADDON_LOADED" then
            if arg1 == self.addonName then
                self:LoadDB()
                f:UnregisterEvent("ADDON_LOADED")
            end
            return
        elseif event == "PLAYER_REGEN_ENABLED" then
            -- NEU: Nach Combat-Ende gepufferte Updates ausführen
            if self.queuedUpdate then
                self.queuedUpdate = false
                self:Update()
            end
            return
        elseif event == "ZONE_CHANGED_NEW_AREA"
            or event == "QUEST_ACCEPTED"
            or event == "QUEST_TURNED_IN" then
            self.textCache = {}
        elseif event == "GET_ITEM_INFO_RECEIVED" then
            if arg1 then
                self.pendingItemLoads[arg1] = nil
                self.textCache = {}
            end
        end

        -- NEU: Im Combat kein Update → puffern
        if InCombatLockdown() then
            self.queuedUpdate = true
            return
        end

        self:Update()
    end)
end

function QuestLootBar:HandleSlash(msg)
    local cmd = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")

    if cmd == "kills" or cmd == "monster" or cmd == "mobs" then
        self.showMonsters = not self.showMonsters
        self:SaveDB()
        local state = self.showMonsters and "AN" or "AUS"
        print("|cff33ff99QuestLootBar:|r Kill-Ziele sind jetzt " .. state)
        self:Update()

    elseif cmd:match("^debug%s+(%d+)$") then
        local id = tonumber(cmd:match("^debug%s+(%d+)$"))
        self.debugQuestID = id
        self.debugOnce = {}
        print("|cff33ff99QuestLootBar:|r Debug für Quest " .. id .. " aktiv")
        self:Update()

    elseif cmd == "debug off" then
        self.debugQuestID = nil
        self.debugOnce = {}
        print("|cff33ff99QuestLootBar:|r Debug aus")

    else
        print("|cff33ff99QuestLootBar:|r Nutze |cffffff00/qlb kills|r "
            .. "oder |cffffff00/qlb debug <questID>|r.")
    end
end

-- ============================================================
-- Addon initialisieren
-- ============================================================
local qlb = QuestLootBar:New(addonName)

SLASH_QUESTLOOTBAR1 = "/qlb"
SlashCmdList["QUESTLOOTBAR"] = function(msg)
    qlb:HandleSlash(msg)
end
