--!strict
-- Small builders shared by the code-built screens. Every look comes from Theme; nothing here keeps game state.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local MoneyFormat = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("MoneyFormat"))

local Theme = require(script.Parent.Theme)

local Components = {}

function Components.corner(parent: GuiObject, radius: UDim?)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = radius or Theme.sizes.corner
	corner.Parent = parent
end

function Components.stroke(parent: GuiObject, color: Color3?)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color or Theme.colors.panelStroke
	stroke.Thickness = Theme.sizes.stroke
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
end

function Components.padding(parent: GuiObject, px: number?)
	local pad = Instance.new("UIPadding")
	local p = UDim.new(0, px or Theme.sizes.padding)
	pad.PaddingTop = p
	pad.PaddingBottom = p
	pad.PaddingLeft = p
	pad.PaddingRight = p
	pad.Parent = parent
end

-- Vertical list; children are laid out by LayoutOrder.
function Components.list(parent: GuiObject, gap: number?): UIListLayout
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, gap or Theme.sizes.gap)
	layout.Parent = parent
	return layout
end

-- Transparent full-width frame that grows with its children.
function Components.group(name: string, order: number, parent: Instance): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.LayoutOrder = order
	frame.BackgroundTransparency = 1
	frame.Size = UDim2.fromScale(1, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.Parent = parent
	return frame
end

export type LabelStyle = "title" | "heading" | "body" | "small"

-- Full-width wrapping text that grows to fit (set Size afterwards for fixed layouts).
function Components.label(name: string, text: string, style: LabelStyle, order: number, parent: Instance): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.LayoutOrder = order
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 0)
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.Text = text
	label.TextWrapped = true
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextColor3 = if style == "small" then Theme.colors.textMuted else Theme.colors.text
	label.Font = if style == "title"
		then Theme.fonts.title
		elseif style == "heading" then Theme.fonts.heading
		else Theme.fonts.body
	label.TextSize = Theme.textSize[style]
	label.Parent = parent
	return label
end

-- Button with a word on it, at least Theme.sizes.touchTarget px in both directions. Use `.Activated` (touch, mouse
-- and gamepad alike); nothing relies on hover.
function Components.button(name: string, text: string, color: Color3, size: UDim2, parent: Instance): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Text = text
	button.Size = size
	button.BackgroundColor3 = color
	button.TextColor3 = Theme.colors.buttonText
	button.Font = Theme.fonts.button
	button.TextSize = Theme.textSize.button
	button.AutoButtonColor = true
	Components.corner(button, Theme.sizes.smallCorner)
	local min = Instance.new("UISizeConstraint")
	min.MinSize = Vector2.new(Theme.sizes.touchTarget, Theme.sizes.touchTarget)
	min.Parent = button
	button.Parent = parent
	return button
end

-- Shrinks text to fit a fixed-size label or button (TextScaled), between `minSize` and `maxSize` px.
function Components.fitText(target: GuiObject, maxSize: number, minSize: number?)
	(target :: any).TextScaled = true
	local cap = target:FindFirstChildOfClass("UITextSizeConstraint") or Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = maxSize
	cap.MinTextSize = minSize or 9
	cap.Parent = target
end

-- The UIScale bindScale applies right now (Theme.scale for the current viewport; 1 before a camera exists).
function Components.currentScale(): number
	local camera = Workspace.CurrentCamera
	if not camera then
		return 1
	end
	local viewport = camera.ViewportSize
	local short = math.min(viewport.X, viewport.Y)
	return math.clamp(short / Theme.scale.referenceShortSide, Theme.scale.minScale, Theme.scale.maxScale)
end

-- Px from the top of a DeviceSafeInsets ScreenGui to the first free row under the HUD top bar, and (with
-- `belowChip`) under the weather chip too. Screens that sit beside the HUD start here so they never cover it.
function Components.hudTopClearance(scale: number, belowChip: boolean): number
	local gap = Theme.sizes.gap
	local y = gap + Theme.sizes.hudTopHeight * scale + gap
	if belowChip then
		y += Theme.sizes.weatherChip.Y.Offset * scale + gap
	end
	return y
end

-- Px from the bottom of a DeviceSafeInsets ScreenGui to the first free row above the HUD bottom bar.
function Components.hudBottomClearance(scale: number): number
	return Theme.sizes.gap + Theme.sizes.hudBottomHeight * scale + Theme.sizes.gap
end

-- UIScale under `target`, kept at Theme.scale for the current viewport. `onScale(scale)` runs on every change so
-- scale-sized frames can divide by it and still fit the screen. Returns a disconnect function.
function Components.bindScale(target: GuiObject, onScale: ((number) -> ())?): () -> ()
	local uiScale = Instance.new("UIScale")
	uiScale.Parent = target
	local cameraConn: RBXScriptConnection? = nil

	local function update()
		if not Workspace.CurrentCamera then
			return
		end
		local scale = Components.currentScale()
		uiScale.Scale = scale
		if onScale then
			onScale(scale)
		end
	end

	local function watchCamera()
		if cameraConn then
			cameraConn:Disconnect()
			cameraConn = nil
		end
		local camera = Workspace.CurrentCamera
		if camera then
			cameraConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(update)
		end
		update()
	end

	local swapConn = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	watchCamera()

	return function()
		swapConn:Disconnect()
		if cameraConn then
			cameraConn:Disconnect()
		end
	end
end

-- Removes every GuiObject child (keeps layouts, padding and constraints).
function Components.clear(parent: Instance)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

