# super-rest-master.nvim — Product Specification
### The REST Client Built *For* Neovim, Not *Ported To* It

**Version**: 0.1 (Draft)
**Philosophy**: Take inspiration from everywhere. Be native to Neovim.

---

## The Core Thesis

Every existing REST client in Neovim is a **port**. They take a file format or a GUI tool and 
wedge it into a split buffer. `rest.nvim` is Postman-in-a-buffer. `kulala.nvim` is JetBrains-in-a-buffer. 
`hurl.nvim` is Hurl-in-a-buffer.

**super-rest-master is none of those things.**

It is built from the inside out — starting with Neovim's actual primitives (extmarks, Tree-sitter 
text objects, LSP-style diagnostics, quickfix, Telescope pickers, fold expressions) and asking:
*"What would a REST client look like if it was invented here, in this editor?"*

Inspirations drawn from:
- `verb.el` — **hierarchical inheritance** of headers/auth/host via an outline tree
- `restclient.el` — **REPL-feel**, execute at point, results are first-class Neovim buffers
- JetBrains HTTP Client — **response handler scripting** concept and environment JSON  
- VS Code REST Client — **request naming and chaining** pattern
- Bruno — **git-native, local-first, zero cloud** ethos
- Postman — **network timing waterfall** visualization inspiration
- Neovim itself — everything else

---

## 1. The File Format: `.http` is a Starting Point, Not a Cage

We support `.http` files because it is the most widely understood format among developers. 
But we extend it in ways that are purely Neovim-specific and never claim compatibility as a goal.

The format is simple, human-readable, and git-diffable:

```http
# A comment about this request
@host = https://api.stripe.com
@version = v1

### list-all-charges
# This is the request description — used in pickers and history
GET @host/@version/charges?limit=10
Authorization: Bearer {{STRIPE_TEST_KEY}}
Stripe-Version: 2024-04-10

### create-charge
POST @host/@version/charges
Authorization: Bearer {{STRIPE_TEST_KEY}}
Content-Type: application/json

{
  "amount": 2000,
  "currency": "usd",
  "source": "tok_visa"
}
```

### What's different from the standard:
- `@variable = value` declarations are **scoped to the buffer**, not global
- `###` delimiters with a **slug name** (`### create-charge`) — the slug is the request's stable identity used in history, chaining, and pickers
- Environment variables use `{{ALLCAPS}}` — resolved via our env system, never inline hardcoded secrets
- Body is **JSON only** for v1. Other content types (XML, YAML, GraphQL, form-data, binary) are in the backlog — see §13.

---

## 2. The Killer Idea Stolen from `verb.el`: Hierarchical Collections

This is the biggest innovation gap in every Neovim REST plugin. `verb.el` figured it out in 2019 
and nobody in Neovim has copied it.

**The Problem:** Real APIs have shared auth, shared base URLs, shared headers. You repeat 
`Authorization: Bearer {{TOKEN}}` on every single request. Changing the base URL for staging 
means a find-and-replace across your entire file. This is insane.

**The Solution:** Treat a directory of `.http` files as a **tree**. Parent directories 
inherit into child files. A `_base.http` file defines the defaults for everything inside that folder.

```
my-api/
├── _base.http              ← defines @host, Authorization header for entire collection
├── auth/
│   ├── _base.http          ← overrides/extends parent base just for auth endpoints
│   ├── login.http
│   └── refresh.http
├── users/
│   ├── _base.http          ← user-specific headers
│   ├── list.http
│   └── create.http
└── stripe/
    ├── _base.http          ← Stripe-specific base URL + versioned header
    └── charges.http
```

### How `_base.http` works:
```http
# my-api/_base.http
@host = https://api.myapp.com
@version = v2
Authorization: Bearer {{API_TOKEN}}
Content-Type: application/json
X-Client: super-rest-master/1.0
```

Every `.http` file inside `my-api/` automatically inherits these. A child `_base.http` can 
**override or extend** — not replace entirely. The merge is explicit and predictable:

```http
# my-api/stripe/_base.http
# @extends ../  ← explicit, visible, not magic
@host = https://api.stripe.com
Authorization: Bearer {{STRIPE_KEY}}  ← overrides parent auth
Stripe-Version: 2024-04-10            ← adds stripe-specific header
```

This means if you move from `v2` to `v3`, you change **one line** in `_base.http`.
If your staging token rotates, you change **one env variable**.

---

## 3. How Neovim's Native Features Power the UX

### 3.1 Dual-Tier Syntax Highlighting & Injected JSON Bodies

`.http` files must never look like plain text. Super-rest-master implements a dual-tier syntax highlighting system:

1. **Zero-Dependency Vim Syntax Engine (`syntax/http.vim`)**:
   - **Methods**: `GET`, `POST`, `PUT`, `PATCH`, `DELETE`, `HEAD`, `OPTIONS` highlighted as distinct keyword verbs.
   - **Request Delimiters**: `### request-name` formatted as bold titles.
   - **Variables**: `@host = ...` declarations and references (`@host`, `{{TOKEN}}`) highlighted as identifiers/constants.
   - **Headers**: `Content-Type:`, `Authorization:` recognized with distinct header and value token colors.
   - **Embedded Native JSON**: Request body blocks (`{ ... }`, `[ ... ]`) automatically embed Neovim's native `syntax/json.vim`, giving full JSON property, string, number, and boolean syntax highlighting directly inside `.http` files without installing extra parsers.

2. **Tree-sitter Grammar Integration (`queries/http/`)**:
   - `queries/http/highlights.scm` maps AST nodes to standard Tree-sitter capture groups.
   - `queries/http/injections.scm` injects the `json` grammar into request body nodes when `Content-Type: application/json` is present or when body blocks are opened.

### 3.2 Tree-sitter: Not Just for Syntax Highlighting

Tree-sitter is used for **semantic understanding**, not just colors:

- **Text Objects**: `iv` (inner value), `ib` (inner body), `ir` (inner request) — select, yank, 
  replace parts of a request without thinking about line numbers.
- **Request Boundary Detection**: Know exactly where the current request starts and ends, 
  enabling `:RestRun` with no cursor-position ambiguity.
- **Variable Highlight + Goto**: `gd` on `{{API_TOKEN}}` jumps to its definition in the 
  nearest `_base.http` or env file. `gr` shows all uses of that variable across the collection.
- **Folding**: `zc` on a request folds it to a single summary line using a custom fold expression:
  ```
  ▶ POST /v2/users/create  [200 OK • 48ms • 2.3KB]
  ```
