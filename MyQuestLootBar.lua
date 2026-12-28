local addonName, ns = ...

local qlb = ns.QuestLootBar:New(addonName)

SLASH_QUESTLOOTBAR1 = "/qlb"
SlashCmdList["QUESTLOOTBAR"] = function(msg)
    qlb:HandleSlash(msg)
end
