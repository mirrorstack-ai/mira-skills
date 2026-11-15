# SDK coding patterns

## Contents

1. Module layout and workspace files
2. Choose a scope
3. Add a Platform route with a permission, labels and data access
4. Handler rules
5. Labels and the i18n catalogs
6. Events
7. Cron
8. Agent tools (MCP)
9. Local runs behave differently
10. What the source does not settle

How to write the common module code, with the exact behavior behind each rule. Symbol signatures and first versions are in `sdk-api.md`; error texts and what a caller gets back are in `errors.md`. Read the section you need. Written against app-module-sdk v0.4.20 and the starter that `mirrorstack module init` writes (CLI 0.3.x). Shell snippets are for macOS, Linux and Git Bash.

## 1. Module layout and workspace files

The starter for slug `hello`, name `Hello`:

```text
hello/
├── .env                          MS_MODULE_ID_HELLO=m<32 hex>, the platform-assigned ID (never commit)
├── .gitignore                    one entry: .env
├── CHANGELOG.md                  "## 0.1.0" and a first line
├── go.mod                        app-module-sdk pinned (v0.4.6 in CLI 0.3.x); no go.sum
├── main.go                       ms.Init -> RegisterMessages -> declare.Register() -> handlers.Register() -> ms.Start()
├── declare/register.go           pure declarations: the permission "read"
├── internal/handlers/routes.go   routes in the three scopes
├── internal/handlers/mcp.go      one example agent tool, "greet"
├── i18n/en-US.json, zh-TW.json   labels, one file per locale
└── sql/app/0001_init.up.sql      first migration
```

Not written: `go.sum`, `go.work`, a README, a Compose file, `web/`, `client/`, any `.down.sql`, tests, a Git repository, and a `.gitignore` line for `.secret/`.

Where code goes. One question decides: does the code mount a route or carry an `http.HandlerFunc`?
- No, it is pure data (permissions, UI pages, events, exposed tables, contribution slots, meters): `declare/`. It runs once before `ms.Start()` and becomes the manifest the platform reads. Split by concern as it grows (`permissions.go`, `ui.go`, `events.go`).
- Yes, it runs per request: `internal/handlers/`, one file per surface (`items.go`), registered from `handlers.Register()`.
- Exception: the handlers given to `ms.OnEvent` and `ms.Cron` stay in `declare/` beside their subscription. `declare/` never mounts a route.
- `main.go` stops growing: identity, labels, the two `Register()` calls, start, plus one new `Versions` key per release. Never a file named `handlers.go`.
- Labels load before declarations, because `RegisterPermission` resolves its `ms.T` labels when it is called. Do not replace the explicit calls with `init()` functions.
- Required: `main.go`, `go.mod`, `CHANGELOG.md`, `declare/`, `sql/app/`. Everything else is added when needed (`web/`, `client/`).
- Identity: `ID: os.Getenv("MS_MODULE_ID")`, never a literal (each environment has its own ID). `Slug` is lowercase, letter first, letters, digits and hyphens, at most 16 bytes (the console accepts longer slugs; module code does not).
- The CLI pastes the name and slug typed into `module init` into `main.go` and the `i18n` files verbatim. A name with a double quote, a backslash or a line break breaks them.

Workspace. One Git repository, one subfolder per module, `go.work` and `.env` at the repository root:

| File | Where | Who reads it |
|---|---|---|
| `<slug>/.env` | module folder, written by `module init` | The source of the ID line. `module deploy` (the user runs it) finds the module by its slug on the platform and does not read it. |
| `.env` | repository root, beside `go.work` | `dev`, `module register` and `module rename` read `MS_MODULE_ID_<KEY>` here. `<KEY>` is the slug in capitals with `-` turned into `_`. |
| `go.work` | repository root | `go work init ./<slug>` (or `go work use ./<slug>` when one exists). Keep the entry `./<slug>`: a `go.work` inside the module folder with `use .` is rejected under a tunnel with `release session: module path must stay inside the workspace`. |
| `.secret/` | repository root, created by `dev` | Tokens and secrets. Never read, print or commit it. |

```bash
# copy the ID line without printing it (skip when the key is already there)
grep -q '^MS_MODULE_ID_<KEY>=' .env 2>/dev/null || { printf '\n' >> .env; cat <slug>/.env >> .env; }
# keep the secrets out of Git (the first line adds a missing final newline)
[ -z "$(tail -c1 .gitignore 2>/dev/null)" ] || echo >> .gitignore
for p in .env .secret/; do grep -qxF "$p" .gitignore 2>/dev/null || echo "$p" >> .gitignore; done
```