- **Structural Motions**: `]]` / `[[` jump between request delimiters. `]v` / `[v` jump between 
  variable declarations.

### 3.3 Active Request Block Highlighting & Execution Flash

To provide unmistakable spatial awareness while navigating and executing requests:

1. **Active Block Background Highlight (`SuperRestMasterActiveBlock`)**:
   - As the cursor moves inside a `.http` buffer, the entire request block (from `### delimiter` to the end of headers/body) has its background subtly highlighted (defaults to `CursorLine`).
   - Moving the cursor outside or to another request instantly updates the active block without lag or flicker.

2. **Execution Flash Feedback (`SuperRestMasterExecutionFlash`)**:
   - When `:RestRun` or `<leader>rr` is triggered, the entire active request block flashes with a distinct highlight (defaults to `Visual` or `IncSearch`) for 250ms (analogous to `vim.highlight.on_yank`).
   - Gives immediate tactile confirmation of exactly what request payload and headers were dispatched.

### 3.4 Extmarks: The Response Lives in the Buffer

The biggest UX mistake other plugins make: **the response is foreign**. It lives in a popup or 
split that feels disconnected from the request.

In super-rest-master, response state is embedded **into the request buffer via extmarks**:

```http
### create-charge                     ← your file content
POST https://api.stripe.com/v1/charges
Authorization: Bearer sk_test_...
Content-Type: application/json         ✔ 200 OK  48ms  1.1KB  [2026-08-29 18:30]
                                       ^--- virtual text, not in the file
{
  "amount": 2000,
  "currency": "usd"
}
```

The last-run result badge is **sticky** — it persists across Neovim sessions (stored in a per-project 
`.rest-history/` directory) and reloads when you reopen the file.

**Failed requests show inline diagnostics:**
```http
### create-charge
POST https://api.stripe.com/v1/charges
Authorization: Bearer sk_test_...      ✖ 401 Unauthorized  12ms  [your key is invalid]
                                       ^--- diagnostic-style virtual text, namespace-isolated
```

Navigating errors uses the **native diagnostic workflow** developers already know:
`]d` / `[d` jump between failed requests. `:lua vim.diagnostic.setqflist()` puts all failures 
in the quickfix list for batch review.

### 3.5 Quickfix as Test Results

When you run `:RestRunAll` or `:RestTestDir`, results feed into the **quickfix list**:

```
|| tests/auth/login.http|12| ✔ POST /auth/token → 200 OK (124ms)
|| tests/users/create.http|8| ✖ POST /users → 422 Unprocessable Entity
||   Expected: res.body.id != null
||   Got:      nil (field 'id' missing from response)
|| tests/orders/checkout.http|34| ✔ POST /orders → 201 Created (310ms)
```

Pressing `<CR>` on a failure **jumps to the exact line of the failing assertion** in the `.http` 
file. `:cdo RestRun` re-runs all failed requests. The entire Neovim quickfix workflow works 
unchanged because we're just quickfix items.

### 3.4 Telescope/Fzf-Lua as the Collection Browser

No sidebar. No tree panel. No file explorer. Telescope **is** the collection browser:

- `<leader>rr` → **Run request at cursor**
- `<leader>rf` → **Find request** across entire collection (fuzzy search by name, method, URL, tags)
- `<leader>rh` → **Request history** with response preview in the Telescope preview window
- `<leader>re` → **Switch environment** with live preview of what variables will resolve to
- `<leader>rb` → **Browse collection** — shows the full tree, organized by folder, with last-run status badges

The Telescope history previewer shows the **actual response body**, syntax-highlighted, scrollable, 
without opening anything. Press `<CR>` to open the full response workbench.

### 3.5 Folds as Documentation

Super-rest-master registers a custom `foldexpr` for `.http` files. A collapsed collection looks like a 
living API specification:

```
▶ ### login          [POST /auth/token]        ✔ 200 OK  (124ms)
▶ ### refresh        [POST /auth/refresh]       ✔ 200 OK  (44ms)
▶ ### get-profile    [GET /users/{{userId}}]    ✔ 200 OK  (31ms)
▶ ### update-profile [PATCH /users/{{userId}}]  ✖ 422     (89ms)  ← red highlight
▶ ### delete-user    [DELETE /users/{{userId}}]  (never run)
```

This is your API docs, test results, and collection browser — all in one folded buffer.

---

## 4. The Response Workbench

When you run a request, the **Response Workbench** opens in a split. It is a real Neovim buffer — 
not a floating window that steals focus, not a read-only pane you can't navigate. A buffer. 
With its own filetype, its own keymaps, its own Tree-sitter grammar.

### 4.1 Layout

```
╔══════════════════════════════════════════════════════════════╗
║  HTTP/2 200 OK                                               ║
║  POST https://api.stripe.com/v1/charges                      ║
║  2026-08-29T18:30:12Z  •  48ms  •  1.1 KB  •  TLSv1.3       ║
╠══════════════════╦══════════════════════════════════════════╣
║ Body   Headers  ║  Timeline                                  ║
║ Tests  Raw cURL ║  DNS    ████░░░░░░░░░░░  4ms              ║
║                 ║  TCP    ████░░░░░░░░░░░  8ms              ║
║ {               ║  TLS    ████████░░░░░░░ 18ms              ║
║   "id": "ch_",  ║  TTFB   ████████████░░░ 12ms             ║
║   "amount": 2000║  Read   ██░░░░░░░░░░░░░  6ms              ║
║   "status": "s" ║                                           ║
║ }               ║                                           ║
╚══════════════════╩══════════════════════════════════════════╝
```

### 4.2 Response Buffer Keymaps (mnemonics matter)

| Key | Action |
|-----|--------|
| `q` | Close response workbench |
| `yy` | Yank current JSON value under cursor |
| `yp` | Yank JSONPath to current value (e.g., `.data.items[0].id`) |
| `ye` | Yank as env variable declaration (`@orderId = ch_xxxx`) |
| `ys` | Save response body to file |
| `jf` | Open live JQ filter prompt (modifies view, not buffer) |
| `d` | Diff against previous run / saved fixture |
| `cc` | Copy as cURL command |
| `o` | Open body in a new buffer with full editing (useful for big responses) |
| `gr` | Re-run this request |
| `gt` | Switch tab (Body / Headers / Timeline / Tests / Raw) |
| `gn` | Navigate to next assertion result |
| `]j` / `[j` | Jump to next/prev JSON key at same depth |

