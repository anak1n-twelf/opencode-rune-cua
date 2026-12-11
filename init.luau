--!strict
-- Cua halo: an animated halo around the window an agent is driving through cua-driver, so the
-- person watching knows which window is being touched.
--
-- Ported from opencode-rune-cua, which sat an MCP proxy in front of `cua-driver mcp` and read a
-- copy of the traffic. Rune needs no proxy: the host already hands every tool call to the plugin
-- as a server event, so the window comes from message.part.updated and cua-driver stays configured
-- exactly as it is. The drawing lives in a small Rust sidecar (native/), because the contract
-- cannot express what the halo needs: per-pixel alpha, a z-order slot directly above its target
-- instead of above every window, and exclusion from screen capture so the agent never sees it.
--
-- Contract 1.13 with capability gates: the halo needs App:PluginDataDir (1.15) to find the
-- sidecar; reduced motion (1.14) and the screen-reader announcement (1.15) are used when present.

local plugin = require("@opencode/plugin")
local ui = require("@opencode/ui")
local Targets = require("@self/targets")

type Target = Targets.Target
type ToolState = { status: string?, input: any, metadata: any, content: any }
type ToolPart = { id: string?, name: string?, type: string?, state: ToolState? }
type Prefs = { enabled: boolean, idleSeconds: number, palette: string, label: boolean }

local OVERLAY = "opencode-rune-cua-overlay.exe"

-- What the agent-facing side needs: a local MCP server that runs `cua-driver mcp`. The copy
-- button hands over the command so the MCP dialog is one paste away.
local MCP_COMMAND = "cua-driver mcp"

local PALETTES = {
	{ value = "iris", color = "7C5CFF", color2 = "22D3EE" },
	{ value = "ember", color = "FF7A45", color2 = "FFD166" },
	{ value = "mint", color = "34D399", color2 = "22D3EE" },
	{ value = "rose", color = "F472B6", color2 = "818CF8" },
}

local IDLE_SECONDS = { 5, 10, 20, 45, 90 }
local DEFAULT_IDLE = 20

local function paletteOf(name: string)
	for _, entry in PALETTES do
		if entry.value == name then
			return entry
		end
	end
	return PALETTES[1]
end