export type Modal = {
	gui: ScreenGui,
	panel: Frame,
	title: TextLabel,
	toolbar: GuiObject?, -- fixed row under the header (filters), when asked for
	content: ScrollingFrame,
	footer: Frame?, -- fixed row at the bottom (actions), when asked for
}

-- Full-screen modal: backdrop (sinks taps, never closes), panel with a header (title + Close), an optional fixed
-- toolbar, a scrolling content area and an optional fixed footer. Hidden until gui.Enabled = true.
function Components.modal(
	name: string,
	titleText: string,
	displayOrder: number,
	withToolbar: boolean,
	withFooter: boolean,
	onClose: () -> (),
	parent: Instance
): Modal
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.DisplayOrder = displayOrder
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Theme.colors.backdrop
	backdrop.BackgroundTransparency = Theme.transparency.backdrop
	backdrop.BorderSizePixel = 0
	backdrop.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = Theme.sizes.panel
	panel.BackgroundColor3 = Theme.colors.panel
	panel.BorderSizePixel = 0
	Components.corner(panel)
	Components.stroke(panel)
	local maxSize = Instance.new("UISizeConstraint")
	maxSize.MaxSize = Theme.sizes.panelMaxSize
	maxSize.Parent = panel
	panel.Parent = gui

	local pad = Theme.sizes.padding
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, Theme.sizes.headerHeight)
	header.BackgroundColor3 = Theme.colors.header
	header.BorderSizePixel = 0
	Components.corner(header)
	header.Parent = panel

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(pad, 0)
	title.Size = UDim2.new(1, -(Theme.sizes.closeButtonWidth + 3 * pad), 1, 0)
	title.Font = Theme.fonts.title
	title.TextSize = Theme.textSize.title
	title.TextColor3 = Theme.colors.text
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Text = titleText
	title.Parent = header

	local close = Components.button(
		"Close",
		"Close",
		Theme.colors.closeButton,
		UDim2.fromOffset(Theme.sizes.closeButtonWidth, Theme.sizes.touchTarget),
		header
	)
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.Position = UDim2.new(1, -pad, 0.5, 0)
	close.Activated:Connect(onClose)

	local top = Theme.sizes.headerHeight
	local toolbar: GuiObject? = nil
	if withToolbar then
		local bar = Instance.new("ScrollingFrame")
		bar.Name = "Toolbar"
		bar.BackgroundTransparency = 1
		bar.BorderSizePixel = 0
		bar.Position = UDim2.fromOffset(0, top)
		bar.Size = UDim2.new(1, 0, 0, Theme.sizes.toolbarHeight)
		bar.CanvasSize = UDim2.new()
		bar.AutomaticCanvasSize = Enum.AutomaticSize.X
		bar.ScrollingDirection = Enum.ScrollingDirection.X
		bar.ScrollBarThickness = 0
		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.VerticalAlignment = Enum.VerticalAlignment.Center
		layout.Padding = UDim.new(0, Theme.sizes.gap)
		layout.Parent = bar
		local barPad = Instance.new("UIPadding")
		barPad.PaddingLeft = UDim.new(0, pad)
		barPad.PaddingRight = UDim.new(0, pad)
		barPad.Parent = bar
		bar.Parent = panel
		toolbar = bar
		top += Theme.sizes.toolbarHeight
	end

	local bottom = 0
	local footer: Frame? = nil
	if withFooter then
		local bar = Instance.new("Frame")
		bar.Name = "Footer"
		bar.AnchorPoint = Vector2.new(0, 1)
		bar.Position = UDim2.fromScale(0, 1)
		bar.Size = UDim2.new(1, 0, 0, Theme.sizes.footerHeight)
		bar.BackgroundColor3 = Theme.colors.header
		bar.BorderSizePixel = 0
		Components.corner(bar)
		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.VerticalAlignment = Enum.VerticalAlignment.Center
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		layout.Padding = UDim.new(0, Theme.sizes.gap)
		layout.Parent = bar
		local barPad = Instance.new("UIPadding")
		barPad.PaddingLeft = UDim.new(0, pad)
		barPad.PaddingRight = UDim.new(0, pad)
		barPad.Parent = bar
		bar.Parent = panel
		footer = bar
		bottom = Theme.sizes.footerHeight
	end

	local content = Instance.new("ScrollingFrame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(0, top)
	content.Size = UDim2.new(1, 0, 1, -(top + bottom))
	content.CanvasSize = UDim2.new()
	content.AutomaticCanvasSize = Enum.AutomaticSize.Y
	content.ScrollingDirection = Enum.ScrollingDirection.Y
	content.ScrollBarThickness = Theme.sizes.scrollBar
	content.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	Components.padding(content)
	Components.list(content)
	content.Parent = panel

	Components.bindScale(panel, function(scale: number)
		local base = Theme.sizes.panel
		panel.Size = UDim2.fromScale(base.X.Scale / scale, base.Y.Scale / scale)
	end)

	gui.Parent = parent
	return { gui = gui, panel = panel, title = title, toolbar = toolbar, content = content, footer = footer }
end

-- Abbreviated money: 950, 12.3K, 4.56M, 7.89B ... (shared with the server's leaderstats: Util/MoneyFormat).
function Components.money(n: number): string
	return MoneyFormat.abbreviate(n)
end

function Components.duration(seconds: number): string
	local h = seconds // 3600
	local m = (seconds % 3600) // 60
	if h > 0 then
		return string.format("%dh %02dm", h, m)
	end
	if m > 0 then
		return string.format("%dm", m)
	end
	return string.format("%ds", math.floor(seconds))
end

return Components
