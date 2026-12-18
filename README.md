# super-rest-master.nvim

**A REST client built *for* Neovim — not ported to it.**

Every other REST plugin in Neovim is a GUI tool wedged into a split buffer.  
`super-rest-master` starts from Neovim's own primitives: extmarks, Tree-sitter text objects,  
quickfix, folds, and Telescope — and builds a REST client around them.

![super-rest-master.nvim in action — inline extmark status badges, @expect assertions, active request highlighting, and the split response workbench](./assets/screenshot.png)

---

## Install

### Stable (once published)

```lua
-- lazy.nvim
{
  "pradhyu/super-rest-master.nvim",
  dependencies = { "nvim-treesitter/nvim-treesitter" },
  ft = { "http" },
  opts = {},
}
```

### From local checkout (development)

```lua
{
  name = "super-rest-master.nvim",
  dir = "~/git/super-rest-master.nvim",
  lazy = false,
  dependencies = { "nvim-treesitter/nvim-treesitter" },
  opts = {
    dev = { watch = true },   -- auto-reload on every .lua save
  },
}
```

---

## Usage

Create a `.http` file anywhere in your project:

```http
@host = https://api.stripe.com
@version = v1

### list-charges
GET @host/@version/charges?limit=5
Authorization: Bearer {{STRIPE_TEST_KEY}}

### create-charge
POST ${host}/${version}/charges
Authorization: Bearer ${API_KEY:-dev_secret_key}
Content-Type: application/json

{
  "amount": 2000,
  "currency": "usd",
  "source": "tok_visa"
}
```

### 🌐 Flexible Variable Substitution Styles
`super-rest-master` supports all major variable syntax conventions interchangeably:

| Syntax Style | Example | Best For |
|:---|:---|:---|
| **Shell Environment** | `${API_PORT}`, `${USER}` | Direct access to OS/terminal environment variables |
| **Shell Fallback Default** | `${API_HOST:-http://127.0.0.1:8765}` | Optional overrides with reliable local defaults |
| **In-Buffer Declaration** | `@host = ${API_HOST:-http://127.0.0.1:8765}` | File-level shortcuts and JetBrains/VSCode `.http` files |
| **Template Expression** | `${host}`, `${token}` | Clean POSIX / template literal substitutions |
| **Mustache Format** | `{{host}}`, `{{STRIPE_KEY}}` | `http-client.env.json` profiles and Bruno/Postman parity |
| **Chained Requests** | `{{login.body.token}}` | Extracting values from preceding request responses |

---

## Interactive Demo & Test Suite

The repository includes a ready-to-use local Python mock server and sample `.http` files under `demo/`:

```bash
# 1. Start the zero-dependency test server (runs on http://127.0.0.1:8765)
python3 demo/server.py

# 2. Open any demo file in Neovim:
nvim demo/api.http
# or
nvim demo/products.http
# or
nvim demo/auth.http
# or
nvim demo/payments.http

# 3. Press <leader>rr on any request to execute it!
```

Place shared headers in a `_base.http` file — every `.http` file in the same directory  
(and below) inherits them automatically. No `@extends` needed.

```
my-api/
├── _base.http        ← Authorization, Content-Type, base URL for the whole collection
├── auth/
│   ├── _base.http    ← overrides just for auth endpoints
│   └── login.http
└── payments/
    └── charges.http  ← inherits from both _base.http files above it
```

---

## Key Features

- **`@loop` recurring execution** — schedule requests to loop (`# @loop 2s`, `# @loop 500ms 5`, default 10 runs) with live streaming latency analytics
- **Hierarchical collections** — `_base.http` inheritance walks up the directory tree like `.editorconfig`
- **Extmark status badges** — last run result (`✔ 200 OK  48ms  1.1KB`) lives inline in your buffer, not in a popup
- **Auto-persisted history** — `.rest-history/` keeps every run, companion `.response.json` files, and session badge reload
- **`@expect` test assertions** — validate status, headers, timing, and nested JSONPath values with LSP diagnostics
- **Native Lua scripting** — pre/post request scripts in Lua with typed `client` API
- **Live JQ filtering** — filter response JSON live with `jf` without re-sending requests
- **Response Diffing** — compare current response with previous runs (`d`)
- **JSONPath & Env Yanking** — yank JSON path (`yp`) or `@var = val` declaration (`ye`)
- **Folds as documentation** — collapsible request blocks and response sections (`<Tab>`, `<CR>`, `za`)
- **cURL import** — paste any cURL command directly into `.http` format (`:RestPasteCurl`)
- **Git-native** — plain `.http` files, no cloud, no account, no telemetry
- **Hot-reload for development** — `:RestReload` or auto-reload on save via file watcher

---

## Commands & Keymaps

