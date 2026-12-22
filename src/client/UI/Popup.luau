--!strict
-- Small dialogs: a confirm/info popup (one at a time) and short toasts (server Notify messages, sale results).
--   Popup.confirm(title, body, okText, onOk)   -- Cancel + OK
--   Popup.info(title, body)                     -- one OK button (e.g. "While you were away")
--   Popup.toast(text)

local Players = game:GetService("Players")

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)

local player = Players.LocalPlayer

local Popup = {}

local popupGui: ScreenGui? = nil
local titleLabel: TextLabel? = nil
local bodyLabel: TextLabel? = nil
local okButton: TextButton? = nil
local cancelButton: TextButton? = nil
local onOk: (() -> ())? = nil

local function hide()
	if popupGui then
		popupGui.Enabled = false
	end
	onOk = nil
end

local function build()
	local gui = Instance.new("ScreenGui")
	gui.Name = "Popup"
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.DisplayOrder = Theme.displayOrder.popup
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Theme.colors.backdrop
	backdrop.BackgroundTransparency = Theme.transparency.backdrop
	backdrop.BorderSizePixel = 0
	backdrop.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = Theme.sizes.popup
	panel.BackgroundColor3 = Theme.colors.panel
	panel.BorderSizePixel = 0
	Components.corner(panel)
	Components.stroke(panel)
	Components.padding(panel)
	local fit = Instance.new("UISizeConstraint")
	fit.MaxSize = Vector2.new(Theme.sizes.popup.X.Offset, math.huge)
	fit.Parent = panel
	panel.Size = UDim2.new(0.9, 0, 0, Theme.sizes.popup.Y.Offset)
	panel.Parent = gui
	Components.list(panel)

	titleLabel = Components.label("Title", "", "title", 1, panel)
	local body = Components.label("Body", "", "body", 2, panel)
	body.Size = UDim2.new(1, 0, 1, -(Theme.textSize.title + Theme.sizes.touchTarget + 4 * Theme.sizes.gap))
	body.AutomaticSize = Enum.AutomaticSize.None
	body.TextYAlignment = Enum.TextYAlignment.Top
	bodyLabel = body

	local row = Instance.new("Frame")
	row.Name = "Buttons"
	row.LayoutOrder = 3
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, Theme.sizes.touchTarget)
	row.Parent = panel
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.Padding = UDim.new(0, Theme.sizes.gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = row

	local cancel = Components.button("Cancel", "Cancel", Theme.colors.off, UDim2.new(0, 120, 1, 0), row)
	cancel.LayoutOrder = 1
	cancel.Activated:Connect(hide)
	cancelButton = cancel

	local ok = Components.button("Ok", "OK", Theme.colors.button, UDim2.new(0, 140, 1, 0), row)
	ok.LayoutOrder = 2
	ok.Activated:Connect(function()
		local callback = onOk
		hide()
		if callback then
			callback()
		end
	end)
	okButton = ok

	Components.bindScale(panel)
	gui.Parent = player:WaitForChild("PlayerGui")
	popupGui = gui
end

local function show(title: string, body: string, okText: string, withCancel: boolean, callback: (() -> ())?)
	if not popupGui then
		build()
	end
	local gui = popupGui :: ScreenGui
	(titleLabel :: TextLabel).Text = title;
	(bodyLabel :: TextLabel).Text = body;
	(okButton :: TextButton).Text = okText;
	(cancelButton :: TextButton).Visible = withCancel
	onOk = callback
	gui.Enabled = true
end

function Popup.confirm(title: string, body: string, okText: string, callback: () -> ())
	show(title, body, okText, true, callback)
end

function Popup.info(title: string, body: string)
	show(title, body, "OK", false, nil)
end

-- Toasts -----------------------------------------------------------------------------------------------------------

local toastGui: ScreenGui? = nil
local toastList: Frame? = nil
local toastCount = 0

function Popup.toast(text: string)
	if not toastGui then
		local gui = Instance.new("ScreenGui")
		gui.Name = "Toasts"
		gui.ResetOnSpawn = false
		gui.DisplayOrder = Theme.displayOrder.toast
		gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
		local list = Instance.new("Frame")
		list.Name = "List"
		list.BackgroundTransparency = 1
		list.AnchorPoint = Vector2.new(0.5, 0)
		list.Size = UDim2.fromScale(0.9, 0)
		list.AutomaticSize = Enum.AutomaticSize.Y
		local fit = Instance.new("UISizeConstraint")
		fit.MaxSize = Vector2.new(480, math.huge)
		fit.Parent = list
		local layout = Components.list(list)
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.Parent = gui
		gui.Parent = player:WaitForChild("PlayerGui")
		toastGui = gui
		toastList = list
	end
	local list = toastList :: Frame
	-- Under the top bar and the weather chip, so a toast never hides money or the weather countdown.
	list.Position = UDim2.new(0.5, 0, 0, Components.hudTopClearance(Components.currentScale(), true))
	toastCount += 1
	-- At most Theme.sizes.toastMax at once: the oldest goes first (a burst of Notify messages can't fill the screen).
	local shown: { TextLabel } = {}
	for _, child in list:GetChildren() do
		if child:IsA("TextLabel") then
			table.insert(shown, child)
		end
	end
	table.sort(shown, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for i = 1, #shown - Theme.sizes.toastMax + 1 do
		shown[i]:Destroy()
	end
	local label = Components.label("Toast", text, "body", toastCount, list)
	label.BackgroundColor3 = Theme.colors.panel
	label.BackgroundTransparency = 0.1
	label.TextXAlignment = Enum.TextXAlignment.Center
	Components.corner(label, Theme.sizes.smallCorner)
	Components.padding(label, Theme.sizes.gap)
	task.delay(Theme.sizes.toastSeconds, function()
		label:Destroy()
	end)
end

return Popup
