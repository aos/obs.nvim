# obs.nvim

Foldable repo maps and natural-language search for Neovim.

> Warning: this is about as vibe-coded as possible, use at your own risk.

**Requires:** Neovim 0.11+ and [Pi](https://pi.dev/) on PATH with a configured model. Cached maps open without Pi.
**Optional:** [snacks.nvim](https://github.com/folke/snacks.nvim) shows `:ObsSearch` hits in a picker; without it they go to the quickfix list.

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim), add this entry to your plugin list in `init.lua`:

```lua
{
  "aos/obs.nvim",
  main = "obs",
  opts = {
    -- model = "provider/model-id", -- Pi default; see `pi --list-models`
    -- thinking = "high",          -- Pi default if omitted
    -- timeout_ms = 300000,        -- Default: 5 minutes per attempt
    -- command = { "my-agent" },   -- Replaces Pi; ignores model and thinking
    -- Custom commands take the prompt as the last argument and print JSON to stdout.
  },
},
```

## Usage

1. Run `:ObsMap` to see the main components.
2. Press `ge` on a component, then `zo` to open its details. Follow a link with `Ctrl-]`.
3. Run `:ObsSearch Where is configuration loaded?` and press `Enter` on a quickfix result to open the source.

| Command or key | Action |
| --- | --- |
| `:ObsMap` | Open or build the map |
| `ge` | Map component details (`○` = unmapped) |
| `zo` / `zc` | Open / close fold |
| `K` | Inspect row |
| `Ctrl-]` / `Ctrl-T` | Follow link / go back |
| `gf` / `gF` | Open source file / jump to exact line |
| `:ObsSearch <question>` | Search into quickfix; `gm` reveals a mapped hit |
| `:ObsMapRefresh` | Keep the old map visible until the new overview is ready |
| `:ObsCancel` | Cancel request |

Links: `c` calls, `u` uses, `r` references, `i` imports.

Pi uses read-only tools, not a sandbox. Your model provider receives code Pi reads.