### 4.3 JQ Filter as a First-Class Mode

Pressing `jf` in the response workbench enters **JQ Filter Mode** — a dedicated input line at 
the bottom (like `/` search) where you type a `jq` expression. The response body updates 
**live as you type**, no re-request:

```
Filter: .data.charges[] | select(.status == "succeeded") | {id, amount}
──────────────────────────────────────────────
[
  {"id": "ch_001", "amount": 2000},
  {"id": "ch_007", "amount": 5000}
]
```

The filter is saved to history. `<C-p>` / `<C-n>` cycle through past JQ expressions.
`<leader>rf` saves the current filter as a named **view** for that request.

### 4.4 Multi-Response Aggregation View (`:RestRunAll`)

When executing all requests in a buffer (`:RestRunAll` or `<leader>ra`), the Response Workbench provides a **unified multi-response aggregated view**, rendering all executed responses at once:

```
╔════════════════════════════════════════════════════════════════════════════╗
║  REST RUN ALL RESULTS: 7/10 Succeeded (3 Failed) • 970ms • 4.2KB
╚════════════════════════════════════════════════════════════════════════════╝

[1/10] ✔ 200 OK  •  GET http://127.0.0.1:8765/health  •  12ms  •  263B  (### health-check)
────────────────────────────────────────────────────────────────────────────────
─── Response Body ──────────────────────────────────────────────────────────
{
  "service": "super-rest-master test server",
  "status": "healthy"
}
─── Headers ────────────────────────────────────────────────────────────────
Content-Type: application/json; charset=utf-8
Content-Length: 263

════════════════════════════════════════════════════════════════════════════════

[2/10] ✔ 200 OK  •  GET http://127.0.0.1:8765/api/users  •  15ms  •  2.7KB  (### list-users)
...
```

**Key Capabilities:**
- **Summary Banner**: Displays pass/fail totals, cumulative duration in ms, and total transferred payload size.
- **Progressive Live Updates**: Renders results incrementally as each asynchronous request in the pipeline resolves.
- **Sectioned Navigation**: Each result block is numbered `[i/N]`, displays the request's `### slug` identifier, and contains full formatted response bodies and headers.

### 4.5 Request Payload Inspection & Collapsible Folding

1. **Request Payload Display**:
   - When executing `POST`, `PUT`, or `PATCH` requests with bodies, the workbench renders a dedicated `─── Request Payload ───` section above `─── Response Body ───`.
   - The dispatched payload (whether inline JSON or imported from `< ./file.json`) is formatted with full JSON syntax highlighting.
   - Smart truncation automatically protects against oversized payloads (>150 lines), appending an expansion note.

2. **Collapsible Folding (`<Tab>`, `<CR>`, `za`, `zM`, `zR`)**:
   - Built-in `foldexpr` and custom `foldtext` enable folding individual sections (`Request Payload`, `Response Body`, `Headers`, `Timing Metrics`) or entire multi-request blocks (`[i/N]`).
   - Pressing `<Tab>` or `<CR>` inside the workbench instantly toggles the fold of the current section.

### 4.6 Bidirectional Synchronized Scrolling & Active Block Highlighting

1. **Bidirectional Synchronized Scrolling**:
   - **Request $\rightarrow$ Response**: As you navigate through a `.http` file, `super-rest-master` tracks the active request block and automatically scrolls the response workbench to that request's response (`[i/N] ... (### slug)`).
   - **Response $\rightarrow$ Request**: Moving your cursor inside the response workbench automatically scrolls the source `.http` buffer window to the matching request block (`### slug`).
   - **Granular Configuration**:
     ```lua
     ui = {
       sync_scroll = {
         request_to_response = true, -- Auto-scroll response workbench
         response_to_request = true, -- Auto-scroll request buffer
       },
       -- or: sync_scroll = false to disable both
     }
     ```

2. **Active Block Highlighting on Both Windows**:
   - The active request in the `.http` file and its corresponding response block in the response workbench are both highlighted with `SuperRestMasterActiveBlock` for immediate visual correspondence.
   - **Configurable**:
     ```lua
     ui = {
       highlight_active_block = {
         request = true,  -- Highlight active block in .http request file
         response = true, -- Highlight active response block in workbench
       },
       -- or: highlight_active_block = false to disable entirely
     }
     ```

3. **Response Window Toggle (`<leader>ro` / `<leader>rw` / `:RestToggle`)**:
   - Easily open or close the split response window at any time with a single keymap without having to re-run an HTTP request.

### 4.7 `@loop` Recurring Execution & Latency Analytics

1. **Directive Syntax**:
   - `# @loop <interval> [max_count]`
   - `# @loop-max <count>` or `# @loop-count <count>`
   - Examples:
     ```http
     ### polling-health
     # @name polling-health
     # @loop 500ms
     # @expect status == 200
     GET http://127.0.0.1:8765/health

     ### load-test-users
     # @name load-test-users
     # @loop 1s 20
     GET http://127.0.0.1:8765/api/users
     ```
   - **Default Behavior**: If max count is omitted (e.g. `# @loop 2s`), `super-rest-master` sets the default max count to **10**.
   - Interval units supported: `ms` (milliseconds), `s` (seconds), `m` (minutes), `h` (hours).

2. **Real-time Live Progress & Metrics Table**:
   - Extmarks dynamically update on the request delimiter line with running countdowns and status.
   - The response workbench renders a live streaming dashboard with an iteration timing table, latency sparkline bars, summary statistics (`Avg`, `Min`, `Max`, `Total Time`), and latest response body.

3. **Execution Controls**:
   - `:RestLoop [interval] [max]` (`<leader>rl`) to launch loop mode.
   - `:RestStop` (`<leader>rx` or pressing `x` inside the response workbench) cancels any active loop.

---

## 5. Environment System

### 5.1 One File, Honest Format

Environments live in `http-client.env.json` (compatible with JetBrains for the team) and 
`.env.local` (gitignored, for secrets). Nothing else.

```json
{
  "development": {
    "host": "http://localhost:3000",
    "timeout": "5000"
  },
  "staging": {
    "host": "https://staging.myapp.com",
    "timeout": "10000"
  },
  "production": {
    "host": "https://api.myapp.com",
    "timeout": "30000"
  }
}
```

Secrets go in `.env.local` (gitignored, never in the JSON):
```bash
API_TOKEN=sk_live_...
STRIPE_KEY=sk_test_...
```

The current environment is shown in the **winbar** / **statusline** at all times:
```
super-rest-master.nvim  [env: staging]  [GET /users]  ✔ 200 OK
```