- The module must be a subfolder of a Git repository, never its root: the release freezes the whole repository that holds the module and refuses a module at its root. `module init` creates no repository: with the user's OK, `git init` in the folder that holds the module folder (and `go.work`). Committing is not needed for a release; ignoring `.env` and `.secret/` is.
- The CLI loads the first `.env` it finds walking up from the current folder, and real environment variables win over it. A `MIRRORSTACK_*` line in any `.env` silently changes where the CLI connects: never put one in a module or workspace `.env`.

## 2. Choose a scope

| | Platform | Public | Internal |
|---|---|---|---|
| Entry point | `ms.Platform(fn)` | `ms.Public(fn)` | `ms.Internal(fn)` |
| Checks, in order | proxy guard, then platform auth | proxy guard only | internal secret check |
| `r.Get("/items", h)` is served at | `/platform/items` | `/public/items` | `/internal/items` |
| Caller | Signed-in dashboard user, with a role | Anyone, but only through the platform proxy | The platform, or another module through the platform |
| Identity in `r.Context()` | app, user and role | app id, trusted; user id may be empty | no user for cron, task or event calls |
| Typical use | Admin screens of your module | Webhooks, OAuth callbacks, public APIs | Platform-driven work, module-to-module calls |

- A person in the console: Platform. A webhook or OAuth callback from outside: Public. Called by the platform or another module: Internal. If you cannot tell who calls it, ask. Do not switch scope to make a 401 or 403 go away.
- The path inside the closure is a chi pattern relative to the scope. Read a parameter with `chi.URLParam(r, "id")`; a path value is caller-controlled, never use it as the app or user identity.
- Every route in every scope has a 1 MB request body cap (`http.MaxBytesReader`). A handler that reads more gets a read error: answer `413` through `ms.WriteError`. Bulk bytes go through storage URLs, not a module route.
- Internal is not a boundary between modules: every installed module presents the same secret, and the same secret satisfies both the Internal and the Platform check. Scope organizes the surface; it is not confidentiality. Never act on an identity a caller only claims in a body. If exposing data would be harmful, protect it in the handler.
- Platform routes need a permission, by hand. The doc comment on `ms.Platform` says routes default to admin-only, but the platform authentication middleware checks credentials and that an identity exists, not a role. Put `ms.RequirePermission` on every Platform route that touches real data.
- Events, cron fires, task dispatch, the manifest and the agent-tool surface use fixed paths under `/__mirrorstack/`; you do not register those with `ms.Internal`.

## 3. Add a Platform route with a permission, labels and data access

1. Declare the permission in the declaration package (`declare/register.go` in the starter). `DefaultRole` is `roles.Viewer()` for read access, `roles.Admin()` to keep it admin-only, or `roles.Custom("key")`. `ms.PermissionOpts` also has `CustomRoles []string`, `Label` and `Description`; import roles from `github.com/mirrorstack-ai/app-module-sdk/roles`.

```go
const (
	PermRead   = "read"
	PermManage = "manage"
)

func registerPermissions() {
	// ... existing ms.RegisterPermission(PermRead, ...) ...
	ms.RegisterPermission(PermManage, ms.PermissionOpts{
		DefaultRole: roles.Admin(),
		Label:       ms.T("permissions.manage"),
	})
}
```

2. Add the same label key to every locale file (mind the comma on the line above): `i18n/en-US.json` `"permissions.manage": "Manage Hello"`, `i18n/zh-TW.json` `"permissions.manage": "管理 Hello"`.
3. Mount the route in the routes file (the starter already imports `declare` and chi there):

```go
ms.Platform(func(r chi.Router) {
	r.With(ms.RequirePermission(declare.PermRead)).Get("/hello", hello)
	r.With(ms.RequirePermission(declare.PermRead)).Get("/items", listItems)
	r.With(ms.RequirePermission(declare.PermManage)).Post("/items", createItem)
})
```

4. Write the handlers in a file named for what it serves, such as `internal/handlers/items.go`. A GET that reads the starter's `items` table (columns `id`, `name`, `created_at`):

