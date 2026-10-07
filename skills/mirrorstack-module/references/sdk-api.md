# SDK API map

## Contents

0. How to read this map
1. Startup and file placement
2. Identity and responses
3. Routes and permissions
4. Data and audit
5. Events
6. Cron
7. Background tasks
8. Agent tools (MCP)
9. UI pages
10. Dependencies, exposed tables, contribution slots
11. Cross-module calls and notifications
12. Storage, gated delivery, cache
13. Metering
14. List endpoints and request bodies
15. Version gates
16. Run and check a module locally
17. Do not use: removed, unavailable or misleading material

## 0. How to read this map

Concern, then API, then the one rule that prevents the usual mistake. Import the SDK as `ms "github.com/mirrorstack-ai/app-module-sdk"` (the package is named `mirrorstack`; `ms` is the convention). Sub-packages used below: `auth`, `roles`, `db`, `storage`, `cache`, `audit`, `httpx`, `system`, `sdktest`, all under the same module path.

Everything here exists in `v0.4.6` (the version the CLI starter pins) unless marked `(v0.4.N+)`; one signature differs, `PresignPut` (section 12). The rules were read from the SDK source at `v0.4.20`: confirm a symbol on the user's pinned version with `go doc` before relying on it. Many types (`Config`, `Need`, `PermissionOpts`, `Res`) are aliases of types in internal packages, so `go doc` may print only the alias line: read the struct from the module cache (`go list -m -f '{{.Dir}}' github.com/mirrorstack-ai/app-module-sdk`). Registration functions act on the module created by `ms.Init` and panic if called before it.

## 1. Startup and file placement

| Concern | API | Rule |
|---|---|---|
| Identity | `ms.Init(ms.Config{...}) error` | `ID` is required: read it from `os.Getenv("MS_MODULE_ID")`, never hard-code it. `Slug`: lowercase, letter first, letters, digits or hyphens, at most 16 bytes. Also `Name`, `Description`, `DescriptionLabel` (`ms.T`), `Icon`, `Tags`, `SQL`, `Versions`, `WebDir`, `Client`, `Readme` (v0.4.15+). Set `Description`: an empty one makes the module hard to find. |
| Order in `main.go` | `ms.Init`, then `ms.RegisterMessages(i18nFS, "i18n")`, then `declare.Register()`, then `handlers.Register()`, then `ms.Start()` | Messages load before declarations: `RegisterPermission` resolves its `ms.T` labels when it is called. |
| Placement | `declare/` and `internal/handlers/` | `sdk-patterns.md` section 1. `OnTask` is not named by the layout rule: follow the module's existing layout. |
| Serving | `ms.Start() error` | A local run serves HTTP on `:8080` (`PORT` overrides). Returns an error when `RegisterUI` declared pages or components but `Config.WebDir` is empty. Declarations belong in startup code, never in a request handler. |

## 2. Identity and responses

| Concern | API | Rule |
|---|---|---|
| Who is calling | `ms.AppID(ctx)`, `ms.UserID(ctx)`, `ms.AppRole(ctx)` | Read identity from the request context only: the deployed runtime strips `X-MS-*` headers, so header reads work locally and break deployed. `""` is legitimate for cron, event and task calls (no user). Roles compare against `auth.RoleAdmin`, `auth.RoleMember`, `auth.RoleViewer`. |
| Logging | `ms.Log(ctx)` | A `*slog.Logger` already tagged with app, request and module ids; use it instead of `log`. |
| Responses | `ms.WriteJSON(w, status, v)`, `ms.WriteError(w, status, msg)`, `ms.WriteServerError(w, r, op, err)` (v0.4.8+) | Error body is `{"error": "<message>"}`. `WriteServerError` logs `err` and returns a fixed 500, so never return `err.Error()`. |

## 3. Routes and permissions

Procedure and templates: `sdk-patterns.md` sections 2 to 5.