### 5.2 Secret Resolvers (Optional, Not Required)

For teams using password managers, we support resolver functions that are called lazily 
**only when a secret variable is encountered**:

```lua
resolvers = {
  -- {{op:MyApp/prod/api_key}} → calls 1Password CLI
  ["op:(.+)"] = function(match)
    return vim.system({"op", "read", "op://" .. match}, {text=true}):wait().stdout
  end,
  -- {{pass:myapp/api_key}} → calls pass
  ["pass:(.+)"] = function(match)
    return vim.system({"pass", match}, {text=true}):wait().stdout
  end,
}
```

This is user-defined Lua. We provide examples. We don't build in opinionated CLI wrappers.

---

## 6. Request Scripting — Native Lua, No Shims

Pre and post request scripts are written in **Lua**. Not a JS sandbox. Not a custom DSL. 
Lua, because this is a Neovim plugin and Lua is the language of Neovim.

```http
### login
# @pre-script
-- Pre-request: runs before the request is sent
-- Full access to vim.* APIs, the request object, and env
request.headers["X-Timestamp"] = tostring(os.time())
request.headers["X-Request-Id"] = vim.fn.system("uuidgen"):gsub("\n", "")
# @end-pre-script

POST {{host}}/auth/login
Content-Type: application/json

{"username": "{{USER}}", "password": "{{PASS}}"}

# @post-script
-- Post-request: runs after response arrives
-- `response` and `client` are available
if response.status == 200 then
  client.env.set("authToken", response.body.token)
  client.env.set("userId",    response.body.user.id)
  client.notify("Logged in as " .. response.body.user.email)
else
  client.error("Login failed: " .. response.body.message)
end
# @end-post-script
```

**The `client` API is fully documented and typed** (LuaLS annotations provided):

```lua
--- @class RestClient
--- @field env  RestClientEnv       -- set/get environment variables
--- @field test RestClientTest      -- define test assertions
--- @field log  fun(msg: string)    -- log to super-rest-master's output panel
--- @field notify fun(msg: string)  -- vim.notify wrapper

--- @class RestClientEnv
--- @field set  fun(key: string, value: string)
--- @field get  fun(key: string): string|nil
--- @field clear fun(key: string)
```

---

## 7. Assertions — Minimal and Readable

```http
### create-user
# @expect 201
# @expect body.id != nil
# @expect body.email == "{{USER_EMAIL}}"
# @expect body.role == "admin"
# @expect header["Content-Type"] contains "application/json"
# @expect time < 200ms
POST {{host}}/users
Content-Type: application/json

{"email": "{{USER_EMAIL}}", "role": "admin"}
```

**Assertion syntax rules:**
- `@expect STATUS_CODE` — shorthand for status check
- `@expect body.path.to.field OP value` — JSONPath dot notation, not `res.body.data.items[0]` nesting hell
- Operators: `==`, `!=`, `<`, `>`, `<=`, `>=`, `contains`, `matches`, `exists`, `empty`
- Time assertions: `@expect time < 200ms`
- Header assertions: `@expect header["X-Rate-Limit"] > 0`

---

## 8. Request Chaining

Named requests can be referenced in subsequent requests:

```http
### login
# @name login
POST {{host}}/auth/token
...

### get-orders
# Dependencies are explicit, not implicit
# @needs login
GET {{host}}/orders
Authorization: Bearer {{login.body.token}}
X-User-Id: {{login.body.user.id}}
```

`# @needs login` means: if `login` hasn't been run in this session, run it first. 
This is **explicit graph dependency resolution**, not magic variable capture.

`:RestRunAll` respects the dependency graph and runs requests in topological order.
Circular dependencies are detected at parse time, shown as Tree-sitter diagnostics.

---

## 9. What We Deliberately Do NOT Do

| Feature | Why Not |
|---------|---------|
| **WebSocket support in v1** | Prove the HTTP core first. Scope creep kills projects. |
| **gRPC support** | Different paradigm, different tool. A separate plugin is the right answer. |
| **Built-in OAuth2 wizard** | Complexity without proportional value. Use a pre-request script. |
| **Built-in code generation** | `curl` command is one keymap. Python/Go generators are `yank + AI`. |
| **Cloud sync / team sharing** | Git is the sync mechanism. Full stop. |
| **Custom file format / DSL** | `.http` is good enough and people already know it. |
| **Sidebar collection tree** | Telescope is the collection tree. Don't build a file explorer. |
| **LuaRocks as an install requirement** | `lazy.nvim` / `rocks.nvim` are both supported. Core has no mandatory LuaRocks deps. |

---

## 10. Development Mode & Hot Reload

When developing super-rest-master itself, the standard workflow — edit a Lua file, restart Neovim,
re-open a `.http` file, re-run a request — is unbearably slow. Development mode eliminates that
cycle entirely.

### 10.1 The `:RestReload` Command

A single command that fully unloads and re-requires the entire plugin in the running Neovim
instance, in under 100ms:

```
:RestReload
```

Output:
```
super-rest-master: reloaded 14 modules in 23ms
```

Or with verbose mode for debugging the reload itself:
```
:RestReload!
```

```
super-rest-master: clearing 14 modules from package.loaded...
  ✔ super-rest-master
  ✔ super-rest-master.parser
  ✔ super-rest-master.parser.request
  ✔ super-rest-master.parser.variable
  ✔ super-rest-master.parser.inherit
  ✔ super-rest-master.executor
  ✔ super-rest-master.executor.curl
  ✔ super-rest-master.executor.history
  ✔ super-rest-master.env
  ✔ super-rest-master.script.client
  ✔ super-rest-master.ui.extmarks
  ✔ super-rest-master.ui.workbench
  ✔ super-rest-master.ui.fold
  ✔ super-rest-master.test.runner
super-rest-master: re-requiring modules...
super-rest-master: re-registering commands and autocommands...
super-rest-master: reloaded in 23ms
```

### 10.2 What `:RestReload` Does Under the Hood