return plugin.defineWindow(function(ctx)
	local app = ctx:GetService("App")
	local i18n = ctx:GetService("I18n")
	local process = ctx:GetService("Process")
	local server = ctx:GetService("Server")
	local store = ctx:GetService("Store")

	local prefs = store:Value("prefs", { enabled = true, idleSeconds = DEFAULT_IDLE, palette = "iris", label = true })
	local disposed = false
	local overlay: any = nil
	local current: Target? = nil
	local lastLine = ""
	local pending: { [string]: boolean } = {}
	local announced = ""
	local warned = false
	local system = ctx:GetService("System")

	-- Status shown in Settings, so "is it working?" never needs a log file.
	local changed = ctx:CreateSignal()
	local seen = 0
	local lastError: string? = nil
	local currentLabel = ""

	local function t(key: string, args: { [string]: any }?): string
		return i18n:T(key, args)
	end

	-- Stored preferences as the plugin understands them: a field added later, or a value written by
	-- an older version, must not break the halo.
	local function settings(): Prefs
		local value = prefs:Get()
		return {
			enabled = value.enabled ~= false,
			idleSeconds = tonumber(value.idleSeconds) or DEFAULT_IDLE,
			palette = if type(value.palette) == "string" then value.palette else "iris",
			label = value.label ~= false,
		}
	end

	local function save(patch: { [string]: any })
		local nextPrefs = settings()
		for key, value in patch do
			(nextPrefs :: any)[key] = value
		end
		prefs:Set(nextPrefs)
	end

	-- The sidecar sits in this plugin's data directory (native/build.ps1 puts it there). Earlier
	-- contracts have no such directory, so the halo stays off there.
	local function dataDir(): string?
		if type((app :: any).PluginDataDir) ~= "function" then
			return nil
		end
		local ok, dir = pcall(function()
			return (app :: any):PluginDataDir()
		end)
		if ok and type(dir) == "string" and dir ~= "" then
			return dir
		end
		return nil
	end

	-- Reduced motion is the system preference; the halo then stops breathing and pulsing.
	local function reducedMotion(): boolean
		if type((app :: any).ReducedMotion) ~= "function" then
			return false
		end
		local ok, value = pcall(function()
			return (app :: any):ReducedMotion()
		end)
		return ok and value == true
	end

	local function labelOf(target: Target): string
		if target.window ~= "" then
			return target.window
		end
		if target.app ~= "" then
			return target.app
		end
		if target.pid > 0 then
			return t("announce.pid", { pid = target.pid })
		end
		return t("announce.unknown")
	end

	-- A halo is a visual signal; a screen reader gets the same information as a sentence.
	local function announce(target: Target)
		if type((app :: any).Announce) ~= "function" then
			return
		end
		local key = if target.hwnd > 0 then tostring(target.hwnd) else labelOf(target)
		if key == announced then
			return
		end
		announced = key
		pcall(function()
			(app :: any):Announce(t("announce.target", { app = labelOf(target) }))
		end)
	end

	local function stopOverlay()
		local handle = overlay
		overlay = nil
		lastLine = ""
		if not handle then
			return
		end
		pcall(function()
			handle:Write("Q\n")
		end)
		-- Give the sidecar a beat to close its window itself; the host kills it on dispose anyway.
		task.delay(0.4, function()
			pcall(function()
				if handle:Running() then
					handle:Kill()
				end
			end)
		end)
	end

	local function startOverlay(): any?
		if overlay and overlay:Running() then
			return overlay
		end
		local dir = dataDir()
		if not dir then
			if not warned then
				warned = true
				warn("[opencode-rune-cua] the host has no App:PluginDataDir (contract 1.15), so the halo stays off")
			end
			return nil
		end
		local look = paletteOf(settings().palette)
		local args = {
			"--idle",
			tostring(math.floor(settings().idleSeconds * 1000)),
			"--color",
			look.color,
			"--color2",
			look.color2,
		}
		if reducedMotion() then
			table.insert(args, "--still")
		end
		if not settings().label then
			table.insert(args, "--no-label")
		end
		local handle = process:Spawn({
			program = dir .. "\\" .. OVERLAY,
			args = args,
			cwd = dir,
			keepStdin = true,
		})
		overlay = handle
		lastError = nil
		changed:Fire()
		handle.Exited:Connect(function(exit: any)
			if overlay == handle then
				overlay = nil
			end
			-- Whatever took it down, the next activity has to hand the new one its target again.
			lastLine = ""
			if type(exit) == "table" and exit.error then
				lastError = tostring(exit.error)
				if not warned then
					warned = true
					warn(
						"[opencode-rune-cua] the overlay did not start: "
							.. lastError
							.. " (expected "
							.. dir
							.. "\\"
							.. OVERLAY
							.. ")"
					)
				end
			end
			changed:Fire()
		end)
		return handle
	end

	local function send(line: string)
		if disposed or not settings().enabled then
			return
		end
		local handle = startOverlay()
		if not handle then
			return
		end
		pcall(function()
			handle:Write(line .. "\n")
		end)
	end

	local function setTarget(target: Target)
		current = target
		currentLabel = labelOf(target)
		seen = seen + 1
		changed:Fire()
		local line = table.concat({
			"T",
			tostring(target.hwnd),
			tostring(target.pid),
			Targets.clean(target.app),
			Targets.clean(target.window),
		}, "\t")
		announce(target)
		if line == lastLine then
			send("A")
			return
		end
		lastLine = line
		send(line)
	end

	local function onToolPart(part: ToolPart)
		local state = part.state
		local id = if type(part.id) == "string" then part.id else ""
		local status = if state then state.status else nil

		-- Refine a target that was only an app or a pid, now that the call has its result.
		if status == "completed" and id ~= "" and pending[id] and state then
			pending[id] = nil
			local found = Targets.result(state.metadata) or Targets.result(state.content)
			if found then
				setTarget(found)
			end
		end

		local name = part.name
		if type(name) ~= "string" then
			return
		end

		if Targets.named(name, "end_session") or Targets.named(name, "kill_app") then
			send("H")
			return
		end

		local tool = Targets.tool(name)
		if not tool then
			-- The embedded browser's own tools still mean the agent is working: keep it awake.
			if current and name:find("browser", 1, true) then
				send("A")
			end
			return
		end

		local input = if state then state.input else nil
		local target = if tool == "run_steps" then Targets.fromRunSteps(input) else Targets.fromArgs(input)
		if target then
			if target.hwnd <= 0 then
				pending[id] = true
			end
			setTarget(target)
		elseif current then
			send("A")
		end
	end

	if type((server :: any).OnEvent) == "function" then
		local events = (server :: any):OnEvent("message.part.updated", { server = "*" })
		events:Connect(function(event: any)
			if disposed or not settings().enabled then
				return
			end
			local data = if type(event) == "table" then event.data else nil
			local part = if type(data) == "table" then data.part else nil
			if type(part) == "table" and part.type == "tool" then
				onToolPart(part :: ToolPart)
			end
		end)
	end

	-- A colour, timing or motion change restarts the sidecar: its arguments are read at start.
	prefs.Changed:Connect(function()
		stopOverlay()
	end)
	if type((app :: any).ReducedMotionChanged) == "table" or type((app :: any).ReducedMotionChanged) == "userdata" then
		(app :: any).ReducedMotionChanged:Connect(function()
			stopOverlay()
		end)
	end

	ctx.Disposing:Connect(function()
		disposed = true
		stopOverlay()
	end)

	---------------------------------------------------------------------------------------------------
	-- Settings

	local function idleOptions()
		local options = {}
		for _, seconds in IDLE_SECONDS do
			table.insert(options, { value = tostring(seconds), label = t("idle.seconds", { count = seconds }) })
		end
		return options
	end

	local function paletteOptions()
		local options = {}
		for _, entry in PALETTES do
			table.insert(options, { value = entry.value, label = t("palette." .. entry.value) })
		end
		return options
	end

	-- One line that answers "is it working?", so nobody has to open a log to find out.
	local function statusText(): string
		changed:Version()
		if not settings().enabled then
			return t("status.off")
		end
		if lastError then
			return t("status.error", { message = lastError })
		end
		if overlay and overlay:Running() then
			local label = if currentLabel ~= "" then currentLabel else t("announce.unknown")
			return t("status.running", { app = label })
		end
		if seen > 0 then
			return t("status.stopped")
		end
		return t("status.waiting")
	end

	ctx:AddSetting({
		id = "cua-halo-status",
		title = t("setting.status"),
		description = t("setting.status.description"),
		keywords = "cua halo status overlay running working",
		render = function(_view: any)
			return ui.text(statusText(), { size = 12, color = "text-weak", truncate = true })
		end,
	})

	ctx:AddSetting({
		id = "cua-halo-connect",
		title = t("setting.connect"),
		description = t("setting.connect.description"),
		keywords = "cua driver mcp connect install",
		render = function(view: any)
			return ui.button({
				key = "cua-halo-connect",
				text = t("action.copyCommand"),
				variant = "outline",
				onPress = view:Handler(function()
					system:CopyText(MCP_COMMAND)
				end),
			})
		end,
	})

	ctx:AddSetting({
		id = "cua-halo-enabled",
		title = t("setting.enabled"),
		description = t("setting.enabled.description"),
		keywords = "cua halo overlay window agent",
		render = function(view: any)
			return ui.switch({
				key = "cua-halo-enabled",
				checked = settings().enabled,
				label = t("setting.enabled"),
				onChange = view:Handler(function(event: any)
					save({ enabled = event.checked == true })
				end),
			})
		end,
	})

	ctx:AddSetting({
		id = "cua-halo-label",
		title = t("setting.label"),
		description = t("setting.label.description"),
		keywords = "cua halo label text tag caption using this computer",
		render = function(view: any)
			return ui.switch({
				key = "cua-halo-label",
				checked = settings().label,
				label = t("setting.label"),
				onChange = view:Handler(function(event: any)
					save({ label = event.checked == true })
				end),
			})
		end,
	})

	ctx:AddSetting({
		id = "cua-halo-palette",
		title = t("setting.palette"),
		description = t("setting.palette.description"),
		keywords = "cua halo color colour gradient",
		render = function(view: any)
			return ui.select({
				key = "cua-halo-palette",
				value = settings().palette,
				options = paletteOptions(),
				onChange = view:Handler(function(event: any)
					save({ palette = event.value })
				end),
			})
		end,
	})

	ctx:AddSetting({
		id = "cua-halo-idle",
		title = t("setting.idle"),
		description = t("setting.idle.description"),
		keywords = "cua halo fade idle timeout",
		render = function(view: any)
			return ui.select({
				key = "cua-halo-idle",
				value = tostring(settings().idleSeconds),
				options = idleOptions(),
				onChange = view:Handler(function(event: any)
					save({ idleSeconds = tonumber(event.value) or DEFAULT_IDLE })
				end),
			})
		end,
	})

	ctx:AddCommand({
		id = "cua-halo-toggle",
		title = t("command.toggle"),
		description = t("command.toggle.description"),
		keywords = "cua halo overlay window agent",
		run = function()
			save({ enabled = not settings().enabled })
		end,
	})
end)
