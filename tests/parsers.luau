--!strict
-- Target parsers, checked with the plain Luau CLI:  luau tests/parsers.luau
-- They are pure functions, so this needs no host, no window and no cua-driver.

local Targets = require("../targets")

local checks = 0
local failures = 0

local function check(name: string, ok: boolean)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		print("not ok: " .. name)
	end
end

-- hwnd|pid|app|window, so one string compares a whole target.
local function target(value: any): string
	if type(value) ~= "table" then
		return "nil"
	end
	return table.concat({ tostring(value.hwnd), tostring(value.pid), value.app, value.window }, "|")
end

check("window_id and pid", target(Targets.fromArgs({ window_id = 42, pid = 7 })) == "42|7||")
check("app and window", target(Targets.fromArgs({ app = "Notepad", window = "Untitled" })) == "0|0|Notepad|Untitled")
check("camelCase windowId", target(Targets.fromArgs({ windowId = 9 })) == "9|0||")
check("numeric strings", target(Targets.fromArgs({ window_id = "12", pid = "3" })) == "12|3||")
check("unrelated call has no target", Targets.fromArgs({ x = 1, y = 2 }) == nil)
check("no arguments", Targets.fromArgs(nil) == nil)
check("arguments that are not a table", Targets.fromArgs("nope") == nil)
check("floats floor", target(Targets.fromArgs({ window_id = 5.9 })) == "5|0||")

-- run_steps: the last step that names a window wins.
local steps = Targets.fromRunSteps({
	steps = {
		{ tool = "click", args = { window_id = 1 } },
		{ tool = "type_text", args = { window_id = 2, pid = 20 } },
		{ tool = "click", args = { x = 5, y = 5 } },
	},
})
check("run_steps keeps the last target", target(steps) == "2|20||")
check("run_steps falls back to the batch args", target(Targets.fromRunSteps({ steps = {}, window_id = 8 })) == "8|0||")

check("tool name alone", Targets.tool("click") == "click")
check("tool name with a server prefix", Targets.tool("cua-driver_get_window_state") == "get_window_state")
check("server prefix with a dash", Targets.tool("cua_get_window_state") == "get_window_state")
check("no false suffix", Targets.tool("myclick") == nil)
check("unrelated tool", Targets.tool("read_file") == nil)

check("named with suffix", Targets.named("cua-driver_end_session", "end_session"))
check("named without an underscore", not Targets.named("end_session2", "end_session"))

local text = '{"window": {"window_id": 4242, "pid": 77, "title": "Untitled - Notepad"}}'
check("window_id in a JSON result", target(Targets.fromText(text)) == "4242|77||")
check("window_id with an equals sign", target(Targets.fromText("window_id=5 pid=6")) == "5|6||")
check("text without a window", Targets.fromText("all good") == nil)

local nested = { content = { { type = "text", text = text } } }
check("window_id nested in the result", target(Targets.result(nested)) == "4242|77||")
check("result that is not there", Targets.result({ content = {} }) == nil)
check(
	"result depth is bounded",
	Targets.result({ a = { b = { c = { d = { e = { f = { g = { window_id = 1 } } } } } } } }) == nil
)

check("control characters are stripped", Targets.clean("Notepad\t-\nUntitled") == "Notepad - Untitled")
check("empty stays empty", Targets.clean("") == "")

print(("%d checks, %d failed"):format(checks, failures))
if failures > 0 then
	error(("%d check(s) failed"):format(failures), 0)
end