| Concern | API | Rule |
|---|---|---|
| Scopes | `ms.Platform(fn)`, `ms.Public(fn)`, `ms.Internal(fn)` (chi routers) | Routes mount under `/platform/`, `/public/` and `/internal/`: `r.Get("/users", ...)` lands at `/platform/users`. Every scope caps the request body at 1 MB (v0.4.7+; some scopes were uncapped before). |
| Permissions | `ms.RegisterPermission(name, ms.PermissionOpts{DefaultRole, CustomRoles, Label, Description})`, `ms.RequirePermission(name)` | `RequirePermission` takes ONE argument. Roles come from `roles.Admin()`, `roles.Viewer()`, `roles.Custom("key")` (an empty key panics). Names are slug-qualified automatically. An undeclared name becomes admin-only. |
| Labels | `ms.RegisterMessages(fsys, dir)`, `ms.T(key)`, `ms.Text(literal)` | One `<locale>.json` per file (`en-US`, `zh-TW`), nested JSON flattened to dotted keys. Add every key to both files. |

## 4. Data and audit

Tables and migrations: `migrations.md`. Locally these need Postgres (`MS_LOCAL_DB_URL`, or `DATABASE_URL` for non-CLI flows).

| Concern | API | Rule |
|---|---|---|
| Per-app data | `ms.DB(ctx)` returns `(db.Querier, release, error)`; `ms.Tx(ctx, fn)` | Always `defer release()`. `Tx` commits when `fn` returns nil and rolls back on error. `db.Querier` is `Exec`, `Query`, `QueryRow` (pgx, sqlc-compatible). |
| Module-shared data | `ms.ModuleDB(ctx)`, `ms.ModuleTx(ctx, fn)` | For state that crosses apps (outbox, dedup ledger, rate limiter, module config). Independent credentials from `DB` and `Tx`; migrations live in `sql/module/`. |
| Audit | `audit.Record(ctx, q, audit.Entry{SubjectKind, SubjectID, Action, Details})` (v0.4.7+) | Call it inside the same `ms.Tx` as the change; do not build your own audit table. Returns `audit.ErrProvenanceUnavailable` (v0.4.10+) outside an authenticated invocation. `ms.DrainAudit(ctx)` (v0.4.10+) works through backlog from a cron or task. |

## 5. Events

| Concern | API | Rule |
|---|---|---|
| Declare | `ms.Emits("name")` | ONE name per call (not variadic). A duplicate panics. |
| Publish | `ms.Emit(ctx, name, payload) error` | Reaches live subscribers in the current app. Needs an app-scoped context. |
| Subscribe | `ms.OnEvent(name, http.HandlerFunc, opts...)` | Plain event name, no `/`. Mounted as Internal `POST /__mirrorstack/events/{name}`. Delivery is at-least-once, so the handler must be idempotent. A duplicate panics. |
| Name the producer | `ms.DependsOn(spec, func(n *ms.Need){ n.Event("name") })` or `ms.OptionalDependOn(spec, ...)` passed to `OnEvent` | `n.Event` records the consumed event; the catalog validates it against the producer's `Emits` and wires routing. |

Code and the envelope shape: `sdk-patterns.md` section 6.

## 6. Cron

| Concern | API | Rule |
|---|---|---|
| Schedule | `ms.Cron(name, schedule, http.HandlerFunc)` | Five-field expression in UTC: no seconds, no `@hourly`, numbers rather than month or weekday names. The SDK passes the string through unchanged. An empty schedule or a duplicate name panics. |
| Handler | Mounted as Internal `POST /__mirrorstack/crons/{name}` | Crons run on the platform only. A bare local run never fires them: test the handler by POSTing to its route with the Internal secret header. `mirrorstack dev` fires declared crons only when asked (`mirrorstack dev --help`). |

## 7. Background tasks

