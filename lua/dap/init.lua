-- Minimal nvim-dap compatibility layer for dap-core/dap-ui.
--
-- neotest's built-in DAP strategy hard-depends on require("dap") (nvim-dap).
-- If you debug with dap-core.nvim + dap-ui.nvim instead of nvim-dap, this
-- module supplies the small subset of the nvim-dap API that neotest uses.
--
-- This is not a full nvim-dap implementation. Do not install it together with
-- nvim-dap: both provide the lua/dap module, and whichever comes first on
-- 'runtimepath' gets loaded.

local core = require("dap-core")

local M = {}

-- nvim-dap style listener tables:
-- dap.listeners.after.event_output[id] = function(session, body) end
-- neotest reads and writes after.event_output / after.event_exited directly.
M.listeners = {
	before = {
		event_initialized = {},
		event_stopped = {},
		event_terminated = {},
		event_output = {},
		event_exited = {},
	},
	after = {
		event_initialized = {},
		event_stopped = {},
		event_terminated = {},
		event_output = {},
		event_exited = {},
		event_closed = {},
		event_error = {},
		disconnect = {},
		terminate = {},
	},
}

---@param group table
---@param event string
---@param session table
---@param body table
local function dispatch(group, event, session, body)
	local handlers = group[event]
	if type(handlers) ~= "table" then
		return
	end
	for _, fn in pairs(handlers) do
		if type(fn) == "function" then
			local ok, err = pcall(fn, session, body)
			if not ok then
				vim.notify("dap-compat: listener error on " .. event .. ": " .. tostring(err), vim.log.levels.ERROR)
			end
		end
	end
end

---@param path string?
---@param text string?
local function append_file(path, text)
	if not path or not text or text == "" then
		return
	end
	local ok, fd = pcall(io.open, path, "a")
	if not ok or not fd then
		return
	end
	pcall(fd.write, fd, text)
	pcall(fd.close, fd)
end

--- Strip nvim-dap-only fields (not DAP protocol fields; dap-core's schema
--- rejects or complains about them) and add defaults dap-core expects.
---@param config table
---@return table
local function to_dap_core_config(config)
	local cfg = vim.deepcopy(config or {})
	cfg.stdio = nil
	cfg.terminal = nil
	cfg.console = nil
	-- neotest-rust builds an nvim-dap style configuration. dap-core only
	-- requires type to launch, but a name keeps UI/statusline output useful.
	cfg.name = cfg.name or "Debug Rust Tests"
	-- codelldb uses this to choose the LLDB expression language. Without it,
	-- macOS falls back to Objective-C++, and Rust expression evaluation fails
	-- with "Expression evaluation in Rust not supported".
	if cfg.type == "codelldb" and cfg.sourceLanguages == nil then
		cfg.sourceLanguages = { "rust" }
	end
	if cfg.env ~= nil then
		-- Copy so dap-core variable substitution never mutates neotest's table.
		cfg.env = vim.deepcopy(cfg.env)
	end
	return cfg
end

--- DAP strategy entry point: dap.run(config, opts).
--- opts: { filetype, before(config), after() }
---@param config table
---@param opts table?
function M.run(config, opts)
	opts = opts or {}
	local original_config = config

	-- nvim-dap semantics: wrap neotest's adapter_before hook, called just
	-- before launch; a returned table replaces the configuration.
	local user_before = opts.before
	if type(user_before) == "function" then
		local ok, res = pcall(user_before, original_config)
		if not ok then
			vim.notify("dap-compat: before hook error: " .. tostring(res), vim.log.levels.ERROR)
		elseif type(res) == "table" then
			config = res
		end
	end

	local output_path = type(config.stdio) == "table" and config.stdio[2] or nil
	local cfg = to_dap_core_config(config)

	local session_id = 0
	local done = false
	local handles = {}
	local function cleanup()
		for _, h in ipairs(handles) do
			pcall(core.off, h)
		end
		handles = {}
	end

	local function synthetic_session(payload)
		session_id = session_id + 1
		return {
			id = payload and payload.session_id or ("neotest-" .. tostring(session_id)),
			config = cfg,
		}
	end

	local function finish(exit_code)
		if done then
			return
		end
		done = true
		local session = synthetic_session(nil)
		local body = { exitCode = exit_code or 0 }
		dispatch(M.listeners.before, "event_exited", session, body)
		dispatch(M.listeners.after, "event_exited", session, body)
		cleanup()
		if type(opts.after) == "function" then
			pcall(opts.after)
		end
	end

	-- Output goes to both nvim-dap listeners (neotest gathers the stream) and
	-- config.stdio[2] (neotest-rust's results() parses libtest output from it).
	handles[#handles + 1] = core.on("session.output", function(payload)
		if done then
			return
		end
		local session = synthetic_session(payload)
		local body = {
			category = payload.category or "console",
			output = payload.output or "",
		}
		if body.category == "stdout" or body.category == "stderr" then
			append_file(output_path, body.output)
		end
		dispatch(M.listeners.before, "event_output", session, body)
		dispatch(M.listeners.after, "event_output", session, body)
	end)

	handles[#handles + 1] = core.on("session.exited", function(payload)
		finish(payload.exit_code)
	end)

	-- Adapter start or configuration failures do not emit session.exited;
	-- fall back to terminated so neotest does not hang forever.
	handles[#handles + 1] = core.on("session.terminated", function()
		-- After a normal exited, the done flag already blocked this path.
		vim.schedule(function()
			finish(1)
		end)
	end)

	handles[#handles + 1] = core.on("session.error", function(payload)
		local message = payload and (payload.err and (payload.err.message or tostring(payload.err)) or payload.message)
		if message then
			append_file(output_path, "dap-core error: " .. tostring(message) .. "\n")
			dispatch(M.listeners.after, "event_output", synthetic_session(payload), {
				category = "stderr",
				output = "dap-core error: " .. tostring(message) .. "\n",
			})
		end
	end)

	local result, err = core.launch(cfg)
	if not result then
		local message = err and (err.message or tostring(err)) or "unknown dap-core launch error"
		append_file(output_path, "dap-core launch failed: " .. tostring(message) .. "\n")
		dispatch(M.listeners.after, "event_output", synthetic_session(nil), {
			category = "stderr",
			output = "dap-core launch failed: " .. tostring(message) .. "\n",
		})
		vim.schedule(function()
			finish(1)
		end)
	end
end

--- Stop the current session (neotest's stop path).
function M.terminate()
	pcall(core.stop, "neotest")
end

--- Open REPL through dap-ui's console view.
M.repl = {
	open = function()
		pcall(vim.cmd, "DapCoreUI open console")
	end,
	close = function() end,
	write = function() end,
}

return M
