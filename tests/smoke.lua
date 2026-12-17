-- tests/smoke.lua
-- Smoke test with a fake dap-core. Run:
--   nvim --headless -u NONE --cmd 'set rtp+=.' -l tests/smoke.lua

vim.opt.rtp:append(vim.fn.getcwd())

local handlers = {}
local next_id = 0
local calls = {}

local fake_core = {
	on = function(event, fn)
		next_id = next_id + 1
		handlers[next_id] = { event = event, fn = fn }
		return next_id
	end,
	off = function(id)
		if handlers[id] then
			handlers[id] = nil
			return true
		end
		return false
	end,
	stop = function(reason)
		calls.stop = reason
		return true
	end,
	launch = function(cfg)
		calls.launch = cfg
		local function emit(event, payload)
			local targets = {}
			for _, h in pairs(handlers) do
				if h.event == event then
					targets[#targets + 1] = h.fn
				end
			end
			for _, fn in ipairs(targets) do
				fn(payload)
			end
		end
		emit("session.output", { category = "stdout", output = "test result: ok\n" })
		emit("session.exited", { exit_code = 3 })
		return { session_id = "fake" }
	end,
}

package.loaded["dap-core"] = fake_core
local dap = require("dap")

local output_path = vim.fn.tempname()
local captured = {}
local exited_code
local after_called = false
local before_called = false

dap.listeners.after.event_output["smoke"] = function(_, body)
	captured[#captured + 1] = body
end
dap.listeners.after.event_exited["smoke"] = function(_, body)
	exited_code = body.exitCode
end

local original = {
	name = "Original",
	type = "codelldb",
	request = "launch",
	stdio = { nil, output_path },
	terminal = "console",
	console = "internalConsole",
	program = "demo",
	env = { RUST_LOG = "debug" },
}

dap.run(original, {
	before = function(cfg)
		before_called = true
		cfg.program = "changed"
		return cfg
	end,
	after = function()
		after_called = true
	end,
})

assert(before_called, "before hook was not called")
assert(after_called, "after hook was not called")
assert(exited_code == 3, "exit code was not forwarded: " .. tostring(exited_code))
assert(#captured == 1, "expected one output event")
assert(captured[1].output == "test result: ok\n", "output body mismatch")
assert(calls.launch, "launch was not called")
assert(calls.launch.program == "changed", "before hook result was not used")
assert(calls.launch.name == "Original", "configuration name changed unexpectedly")
assert(calls.launch.stdio == nil, "stdio should be stripped")
assert(calls.launch.terminal == nil, "terminal should be stripped")
assert(calls.launch.console == nil, "console should be stripped")
assert(
	type(calls.launch.sourceLanguages) == "table" and calls.launch.sourceLanguages[1] == "rust",
	"codelldb sourceLanguages default missing"
)
assert(next(handlers) == nil, "event handlers were not cleaned up")

local fd = assert(io.open(output_path, "r"))
local output_file = fd:read("*a")
fd:close()
vim.fn.delete(output_path)
assert(output_file == "test result: ok\n", "stdio[2] output mismatch: " .. output_file)

dap.terminate()
assert(calls.stop == "neotest", "terminate did not stop via dap-core")

print("dap-compat smoke test passed")