| Concern | API | Rule |
|---|---|---|
| Handler | `ms.OnTask(name, handler, opts...)`; `handler` is `func(ctx context.Context, payload json.RawMessage) error` | Name at most 128 bytes, a duplicate panics. An ordinary error retries; `ms.Permanent(err)` does not (`ms.IsPermanent` tests). Dev route: Internal `POST /__mirrorstack/tasks/{name}`. |
| Options | `ms.WithTimeout(d)`, `ms.WithMaxRetries(n)`, `ms.WithCompute(c)`, `ms.WithEphemeralStorage(n)` | Timeout in whole seconds. Retries 0 to 10. Without `WithCompute` a task is Standard with a 15-minute timeout ceiling; Heavy and GPU allow up to 24 hours. `Standard` memory is 128 to 10240 MB (0 means the platform default). Ephemeral storage is Heavy only, whole GiB, 20 to 200 (`ms.GiB`). |
| Compute | `ms.Standard(ms.Res{MemoryMB: 512})`, `ms.Heavy(ms.Res{VCPU: 4, MemoryMB: 8192})`, `ms.GPU(ms.Res{Instance: "<allow-listed type>"})` | Each class honours only the fields shown and rejects the rest; an illegal request panics. Heavy and GPU cost more: the user decides, never pick them silently. |
| Enqueue | `ms.RunTask(ctx, name, payload) (jobID, error)`, `ms.RunTaskWithIdempotencyKey(ctx, name, payload, uuid)`, `ms.TaskStatus(ctx, jobID)`, `ms.CancelTask(ctx, jobID)` | The payload must be valid JSON, at most 256 KB; the idempotency key must be a UUID. Persist and reuse it when retrying after an ambiguous enqueue result. `ms.RunTask` uses a local executor only when `MS_LOCAL_DB_URL` is set; otherwise the call goes to the managed task service. |

## 8. Agent tools (MCP)

Code and rules: `sdk-patterns.md` section 8.

| Concern | API | Rule |
|---|---|---|
| Declare | `ms.MCPTool[In, Out](name, description, handler func(ctx, In) (Out, error), opts...)` | Schemas come from the `In` and `Out` struct types (`json` tags). `jsonschema:"description=..."` on EVERY input field (a comma ends the value and drops the rest: avoid commas, or use a `jsonschema_description` tag). Unknown or missing required arguments are rejected (a field is required unless its `json` tag has `omitempty`). A duplicate tool name is ignored silently (the first registration wins, options included). Served at Internal `POST /__mirrorstack/mcp/tools/call`. |
| Gate and annotate | `ms.ToolPermission("name")`, `ms.ToolReadOnly()`, `ms.ToolDestructive()`, `ms.ToolIdempotent()`, `ms.ToolTitle(s)`, `ms.ToolDigest(fn)` (all but `ToolPermission` are v0.4.7+) | `ToolPermission` takes the short permission name (undeclared means admin-only). Unset is NOT read-only: mark read tools with `ToolReadOnly`, and anything a person would want asked about first with `ToolDestructive`. |

## 9. UI pages

| Concern | API | Rule |
|---|---|---|
| Declare | `ms.RegisterUI(ms.ModuleUI{Components, DefaultPages})` | Needs `Config.WebDir` (usually `web/dist`) or `ms.Start` fails. Last call wins. Duplicates and invalid values panic. |
| Pages | `ms.UIPage{Route, Surface, Title, Description, Export}` | `Title` and `Export` are required. `Route` is `/` or `/seg(/seg)*` (no trailing `/`), each segment lowercase letters, digits and hyphens (no underscores), 1 to 32 chars, starting and ending with a letter or digit. `Surface` empty (`ms.UISurfaceMain`) mounts at `/apps/<app>/<module-slug><route>`; `ms.UISurfaceSettings` at `/apps/<app>/settings/module/<module-slug><route>`. |
| Translations | catalog keys `ui.pages.<surface>.<route>.title` and `.description` | The main surface is written `main`, the route verbatim. `Title` stays the fallback. |
| Components | `ms.UIComponent{Name, Export, Props []ms.UIProp}` | `Name`: ASCII letter then up to 63 letters or digits. `UIProp{Key, Type, Required, Default, Hint}`; `Type` is one of `text`, `secret`, `textarea`, `bool`, `number`, `text-list`. |