### Buffer Commands (`.http` buffers):
| Command | Keymap | Action |
|:---|:---|:---|
| `:RestRun` | `<leader>rr` | Run request at cursor (auto-loops if `@loop` defined) |
| `:RestLoop` | `<leader>rl` | **Execute request in recurring loop** (e.g. `:RestLoop 2s 5`) |
| `:RestStop` | `<leader>rx` | **Stop active recurring loop** |
| `:RestRunAll` | `<leader>ra` | Run all requests in buffer (multi-response view) |
| `:RestToggle` | `<leader>ro` / `<leader>rw` | **Toggle response workbench window** (open / close) |
| `:RestFileHistory` | `<leader>rh` | **Browse execution history for the active file** |
| `:RestPickHistory` | `<leader>rH` | Browse all execution history across project |
| `:RestPickRequests` | `<leader>rf` | Fuzzy search requests in collection (Telescope/Select) |
| `:RestPickEnv` | `<leader>re` | Switch active environment (`http-client.env.json`) |
| `:RestTestDir` | `<leader>rt` | Run batch test suite across directory (Quickfix integration) |
| `:RestOpenFile` | `F` / `gf` / `<leader>rF` | **Open file in floating modal** (`< ./payload.json`, `.env`, etc.) |
| `:RestShowInheritance` | | View hierarchical `_base.http` resolution tree |
| `:RestPasteCurl` | | Convert cURL command from clipboard into `.http` block |
| `:RestHistoryClear` | | Clear `.rest-history/` records |
| `:RestReload` | | Hot-reload plugin code without restarting Neovim |

### Structural Motions:
| Keymap | Action |
|:---|:---|
| `]]` | Jump forward to next `###` request block |
| `[[` | Jump backward to previous `###` request block |

### Response Workbench Keymaps:
| Key | Action |
|:---|:---|
| `<Tab>` / `<CR>` | Toggle collapsible fold on current section / request block |
| `H` / `gh` | **Browse run history for current request** |
| `[h` / `]h` | **Step backward / forward through historical runs** |
| `d` | **Diff current response against previous run** |
| `x` | Stop active `@loop` execution |
| `ys` | Save response body to custom file path |
| `o` | Open response body in a new editable scratch buffer |
| `jf` | Enter live JQ filter mode |
| `yp` | Yank JSONPath under cursor (`.users[0].name`) |
| `ye` | Yank value as `@var` declaration (`@userId = 18`) |
| `cc` | Copy request as executable `curl` command |
| `gr` | Re-run the request(s) / loop |
| `q` | Close response workbench |

---

## Environment & Secrets

Environments live in `http-client.env.json` in your project root:

```json
{
  "development": { "host": "http://localhost:3000" },
  "staging":     { "host": "https://staging.myapp.com" },
  "production":  { "host": "https://api.myapp.com" }
}
```

Secrets go in `.env.local` (auto-gitignored, never committed):

```bash
STRIPE_TEST_KEY=sk_test_...
API_TOKEN=...
```

Switch environments with `<leader>re`.

---

## Requirements

| Dependency | Version | Required? |
|------------|---------|-----------|
| Neovim | `>= 0.10` | ✅ Required |
| `curl` | `>= 7.76` | ✅ Required |
| `nvim-treesitter` | latest | ✅ Required |
| `jq` binary | any | Optional — for live JQ filter |
| `telescope.nvim` or `fzf-lua` | any | Optional — for request/history pickers |

---

## Development

### Hot-reload

While working on the plugin itself, save any `.lua` file and the plugin reloads automatically  
(when `dev.watch = true`). Or trigger manually:

```vim
:RestReload    " reload and show summary
:RestReload!   " reload with verbose module list
```

Keymaps available in dev config:

```lua
vim.keymap.set("n", "<leader>RR", "<cmd>RestReload<CR>",  { desc = "REST: hot-reload" })
vim.keymap.set("n", "<leader>RV", "<cmd>RestReload!<CR>", { desc = "REST: hot-reload verbose" })
```

### Dev config

```lua
require("super-rest-master").setup({
  response = {
    view = "split_right",     -- 'split_right' or 'split_below'
    width = 0.45,             -- width ratio for split_right
  },
  env = {
    default = "development",
    files = { "http-client.env.json", ".env", ".env.local" },
  },
  request = {
    timeout = 30000,          -- request timeout in ms
    follow_redirects = true,
    insecure = false,
  },
  ui = {
    highlight_active_block = true, -- Highlight active request block
    flash_on_run = true,           -- Flash request block on run
    sync_scroll = {                -- Bidirectional scroll sync
      request_to_response = true,  -- Scroll response on request move
      response_to_request = true,  -- Scroll request on response move
    },
  },
})
```

### Project structure

```
lua/super-rest-master/
├── init.lua          setup(), config defaults
├── commands.lua      :Rest* user commands
├── autocmds.lua      BufEnter handler, keymaps, fold setup
├── dev.lua           hot-reload + file watcher
├── executor.lua      curl runner (v0.1)
├── pickers.lua       Telescope / vim.ui.select pickers
├── parser/
│   └── inherit.lua   _base.http directory inheritance
└── ui/
    ├── extmarks.lua  inline status badges
    ├── fold.lua      foldexpr + foldtext
    ├── workbench.lua response buffer (v0.1)
    └── jq.lua        live JQ filter mode (v0.4)
```

---

## Roadmap

- **v0.1** — HTTP execution engine: async curl, response workbench, variable resolution
- **v0.2** — `_base.http` inheritance, Telescope pickers, request history
- **v0.3** — `@expect` assertions, Lua pre/post scripts, batch test runner
- **v0.4** — Live JQ filter, response diffing, SSE streaming

See [SPECIFICATION.md](./SPECIFICATION.md) for the full design document.

---

## License

MIT © [pradhyu](https://github.com/pradhyu)
