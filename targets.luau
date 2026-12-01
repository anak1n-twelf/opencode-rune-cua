--!strict
-- Target detection for opencode-rune-cua: everything that turns a tool call into "which window
-- is this about". Pure functions, no host, so they can be tested on their own
-- (tests/parsers.luau runs them with the plain Luau CLI).

export type Target = { hwnd: number, pid: number, app: string, window: string }

-- cua-driver's tools that act on (or read) one window. Their target is the window to highlight.
local WINDOW_TOOLS: { [string]: boolean } = {
	click = true,
	double_click = true,
	right_click = true,
	type_text = true,
	press_key = true,
	hotkey = true,
	scroll = true,
	drag = true,
	set_value = true,
	invoke_menu = true,
	launch_app = true,
	bring_to_front = true,
	set_window_frame = true,
	verify_state = true,
	zoom = true,
	run_steps = true,
	get_window_state = true,
	run_script = true,
}

local M = {}

-- MCP tools are named `<server>_<tool>`, and the server name is the user's to choose, so match
-- the suffix instead of assuming cua-driver is called cua-driver.
function M.named(name: string, tool: string): boolean
	return name == tool or (#name > #tool + 1 and name:sub(-(#tool + 1)) == "_" .. tool)
end

function M.tool(name: string): string?
	for tool in WINDOW_TOOLS do
		if M.named(name, tool) then
			return tool
		end
	end
	return nil
end

function M.numberish(value: any): number
	local n = tonumber(value)
	if not n or n ~= n then
		return 0
	end
	return math.floor(n)
end

function M.clean(text: string): string
	if text == "" then
		return ""
	end
	return (text:gsub("[%c]+", " "))
end

function M.fromArgs(args: any): Target?
	if type(args) ~= "table" then
		return nil
	end
	local target: Target = {
		hwnd = M.numberish(args.window_id or args.windowId),
		pid = M.numberish(args.pid),
		app = if type(args.app) == "string" then args.app else "",
		window = if type(args.window) == "string" then args.window else "",
	}
	if target.hwnd <= 0 and target.pid <= 0 and target.app == "" and target.window == "" then
		return nil
	end
	return target
end

-- run_steps: steps are { tool, args }, { tool, ...fields } or { <tool>: args }. The last step that
-- names a window wins, which is where the batch ends up.
function M.fromRunSteps(args: any): Target?
	if type(args) ~= "table" then
		return nil
	end
	local found: Target? = nil
	if type(args.steps) == "table" then
		for _, step in args.steps do
			if type(step) == "table" then
				local target = M.fromArgs(step.args) or M.fromArgs(step)
				if not target then
					for _, value in pairs(step) do
						if type(value) == "table" then
							target = M.fromArgs(value)
							if target then
								break
							end
						end
					end
				end
				if target then
					found = target
				end
			end
		end
	end
	return found or M.fromArgs(args)
end

function M.fromText(text: string): Target?
	if #text > 2000000 or not text:find("window_id", 1, true) then
		return nil
	end
	local hwnd = text:match('"?window_id"?%s*[:=]%s*(%d+)')
	if not hwnd then
		return nil
	end
	local pid = text:match('"?pid"?%s*[:=]%s*(%d+)')
	return { hwnd = tonumber(hwnd) or 0, pid = tonumber(pid) or 0, app = "", window = "" }
end

-- A tool that named only an app or a pid has its exact window in the result: look for it there.
function M.result(node: any, depth: number?): Target?
	local level = depth or 0
	if level > 6 then
		return nil
	end
	if type(node) == "string" then
		return M.fromText(node)
	end
	if type(node) ~= "table" then
		return nil
	end
	local hwnd = M.numberish(node.window_id or node.windowId)
	if hwnd > 0 then
		return { hwnd = hwnd, pid = M.numberish(node.pid), app = "", window = "" }
	end
	for _, value in pairs(node) do
		local found = M.result(value, level + 1)
		if found then
			return found
		end
	end
	return nil
end

return M