The web bundle is `web/dist/index.js` (at most 32 MiB). A release does not ship what is already in `web/dist`: it installs `web/` from its lockfile (exactly one of `pnpm-lock.yaml`, `package-lock.json`, `npm-shrinkwrap.json`), runs the `build` script in `web/package.json` (or `esbuild.config.mjs` when there is no script) and ships that fresh output. A `web/` with no lockfile or no build step fails the release.

## 10. Dependencies, exposed tables, contribution slots

| Concern | API | Rule |
|---|---|---|
| Require a module | `ms.DependsOn(spec, func(n *ms.Need){...})` | Spec: `"@owner/slug"`, `"@owner/slug@<npm-style range>"` or bare `slug` (any version). A bad range panics at start-up. `n.Table(name)` reads a relation, `n.Event(name)` consumes an event, `n.Optional()` (v0.4.20+) makes it optional. The same dependency declared twice merges; required wins. |
| Optional for events | `ms.OptionalDependOn(spec, ...)` | Returns an `OnEventOption` for `ms.OnEvent`; the dependency is scoped to that handler. |
| Expose a table | `ms.ExposeTable(name)` | Producer side: marks a table read-only for dependents. Zero-runtime; panics on an invalid identifier. |
| Read an exposed table | `ms.DependencyDB(ctx, "@owner/slug").Select("t").Columns(...).WhereIn(...).Rows(ctx)` | Structured, read-only, no raw SQL and no join across modules (fetch, then join in code). Errors via `errors.Is`: `ms.ErrDependencyUnauthorized`, `ms.ErrNotExposed`, `ms.ErrDependencyUnavailable`, `ms.ErrProducerNotFound`. Local development does not check app-owner consent, so `ErrNotExposed` often appears first in production: handle it as a normal outcome. Limits: 64 columns, 16 filters, 200 values per `WhereIn`, 64 KB request; table and column names are lowercase snake_case, at most 63 chars. |
| Slots | `ms.Provide[T](key)`, `ms.ContributesTo(hostSpec, slot, payload)`, `ms.StoredContributions(ctx, slot)` | The host declares a typed slot (a duplicate key panics); a contributor declares its payload (zero-runtime); the host reads stored contributions. |
| Other owners | n/a | A release is rejected when a dependency or contribution host is not a module you own (`manifest_graph_invalid`, `errors.md`). Do not build on another owner's module without asking. |

## 11. Cross-module calls and notifications

Bare local runs have no platform to deliver calls, events, notifications or metering to: test them in unit tests or against a real app.

| Concern | API | Rule |
|---|---|---|
| Call a dependency | `ms.CallDependencyPost(ctx, producerRef, path, body, out)` | `producerRef` uses the same ref as `ms.DependsOn` and must be declared there. `path` must be a canonical `/internal...` route. Actorless. |
| Call a module by id | `ms.Call(ctx, targetModuleID, method, path, body, out)`, `ms.CallGet`, `ms.CallPost`, `ms.CallWithOptions(..., ms.CallOptions{MaxResponseBytes, StrictJSON})` (v0.4.8+) | The target is a module id, not a slug. `path` keeps its leading `/` and raw query. Scoped to the current app; declare the target with `ms.DependsOn`. An oversize response returns `ms.ErrCallResponseTooLarge` (v0.4.8+, `errors.Is`). `ms.WithAppID(ctx, id)` retargets another app (rare). |
| Notify | `ms.Notify(ctx, ms.Notification{Title, Body, Icon, Link, Audience})` | `Title` required (`ms.T` or `ms.Text`). `Audience`: `ms.NotifyAdmins` (default) or `ms.NotifyAllMembers`. Needs an app-scoped context. A failed notification must not fail the request: log it. |

## 12. Storage, gated delivery, cache