```go
func listItems(w http.ResponseWriter, r *http.Request) {
	q, release, err := ms.DB(r.Context())
	if err != nil {
		ms.WriteServerError(w, r, "listItems", err)
		return
	}
	defer release()
	rows, err := q.Query(r.Context(),
		`SELECT id::text, name FROM __MODULE_ID___items ORDER BY created_at DESC LIMIT 100`)
	if err != nil {
		ms.WriteServerError(w, r, "listItems", err)
		return
	}
	defer rows.Close()
	items := []map[string]string{}
	for rows.Next() {
		var id, name string
		if err := rows.Scan(&id, &name); err != nil {
			ms.WriteServerError(w, r, "listItems", err)
			return
		}
		items = append(items, map[string]string{"id": id, "name": name})
	}
	if err := rows.Err(); err != nil {
		ms.WriteServerError(w, r, "listItems", err)
		return
	}
	ms.WriteJSON(w, http.StatusOK, items)
}
```

And a POST that reads a body:

```go
func createItem(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil || in.Name == "" {
		ms.WriteError(w, http.StatusBadRequest, "name is required")
		return
	}
	appID := ms.AppID(r.Context()) // identity: context only, never headers, query or body
	ms.WriteJSON(w, http.StatusCreated, map[string]any{"name": in.Name, "appId": appID})
}
```

   Data access rules, from the SDK source:
   - SQL text in handler code uses the same table names as the migration, `__MODULE_ID___<table>` (three underscores). The SDK replaces the token with the module's real ID in every statement run through `ms.DB` and `ms.Tx`. A bare table name targets a table that does not exist, and a literal module ID works only until the ID differs (each environment has its own, and a re-registered module gets a new one). `ms.ModuleDB` and `ms.ModuleTx` (module-shared data) do not rewrite the token and their tables are not prefixed.
   - Pass values as `$1`, `$2` arguments, never by building the SQL string. Always `defer release()` after `ms.DB`; use `ms.Tx` for a write that touches more than one row or table.
   - Cap every list (`LIMIT`, or the keyset helpers in `sdk-api.md` section 14). A new table needs its migration first (`migrations.md` section 1).
5. Verify as SKILL.md step 6 says, then read back: every `RequirePermission(...)` name has a `RegisterPermission(...)`, both locale files hold the key, `declare.Register()` runs before `handlers.Register()` in `main.go`.