```lua
-- lua/super-rest-master/dev.lua
local M = {}

M.reload = function(verbose)
  local start = vim.uv.hrtime()

  -- 1. Collect all super-rest-master modules currently loaded
  local modules = {}
  for name, _ in pairs(package.loaded) do
    if name:match("^super%-rest%-master") then
      table.insert(modules, name)
    end
  end

  -- 2. Clear them from the require() cache
  for _, name in ipairs(modules) do
    package.loaded[name] = nil
    if verbose then
      vim.notify("  cleared: " .. name, vim.log.levels.DEBUG)
    end
  end

  -- 3. Clear all plugin-registered autocommands (own augroup only)
  pcall(vim.api.nvim_del_augroup_by_name, "SuperRestMaster")

  -- 4. Clear all plugin-registered user commands
  for _, cmd in ipairs({ "RestRun", "RestRunAll", "RestReload", "RestShowInheritance",
                          "RestTestDir", "RestPickRequests", "RestPickHistory",
                          "RestPickEnv" }) do
    pcall(vim.api.nvim_del_user_command, cmd)
  end

  -- 5. Clear extmarks in all open .http buffers (they'll be re-rendered on next run)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].filetype == "http" then
      local ns = vim.api.nvim_get_namespaces()
      for name, id in pairs(ns) do
        if name:match("^super%-rest%-master") then
          vim.api.nvim_buf_clear_namespace(buf, id, 0, -1)
        end
      end
    end
  end

  -- 6. Re-require the plugin entry point — this re-registers everything
  require("super-rest-master").setup(_SuperRestMasterLastConfig)

  local elapsed_ms = (vim.uv.hrtime() - start) / 1e6
  vim.notify(
    string.format("super-rest-master: reloaded %d modules in %.0fms", #modules, elapsed_ms),
    vim.log.levels.INFO
  )
end

return M
```

**Key design decisions in the reload:**
- **Own augroup only**: We only delete `augroup SuperRestMaster` — we never touch other plugins' 
  autocommands. Scoped augroups are not optional, they're required precisely for this.
- **Extmarks cleared**: Stale status badges (`✔ 200 OK`) are wiped on reload. They reappear 
  from history on the next `:RestRun` or buffer re-enter.
- **Config preserved**: `_SuperRestMasterLastConfig` is a module-level global set during the initial 
  `setup()` call. Reload re-uses it so you don't need to re-configure.
- **History preserved**: `.rest-history/` is on disk — it survives reload unconditionally.
- **Active environment preserved**: Stored in a module-global that is explicitly restored after 
  re-require by reading from a session file.

### 10.3 Auto-Reload on Save (File Watcher Mode)

Enable this in your plugin development config. When active, saving any `lua/super-rest-master/**/*.lua`
file automatically triggers `:RestReload`:

```lua
-- In your lazy.nvim plugin spec, during development:
return {
  dir = "~/git/super-rest-master.nvim",     -- local checkout, not GitHub
  opts = {
    dev = {
      enabled = true,
      watch = true,              -- auto-reload on save of plugin lua files
      notify_on_reload = true,   -- vim.notify() confirmation after each reload
      verbose = false,           -- set true to see module-by-module output
    },
  },
}
```

**How the file watcher works:**

```lua
-- Runs once during setup() when dev.watch = true
local function start_watcher(plugin_dir)
  local handle = vim.uv.new_fs_event()
  handle:start(plugin_dir .. "/lua", { recursive = true }, function(err, filename, _events)
    if err or not filename:match("%.lua$") then return end
    -- Debounce: don't reload on every keystroke, only after 150ms of silence
    if M._reload_timer then M._reload_timer:stop() end
    M._reload_timer = vim.defer_fn(function()
      vim.schedule(function()
        require("super-rest-master.dev").reload(false)
      end)
    end, 150)
  end)
  return handle
end
```

The `vim.uv.new_fs_event()` with `recursive = true` watches the entire `lua/` tree. The 150ms
debounce means rapid saves (`:w` while still typing) don't trigger multiple reloads.

### 10.4 The `:RestReload` Keymap (Dev Convention)

Set this in your local Neovim config while developing:

```lua
vim.keymap.set("n", "<leader>RR", ":RestReload<CR>",
  { desc = "Hot-reload super-rest-master (dev)", silent = true })
```

`<leader>RR` (capital R twice) is intentionally distinct from `<leader>rr` (run request) to 
prevent accidentally reloading the plugin when you meant to run a request.

### 10.5 What Survives Reload vs What Resets

| State | Survives Reload? | Reason |
|-------|-----------------|--------|
| `.rest-history/` files | ✅ Yes | On disk, untouched |
| Active environment | ✅ Yes | Re-read from session file on setup |
| In-buffer extmark badges | ❌ Reset | Cleared to avoid stale state |
| Response workbench buffer | ❌ Closed | Re-opened on next `:RestRun` |
| JQ filter history | ✅ Yes | Stored in session file |
| `@needs` session graph | ❌ Reset | Clean dependency graph on reload |
| User keymaps (`<leader>rr`) | ✅ Yes | Re-registered by `setup()` |
| Plugin commands (`:RestRun`) | ✅ Yes | Re-registered by `setup()` |

---


## 11. Technical Architecture

### 11.1 Module Map

```
super-rest-master.nvim/
├── lua/super-rest-master/
│   ├── init.lua              ← public API and setup()
│   ├── parser/
│   │   ├── init.lua          ← Tree-sitter query orchestration
│   │   ├── request.lua       ← parse a single request node
│   │   ├── variable.lua      ← variable resolution pipeline
│   │   └── inherit.lua       ← _base.http inheritance merger
│   ├── executor/
│   │   ├── init.lua          ← orchestrates pre-script → request → post-script
│   │   ├── curl.lua          ← async vim.uv curl wrapper + response parser
│   │   ├── sse.lua           ← SSE stream line reader
│   │   └── history.lua       ← request/response persistence (.rest-history/)
│   ├── env/
│   │   ├── init.lua          ← environment cascade: base → env.json → .env.local → in-buffer
│   │   └── resolver.lua      ← user-defined secret resolver dispatch
│   ├── script/
│   │   ├── init.lua          ← Lua sandbox (pcall wrapper, client API injection)
│   │   └── client.lua        ← client.env, client.test, client.log implementations
│   ├── ui/
│   │   ├── extmarks.lua      ← inline status badges and diagnostic virtual text
│   │   ├── workbench.lua     ← response buffer setup, keymaps, tab switching
│   │   ├── jq.lua            ← live JQ filter mode
│   │   ├── diff.lua          ← response diffing
│   │   ├── waterfall.lua     ← timing waterfall ASCII render
│   │   └── fold.lua          ← foldexpr + foldtext for .http files
│   ├── test/
│   │   ├── init.lua          ← assertion runner
│   │   ├── parser.lua        ← parse @expect directives
│   │   └── runner.lua        ← batch runner, dependency graph, quickfix integration
│   └── pickers/
│       ├── requests.lua      ← Telescope/fzf-lua request finder
│       ├── history.lua       ← history picker with response preview
│       └── env.lua           ← environment switcher
├── plugin/super-rest-master.lua    ← autocommands, filetype detection
├── ftplugin/http.lua         ← .http filetype settings (commentstring, foldexpr, syntax auto-enable)
├── syntax/http.vim           ← native Vim syntax with embedded JSON body highlighting
├── queries/http/             ← Tree-sitter queries for .http grammar
│   ├── highlights.scm
│   ├── injections.scm        ← injected JSON grammar inside request bodies
│   ├── textobjects.scm       ← defines ir (inner request), ib (inner body), iv (inner value)
│   └── folds.scm
└── after/ftplugin/http.lua   ← keymaps applied after ftplugin
```

