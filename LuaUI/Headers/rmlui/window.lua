--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- An RmlUi document that behaves like a Chili window: saved and docked position,
-- HUD presets, dragging, tweak mode, UI scale, tooltips, translations and
-- hiding with the interface. The document's body is the window.
-- Author: moss-orbit-9f339e. License: GNU GPL, v2 or later.
--
-- local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")
-- window = RmlWindow.New(widget, {name = "votes", document = "...", ...})
--
-- All positions and sizes are in Chili units, which equal dp.
--
-- Parameters of New:
--   name             name of the Chili window this replaces; saved positions and HUD presets use it
--   document         path of the .rml file
--   model, modelName data model; the body has data-model="<modelName>"
--   x, y, right, bottom, width, height   numbers or "50%", used until a position was saved;
--                    without width or height the content decides
--   minWidth, minHeight, draggable, resizable, tweakDraggable, tweakResizable, noClickThrough,
--   dockable, dockableSavePositionOnly, dockableNoResize, fixedRatio   as in Chili
--   passClicks       has a tooltip and space + click, but other clicks go to the game;
--                    may be changed later as window.passClicks
--   tooltip          of the whole window
--   optionsPath      opened by clicking the window while space is held
--   OnResize(width, height)
--   OnTranslate()    the language changed; not called for the first language
-- The window starts hidden. Returns nil and logs an error if RmlUi can't show it.

local RmlWindow = {}
RmlWindow.__index = RmlWindow

local CONTEXT_NAME = "shared"
local TOOLTIP_DOCUMENT = "LuaUI/Widgets/rmlui/tooltip.rml"
local TOOLTIP_OFFSET = 20
local WHEEL_STEP = 30
local NO_TOOLTIP = "NONE"
local LOG_SECTION = "RmlWindow"
local ID_ATTRIBUTE = "zk-window-id"

-- RmlUi button number to the number Chili and the engine call-ins use.
local MOUSE_BUTTON = {[0] = 1, [1] = 3, [2] = 2}
local TEXT_INPUT_TYPE = {text = true, password = true}

local spGetModKeyState = Spring.GetModKeyState
local spGetMouseState  = Spring.GetMouseState
local spIsGUIHidden    = Spring.IsInterfaceHidden or Spring.IsGUIHidden
local abs, floor       = math.abs, math.floor
local max, min         = math.max, math.min

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Text

local RML_ESCAPES = {
	["&"] = "&amp;",
	["<"] = "&lt;",
	[">"] = "&gt;",
	['"'] = "&quot;",
	["\n"] = "<br/>",
	["{"] = "&#123;", -- two of them would start a data expression
	["}"] = "&#125;",
}

function RmlWindow.Escape(text)
	return (tostring(text):gsub('[&<>"\n{}]', RML_ESCAPES))
end

local Escape = RmlWindow.Escape

-- RmlUi decodes the text of an element twice, but an attribute only once.
local function EscapeText(text)
	return (Escape(text):gsub("&amp;", "&amp;amp;"))
end

-- The white-space value that also breaks lines at "\n".
local LINE_BREAK_STYLE = {normal = "pre-line", nowrap = "pre", ["pre-line"] = "pre-line", ["pre-wrap"] = "pre-wrap", pre = "pre"}

local NO_BREAK_SPACE = "\194\160"