Permission rules, all from the source:
- Pass the short name to both functions. The SDK stores `<slug>.<name>` and leaves a name alone that already has the prefix. A name must not contain `/`, `\`, whitespace, a null byte or `..` (it panics at start-up). An empty name is not rejected; never pass one.
- First registration wins: registering the same name again with other roles changes nothing.
- `RequirePermission` looks the permission up when the route is mounted. An undeclared name is registered as admin-only on the spot, and a later `RegisterPermission` for it is ignored. So `declare.Register()` must run before `handlers.Register()`.
- Enforcement is an exact match of the caller's role string against `admin` plus `DefaultRole` plus `CustomRoles`. There is no hierarchy: `viewer` does not imply `member`. Which role string the platform sends for a person is decided outside the SDK, so never promise that a given user passes, or that `roles.Viewer()` lets every member in.
- A request with no identity or an empty role gets `401`, a role outside the set gets `403`.
- Do not rename or remove a permission an already released version declared without asking: app owners may have granted it to roles, and the source does not say what happens to those grants.
- Declare names as constants in the declaration package and import them in the handlers, so a route cannot drift from its registration. The agent-tool surface reuses them through `ms.ToolPermission(name)`.
- Calling `RegisterPermission` or `RequirePermission` before `ms.Init` panics.

In the console the app owner sees the permission under the app's Settings > Roles (zh-TW: 設定 > 權限), grouped under the module name, with the label the module registered. A missing or unresolved label shows a raw key. The `Description` is stored but the Roles page does not show it.

## 4. Handler rules

- `ms.RequirePermission` goes on Platform routes only. On a Public or Internal route it answers `401`, because anonymous Public calls and platform-driven Internal calls (cron, task, event) carry no role. It takes exactly one argument: the SDK README and docs show a two-argument form that does not compile.
- Read the caller with `ms.AppID`, `ms.UserID` and `ms.AppRole` on `r.Context()`. The SDK strips the `X-MS-*` identity headers before your handler runs, so a header read can work under a dev tunnel and fail once deployed. `ms.UserID` is `""` for internal, cron, task and event calls and anonymous Public requests. For gating prefer `RequirePermission` over comparing `ms.AppRole` (`auth.RoleAdmin`, `auth.RoleMember`, `auth.RoleViewer`).
- Answer with `ms.WriteJSON(w, status, v)` (a nil value writes the status and header only) and `ms.WriteError(w, status, msg)`. For an unexpected failure use `ms.WriteServerError(w, r, "createItem", err)`: it logs the error with the correlation fields and answers a fixed 500, so `err.Error()` (SQL, credentials, topology) never reaches the caller. Needs SDK v0.4.8 or newer.
- Log with `ms.Log(ctx)`, a `*slog.Logger` already tagged with app, request and module ids.
- For a request body, `httpx.DecodeStrictJSON` rejects unknown fields and trailing values (SDK v0.4.8+). For list endpoints use the keyset helpers in `httpx` (`sdk-api.md` section 14).
- A webhook: put the route in `ms.Public`, verify the sender's signature in the handler, and trust only `ms.AppID`. The SDK does not describe how an outside service reaches a Public route through the platform, so do not invent a URL: tell the user.

## 5. Labels and the i18n catalogs

- Files: `i18n/<locale>.json`, one per locale (the file name without `.json`). The starter ships `en-US` and `zh-TW`; the default is `en-US`. Each file is a JSON object. Nested objects flatten to dotted keys (`{"permissions":{"manage":"x"}}` is `permissions.manage`, and so is `{"permissions.manage":"x"}`); non-string values are ignored. Use one style per file: a key defined both flat and nested resolves to whichever the loader reads last.
- Load once: `//go:embed i18n/*.json` on `var i18nFS embed.FS`, then `ms.RegisterMessages(i18nFS, "i18n")`. The files must sit inside the module folder to be embedded. Loading again merges, last write wins per key.
- `ms.T("key")` makes a label from a catalog key. `ms.Text("literal")` makes a label that is not translated (only `en-US`).
- Order matters: `RegisterPermission` stores the per-locale texts when it is called, so `ms.RegisterMessages` must run before `declare.Register()`. Otherwise the stored label is the raw key. (The `i18n` package comment says resolution is lazy; for permissions it is not.)
- A key missing from one locale file is skipped for that locale without an error. A key missing everywhere resolves to the key itself, so a typo never fails: it shows the key. Keep every locale file key-for-key aligned with `en-US.json`; write a real translation, and tell the user when unsure instead of leaving it empty.
- The same keys label UI pages: `ui.pages.<surface>.<route>.title` and `.description` (`sdk-api.md` section 9).
- zh-TW wording the console itself uses: View X = 檢視 X, Edit X = 編輯 X, Manage X = 管理 X (X is the module's display name); Developer mode = 開發者模式, Dev mode = 開發模式, Install = 安裝. Do not translate command names, flags or error text.

## 6. Events

A new declaration file adds a function (`registerEvents`, `registerCrons`) that you must call from `Register()` in `declare/register.go`, after `registerPermissions()`: nothing else calls it.

```go
// declare/events.go: declarations, and the subscriber handler beside its subscription
func registerEvents() {
	ms.Emits("note.created") // ONE name per call
	ms.OnEvent("order.paid", onOrderPaid,
		ms.OptionalDependOn("@acme/orders@^1", func(n *ms.Need) { n.Event("order.paid") }))
}

func onOrderPaid(w http.ResponseWriter, r *http.Request) {
	var env struct {
		ID      string          `json:"id"` // per-emit UUID: the idempotency key
		Payload json.RawMessage `json:"payload"`
	}
	if err := json.NewDecoder(r.Body).Decode(&env); err != nil {
		ms.WriteError(w, http.StatusBadRequest, "bad event envelope")
		return
	}
	// At-least-once delivery: record env.ID and do the work in one ms.Tx, skip an id already recorded.
	ms.WriteJSON(w, http.StatusNoContent, nil)
}
```

Publish from a request handler with `ms.Emit(ctx, "note.created", payload)`.
- `ms.Emit` reaches the live subscribers in the current app and needs an app-scoped context; an empty app id is an error. Delivery is at-least-once and best effort per subscriber, so handlers must be idempotent. The subscriber receives the envelope `{id, name, sourceModuleID, sentAt, payload}`; `id` is the dedup key.
- The event name is the plain name the producer declares with `ms.Emits`, with no `/`. The doc comment on `ms.OnEvent` shows `@anna/billing/payment`; that panics. Name the producer in `ms.DependsOn` or `ms.OptionalDependOn`; the catalog validates `n.Event` against the producer's `Emits`.
- `OnEvent` is mounted as Internal `POST /__mirrorstack/events/{name}`. A duplicate `Emits` or `OnEvent` name panics.
- A release is rejected when a dependency is not a module the same owner owns (`errors.md`): ask before depending on another owner's module.

## 7. Cron

```go
// declare/crons.go: call registerCrons() from Register() in declare/register.go
func registerCrons() {
	ms.Cron("nightly-cleanup", "0 3 * * *", nightlyCleanup)
}

func nightlyCleanup(w http.ResponseWriter, r *http.Request) {
	// the platform calls this: ms.UserID(r.Context()) is ""
	// do per-app work (ms.DB) only when ms.AppID(r.Context()) is not empty
	ms.WriteJSON(w, http.StatusNoContent, nil)
}
```

- The schedule is five fields, UTC: no seconds, no `@hourly`, numbers rather than month or weekday names (the local `dev` matcher refuses names). Restrict day-of-month or day-of-week, not both (the platform rejects a schedule that restricts both), and number Sunday 0 (7 is rejected). The SDK passes the string through unchanged and the platform validates it, so `go build` and a local run cannot catch a bad schedule: re-read the five fields. An empty schedule or a duplicate name panics.
- The handler is mounted as Internal `POST /__mirrorstack/crons/{name}`. Crons run on the platform; a bare local run never fires them. Test the handler by POSTing to that route with the Internal secret header (`sdk-api.md` section 16). `mirrorstack dev` fires declared crons only when asked: see `mirrorstack dev --help`.
- No user, so no `RequirePermission` and no `ms.UserID`.

## 8. Agent tools (MCP)

```go
type CountArgs struct {
	Kind string `json:"kind" jsonschema:"description=Which kind of item to count (for example note)."`
}

type CountResult struct {
	Total int `json:"total" jsonschema:"description=How many items of that kind exist."`
}

func registerMCP() {
	ms.MCPTool("count-items", "Count the items of one kind. Use when asked how many items exist.",
		func(ctx context.Context, args CountArgs) (CountResult, error) {
			return CountResult{}, nil // read with ms.DB(ctx)
		},
		ms.ToolPermission(declare.PermRead),
		ms.ToolReadOnly(),
	)
}
```

- The schemas come from the `In` and `Out` struct types. Put `jsonschema:"description=..."` on every input field: the model picks arguments from the schema alone, and start-up logs a warning naming undescribed fields. A comma ends the tag value and the rest of the description is dropped silently, so write it without commas, or use a `jsonschema_description:"..."` tag, which may contain them. The tool description says what it does and when to use it, not what it is named.
- Unset is not read-only: a tool that declares nothing is treated as one that may write. Mark read tools `ms.ToolReadOnly()` and anything a person would want asked about first `ms.ToolDestructive()`. `ms.ToolIdempotent()`, `ms.ToolTitle(s)` and `ms.ToolDigest(fn)` are v0.4.7+.
- `ms.ToolPermission` takes the short permission name, like `RegisterPermission`. An undeclared name is admin-only, and a release is rejected when a tool names a permission the module did not register.
- Unknown or missing required arguments are rejected (a field is required unless its `json` tag has `omitempty`). A duplicate tool name is ignored silently: the first registration wins, options included.
- Expose read-only data as a no-argument tool: `ms.MCPResource` is deprecated, nothing can reach a resource.

## 9. Local runs behave differently

- With no secret configured, outside the platform runtime, `ms.Platform` routes inject a synthetic identity (user `local-dev-user`, app `local-dev-app`, role `admin`) and every permission check passes. The module logs `mirrorstack: no platform secret set; platform routes bypass auth with synthetic admin identity (local dev)`. Internal and Public checks are bypassed too. Never expose such a process to the internet.
- With a secret configured (a dev tunnel, or deployed) all checks are enforced.
- So a `200` from a bare local run proves the route is mounted and the handler runs. It proves nothing about who may call it. There is no supported third-party stack to test a permission end to end; say so, do not invent one.

## 10. What the source does not settle

Say so to the user instead of guessing:
1. The public URL an outside service calls to reach a Public route. The SDK only says the request must come through the platform proxy.
2. Which role string (`admin`, `member`, `viewer`, a custom key) the platform sends for a given person, and how the app's Roles page maps to it.
3. What happens to roles that already hold a permission when a released version renames or drops it.
4. How to test a permission end to end on a machine without the platform.