### 11.2 Execution Pipeline

```
User triggers :RestRun
        │
        ▼
[1] Tree-sitter: Find request node at cursor position
        │
        ▼
[2] Inheritance Merger: Walk up directory tree, merge _base.http headers/vars
        │
        ▼  
[3] Variable Resolver: Cascade env.json → .env.local → in-buffer → secret resolvers
        │
        ▼
[4] Dependency Check: Has @needs target been run? If not, queue and run it first.
        │
        ▼
[5] Pre-Script: pcall() user's Lua pre-request script with sandboxed client API
        │
        ▼
[6] curl Executor: vim.uv async spawn, stream stderr/stdout, capture timing data
        │
        ▼
[7] Response Parser: Status, headers, body, timing breakdown
        │
        ▼
[8] Post-Script: pcall() user's Lua post-request script
        │
        ▼
[9] Assertion Runner: Evaluate all @expect directives, collect pass/fail
        │
        ▼
[10] History Writer: Persist request+response+timing to .rest-history/
        │
        ▼
[11] Extmarks Update: Write status badge virtual text into request buffer
        │
        ▼
[12] Workbench: Open/update response buffer with all tabs populated
```

### 11.3 Concrete Dependencies

| Dependency | Status | Why |
|------------|--------|-----|
| Neovim >= 0.10 | **Required** | `vim.uv`, `vim.system`, extmarks API stability |
| `curl >= 7.76` | **Required** | `--write-out '%{json}'` for structured timing data |
| `tree-sitter-http` | **Required** | Core parsing — auto-installed via nvim-treesitter |
| `nvim-treesitter` | **Required** | Grammar installation, textobject queries |
| `jq` (binary) | **Optional** | Live JQ filter mode; falls back to Lua json prettifier |
| `telescope.nvim` OR `fzf-lua` | **Optional** | Pickers; falls back to `vim.ui.select` |
| `image.nvim` | **Optional** | Inline image rendering in response workbench |

---

## 12. Scope & Phased Roadmap

### v0.1 — The Honest MVP (Goal: Ship and be useful)
- [x] `.http` file parsing and variable resolution (`@var = value`, env.json, `.env.local`)
- [x] Dual-tier syntax highlighting (`syntax/http.vim` + `queries/http/`) with embedded JSON bodies
- [x] Active request block background highlighting (`SuperRestMasterActiveBlock`)
- [x] Execution block flash animation on run (`SuperRestMasterExecutionFlash`)
- [x] Single request execution (async curl via `vim.system` / `vim.uv`)
- [x] Response workbench buffer (Status banner, formatted JSON body, Headers, Timing metrics)
- [x] Request payload display for POST/PUT/PATCH in workbench with smart truncation (>150 lines)
- [x] Collapsible section folding in response workbench (`<Tab>`, `<CR>`, `za`, `zM`, `zR`)
- [x] Auto-persisted history & companion `response.json` files in `.rest-history/` with session badge restoration
- [x] Save response prompt (`ys`) and open in editable scratch buffer (`o`)
- [x] Multi-response aggregated view for `:RestRunAll`
- [x] Inline animated spinner extmark and sticky result badges (`✔ 200 OK  48ms  1.1KB`)
- [x] `foldexpr` + `foldtext` for `.http` files
- [x] Buffer-local keymaps (`<leader>rr`, `<leader>ra`, `q`, `cc`, `gr`)

### v0.2 — Collection Power
- [x] `_base.http` hierarchical inheritance (automatic directory tree merging)
- [x] `:RestShowInheritance` visual inheritance chain viewer
- [x] Telescope & `vim.ui.select` request picker (`:RestPickRequests` / `<leader>rf`)
- [x] Request history browser (`:RestPickHistory` / `<leader>rh`)
- [x] Timeline/waterfall ASCII visualization in response workbench
- [x] Tree-sitter text objects (`queries/http/textobjects.scm`) and folds (`folds.scm`)

### v0.3 — Testing & Scripting
- [x] `@expect` assertion engine (status, headers, timing, and nested JSONPath body expressions)
- [x] `@pre-script` / `@post-script` Lua sandbox execution with typed `client` API
- [x] LSP-style diagnostic virtual text for failing assertions
- [x] Request chaining and dependency graph resolution (`# @name` and `# @needs`)

### v0.4 — Polish & Ecosystem
- [x] Live interactive JQ filter mode (`jf` keymap in response workbench)
- [x] Response diffing (`d` keymap in workbench / `:RestDiff` via `vim.diff`)
- [x] JSONPath yank (`yp`) and environment variable yank (`ye`) in response buffer
- [x] Environment switcher picker (`:RestPickEnv` / `<leader>re`)
- [x] cURL import command (`:RestPasteCurl` converts cURL to `.http` format)

---

## 13. Design Decisions (Resolved)

---

### Decision 1: History Storage Format

**✅ Decision: Plain JSON files per request slug, inside `.rest-history/`**

```
.rest-history/
├── auth__login/
│   ├── 2026-08-29T18-30-12Z.json   ← each run is one timestamped file
│   └── 2026-08-29T19-01-44Z.json
├── users__create/
│   └── 2026-08-29T18-31-05Z.json
└── .gitignore                       ← auto-generated, ignores this whole dir
```

Each history file:
```json
{
  "request": {
    "method": "POST",
    "url": "https://api.myapp.com/v2/auth/login",
    "headers": { "Content-Type": "application/json" },
    "body": "{\"username\": \"dev@example.com\"}"
  },
  "response": {
    "status": 200,
    "headers": { "content-type": "application/json" },
    "body": "{\"token\": \"eyJ...\", \"user\": {...}}",
    "timing": { "total_ms": 48, "dns_ms": 4, "tls_ms": 18, "ttfb_ms": 22, "read_ms": 4 }
  },
  "assertions": [
    { "expr": "status == 200", "passed": true },
    { "expr": "time < 200ms", "passed": true }
  ],
  "ran_at": "2026-08-29T18:30:12Z",
  "duration_ms": 48
}
```