-- RmlUi gives a line in a <span> no height if nothing is in it.
local function FillEmptyLines(lineBreaks)
	return "\n" .. (NO_BREAK_SPACE .. "\n"):rep(#lineBreaks - 1)
end

-- Each <br/> costs another draw call, line breaks inside one text do not.
local function PieceToRml(piece, color, whiteSpace, atLineStart)
	if piece:find("^ +$") then -- RmlUi drops a piece that is only spaces
		piece = ("&nbsp;"):rep(#piece)
	else
		local lineBreakStyle = LINE_BREAK_STYLE[whiteSpace]
		if whiteSpace == "nowrap" and (piece:find("  ") or (atLineStart and piece:find("^ "))) then
			lineBreakStyle = nil -- "pre" would show these spaces
		end
		piece = piece:gsub("\n+", FillEmptyLines)
		if atLineStart and piece:find("^\n") then
			piece = NO_BREAK_SPACE .. piece
		end
		local count, leading = 0, ""
		if lineBreakStyle and not color then
			leading, piece = piece:match("^(\n*)(.*)$")
		end
		if lineBreakStyle then
			piece, count = piece:gsub("(%S)\n%f[^%s%z]", "%1\001")
		end
		piece = EscapeText(piece):gsub("\001", "\n")
		if count > 0 then
			color = (color or "") .. "white-space: " .. lineBreakStyle .. ";"
			return Escape(leading) .. '<span style="' .. color .. '">' .. piece .. "</span>"
		end
		piece = Escape(leading) .. piece
	end
	return color and ('<span style="' .. color .. '">' .. piece .. "</span>") or piece
end

-- Whether a word is wider than half a line. RmlUi would split any word after a change of colour,
-- like Chili the ports only allow it for these.
function RmlWindow.HasLongWord(text, size, width)
	for word in text:gsub("\255...", ""):gmatch("[^%s]+") do
		if 1.2*size*#word > width then
			return true
		end
	end
	return false
end

local function KeepSpaces(spaces)
	return NO_BREAK_SPACE:rep(#spaces - 1) .. " "
end

local function SpacesOfTextBox(piece, atLineStart)
	if piece:find("^ +$") then
		return piece
	end
	piece = piece:gsub("  +", KeepSpaces):gsub("\n ", "\n" .. NO_BREAK_SPACE)
	if atLineStart then
		piece = piece:gsub("^ ", NO_BREAK_SPACE)
	end
	return piece
end

-- A colour code can contain the byte of a line break.
local function RemoveEmptyLines(text)
	local lines, lineStart, pos, hasText = {}, 1, 1, false
	while true do
		local code = text:find("[\255\008\n]", pos)
		hasText = hasText or (code or #text + 1) > pos
		local byte = code and text:byte(code)
		if byte == 255 then
			pos = code + 4
		elseif byte == 8 then
			pos = code + 1
		else
			if hasText then
				lines[#lines + 1] = text:sub(lineStart, (code or 0) - 1)
			end
			if not code then
				return table.concat(lines, "\n")
			end
			lineStart, pos, hasText = code + 1, code + 1, false
		end
	end
end

-- Turns text with engine colour codes (\255rgb, \008) and line breaks into RML.
-- With lineByLine a colour ends at the end of its line, as in Chili's TextBox. In a
-- Label it goes on. A TextBox also leaves out empty lines and shows every space.
-- whiteSpace is that of the element, if it is known.
function RmlWindow.ToRml(text, lineByLine, whiteSpace)
	text = tostring(text)
	if lineByLine then
		text = RemoveEmptyLines(text)
	end
	local out, color, pos, atLineStart = {}, nil, 1, true
	while true do
		local code = text:find((lineByLine and color) and "[\255\008\n]" or "[\255\008]", pos)
		local piece = text:sub(pos, (code or 0) - 1):gsub("\t", "  ") -- as wide as in Chili
		if lineByLine then
			piece = SpacesOfTextBox(piece, atLineStart)
		end
		if piece ~= "" then
			out[#out + 1] = PieceToRml(piece, color, whiteSpace, atLineStart)
			atLineStart = piece:find("\n$") ~= nil
		end
		if not code then
			break
		end
		color = nil
		pos = code + 1
		if text:byte(code) == 255 then
			local r, g, b = text:byte(code + 1, code + 3)
			if not b then
				break
			end
			color = ("color: rgb(%d, %d, %d);"):format(r, g, b)
			pos = code + 4
		elseif text:byte(code) == 10 then
			pos = code -- the line break belongs to the text after the colour
		end
	end
	return table.concat(out)
end

-- {r, g, b, a} with 0-1 components, as used by Chili, to an RCSS colour.
function RmlWindow.ToColor(color)
	return ("rgba(%d, %d, %d, %d)"):format(
		floor(color[1]*255 + 0.5), floor(color[2]*255 + 0.5), floor(color[3]*255 + 0.5), floor((color[4] or 1)*255 + 0.5))
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Scale and screen

local function GetScale()
	return (WG.uiScale and WG.uiScale > 0 and WG.uiScale) or 1
end

local function GetScreenSize()
	local vsx, vsy = Spring.Orig.GetViewSizes()
	local scale = GetScale()
	return vsx/scale, vsy/scale
end

local function Resolve(value, whole)
	if type(value) == "string" then
		return whole*tonumber(value:match("^(.-)%%$"))/100
	end
	return value
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Images
-- The engine gives RmlUi images whose colours are not multiplied by their alpha,
-- which makes half transparent pixels glow. So <texture> elements get a corrected
-- copy, shared by all widgets.

local function DrawCorrected(files)
	gl.Clear(GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
	gl.Color(1, 1, 1, 1)
	gl.BlendFuncSeparate(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA, GL.ONE, GL.ONE_MINUS_SRC_ALPHA)
	for i = 1, #files do
		gl.Texture(files[i])
		gl.TexRect(-1, -1, 1, 1, 0, 0, 1, 1)
	end
	gl.Texture(false)
	gl.BlendFunc(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
end

local function DrawPendingImages()
	local images = WG.RmlImages
	if not images or not next(images.pending) then
		return
	end
	gl.Blending(true)
	for texture, files in pairs(images.pending) do
		gl.RenderToTexture(texture, DrawCorrected, files)
		gl.GenerateMipmap(texture)
	end
	images.pending = {}
end

-- Returns the src of a <texture> element for an image file or "#unitDefID", with the
-- image backFile behind it if there is one.
function RmlWindow.GetImage(file, backFile)
	WG.RmlImages = WG.RmlImages or {textures = {}, pending = {}}
	local images = WG.RmlImages
	local key = backFile and (backFile .. "\n" .. file) or file
	local texture = images.textures[key]
	if texture then
		return texture
	end
	local files = {backFile or file, backFile and file}
	local width, height = 0, 0
	for i = 1, #files do
		local info = gl.TextureInfo(files[i])
		width, height = max(width, info and info.xsize or 0), max(height, info and info.ysize or 0)
	end
	texture = width > 0 and gl.CreateTexture(width, height, {
		min_filter = GL.LINEAR_MIPMAP_LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
		fbo = true,
	})
	if not texture then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Could not load image " .. file)
		return file
	end
	images.textures[key] = texture
	images.pending[texture] = files
	return texture
end

local function CorrectImages(element)
	local textures = element:GetElementsByTagName("texture")
	for i = 1, #textures do
		local file = textures[i]:GetAttribute("src")
		if file and file ~= "" and file:sub(1, 1) ~= "!" then
			textures[i]:SetAttribute("src", RmlWindow.GetImage(file))
		end
	end
end

-- RmlUi tells an element about its new size before it updates the size that images
-- are drawn with, so they keep the previous size. Setting a border radius makes it
-- build the image again. The layout runs after Update, so it takes until the next one.
function RmlWindow:_RefreshImages()
	local all = self.staleImages
	self.staleImages = all and all > 1 and all - 1 or nil
	self.checkImages = self.checkImages and self.checkImages > 1 and self.checkImages - 1 or nil
	local textures = self.document:GetElementsByTagName("texture")
	local sizes = self.imageSizes
	if #textures ~= #sizes then
		all = true
		sizes = {}
		self.imageSizes = sizes
	end
	for i = 1, #textures do
		local texture = textures[i]
		local left, top = texture.absolute_left, texture.absolute_top
		-- As RmlUi rounds the size it draws.
		local size = (floor(left + texture.offset_width + 0.5) - floor(left + 0.5))
			.. "x" .. (floor(top + texture.offset_height + 0.5) - floor(top + 0.5))
		if all or sizes[i] ~= size then
			sizes[i] = size
			texture.style["border-top-left-radius"] = "0px"
		end
	end
end

-- The size of an image in a box if it keeps its proportions. Without the image, the size of the box.
function RmlWindow.FitImage(file, width, height)
	local info = file and gl.TextureInfo(file)
	if not (info and info.xsize > 0 and info.ysize > 0) then
		return width, height
	end
	local scale = min(width/info.xsize, height/info.ysize)
	return info.xsize*scale, info.ysize*scale
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Tooltip and hover state shared with Chili

-- The engine does not tell Chili that the mouse is over an RmlUi document, and
-- many widgets ask Chili's screen whether the mouse is over the interface.
local hoverControl

local function SetChiliHover(window, tooltip)
	WG.RmlUiHover = window
	local Chili = WG.Chili
	if not Chili then
		return
	end
	local screen0 = Chili.Screen0
	if not hoverControl then
		hoverControl = Chili.Control:New{name = "rmlui_hover", width = 0, height = 0, noFont = true}
	end
	hoverControl.tooltip = tooltip
	local last = Chili.UnlinkSafe(screen0._lastHoveredControl)
	if last ~= hoverControl then
		if last then
			last:MouseOut()
		end
		screen0.hoveredControl = Chili.MakeWeakLink(hoverControl)
		screen0._lastHoveredControl = screen0.hoveredControl
	end
	screen0.currentTooltip = tooltip
end

local function ClearChiliHover(window)
	if WG.RmlUiHover ~= window then
		return
	end
	WG.RmlUiHover = nil
	local screen0 = WG.Chili and WG.Chili.Screen0
	if screen0 and hoverControl and WG.Chili.UnlinkSafe(screen0._lastHoveredControl) == hoverControl then
		screen0.hoveredControl = nil
		screen0._lastHoveredControl = nil
		screen0.currentTooltip = nil
	end
end

-- document:Hide() would also bring the window that was used last to the front.
local function HideDocument(document)
	document.style.visibility = "hidden"
end

-- One for all windows of the widget.
local tooltipDocument, tooltipText, tooltipWindow

function RmlWindow:_HideTooltip()
	if tooltipWindow == self then
		tooltipWindow, tooltipText = nil, nil
		HideDocument(tooltipDocument)
	end
end

function RmlWindow:_GetTooltipDocument()
	tooltipDocument = tooltipDocument or self.context:LoadDocument(TOOLTIP_DOCUMENT, self.documentWidget)
	return tooltipDocument
end

local function CloseTooltipDocument()
	if tooltipDocument then
		tooltipDocument:Close()
		tooltipDocument, tooltipWindow, tooltipText = nil, nil, nil
	end
end

function RmlWindow:_ShowTooltip(text)
	local document = self:_GetTooltipDocument()
	if not document then
		return
	end
	tooltipWindow = self
	if tooltipText ~= text then
		document:GetElementById("tooltip-text").inner_rml = RmlWindow.ToRml(text, true)
		document:Show(RmlUi.RmlModalFlag.None, RmlUi.RmlFocusFlag.None)
		document:PullToFront()
		tooltipText = text
	end
	local scale = GetScale()
	local vsx, vsy = Spring.Orig.GetViewSizes()
	local mx, my = spGetMouseState()
	local x = min(mx + TOOLTIP_OFFSET, vsx - document.offset_width - 2*scale)
	local y = min(vsy - my + TOOLTIP_OFFSET, vsy - document.offset_height - 2*scale)
	document.style.left = floor(max(0, x)) .. "px"
	document.style.top = floor(max(0, y)) .. "px"
end

-- The unit of "BuildUnit<name>", "Build<name>" and "Morph <unitDefID>...". The cursor tooltip widget draws these.
local function GetTooltipUnitDef(tooltip)
	if tooltip:find("^BuildUnit") then
		return UnitDefNames[tooltip:sub(10)]
	elseif tooltip:find("^Build") then
		return UnitDefNames[tooltip:sub(6)]
	elseif tooltip:find("^Morph") then
		return UnitDefs[tonumber(tooltip:match("%d+"))]
	end
end

function RmlWindow:_FindTooltip()
	local element = self.passedElement or self.context.hover_element
	while element do
		local tooltip = self.tooltips[element.id] or element:GetAttribute("tooltip")
		if tooltip then
			return tooltip
		end
		element = element.parent_node
	end
	return self.tooltip or self.tooltips[self.document.id]
end

function RmlWindow:_IsMouseInside()
	local scale = GetScale()
	local _, vsy = Spring.Orig.GetViewSizes()
	local mx, my, _, _, _, outside = spGetMouseState()
	local x, y = mx/scale, (vsy - my)/scale
	return not outside and x >= self.x and x < self.x + self.width and y >= self.y and y < self.y + self.height
end

-- Whether the mouse is over a part that lets clicks through, and not over another document.
function RmlWindow:_FindPassedElement()
	self.passedElement = nil
	if not self:_IsMouseInside() then
		return false
	end
	local element = self.context.hover_element
	if element and element.owner_document then
		return false
	end
	local mx, my = spGetMouseState()
	local _, vsy = Spring.Orig.GetViewSizes()
	local point
	for id in pairs(self.tooltips) do
		element = self:GetElement(id)
		if element and element:IsClassSet("zk-pass-clicks") and element.visible then
			point = point or RmlUi.Vector2f.new(mx, vsy - my)
			if element:IsPointWithinElement(point) then
				self.passedElement = element
				return true
			end
		end
	end
	return self.passClicks and (self.optionsPath or self.tooltip or self.tooltips[self.document.id])
		and #self.document:GetElementsByClassName("zk-pass-clicks") == 0
end

function RmlWindow:_HasSpaceClick()
	local tooltip = self.tooltip or self.tooltips[self.document.id]
	return self.optionsPath or self.clicks[self.document.id] or (tooltip and GetTooltipUnitDef(tooltip))
end

function RmlWindow:_IsOwnElement(element)
	local document = element and element.owner_document
	return (document and document:GetAttribute(ID_ATTRIBUTE) == self.documentID) or false
end

function RmlWindow:_UpdateHover(dt)
	local wasPassed = self.hoverPassed
	self.hoverPassed = self:_FindPassedElement()
	if self.hoverPassed then
		self.checkHover = false
		self.hovered = true
	elseif self.checkHover or wasPassed then
		self.checkHover = false
		if not self:_IsOwnElement(self.context.hover_element) then
			self:_EndHover()
		end
	end
	if not self.hovered then
		return
	end
	local tooltip = self:_FindTooltip()
	local mx, my = spGetMouseState()
	if mx ~= self.hoverX or my ~= self.hoverY then
		self.hoverX, self.hoverY = mx, my
		self.hoverTime = 0
	else
		self.hoverTime = self.hoverTime + dt
	end
	if WG.RmlUiCursorTooltip then -- a widget that shows all tooltips
		SetChiliHover(self, tooltip)
		self:_HideTooltip()
		return
	end
	if tooltip == "" or tooltip == NO_TOOLTIP then
		SetChiliHover(self, NO_TOOLTIP)
		self:_HideTooltip()
		return
	end
	local isUnit = tooltip and GetTooltipUnitDef(tooltip)
	SetChiliHover(self, (isUnit and tooltip) or (tooltip and NO_TOOLTIP) or nil)
	local _, _, meta = spGetModKeyState()
	if tooltip and not isUnit and (meta or self.hoverTime >= RmlWindow.GetTooltipDelay()) then
		self:_ShowTooltip(tooltip)
	else
		self:_HideTooltip()
	end
end

function RmlWindow.GetTooltipDelay()
	local option = WG.GetWidgetOption and WG.GetWidgetOption("Chili Selections & CursorTip v2", "Settings/HUD Panels/Tooltip", "tooltip_delay")
	return (option and option.value) or 0
end

function RmlWindow:_EndHover()
	if self.hovered then
		self.hovered = false
		self.hoverX = nil
		self:_HideTooltip()
		ClearChiliHover(self)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Position and size
-- x, y, width and height are plain fields, read by Chili Docking.

function RmlWindow:_ApplyGeometry()
	local scale = GetScale()
	local style = self.document.style
	local left = floor(self.x*scale + 0.5) .. "px"
	local top = floor(self.y*scale + 0.5) .. "px"
	local width = floor(self.width*scale + 0.5) .. "px"
	local height = floor(self.height*scale + 0.5) .. "px"
	if left ~= self.styleLeft then
		self.styleLeft = left
		style.left = left
	end
	if top ~= self.styleTop then
		self.styleTop = top
		style.top = top
	end
	if width ~= self.styleWidth and not self.autoWidth then
		self.styleWidth = width
		self.staleImages = 2
		style.width = width
	end
	if height ~= self.styleHeight and not self.autoHeight then
		self.styleHeight = height
		self.staleImages = 2
		style.height = height
	end
end

local function IsSame(a, b)
	return abs(a - b) < 1
end

-- A window that grows at the edge moves in, and back when it shrinks. Docking saves and
-- sets the place it was moved to, which is not a new one.
local function GetWanted(new, wanted, movedIn)
	if new and not (movedIn and IsSame(new, movedIn)) then
		return new, nil
	end
	return wanted, movedIn
end

function RmlWindow:SetPos(x, y, width, height)
	if not self.document then
		return
	end
	local oldWidth, oldHeight = self.width, self.height
	local screenWidth, screenHeight = GetScreenSize()
	self.width = max(self.minWidth, width or oldWidth)
	self.height = max(self.minHeight, height or oldHeight)
	self.wantedX, self.movedInX = GetWanted(x, self.wantedX, self.movedInX)
	self.wantedY, self.movedInY = GetWanted(y, self.wantedY, self.movedInY)
	self.x = max(0, min(self.wantedX, screenWidth - self.width))
	self.y = max(0, min(self.wantedY, screenHeight - self.height))
	if not IsSame(self.x, self.wantedX) then
		self.movedInX = self.x
	end
	if not IsSame(self.y, self.wantedY) then
		self.movedInY = self.y
	end
	self:_ApplyGeometry()
	if self.OnResize and (self.width ~= oldWidth or self.height ~= oldHeight) then
		self.OnResize(self.width, self.height)
	end
end

function RmlWindow:Resize(width, height)
	self:SetPos(nil, nil, width, height)
end

local function GetDefaultGeometry(params, contentWidth, contentHeight)
	local screenWidth, screenHeight = GetScreenSize()
	local width = Resolve(params.width, screenWidth) or contentWidth or params.minWidth or 10
	local height = Resolve(params.height, screenHeight) or contentHeight or params.minHeight or 10
	local x = Resolve(params.x, screenWidth)
	local y = Resolve(params.y, screenHeight)
	if not x then
		x = params.right and (screenWidth - Resolve(params.right, screenWidth) - width) or 0
	end
	if not y then
		y = params.bottom and (screenHeight - Resolve(params.bottom, screenHeight) - height) or 0
	end
	return x, y, width, height
end

-- Where the window would be if nobody had moved it. A size that depends on the content
-- has to be given.
function RmlWindow:_GetDefaults(contentWidth, contentHeight)
	local x, y, width, height = GetDefaultGeometry(self.params, contentWidth, contentHeight)
	local screenWidth, screenHeight = GetScreenSize()
	width, height = max(self.minWidth, width), max(self.minHeight, height)
	return {
		x = max(0, min(x, screenWidth - width)),
		y = max(0, min(y, screenHeight - height)),
		width = width,
		height = height,
	}
end

-- Without a given width or height the content decides; docking needs to know the result.
function RmlWindow:_UpdateAutoSize()
	if not (self.autoWidth or self.autoHeight) then
		return
	end
	local document = self.document
	local scale = GetScale()
	local width = self.autoWidth and max(self.minWidth, document.offset_width/scale) or self.width
	local height = self.autoHeight and max(self.minHeight, document.offset_height/scale) or self.height
	if document.offset_width == 0 or (IsSame(width, self.width) and IsSame(height, self.height)) then
		return
	end
	local old, new = self.defaults, self:_GetDefaults(width, height)
	self.defaults = new
	self:SetPos(IsSame(self.x, old.x) and new.x or nil, IsSame(self.y, old.y) and new.y or nil, width, height)
end

function RmlWindow:_LoadSavedGeometry()
	if not (self.dockable and WG.Docking_GetWindowSettings) then
		return
	end
	local x, y, width, height = WG.Docking_GetWindowSettings(self.name)
	if not x then
		return
	end
	self.moved = true -- for widgets that place their windows themselves
	if (self.resizable or self.tweakResizable) and not self.dockableNoResize then
		self:SetPos(x, y, width, height)
	else
		self:SetPos(x, y)
	end
end

function RmlWindow:_ApplyDefaultGeometry()
	local new = self:_GetDefaults()
	self.defaults = new
	self:SetPos(new.x, new.y, new.width, new.height)
end

-- What still has its default is worked out again. Otherwise the place stays, as in Chili.
-- A window that would be outside the screen moves in until the screen is large enough again.
function RmlWindow:_ScreenChanged()
	self.context.dp_ratio = GetScale()
	self.staleImages = 2
	local screenWidth, screenHeight = GetScreenSize()
	self.screenWidth, self.screenHeight = screenWidth, screenHeight
	local old, new = self.defaults, self:_GetDefaults(self.width, self.height)
	self.defaults = new
	local x, y = self.x, self.y
	local width = IsSame(self.width, old.width) and new.width or self.width
	local height = IsSame(self.height, old.height) and new.height or self.height
	-- Docking would put the window back to the old place, unless a preset gave it a new one.
	local savedX, savedY
	if self.dockable and WG.Docking_GetWindowSettings then
		savedX, savedY = WG.Docking_GetWindowSettings(self.name)
	end
	local isSaved = savedX and IsSame(savedX, x) and IsSame(savedY, y)
	local kept = self.keptPlace
	if IsSame(x, old.x) then
		x = new.x
	elseif kept and IsSame(x, kept.shownX) then
		x = kept.x
	end
	if IsSame(y, old.y) then
		y = new.y
	elseif kept and IsSame(y, kept.shownY) then
		y = kept.y
	end
	self:SetPos(x, y, width, height)
	self.keptPlace = {x = x, y = y, shownX = self.x, shownY = self.y}
	if isSaved then
		WG.SetWindowPosAndSize(self.name, self.x, self.y, self.width, self.height)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Dragging, resizing and tweak mode

-- With passClicks the window only takes the mouse while space is held and does something.
function RmlWindow:_UpdateMouseCatch()
	local catch = self.tweak and (self.canDrag or self.canResize)
	local _, _, meta = spGetModKeyState()
	if meta ~= self.meta then
		self.meta = meta
		if #self.document:GetElementsByClassName("zk-pass-clicks") > 0 then
			self.document:SetClass("zk-space", meta)
		end
	end
	if self.passClicks then
		catch = catch or self.heldButton or (meta and self:_HasSpaceClick())
	else
		catch = catch or self.canDrag or self.noClickThrough
	end
	catch = (catch and true) or false
	if catch ~= self.catchesMouse then
		self.catchesMouse = catch
		self.document.style["pointer-events"] = catch and "auto" or "none"
	end
end

function RmlWindow:_UpdateTweak(tweak)
	if tweak == self.tweak then
		return
	end
	self.tweak = tweak
	local canDrag = self.draggable or (tweak and self.tweakDraggable)
	local canResize = self.resizable or (tweak and self.tweakResizable)
	self.canDrag, self.canResize = canDrag, canResize
	local style = self.document.style
	style.drag = canDrag and "drag" or "none"
	self:_UpdateMouseCatch()
	self.tweakOverlay.style.display = (tweak and (canDrag or canResize)) and "block" or "none"
	self.tweakOverlay:SetClass("zk-resizable", canResize or false)
	self.resizeHandle.style.display = canResize and "block" or "none"
end

function RmlWindow:SetResizable(resizable)
	self.resizable = resizable
	local tweak = self.tweak
	self.tweak = nil
	self:_UpdateTweak(tweak)
end

function RmlWindow:_AddDecoration(class)
	local element = self.document:AppendChild(self.document:CreateElement("div"))
	element:SetClass(class, true)
	element.style.display = "none"
	return element
end

function RmlWindow:_OnDrag(mx, my)
	local scale = GetScale()
	local start = self.dragStart
	self.moved = true
	if start.resize then
		self:SetPos(start.x, start.y,
			min(start.width + (mx - start.mx)/scale, self.screenWidth - start.x),
			min(start.height + (my - start.my)/scale, self.screenHeight - start.y))
	else
		self:SetPos(start.x + (mx - start.mx)/scale, start.y + (my - start.my)/scale)
	end
	self.wantedX, self.wantedY = self.x, self.y
	self.movedInX, self.movedInY = nil, nil
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Mouse and keyboard

-- Calls func(window, event) for an event of RmlUi, like dragstart.
-- RmlUi replaces the environment of the function it is given, so the widget's
-- own functions are only ever called through this closure. The engine never frees
-- it, so it must not hold on to the window or a function.
function RmlWindow:Listen(event, func, capture)
	local ref = self.ref
	local index = #ref + 1
	ref[index] = func
	self.document:AddEventListener(event, function(ev)
		if ref.window then
			ref[index](ref.window, ev)
		end
	end, capture or false)
end

function RmlWindow:_FindClickId(element)
	while element do
		local id = element.id
		if self.clicks[id] then
			return id
		end
		element = element.parent_node
	end
end

-- As in the context menu widget, which does not get clicks on RmlUi windows.
function RmlWindow:_OpenUnitStats()
	local tooltip = self:_FindTooltip()
	local ud = tooltip and GetTooltipUnitDef(tooltip)
	local _, activeCommand = Spring.GetActiveCommand()
	if not (ud and WG.MakeStatsWindow) or activeCommand then
		return false
	end
	local mx, my = spGetMouseState()
	self.afterRelease = function()
		WG.MakeStatsWindow(ud, mx, my)
	end
	return true
end

-- While a button is held that was pressed on the map, RmlUi must not see the mouse. It would
-- take the release if a window or an element appeared below the place where it was pressed.
-- Returns whether such a button is down.
function RmlWindow:_LeaveMouseToGame()
	local mx, my, left, middle, right = spGetMouseState()
	if left or middle or right then
		self.mouseLeft = true
		self.context:ProcessMouseLeave()
		return true
	end
	if self.mouseLeft then
		self.mouseLeft = false
		local _, vsy = Spring.Orig.GetViewSizes()
		self.context:ProcessMouseMove(mx, vsy - my - 1, 0)
	end
	return false
end

-- Windows stay visible in a cutscene, but take no clicks.
local function IsInCutscene()
	return WG.Cutscene and WG.Cutscene.IsInCutscene()
end

-- The press does nothing else.
local function SwallowPress(self, ev)
	self.swallowClick = true
	ev:StopPropagation()
end

local function OnMouseDown(self, ev)
	local button = ev.parameters.button
	local target = ev.target_element
	WG.RmlMouseButton = MOUSE_BUTTON[button] -- widgets don't get these clicks otherwise
	self.heldButton = button
	self.swallowClick = false
	if button == 0 then
		-- Tells _UpdateHeldButton that the button is down. RmlUi takes it away at the release, but
		-- only sets it itself when the mouse is inside the window and not on a part that sticks out.
		self.document:SetPseudoClass("active", true)
	end
	if IsInCutscene() then
		self.wantBlur = true
		SwallowPress(self, ev)
		return
	end
	local _, _, meta = spGetModKeyState()
	if meta and not self.tweak then
		local handled = button == 0 and self:_OpenUnitStats()
		if self.optionsPath and not handled then
			self.afterRelease = function()
				WG.crude.OpenPath(self.optionsPath)
				WG.crude.ShowMenu()
			end
			handled = true
		end
		if handled then
			SwallowPress(self, ev)
			return
		end
	end
	self.pressedId = self:_FindClickId(target)
	self.pressedButton = button
	if button == 0 then
		self.dragStart = {
			mx = ev.parameters.mouse_x,
			my = ev.parameters.mouse_y,
			x = self.x,
			y = self.y,
			width = self.width,
			height = self.height,
			resize = target:IsClassSet("zk-window-resize"),
		}
	end
end

local function OnMouseUp(self, ev)
	local pressedId = self.pressedId
	self.pressedId = nil
	WG.RmlMouseButton = nil
	self.heldButton = nil
	self.wantUnfocus = true
	if self.swallowClick or IsInCutscene() then
		ev:StopPropagation()
		return
	end
	if pressedId and not self.dragging and ev.parameters.button == self.pressedButton
			and self:_FindClickId(ev.target_element) == pressedId then
		self.clicks[pressedId](MOUSE_BUTTON[self.pressedButton])
	end
end

local function OnClickCapture(self, ev)
	if self.swallowClick or self.dragging or IsInCutscene() then
		ev:StopPropagation()
	end
end

local function IsWindowDrag(ev)
	local element = ev.target_element
	return element.tag_name == "body" or element:IsClassSet("zk-window-resize") or element:IsClassSet("zk-window-tweak")
end

local function OnDragStart(self, ev)
	self.dragging = self.dragStart and IsWindowDrag(ev) and (self.dragStart.resize or self.canDrag)
end

local function OnDrag(self, ev)
	if self.dragging and not IsInCutscene() then
		self:_OnDrag(ev.parameters.mouse_x, ev.parameters.mouse_y)
	end
end

local function OnDragEnd(self)
	WG.RmlMouseButton = nil
	self.dragging = false
end

local function OnMouseOver(self)
	self.hovered = true
end

local function OnMouseOut(self)
	self.checkHover = true
end

local function IsTextField(element)
	if element.tag_name == "input" then
		return TEXT_INPUT_TYPE[element:GetAttribute("type") or "text"]
	end
	return element.tag_name == "textarea"
end

local function OnFocus(self, ev)
	if IsTextField(ev.target_element) then
		self.textFocus = true
		Spring.SDLStartTextInput()
	end
end

local function OnBlur(self, ev)
	if IsTextField(ev.target_element) then
		self.textFocus = false
		Spring.SDLStopTextInput()
	end
end

-- As far as a Chili scroll panel moves, and at once. A middle click does not start
-- RmlUi's autoscroll.
local function OnMouseScroll(self, ev)
	if ev.parameters.autoscroll or IsInCutscene() then
		ev:StopPropagation()
		return
	end
	local delta = ev.parameters.wheel_delta_y
	local element = ev.target_element
	while element and delta ~= 0 do
		local overflow = element.style["overflow-y"]
		if (overflow == "auto" or overflow == "scroll") and element.scroll_height > element.client_height then
			element.scroll_top = element.scroll_top + WHEEL_STEP*GetScale()*delta
			ev:StopPropagation()
			return
		end
		element = element.parent_node
	end
end

local function OnChange(self, ev)
	local func = self.changes[ev.target_element.id]
	if func then
		func(ev.parameters.value)
	end
end

-- The engine offers the key names as a function or as a table, depending on its version.
local function GetKeys()
	local keys = RmlUi.key_identifier
	return (type(keys) == "function" and keys()) or keys
end

local function OnKeyDown(self, ev)
	local keys = GetKeys()
	local key = ev.parameters.key_identifier
	if key == keys.ESCAPE or ((key == keys.RETURN or key == keys.NUMPADENTER) and ev.target_element.tag_name == "input") then
		self.wantBlur = true
	end
end

-- Keys go to the game again. Some element always has the focus, and in a window with a text
-- field that one would take the tab key. So the document of the tooltip gets it, which has no
-- such field and, as it is hidden, may come to the front.
function RmlWindow:_ReleaseFocus()
	self.wantBlur = false
	self.wantUnfocus = false
	local focus = self.context.focus_element
	if self:_IsOwnElement(focus) then
		local document = self:_GetTooltipDocument()
		if document then
			document:Focus()
		end
		-- RmlUi gives the focus back to the last element of a document when another
		-- document is hidden, so the element itself has to lose it too. While it has the
		-- focus, Blur would raise this window above one that the click has just opened.
		if focus.tag_name ~= "body" then
			focus:Blur()
		end
	end
end

-- Calls func(button) with the engine's button number when the element with this
-- id is clicked. Any mouse button counts, as with Chili's OnClick.
function RmlWindow:OnClick(id, func)
	self.clicks[id] = func
end

-- Calls func(value) when a select, input or textarea with this id has a new value, also
-- when it was set by code. Not for check boxes, use OnClick.
function RmlWindow:OnChange(id, func)
	self.changes[id] = func
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Content
-- These functions remember what they wrote, because any write makes RmlUi lay out
-- the document again. Only use them on elements which the document keeps.

function RmlWindow:GetElement(id)
	local element = self.elements[id]
	if not element and self.document then
		element = self.document:GetElementById(id)
		self.elements[id] = element
	end
	return element
end

-- Writing to a closed window does nothing.
function RmlWindow:_Changed(id, key, value)
	if not self.document then
		return false
	end
	local written = self.written[id]
	if not written then
		written = {}
		self.written[id] = written
	end
	if written[key] == value then
		return false
	end
	written[key] = value
	self.checkImages = 2
	return true
end

local function IsTransparent(color)
	return color == "transparent" or color:find("^rgba%(.*, 0%)$") ~= nil
end

-- text may contain colour codes and line breaks. Not for an element with others inside.
function RmlWindow:SetText(id, text, lineByLine)
	if self:_Changed(id, "#text", text) then
		local element = self:GetElement(id)
		element.inner_rml = RmlWindow.ToRml(text, lineByLine, not self.unstyled and element.style["white-space"] or nil)
	end
end

function RmlWindow:SetStyle(id, property, value)
	if self:_Changed(id, property, value) then
		local style = self:GetElement(id).style
		local transparent = self.transparent[id]
		if property == "decorator" and transparent then
			transparent.decorator = tostring(value)
			return
		end
		style[property] = tostring(value)
		if property == "image-color" then
			-- RmlUi also draws what is fully transparent.
			if IsTransparent(value) then
				self.transparent[id] = transparent or {decorator = self.written[id].decorator}
				style.decorator = "none"
			elseif transparent then
				self.transparent[id] = nil
				style.decorator = transparent.decorator
			end
		end
	end
end

-- display is "block" by default.
function RmlWindow:SetShown(id, shown, display)
	self:SetStyle(id, "display", shown and (display or "block") or "none")
end

-- Always writes, because a click changes the check box as well.
function RmlWindow:SetChecked(id, checked)
	local box = self:GetElement(id)
	if checked then
		box:SetAttribute("checked", "")
	else
		box:RemoveAttribute("checked")
	end
end

-- For a bar with the full width and "transform-origin: 0 0". Not with SetStyle and "width",
-- which lays out the document and checks its images again.
function RmlWindow:SetProgress(id, fraction)
	if not self.document then
		return
	end
	local written = self.written[id] or {}
	self.written[id] = written
	if written["#progress"] ~= fraction then
		written["#progress"] = fraction
		self:GetElement(id).style.transform = "scaleX(" .. fraction .. ")"
	end
end

function RmlWindow:SetClass(id, class, enabled)
	enabled = (enabled and true) or false
	if self:_Changed(id, "." .. class, enabled) then
		self:GetElement(id):SetClass(class, enabled)
	end
end

function RmlWindow:SetAttribute(id, attribute, value)
	if self:_Changed(id, "@" .. attribute, value) then
		self:GetElement(id):SetAttribute(attribute, value)
	end
end

-- file is an image file or "#unitDefID"; nil shows nothing. backFile is drawn behind it, for
-- example the frame of a unit picture. That is cheaper than an element of its own.
function RmlWindow:SetImage(id, file, backFile)
	if self:_Changed(id, "#image", file and (file .. "\n" .. (backFile or "")) or "") then
		local element = self:GetElement(id)
		if file then
			element:SetAttribute("src", RmlWindow.GetImage(file, backFile))
		end
		element.style.display = file and "block" or "none"
	end
end

-- An empty id sets the tooltip of the whole window.
function RmlWindow:SetTooltip(id, tooltip)
	if id == "" then
		self.tooltip = tooltip
		return
	end
	self.tooltips[id] = tooltip
end

-- Forgets the clicks and tooltips of elements whose id starts with "<id>-".
function RmlWindow:_ForgetInside(id)
	local prefix = id .. "-"
	for _, list in ipairs({self.elements, self.written, self.transparent, self.tooltips, self.clicks, self.changes}) do
		for key in pairs(list) do
			if key:sub(1, #prefix) == prefix then
				list[key] = nil
			end
		end
	end
end

-- Replaces everything inside an element. Elements inside it are looked up again.
-- Ids inside it that have clicks or tooltips should start with "<id>-".
function RmlWindow:SetRml(id, rml)
	if not self.document then
		return
	end
	local element = self:GetElement(id)
	self:_ForgetInside(id)
	self.elements = {}
	self.written = {}
	self.passedElement = nil
	self.staleImages = 2
	self.unstyled = 2
	element.inner_rml = rml
	CorrectImages(element)
end

-- For lists: adds an element with this content to another one. Ids inside it should
-- start with "<id>-", so that RemoveElement can forget them.
function RmlWindow:AddElement(parentId, id, class, rml)
	local element = self.document:CreateElement("div")
	element = self:GetElement(parentId):AppendChild(element)
	if self.written[parentId] then
		self.written[parentId]["#text"] = nil
	end
	element.id = id
	element.class_name = class
	element.inner_rml = rml or ""
	CorrectImages(element)
	self.elements[id] = element
	self.staleImages = 2
	self.unstyled = 2
	return element
end

function RmlWindow:RemoveElement(id)
	if not self.document then
		return
	end
	local element = self:GetElement(id)
	self:_ForgetInside(id)
	self.written[id], self.transparent[id], self.tooltips[id], self.clicks[id], self.changes[id] = nil, nil, nil, nil, nil
	self.elements = {}
	self.passedElement = nil
	self.staleImages = 2
	element.parent_node:RemoveChild(element)
end

-- Writes a value of the data model if it changed.
function RmlWindow:Set(key, value)
	if not self.document then
		return
	end
	if self.model[key] ~= value then
		self.dm[key] = value
		self.checkImages = 2
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Visibility

function RmlWindow:_UpdateVisibility()
	if not self.document then
		return
	end
	local shown = self.visible and not self.guiHidden
	if shown == self.shown then
		return
	end
	self.shown = shown
	if shown then
		self.staleImages = 2
		self:_LeaveMouseToGame()
		self.document:Show(RmlUi.RmlModalFlag.None, RmlUi.RmlFocusFlag.None)
	else
		self:_ReleaseFocus()
		self:_EndHover()
		self.dragging = false
		HideDocument(self.document)
	end
end

local function SetDockable(self, dockable)
	WG.DockableWindows = WG.DockableWindows or {}
	local windows = WG.DockableWindows
	if dockable then
		self:_LoadSavedGeometry()
		windows[#windows + 1] = self
		return
	end
	for i = 1, #windows do
		if windows[i] == self then
			table.remove(windows, i)
			return
		end
	end
end

function RmlWindow:SetVisibility(visible)
	if not self.document then
		return
	end
	visible = (visible and true) or false
	if visible == self.visible then
		return
	end
	self.visible = visible
	if visible then
		self:BringToFront()
	end
	if self.dockable then
		SetDockable(self, visible)
	end
	self:_UpdateVisibility()
end

function RmlWindow:Show()
	self:SetVisibility(true)
end

-- Above the other RmlUi windows. A window does this by itself when it opens.
function RmlWindow:BringToFront()
	if self.document then
		self.document:PullToFront()
	end
end

function RmlWindow:Hide()
	self:SetVisibility(false)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Life cycle

-- Widgets with handler = true see the real widget handler.
local function IsTweakMode(widget)
	local handler = widget.widgetHandler
	if widget.whInfo.handler then
		return handler.tweakMode
	end
	return handler:InTweakMode()
end

-- The list of a drop-down closes when it loses the focus. The focus is on the part that was
-- clicked. The first child of the drop-down is the arrow.
local function IsListOpen(element)
	while element and element.tag_name ~= "select" do
		element = element.parent_node
	end
	return element and element:GetChild(0):IsPseudoClassSet("checked")
end

-- There is no event for a button released outside of the window. RmlUi tells only for the
-- left one that it is up; another one counts as released when the mouse leaves.
function RmlWindow:_UpdateHeldButton()
	if not self.heldButton then
		-- A window that opens under the mouse earlier would get the release.
		local func = self.afterRelease
		if func then
			self.afterRelease = nil
			func()
		end
		return
	end
	local held
	if self.heldButton == 0 then
		held = self.document:IsPseudoClassSet("active")
	else
		held = self:_IsOwnElement(self.context.hover_element)
	end
	if not (held and self.shown) then
		self.heldButton = nil
		self.pressedId = nil
		self.wantUnfocus = true
		WG.RmlMouseButton = nil
	end
end

function RmlWindow:_Update(dt)
	-- New elements get the style of their class when RmlUi updates, after the widgets.
	self.unstyled = self.unstyled and self.unstyled > 1 and self.unstyled - 1 or nil
	if self.heldButton or self.afterRelease then
		self:_UpdateHeldButton()
	end
	local guiHidden = spIsGUIHidden()
	if guiHidden ~= self.guiHidden then
		self.guiHidden = guiHidden
		self:_UpdateVisibility()
	end
	local pressedOutside = self:_LeaveMouseToGame()
	if not self.shown then
		return
	end
	self:_UpdateTweak(IsTweakMode(self.widget))
	self:_UpdateMouseCatch()
	self:_UpdateAutoSize()
	if self.staleImages or self.checkImages then
		self:_RefreshImages()
	end
	local listOpen = IsListOpen(self.context.focus_element)
	if self.wantBlur or (IsInCutscene() and self:_IsOwnElement(self.context.focus_element))
			or (self.wantUnfocus and not self.textFocus and not listOpen) or (listOpen and pressedOutside) then
		self:_ReleaseFocus()
	end
	self:_UpdateHover(dt)
end

-- Every widget includes its own copy of this file, so these are its windows.
local openWindows = {}

-- The widget handler only guards functions which exist when the widget is loaded.
local function CallWindows(widget, name, func, ...)
	local allOk = true
	for i = #openWindows, 1, -1 do
		local window = openWindows[i]
		if window then
			local ok, err = pcall(func, window, ...)
			if not ok then
				allOk = false
				Spring.Log(LOG_SECTION, LOG.ERROR, "Error in " .. name .. " of " .. widget.whInfo.name .. ": " .. tostring(err))
			end
		end
	end
	return allOk
end

-- For the RmlUi switch, which goes back to the original.
local function SetFailed(widget)
	WG.RmlUiFailed = WG.RmlUiFailed or {}
	WG.RmlUiFailed[widget.whInfo.name] = true
end

local function StopWidget(widget)
	SetFailed(widget)
	if widget.whInfo.handler then
		widget.widgetHandler:RemoveWidget(widget)
	else
		widget.widgetHandler:RemoveWidget()
	end
end

local function RegisterCallIn(widget, name)
	local handler = widget.widgetHandler
	if widget.whInfo.handler then
		handler:UpdateWidgetCallIn(name, widget)
	else
		handler:UpdateCallIn(name)
	end
end

local function Hook(widget, name, func)
	local original = widget[name]
	widget[name] = function(w, ...)
		if not CallWindows(widget, name, func, ...) then
			StopWidget(widget)
			return
		end
		if original then
			return original(w, ...)
		end
	end
	RegisterCallIn(widget, name)
end

-- The windows are still there in the widget's own Shutdown, and close even if it fails.
local function HookShutdown(widget)
	local original = widget.Shutdown
	widget.Shutdown = function(w, ...)
		local ok, err = true, nil
		if original then
			ok, err = pcall(original, w, ...)
		end
		CallWindows(widget, "Shutdown", RmlWindow.Dispose)
		CloseTooltipDocument()
		if WG.RmlUiHover and WG.RmlUiHover.widget == widget then -- Dispose failed
			WG.RmlUiHover = nil
		end
		if not ok then
			error(err, 0)
		end
	end
	RegisterCallIn(widget, "Shutdown")
end

local hooked = false

local function HookWidget(widget)
	if hooked then
		return
	end
	hooked = true
	Hook(widget, "Update", RmlWindow._Update)
	Hook(widget, "DrawGenesis", DrawPendingImages)
	Hook(widget, "ViewResize", RmlWindow._ScreenChanged)
	HookShutdown(widget)
end

-- Removes the document and the data model. Called when the widget shuts down.
function RmlWindow:Dispose()
	if not self.document then
		return
	end
	for i = 1, #openWindows do
		if openWindows[i] == self then
			table.remove(openWindows, i)
			break
		end
	end
	self:Hide()
	self:_HideTooltip()
	if self.heldButton then
		WG.RmlMouseButton = nil
	end
	if self.translationName then
		WG.ShutdownTranslation(self.translationName)
	end
	self.document:Close()
	self.document = nil
	if WG.RmlWindows[self.name] == self then
		WG.RmlWindows[self.name] = nil
	end
	for key in pairs(self.ref) do
		self.ref[key] = nil
	end
	setmetatable(self.documentWidget, nil)
	self.elements = {}
	if self.dm then
		self.context:RemoveDataModel(self.modelName)
		self.dm = nil
		for key, value in pairs(self.model) do -- the engine keeps this table as long as a function in it leads to self
			if type(value) == "function" then
				self.model[key] = nil
			end
		end
	end
end

local function CreateWindow(widget, params)
	local context = RmlUi and RmlUi.GetContext(CONTEXT_NAME)
	if not context then
		Spring.Log(LOG_SECTION, LOG.ERROR, "RmlUi is not available for " .. params.name)
		return
	end
	return setmetatable({
		widget = widget,
		params = params,
		context = context,
		name = params.name,
		model = params.model or {},
		modelName = params.modelName,
		x = 0,
		y = 0,
		wantedX = 0,
		wantedY = 0,
		width = 0,
		height = 0,
		minWidth = params.minWidth or 10,
		minHeight = params.minHeight or 10,
		autoWidth = not params.width,
		autoHeight = not params.height,
		draggable = params.draggable,
		resizable = params.resizable,
		tweakDraggable = params.tweakDraggable,
		tweakResizable = params.tweakResizable,
		noClickThrough = params.noClickThrough,
		dockable = params.dockable ~= false,
		dockableSavePositionOnly = params.dockableSavePositionOnly,
		dockableNoResize = params.dockableNoResize,
		fixedRatio = params.fixedRatio,
		optionsPath = params.optionsPath,
		passClicks = params.passClicks,
		tooltip = params.tooltip,
		visible = false,
		shown = false,
		hoverTime = 0,
		guiHidden = spIsGUIHidden(),
		drawnAboveChili = true, -- for Chili Docking
		-- What the engine keeps after the window is closed only reaches the widget through these.
		ref = {},
		documentWidget = setmetatable({}, {__index = widget, __newindex = widget}),
		elements = {},
		written = {},
		transparent = {}, -- the decorators of elements that are not drawn
		tooltips = {},
		clicks = {},
		changes = {},
		imageSizes = {},
	}, RmlWindow)
end

local function OpenWindow(self)
	local widget, params, context = self.widget, self.params, self.context
	context.dp_ratio = GetScale()
	self.ref.window = self
	WG.RmlWindowCount = (WG.RmlWindowCount or 0) + 1
	self.documentID = tostring(WG.RmlWindowCount)
	self.screenWidth, self.screenHeight = GetScreenSize()
	if self.modelName then
		self.dm = context:OpenDataModel(self.modelName, self.model, widget)
	end
	self.document = context:LoadDocument(params.document, self.documentWidget)
	if not self.document or (self.modelName and not self.dm) then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Failed to open " .. params.document)
		return false
	end

	self.document:SetAttribute(ID_ATTRIBUTE, self.documentID)
	CorrectImages(self.document)
	self.document.style["box-sizing"] = "border-box"
	self.tweakOverlay = self:_AddDecoration("zk-window-tweak")
	self.resizeHandle = self:_AddDecoration("zk-window-resize")

	self:Listen("mousedown", OnMouseDown, true)
	self:Listen("mouseup", OnMouseUp, true)
	self:Listen("click", OnClickCapture, true)
	self:Listen("dragstart", OnDragStart)
	self:Listen("drag", OnDrag)
	self:Listen("dragend", OnDragEnd)
	self:Listen("mouseover", OnMouseOver)
	self:Listen("mouseout", OnMouseOut)
	self:Listen("focus", OnFocus, true)
	self:Listen("blur", OnBlur, true)
	self:Listen("keydown", OnKeyDown, true)
	self:Listen("change", OnChange, true)
	self:Listen("mousescroll", OnMouseScroll)

	self:_ApplyDefaultGeometry()
	self:_LoadSavedGeometry()
	self:_UpdateTweak(false)
	self.OnResize = params.OnResize

	if params.OnTranslate then
		local isFirst = true -- the first call comes at once
		self.translationName = widget.whInfo.name .. " " .. self.name
		WG.InitializeTranslation(function()
			if not isFirst then
				params.OnTranslate()
			end
		end, self.translationName)
		isFirst = false
	end

	WG.RmlWindows = WG.RmlWindows or {} -- all windows by name, also hidden ones
	WG.RmlWindows[self.name] = self
	openWindows[#openWindows + 1] = self
	HookWidget(widget)
	return true
end

-- What a window that could not open leaves behind would be in the way of the next one.
local function CloseFailedWindow(self)
	self.ref.window = nil
	if self.document then
		pcall(self.document.Close, self.document)
	end
	if self.dm then
		pcall(self.context.RemoveDataModel, self.context, self.modelName)
	end
	if self.translationName then
		pcall(WG.ShutdownTranslation, self.translationName)
	end
end

function RmlWindow.New(widget, params)
	local self = CreateWindow(widget, params)
	if not self then
		SetFailed(widget)
		return
	end
	local ok, result = pcall(OpenWindow, self)
	if ok and result then
		return self
	end
	if not ok then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Error while opening " .. params.name .. ": " .. tostring(result))
	end
	CloseFailedWindow(self)
	SetFailed(widget)
end

return RmlWindow
