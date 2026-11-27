# obs.nvim

Foldable repo maps and natural-language search for Neovim.

> Warning: this is about as vibe-coded as possible, use at your own risk.

**Requires:** Neovim 0.11+ and [Pi](https://pi.dev/) on PATH with a configured model. Cached maps open without Pi.
**Optional:** [snacks.nvim](https://github.com/folke/snacks.nvim) shows search hits in a picker; without it they go to the quickfix list.

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim), add this entry to your plugin list in `init.lua`:

```lua
{
  "aos/obs.nvim",
  main = "obs",
  opts = {
    -- model = "provider/model-id", -- Pi default; see `pi --list-models`
    -- thinking = "high",          -- Pi default if omitted
    -- map = { model = "provider/map-model", thinking = "high" },
    -- search = { model = "provider/search-model", thinking = "low" },
    -- timeout_ms = 300000,        -- Default: 5 minutes per attempt
    -- command = { "my-agent" },   -- Replaces Pi; ignores model and thinking
    -- Custom commands take the prompt as the last argument and print JSON to stdout.
  },
},
```

`map` applies to builds, refreshes, and expansions. `search` applies to `:Obs search`.
Each field falls back to the top-level option, then to Pi's default.

## Usage

1. Run `:Obs` to see the main components.
2. Press `ge` on a component, then `zo` to open its details. Follow a link with `Ctrl-]`.
3. Run `:Obs search Where is configuration loaded?` and press `Enter` on a Snacks or quickfix result to open the source.

| Command or key | Action |
| --- | --- |
| `:Obs` | Open or build the map |
| `:Obs expand` / `ge` | Map component details (`○` = unmapped) |
| `zo` / `zc` | Open / close fold |
| `K` | Inspect row |
| `?` | Show map keys and symbols |
| `Ctrl-]` / `Ctrl-T` | Follow link / go back |
| `gf` / `gF` | Open source file / jump to exact line |
| `:Obs search <question>` | Search in Snacks or quickfix; `K` shows a Snacks result note, `gm` reveals a mapped hit |
| `:Obs history` | Reopen recent searches without Pi; `:Obs history clear` clears them |
| `:Obs refresh` | Rebuild the overview; keep matching details (`~` = may be stale; `ge` updates) |
| `:Obs cancel` | Cancel request |

Links: `c` calls, `u` uses, `r` references, `i` imports.

`:Obs search` uses the cached map as a hint, not a limit.

Maps and the last 20 successful searches per repo are saved in Neovim's cache under `obs/`. Saved line numbers can drift.

Pi uses read-only tools, not a sandbox. Your model provider receives code Pi reads.