**Why not SQLite:**
SQLite is fast but it's a black box. You can't `cat` it, `grep` it, `jq` it, or `git diff` it. 
The history is most valuable when you can inspect it with standard Unix tools — pipe the body 
through `jq`, diff two runs with `diff`, grep for a specific field value across all runs. 
Plain JSON files give you all of that for free.

**Why not one big JSON file per request (appended):**
Appending to a JSON array is a write-concurrency footgun and forces loading the whole file to 
read the last entry. One file per run means `ls -t` gives you chronological order, deletion is 
just `rm`, and the Telescope history picker can lazily read only what it needs.

**Cleanup policy:** Keep the last 50 runs per request slug. A cleanup pass runs on startup 
(async, non-blocking). User can configure the limit. `.rest-history/` is auto-added to 
`.gitignore` — history is local, not committed.

---

### Decision 2: `_base.http` Inheritance Discovery

**✅ Decision: Automatic path-based inheritance, NO explicit `@extends` required**

When any `.http` file is opened or executed, super-rest-master automatically walks up the directory 
tree from the file's location toward the project root (defined as the nearest `.git` directory 
or the `cwd`), collecting every `_base.http` it finds along the way. The merge order is:

```
project root _base.http      ← lowest priority (widest scope)
  └── api/_base.http
        └── api/stripe/_base.http
              └── api/stripe/charges.http   ← highest priority (most specific)
```

**Why automatic, not `@extends`:**

The `@extends` approach sounds principled until you actually use it. It means:
- Every single `.http` file needs to declare `# @extends ../` or nothing works
- Moving a file requires updating its `@extends` path
- Forgetting to add `@extends` to a new file silently breaks inheritance
- Code review for API changes becomes noisy with boilerplate `@extends` lines

Automatic discovery matches how every other hierarchical config system works that developers 
already love — `.editorconfig`, `.gitignore`, `tsconfig.json` extends, ESLint config cascade. 
You put a config file in a directory and it applies to everything below it. That's the 
intuition. We follow it.

**Predictability concern addressed:** The active inheritance chain is always visible. In the 
winbar and via `:RestShowInheritance`, you can see exactly which `_base.http` files are active 
for the current buffer and in what order — no guessing.

**Escape hatch:** A file can opt out with `# @no-inherit` at the top, which stops the walk. 
This is the 1% case where you explicitly want a completely isolated request file.

---

### Decision 3: Response Workbench Layout

**✅ Decision: Right split, fixed width, opened once, reused across runs. No floating window.**

```
┌──────────────────────┬──────────────────────────┐
│                      │  HTTP/2 200 OK            │
│  charges.http        │  POST /v1/charges         │
│                      │  48ms • 1.1KB • TLSv1.3  │
│  ### create-charge   ├──────────────────────────┤
│  POST ...  ✔ 200 OK  │  Body  Headers  Tests     │
│                      │                           │
│  ### list-charges    │  {                        │
│  GET ...   ✔ 200 OK  │    "id": "ch_3P...",      │
│                      │    "amount": 2000,        │
│                      │    "status": "succeeded"  │
│                      │  }                        │
└──────────────────────┴──────────────────────────┘
```

**Why right split, not floating:**

Floating windows are for transient UI — completion menus, hover docs, quick pickers. They 
disappear on cursor move or `<Esc>`. The response workbench is not transient — it's where you 
spend time reading, filtering with `jq`, yanking values, comparing headers. A floating window 
that evaporates when you press `<Esc>` to go back to the request is an enemy of your workflow.

**Why not a new tab:**

Tabs in Neovim are for isolated working contexts (different projects, different tasks). Opening 
a tab for a response breaks the spatial relationship between the request and its response. You 
lose context. Switching back and forth between tabs to iterate on a request is slower than 
having both visible simultaneously.

**Why reused, not re-opened:**

One workbench buffer, one window. Running a new request updates it in place. This means your 
cursor position in the response body is preserved between runs if you're reading a long 
response. The window doesn't jump or reposition. The split width doesn't reset.

**Width:** 50% by default. Configurable. The split is a proper Neovim window — you can resize 
it with `<C-w>>` / `<C-w><` like any other window.

**Configurable:** Layout mode (`split_right`, `split_below`) is a config option, but we ship 
`split_right` as the opinionated default and don't add more options until users actually ask.

---

### Decision 4: Body Block Filetype Injection

**✅ Decision: Tree-sitter language injection via `injections.scm`. No LSP inside body blocks (v1).**

