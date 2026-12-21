-- Sets the width of the inline option box it sits in, so two boxes can share a row.
-- The options library always draws an inline box at full width, and the copy that
-- runs can come from any installed addon, so the width is set here instead of in
-- the library.
--
--   boxWidth = { type = "description", name = "", order = 999,
--                dialogControl = "ArcUI_BoxWidth", arg = 0.49 },
--
-- arg is the share of the row (0 to 1). Keep it last in the box.

local Type, Version = "ArcUI_BoxWidth", 1
local AceGUI = LibStub and LibStub("AceGUI-3.0", true)
if not AceGUI or (AceGUI:GetWidgetVersion(Type) or 0) >= Version then return end

local function Noop() end

local function Constructor()
    local frame = CreateFrame("Frame", nil, UIParent)
    frame:Hide()

    local widget = { frame = frame, type = Type }

    function widget:OnAcquire()
        -- The row layout adds 3 for spacing, so -3 makes this take no room.
        frame.height = -3
    end

    function widget:SetParent(box)
        frame:SetParent(box.content)
        self.parent = box
        local option = self:GetUserData("option")
        local share = option and option.arg
        if type(share) == "number" and share > 0 and share <= 1 then
            box:SetRelativeWidth(share)
            -- Boxes of different heights line up at the top of the row.
            box.alignoffset = 0
            self.box = box
        end
    end

    function widget:OnRelease()
        -- Boxes are pooled and shared with every addon: hand it back clean.
        if self.box then
            self.box.alignoffset = nil
            self.box = nil
        end
    end

    widget.SetText = Noop
    widget.SetFontObject = Noop

    return AceGUI:RegisterAsWidget(widget)
end

AceGUI:RegisterWidgetType(Type, Constructor, Version)
