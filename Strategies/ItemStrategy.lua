local _, ns = ...
ns.Strategies = ns.Strategies or {}

-- ============================================================
-- Native Strategy (nur Blizzard-APIs / Fallback)
-- ============================================================
local NativeItemStrategy = {}
NativeItemStrategy.__index = NativeItemStrategy
NativeItemStrategy.name = "Native"

function NativeItemStrategy:New(addon)
    return setmetatable({ addon = addon }, self)
end

function NativeItemStrategy:IsAvailable()
    return true
end

function NativeItemStrategy:ResolveItemID(questID, objIndex, objType, itemName, rawText)
    if objType == "monster" then return nil end

    local id = self.addon:ExtractItemIDFromText(rawText)
    if id then return id end

    return self.addon:ResolveItemID(itemName)
end

function NativeItemStrategy:GetTexture(itemID, itemName, objType)
    return self.addon:GetItemTextureSafe(itemID or itemName, objType)
end

-- ============================================================
-- Questie Strategy ( nutzt QuestieDB, falls geladen )
-- ============================================================
local QuestieItemStrategy = {}
QuestieItemStrategy.__index = QuestieItemStrategy
QuestieItemStrategy.name = "Questie"

function QuestieItemStrategy:New(addon)
    return setmetatable({ addon = addon }, self)
end

function QuestieItemStrategy:IsAvailable()
    if type(QuestieLoader) ~= "table" or type(QuestieLoader.ImportModule) ~= "function" then
        return false
    end
    local ok, QuestieDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    return ok and type(QuestieDB) == "table" and type(QuestieDB.GetQuest) == "function"
end

function QuestieItemStrategy:ResolveItemID(questID, objIndex, objType, itemName, rawText)
    if objType == "monster" then return nil end

    local id = self.addon:ExtractItemIDFromText(rawText)
    if id then return id end

    return self.addon:GetQuestieObjectiveItemID(questID, objIndex, objType, itemName)
end

function QuestieItemStrategy:GetTexture(itemID, itemName, objType)
    return self.addon:GetItemTextureSafe(itemID or itemName, objType)
end

-- ============================================================
-- Composite Strategy (Questie zuerst, Fallback auf Native)
-- ============================================================
local CompositeItemStrategy = {}
CompositeItemStrategy.__index = CompositeItemStrategy
CompositeItemStrategy.name = "Auto (Questie+Native)"

function CompositeItemStrategy:New(primary, fallback)
    return setmetatable({
        primary = primary,
        fallback = fallback,
    }, self)
end

function CompositeItemStrategy:IsAvailable()
    return (self.primary and self.primary:IsAvailable())
        or (self.fallback and self.fallback:IsAvailable())
end

function CompositeItemStrategy:ResolveItemID(questID, objIndex, objType, itemName, rawText)
    local id
    if self.primary and self.primary:IsAvailable() then
        id = self.primary:ResolveItemID(questID, objIndex, objType, itemName, rawText)
    end
    if not id and self.fallback then
        id = self.fallback:ResolveItemID(questID, objIndex, objType, itemName, rawText)
    end
    return id
end

function CompositeItemStrategy:GetTexture(itemID, itemName, objType)
    if self.primary and self.primary:IsAvailable() then
        return self.primary:GetTexture(itemID, itemName, objType)
    end
    return self.fallback:GetTexture(itemID, itemName, objType)
end

-- ============================================================
-- Factory
-- ============================================================
function ns.Strategies.CreateItemStrategy(addon, mode)
    mode = (mode or "auto"):lower()
    local native = NativeItemStrategy:New(addon)
    local questie = QuestieItemStrategy:New(addon)

    if mode == "native" then
        return native
    elseif mode == "questie" then
        return questie:IsAvailable() and questie or native
    else
        if questie:IsAvailable() then
            return CompositeItemStrategy:New(questie, native)
        end
        return native
    end
end