Tree-sitter supports [language injection](https://tree-sitter.github.io/tree-sitter/syntax-highlighting#language-injection) — 
a mechanism to parse and highlight regions of one filetype using the grammar of another. We use 
this for request bodies.

In `queries/http/injections.scm`:
```scheme
; Inject JSON grammar into request body when Content-Type is application/json
; or when no Content-Type is set (JSON is the default assumption)
((request
   (header
     name: (header_name) @_ct (#eq? @_ct "Content-Type")
     value: (header_value) @_cv (#match? @_cv "application/json"))
   body: (body) @injection.content)
 (#set! injection.language "json"))

; Also inject JSON when there's no Content-Type header at all — JSON is the v1 default
((request
   body: (body) @injection.content)
 (#set! injection.language "json"))
```

**What this gives you (v1 — JSON only):**
- ✅ Syntax highlighting inside JSON body blocks
- ✅ Tree-sitter textobjects work inside the body (`vif` to select inner JSON field, `dak` to delete a key)
- ✅ `=` formatting if the user has a JSON formatter (`gq`, `conform.nvim`, or `null-ls`)
- ✅ Zero external dependencies — pure Tree-sitter

**Explicitly out of scope for v1:**
- ❌ GraphQL body injection (backlog — see §13)
- ❌ XML / YAML body injection (backlog — see §13)
- ❌ Multipart / form-data bodies (backlog — see §13)
- ❌ LSP completion inside body blocks (backlog — see §13)

**Why JSON only to start:**

JSON is what 95% of REST APIs use. Shipping one thing that works perfectly is more valuable than 
shipping four things that are each half-broken. The injection architecture is identical for all 
content types — adding GraphQL or XML later is just more `.scm` queries, not a re-architecture. 
Get the JSON path right first.

---

### Decision 5: Parallel Execution UX

**✅ Decision: Per-request spinner using extmarks, namespace-isolated, with a sequential lock for `_base.http` resolution**

Each request gets its own `vim.api.nvim_create_namespace("super-rest-master-req-{slug}")`. This 
means spinners and status badges from different concurrent requests never step on each other — 
they write to different namespaces on different lines.

**The spinner:**
```http
### login                   ⣾ running...      ← extmark virtual text, animated via vim.uv timer
POST {{host}}/auth/token

### get-orders              ⣾ running...      ← separate namespace, separate line, no conflict
GET {{host}}/orders
```

**Animation:** A `vim.uv.new_timer()` fires every 80ms and cycles through `⣾ ⣽ ⣻ ⣷ ⣯ ⣟ ⡿ ⢿` 
for each in-flight request. The timer is stored in a table keyed by request slug and cancelled 
when the response arrives.

**The `_base.http` resolution lock:**
Variable resolution (step 3 in the pipeline) reads and merges `_base.http` files from disk. 
If 3 requests fire simultaneously, they'd all try to read the same files concurrently — that's 
fine, reads are safe. The lock is only needed if a pre-request Lua script calls 
`client.env.set()`, which mutates shared env state. In that case, requests that `@needs` a 
prerequisite are serialized by the dependency graph anyway. Truly parallel independent requests 
(no shared `@needs`) can run concurrently without a lock because they operate on isolated env 
snapshots taken at dispatch time.

**Practical limit:** We don't artificially cap concurrency, but the default Telescope runner 
and `:RestRunAll` dispatch requests in topological dependency order, which naturally serializes 
dependent chains while running independent branches in parallel.

---

### Decision 6: Assertion Failure Diagnostic Detail

**✅ Decision: Show the full actual value, always. Truncated at 120 chars with a "see workbench" hint.**

When `@expect body.user.roles contains "admin"` fails, the diagnostic reads:

```
✖ @expect body.user.roles contains "admin"
  Actual: ["viewer", "editor", "moderator"]   ← full value, up to 120 chars
```

If the actual value exceeds 120 characters:
```
✖ @expect body.data.items contains "special-item"
  Actual: [{"id":"itm_001","name":"Basic Plan",...}] (truncated — open workbench for full value)
```

**Why show the full value:**

The entire purpose of an assertion failure is to tell you *what you got* so you can understand 
*why it differed from what you expected*. Showing only `"expected to contain 'admin'"` is 
completely useless — you already know you expected `"admin"`, that's what you wrote. What you 
need is the actual array so you can see the values that *are* there. Every good test framework 
(pytest, Jest, Go's `testify`) shows both expected and actual. We follow the same convention.

**Why 120 chars:**

The virtual text diagnostic appears at the end of the `@expect` line. At typical terminal 
widths (120-220 cols), a 120-char truncation point keeps the diagnostic on one line for most 
values while still conveying meaning. Long values overflow into the workbench naturally.

**Diagnostic severity mapping:**
- `@expect` failures → `vim.diagnostic.severity.ERROR` — red, feeds into `]d` navigation
- Slow response (`@expect time < 200ms` fails but request succeeded) → `WARN` — yellow
- Never-run requests → no diagnostic (silence is correct, not an error)

---

## 14. Backlog (Out of Scope for v1, Not Forgotten)

These are real features with real value. They are parked here — not dismissed — so the backlog
is visible and the v1 scope stays honest.

### Body Content Types
| Feature | Notes |
|---------|-------|
| GraphQL body injection | Tree-sitter `graphql` grammar injection. Same pattern as JSON. Add after JSON injection is stable. |
| XML body injection | `tree-sitter-xml` grammar. Lower priority — XML REST APIs are legacy in most stacks. |
| YAML body injection | `tree-sitter-yaml` grammar. Useful for Kubernetes-adjacent tooling. |
| Multipart / form-data | Parser + curl `--form` flag mapping. Needs dedicated syntax design (boundary blocks). |
| Binary / file upload | `< ./path/to/file` body directive. curl `--data-binary @./path`. |

### Protocol Extensions
| Feature | Notes |
|---------|-------|
| SSE / streaming (LLM APIs) | Line-by-line `data:` event reader, rendered live into workbench. High value — OpenAI, Anthropic, Ollama all use this. Second protocol to ship after HTTP. |
| WebSocket | Interactive REPL-style buffer. Needs bidirectional I/O via `vim.uv` pipes. Complex. |
| gRPC | Different paradigm entirely. Likely a separate plugin (`grpc-master.nvim`) rather than a feature here. |

### Body-Block LSP
| Feature | Notes |
|---------|-------|
| JSON LSP in body (jsonls) | `otter.nvim` approach — virtual buffer mapped back to real buffer. High complexity, moderate value. Deferred until enough users ask. |
| JSON Schema validation | Attach JSON Schema based on URL pattern (`/users` → User schema). Very useful for large teams. |

### Workbench Enhancements
| Feature | Notes |
|---------|-------|
| Response diff (`:RestDiff`) | Side-by-side diff of current vs previous run, or vs a saved fixture. `vimdiff`-based. |
| Named JQ views | Save a JQ filter as a named view for a request. Persisted to `.rest-history/{slug}/views.json`. |
| Image rendering | `image.nvim` / Kitty integration for `image/*` responses. |
| Cookie jar | Persist cookies across requests in a session. Track `Set-Cookie` headers, send them back. |

### Auth Helpers
| Feature | Notes |
|---------|-------|
| OAuth2 pre-request script example | Ship as a documented example in the wiki, not as a built-in wizard. |
| AWS SigV4 signing | Pre-request Lua script example. The `client` API surface covers this. |

### Developer Ergonomics
| Feature | Notes |
|---------|-------|
| `yp` — yank JSONPath under cursor | In workbench: `yp` copies `.data.user.roles[0]` to clipboard. |
| `ye` — yank as env var | In workbench: `ye` copies `@userId = usr_998240` ready to paste into `_base.http`. |
| `:RestPasteCurl` | Paste a `curl` command from clipboard, convert to `.http` format automatically. |
| OpenAPI import | Parse OpenAPI 3.x JSON/YAML, generate a collection of `.http` files organized by tag. |
| LuaLS type stubs | Ship `lua/super-rest-master/types.lua` with complete LuaLS annotations for the `client` API. |
| Headless CI runner | `nvim --headless -c "RestTestDir ./tests --env=staging"`. Needs non-interactive output mode. |
