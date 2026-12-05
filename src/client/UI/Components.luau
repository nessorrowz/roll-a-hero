--!strict
-- Small builders shared by the code-built screens. Every look comes from Theme; nothing here keeps game state.

local Workspace = game:GetService("Workspace")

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

-- UIScale under `target`, kept at Theme.scale for the current viewport. `onScale(scale)` runs on every change so
-- scale-sized frames can divide by it and still fit the screen. Returns a disconnect function.
function Components.bindScale(target: GuiObject, onScale: ((number) -> ())?): () -> ()
	local uiScale = Instance.new("UIScale")
	uiScale.Parent = target
	local cameraConn: RBXScriptConnection? = nil

	local function update()
		local camera = Workspace.CurrentCamera
		if not camera then
			return
		end
		local viewport = camera.ViewportSize
		local short = math.min(viewport.X, viewport.Y)
		local scale = math.clamp(short / Theme.scale.referenceShortSide, Theme.scale.minScale, Theme.scale.maxScale)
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

return Components