| Concern | API | Rule |
|---|---|---|
| Storage | `ms.RequireStorage()` at startup, then `ms.Storage(ctx) (storage.Storer, error)` | Without the declaration `Storage` returns `storage.ErrNotDeclared`. `storage.Storer` has `PresignPut`, `PresignGet`, `Get`, `URL` and `CreateMultipart`. `PresignPut(ctx, key, contentType, expires)` needs a content type (`storage.ErrContentTypeRequired`); that form is v0.4.18+, older SDKs (including the starter's `v0.4.6`) have `PresignPut(ctx, key, expires)`. Keys: not empty, no leading `/`, no `..`, no `%`. |
| Gated files | `ms.GatedKeyPrefix` (`"_gated/"`), `ms.DeliveryURL(ctx, key, ttl)`, `ms.Delivery(ctx, prefix, ttl)` | Objects NOT under the prefix are served with no credential at all. Decide entitlement first, then mint. An error means no URL: never fall back to an unsigned URL. Scope `Delivery` to exactly what was granted, never bare `_gated/`. |
| Cache | `ms.Cache(ctx) (cache.Cacher, release, error)` | `Set(ctx, key, value, ttl)`, `Get`, `Del`; keys are app-scoped. Call `release`. |

## 13. Metering

| Concern | API | Rule |
|---|---|---|
| Declare | `ms.Meter(name, opts...)` | Once, at startup, returns nothing. Pass exactly one kind as an option: `ms.Counter` (additive) or `ms.Gauge` (absolute level). Other options: `ms.Unit("order")`, `ms.MetricLabel(ms.T(..))`, `ms.MetricUnitLabel(..)`, `ms.Price(microDollars)`, `ms.BySubject` (Gauge only, v0.4.9+). Custom metric names cannot start with `infra.` or `platform.`. |
| Emit | `ms.Record(ctx, name, value float64) error`, `ms.RecordWithID(ctx, eventID, name, value)`, `ms.RecordObservation(...)` (v0.4.9+, required for `BySubject`) | Errors on an undeclared name, a negative or non-finite value, or a context with no app. A failed meter must never fail the request: log it. Persist the event id across retries. |
| Price | `ms.Price` | A business decision for the user: never invent one. Omit it to meter without charging. |
| Absorb platform costs | `ms.AbsorbInfra()` | Passes every platform infrastructure metric to the app owner at price 0; an explicit `ms.Meter("infra...", ms.Price(n))` wins. A pricing decision: ask the user. |

## 14. List endpoints and request bodies

| Concern | API | Rule |
|---|---|---|
| Pagination (v0.4.7+) | `httpx.Page[T]`, `httpx.NewPage(items, more, cursorOf)`, `httpx.Limit(r, def, max)`, `httpx.ParseIDCursor(r)`, `httpx.ParseTimeIDCursor(r)` | Keyset only, no offset. The cursor is opaque; `NextCursor` is nil on the last page. |
| Strict body (v0.4.8+) | `httpx.DecodeStrictJSON(w, r, maxBytes, &target)` | Rejects unknown fields and trailing values; `maxBytes` must be positive (else it panics). |

## 15. Version gates

| First version | Adds |
|---|---|
| v0.4.7 | `ms.ToolTitle`, `ms.ToolReadOnly`, `ms.ToolDestructive`, `ms.ToolIdempotent`, `ms.ToolDigest`; packages `audit`, `httpx` (pagination) |
| v0.4.8 | `ms.WriteServerError`, `ms.CallWithOptions`, `ms.CallOptions`, `ms.ErrCallResponseTooLarge`; `httpx.DecodeStrictJSON`; package `sdktest` |
| v0.4.9 | `ms.RecordObservation`, `ms.Observation`, `ms.BySubject` |
| v0.4.10 | `ms.DrainAudit`, `audit.ErrProvenanceUnavailable` |
| v0.4.15 | `Config.Readme` |
| v0.4.18 | Breaking: `storage.Storer.PresignPut` takes a content type (section 12) |
| v0.4.20 | `(*ms.Need).Optional` |

Older gates, below the starter's pin: v0.4.1 added task compute classes (`ms.WithCompute`, `ms.Heavy`, `ms.GPU`), `ms.RunTaskWithIdempotencyKey`, `ms.TaskStatus`, `ms.CancelTask`, `ms.RecordWithID` and `ms.CallDependencyPost`; v0.4.2 gated delivery (`ms.Delivery`, `ms.DeliveryURL`); v0.4.5 `Config.Client`; v0.4.6 `ms.AbsorbInfra`.

Release floor: the deploy step reads the module's manifest through an SDK mode that first appears in v0.4.12, so a module on an older SDK is expected to fail at release. The SDK CHANGELOG calls v0.4.14 a flag day: a module on v0.4.13 or older answers `400 invalid invocation context` on every route once the platform sends canonical routes. Use v0.4.14 or newer; the starter's `v0.4.6` pin is older, so offer the upgrade (SKILL.md, Known limits).

## 16. Run and check a module locally

1. `go build ./... && go vet ./...` catches wrong or removed symbols and wrong signatures.
2. Start-up panics (duplicate names, bad routes, bad ranges) appear only when the module starts. With the user's OK, start it as a background process with throwaway values (POSIX shell form; on Windows set the variables in the shell's own syntax). It keeps running until stopped, so the check below needs a second shell or a second tool call:

