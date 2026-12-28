local _, ns = ...
ns.UI = ns.UI or {}

function ns.UI.GetOrCreateButton(addon, index)
    if addon.buttons[index] then return addon.buttons[index] end

    local btn = CreateFrame("Frame", nil, addon.frame)
    btn:SetSize(38, 38)

    local row = math.floor((index - 1) / addon.COLS)
    local col = (index - 1) % addon.COLS
    btn:SetPoint("TOPLEFT", col * 42, -row * 42)

    btn.icon = btn:CreateTexture(nil, "ARTWORK")
    btn.icon:SetAllPoints()

    btn.count = btn:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    btn.count:SetPoint("BOTTOMRIGHT", -2, 2)

    btn:EnableMouse(true)

    btn:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" and IsShiftKeyDown() then
            addon:StartDrag()
        end
    end)

    btn:SetScript("OnMouseUp", function(btnSelf, button)
        if button ~= "LeftButton" then return end
        if addon.isDragging then
            addon:StopDrag()
            return
        end

        local now = (GetTime and GetTime()) or 0
        if now < (addon.dragBlockUntil or 0) then
            return
        end

        if not IsShiftKeyDown() then
            addon:OpenQuestInLog(btnSelf.questID)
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

    addon.buttons[index] = btn
    return btn
end

function ns.UI.AddObjectiveButton(addon, shown, questID, itemName, itemID, objType, title, cur, req, isFinished)
    shown = shown + 1
    local btn = ns.UI.GetOrCreateButton(addon, shown)
    local strategy = addon.itemStrategy
    local texture = strategy and strategy:GetTexture(itemID, itemName, objType)
        or addon:GetItemTextureSafe(itemID or itemName, objType)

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
