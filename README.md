# dap-compat.nvim

A minimal `nvim-dap` compatibility layer for [`dap-core.nvim`](https://github.com/huayue5201/dap-core.nvim) and [`dap-ui.nvim`](https://github.com/huayue5201/dap-ui.nvim).

It provides the small subset of the `require("dap")` API that [neotest](https://github.com/nvim-neotest/neotest)'s built-in DAP strategy and `neotest-rust` use, forwarding operations to `dap-core` and `dap-ui`.

## Why

neotest's DAP strategy hard-depends on `require("dap")` from `nvim-dap`. If you use `dap-core.nvim` + `dap-ui.nvim` as your debugging stack and do not install `nvim-dap`, debugging tests with the `dap` strategy fails with `module 'dap' not found`.

This plugin bridges that gap without pulling in a second debugger core.

## Features

- Provides the `dap` module expected by neotest's DAP strategy.
- `dap.run(config, opts)` launches a configuration through `dap-core` and supports `opts.before(config)` and `opts.after()`.
- Exposes `dap.listeners.before/after` event tables used by neotest (`event_output`, `event_exited`, etc.).
- Forwards output to `config.stdio[2]` for adapters such as `neotest-rust` that parse test results from that file.
- Strips nvim-dap-only fields (`stdio`, `terminal`, `console`) before handing configurations to `dap-core`.
- Adds `sourceLanguages = { "rust" }` for `codelldb` configurations when omitted, avoiding LLDB falling back to Objective-C++ expression evaluation.
- Handles `session.terminated` and `session.error` so neotest does not hang when an adapter fails to start.
- Implements `dap.terminate()` and a basic `dap.repl` that opens the `dap-ui` console view.

## Requirements

- Neovim 0.10+
- [`dap-core.nvim`](https://github.com/huayue5201/dap-core.nvim)
- [`dap-ui.nvim`](https://github.com/huayue5201/dap-ui.nvim) (for the console view / `:DapCoreUI`)

> **Do not install this alongside `nvim-dap`.** Both plugins provide the `lua/dap` module, so whichever comes first on `runtimepath` will be loaded.

## Installation

This plugin is only needed by neotest's DAP strategy, so install it as a dependency of neotest instead of as a standalone plugin. With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "nvim-neotest/neotest",
  dependencies = {
    {
      "huayue5201/dap-compat.nvim",
      dependencies = {
        "huayue5201/dap-core.nvim",
        "huayue5201/dap-ui.nvim",
      },
    },
  },
}
```

If you already configure `dap-core.nvim` and `dap-ui.nvim` elsewhere, you can omit the nested `dependencies` and keep only the `dap-compat.nvim` entry. Let neotest control its loading lifecycle; do not force `lazy = false`.

`dap-core.nvim` and `dap-ui.nvim` should be configured normally. This plugin does not require its own `setup()` call.

## Usage with neotest

```lua
require("neotest").setup({
  adapters = {
    require("neotest-rust")({
      dap_adapter = "codelldb",
    }),
  },
})

vim.keymap.set("n", "<leader>td", function()
  require("neotest").run.run({ strategy = "dap" })
end, { desc = "Debug test (DAP)" })
```

`dap-core.nvim` must have a matching configuration registered for the filetype and adapter type used by neotest, and `dap-ui.nvim` must be loaded for `:DapCoreUI` commands.

## Supported API

| API | Behavior |
| --- | --- |
| `dap.run(config, opts)` | Calls `opts.before(config)` when provided, converts the configuration for `dap-core`, launches it, wires output/exit events, and calls `opts.after()` when finished. |
| `dap.listeners.before` / `dap.listeners.after` | Event-handler tables compatible with nvim-dap's listener shape. Handles `event_output` and `event_exited` for neotest. |
| `dap.terminate()` | Stops the active `dap-core` session. |
| `dap.repl.open()` | Opens the dap-ui console view. `repl.close` / `repl.write` are no-ops for compatibility. |

## Limitations

This is an adapter for neotest, not a replacement for the full nvim-dap API. Breakpoints, launch configuration pickers, REPL input, and third-party `nvim-dap` UI integrations are not implemented by this module; use `dap-core.nvim` / `dap-ui.nvim` APIs for those features.

## Development

Run the smoke test:

```sh
nvim --headless -u NONE --cmd 'set rtp+=.' -l tests/smoke.lua
```