```bash
MS_MODULE_ID=localcheck MS_INTERNAL_SECRET=dev go run .
```

If the process exits with a panic or an error, that message is the finding: fix the declaration it names, and see `errors.md`. Otherwise wait for a log line ending `listening on :8080`, then read the manifest from the second shell:

```bash
curl -s -H "X-MS-Internal-Secret: dev" http://localhost:8080/__mirrorstack/platform/manifest
```

Expected: JSON listing what was declared (`routes`, `permissions`, `events`, `schedules`, `tasks`, `mcp.tools`, `metrics`, `ui`, `dependencies`). Then stop the process. A request without the header answers `401`: the secret is enforced.
3. The run needs no sign-in and no Postgres unless a handler runs queries (`MS_LOCAL_DB_URL`, `migrations.md` section 2). Use any `MS_MODULE_ID` matching `^[a-z][a-z0-9_]{0,35}$`; never real credentials.
4. The SDK listens on every network interface (`PORT` overrides the port) and `dev` is a guessable secret: run it only on a trusted network, for seconds, and stop it. Never expose the port.
5. To test a manifest in Go, `sdktest.Manifest(t, handler, secret)` (v0.4.8+) fetches and decodes it; read `go doc` for its package.

## 17. Do not use: removed, unavailable or misleading material

The SDK repository's own README and docs still teach several APIs that no longer exist, so a copied snippet fails to compile or panics at start-up. When the source and the docs disagree, the source wins. Each row: what the material shows, what is true at `v0.4.20`, what to write instead.

Removed or unavailable symbols:

| Do not write | Truth | Write instead |
|---|---|---|
| `ms.Describe("...")` | Removed, no such function. Still shown in the SDK `README.md` roadmap, `docs/getting-started.md`, `docs/api-reference.md`, `docs/concepts/manifest.md` and `docs/concepts/i18n.md`. | `Config.Description` and `Config.DescriptionLabel: ms.T("module.description")` in `ms.Init`. |
| `ms.Needs(spec, handler)` | Removed; the SDK CHANGELOG says `ms.OptionalDependOn` replaced it. Still shown in `docs/concepts/dependencies.md`, `docs/getting-started.md` and `docs/api-reference.md`. | Optional for one event: `ms.OnEvent(name, h, ms.OptionalDependOn(spec, func(n *ms.Need){...}))`. Optional on an ordinary request path: `ms.DependsOn(spec, func(n *ms.Need){ n.Optional() })` (v0.4.20+). |
| `ms.RegisterMetric` | No such function; `docs/concepts/module-structure.md` lists it. | `ms.Meter(name, ms.Counter, ...)`, then `ms.Record`. |
| `ms.Emits("a", "b")` | `Emits` takes exactly ONE name, so this does not compile; `docs/api-reference.md` shows the variadic form. | One call per event: `ms.Emits("a")`, `ms.Emits("b")`. |
| `ms.RequirePermission("name", roles.Admin(), roles.Viewer())` | One argument only, so this does not compile. The README, `docs/api-reference.md` and `docs/concepts/scopes.md` show the old two-argument form. | `ms.RegisterPermission("name", ms.PermissionOpts{DefaultRole: roles.Viewer(), CustomRoles: []string{"moderator"}})`, then `ms.RequirePermission("name")`. |
| `ms.MCPResource` | Deprecated: the platform's agent server answers tools only, so nothing can read a registered resource. | A no-argument `ms.MCPTool` with `ms.ToolReadOnly()`. |
| `ms.MintMemberAssertion` | Not available yet by the SDK's own doc, and only the module hosting the `auth-provider` slot may call it: any other module gets an error. | Do not build on it; tell the user. |
| `ms.Resolve[T](id)` | Unavailable: a stub that always returns the zero value and `false`. | `ms.CallDependencyPost`, `ms.DependencyDB` or `ms.Call*`. |

Examples and comments that are wrong:

| Where | What it shows | Truth |
|---|---|---|
| Doc comment of `ms.OnEvent` in `mirrorstack.go` | `ms.OnEvent("@anna/billing/payment", ...)` | An event name cannot contain `/`: it panics with `contains a path separator, whitespace, or null byte`. Subscribe by the plain name the producer declares with `ms.Emits` (for example `"user.created"`) and name the producer in `ms.DependsOn` or `ms.OptionalDependOn`. |
| Comment in `examples/template/schedule.go` | The cron expression described as another scheduler's syntax | The supported form is five fields, UTC; the SDK passes the string through unchanged. |
| `docs/getting-started.md` and `examples/template/` | `cp -r path/to/app-module-sdk/examples/template ./my-module`, files that self-register through `postInitHooks`, a literal `Config.ID` to edit | That layout predates the CLI starter. A module from `mirrorstack module init` uses `declare/` plus `internal/handlers/` and reads the id from `MS_MODULE_ID`. Copy feature snippets from the template, never its layout. |
| `docs/concepts/dependencies.md`, "No version constraints on `DependsOn` today" | No ranges | Ranges work and are validated: `ms.DependsOn("@owner/slug@^1.2.0")`. An invalid range panics at start-up with `invalid SemVer constraint in dependency spec`. |
| `docs/concepts/i18n.md`, status "proposed ... not yet implemented" | Not implemented | `ms.RegisterMessages`, `ms.T` and translated UI page titles are implemented. |
| `docs/concepts/internal-calls.md`, status "proposed" | An envelope with `OK` and `Fail` helpers and a typed client | Design only: the SDK source has no such helpers. Use `ms.WriteJSON` and `ms.WriteError`. |
| `docs/api-reference.md`, `RequirePermission` "declares the permission in the manifest" | The call declares it | `ms.RegisterPermission` declares it; an undeclared name is admin-only. |
| `docs/api-reference.md`, `Config` listed as `{ID, Name, Icon, SQL, Versions}` | Five keys | More keys exist (section 1). |
| `docs/concepts/scopes.md`, the 1 MB body cap | For Internal routes | The code applies it to every scope. |

Version traps:
- The starter pins `v0.4.6`. It compiles, but newer symbols are missing and the release floor is higher: section 15 lists the first version of each symbol.
- `storage.Storer.PresignPut` gained a `contentType` argument in v0.4.18, and an empty type is refused. A three-argument call does not compile on v0.4.18 or newer; a four-argument call does not compile on `v0.4.6`.
- A snippet from a newer module may call a symbol the user's pinned SDK lacks: run `go doc` on it before pasting.
- Declared crons, cross-module calls, events, notifications and metering need the platform: a bare local run cannot exercise them.
