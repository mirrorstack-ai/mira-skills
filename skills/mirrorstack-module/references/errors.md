# Errors that need a code or config change

## Contents

- [How to use this file](#how-to-use-this-file)
- [1. Workspace and identity files](#1-workspace-and-identity-files): `go.work`, module ID, `Slug:` in `main.go`
- [2. Module start-up and compile errors](#2-module-start-up-and-compile-errors): `Config.*`, panics, permissions, removed APIs, `go.sum`
- [3. What a caller gets back from a route](#3-what-a-caller-gets-back-from-a-route): 400, 401, 403, 413, 503
- [4. Migrations](#4-migrations): down file, target version, SQL errors
- [5. Release errors that need a code change](#5-release-errors-that-need-a-code-change): SDK pin, manifest, build, immutable version
- [6. Console messages caused by module code](#6-console-messages-caused-by-module-code): bundle, page

## How to use this file

Look the message up before you reason about it: search one distinctive phrase, case-insensitive and as a fixed string (`grep -n -i -F "<phrase>" errors.md`), and read only the entry around the match. Entries start with a `###` line; `Text` and `Also` hold the message as printed, and `<angle brackets>` change from run to run.

Only errors whose fix is a change to the module's code or config are here. The CLI already explains the rest in its own message (sign-in, username, slug rules, changelog headings, move and downgrade refusals, tunnel and console switches): run the command again, read its text and its hint, and use `mirrorstack <command> --help`. If nothing matches, show the full message to the user, say it is not indexed, and do not guess a fix.

Commands that change the account or an app are never run by the agent on its own (SKILL.md): a deploy-like command (`module deploy`, `module move`, `module redeploy`, `apps web deploy`) is handed to the user to run themselves, the rest need the user's explicit yes. Two hard rules apply to every entry below. A slug that was renamed in code is fixed with `module rename`, never `module register` (register mints a new module ID and orphans the installs). A version that is already recorded is fixed with a higher `Versions` key, never another deploy of the same version.

## 1. Workspace and identity files

### no go.work
- Text: ``no go.work found in <dir>. Run from a module workspace.``
- Also: `no go.work found at or above <dir>`, `<dir> has no go.work. Run from a module workspace or pass --dir.`
- Cause: the workspace commands (`dev`, `module register`, `module capabilities`) read a `go.work`, and `module init` writes none. The `next:` line `module init` prints, ending `mirrorstack dev`, is incomplete.
- Fix: in the folder that holds the module folders run `go work init ./<module-folder>`. The module ID must then be in the `.env` beside `go.work` (next entry). For release the module folder must be a subfolder of a Git repository (`sdk-patterns.md` section 1).

### has no ID set
- Text: `module <dir> has no ID set.`
- Also: `no registered modules to run`, `no ID — if the slug was renamed`
- Cause: the `.env` the command reads has no `MS_MODULE_ID_<SLUG>` key. `dev` and `module register` read the `.env` beside `go.work`; `module init` wrote the key inside the module folder, one level down.
- Fix: the CLI's message already says what to do after a slug rename (`module rename`, never `module register`): follow it, with the user's confirmation. Ask first whether `Slug:` in `main.go` changed since the module was registered; if yes or unsure, stop. If the module was never renamed, copy the `MS_MODULE_ID_<SLUG>` line from `<module>/.env` into the `.env` beside `go.work` without printing it (`sdk-patterns.md` section 1).

### Slug or Client not found in main.go
- Text: ``dev: couldn't find `Slug: "..."` in <path>. Is this a MirrorStack module?``
- Also: `Client must be a literal &system.ClientSpec{...} declaration`
- Cause: the CLI reads `main.go` as text. `Slug:` and `Name:` must be plain quoted strings and `Client:` an inline `&system.ClientSpec{...}` value, not a variable or a function call.
- Fix: write `Slug: "my-module",` and `Name: "My module",` as literals and `Client` inline in `ms.Config`. Then `go build ./...`.

## 2. Module start-up and compile errors

### Config.ID is required, or does not match
- Text: `mirrorstack: Config.ID is required`
- Also: ``mirrorstack: Config.ID "<id>" must match ^[a-z][a-z0-9_]{0,35}$ (lowercase, starts with letter, max 36 chars)``
- Cause: `MS_MODULE_ID` is empty (a bare `go run .`), or holds a name or slug instead of an ID. Real IDs are `m` followed by 32 hex digits.
- Fix: for a local check set `MS_MODULE_ID` to any value matching the pattern (`sdk-api.md` section 16); for a real run to the module's ID from `.env`, which you do not read. Never hard-code the ID in `main.go`.

### Config.Slug or Config.Client invalid
- Text: ``mirrorstack: Config.Slug "<slug>" must be lowercase, start with a letter, contain only letters, digits, or hyphens, and be at most 16 bytes``
- Also: ``mirrorstack: Config.Client.Dir "<v>" must be a non-empty canonical relative path using forward slashes`` (the same text for `Config.Client.OutputDir`)
- Cause: the `Slug:` in `ms.Config` breaks the SDK rule (the console accepts longer slugs, module code does not), or `Dir` and `OutputDir` in `&system.ClientSpec{...}` are not relative forward-slash paths.
- Fix: use a slug of at most 16 bytes; if the module is already registered under another slug, changing it is `module rename`, never `register`. Set both client paths (`OutputDir` is relative to `Dir`) and keep `Client:` an inline literal.

### registered twice and other declaration panics
- Text: `mirrorstack: Cron(<name>) registered twice`
- Also: `mirrorstack: OnEvent(<name>) registered twice`, `mirrorstack: Emits(<name>) registered twice`, `mirrorstack: Cron(<name>) schedule cannot be empty`, `mirrorstack: invalid SemVer constraint in dependency spec "<spec>"`
- Cause: a cron name, an event handler or an emitted event is declared twice, a cron has no schedule, or a dependency range is not a valid npm-style semantic-version range. The panic happens while `declare.Register()` runs.
- Fix: remove the duplicate (search both `declare/` and `internal/handlers/`). Give the cron a five-field UTC schedule (numbers rather than month or weekday names, and no `@hourly`). Write the dependency as `@owner/slug` or `@owner/slug@^1.2.0`.

### name contains a path separator
- Text: `contains a path separator, whitespace, or null byte`
- Also: `contains '..'`, `mirrorstack/registry: RequirePermission(<slug>.<name>) contains a path separator, whitespace, or null byte`
- Cause: an event, cron, task, tool, metric or permission name has `/`, `\`, whitespace or `..`. The text says `RequirePermission` even when it came from `RegisterPermission`, and it shows the slug-qualified name.
- Fix: rename it, for example `user.created`. An event subscription written with the producer's `@owner/slug/event` path panics the same way: subscribe by the plain event name.

### Config.WebDir, metric kind, canonical route
- Text: `but Config.WebDir is empty`
- Also: `needs a kind`, `was never declared`, `path must be a canonical /internal route`
- Cause: `ms.RegisterUI` declared pages or components without a bundle folder; `ms.Meter` without exactly one of `ms.Counter` or `ms.Gauge`, or `ms.Record` before `ms.Meter`; `ms.CallDependencyPost` with a path outside `/internal`.
- Fix: set `WebDir: "web/dist"` in `ms.Init` (or drop `RegisterUI`); declare the metric first, with one kind; call a route under `/internal`.

### i18n catalogue
- Text: `i18n: read dir "i18n": <error>`
- Also: `i18n: "<file>" is not a JSON object: <error>`, `mirrorstack: i18n load failed: <error>`
- Cause: the embedded `i18n` folder is missing from the build, or a file in it is not a JSON object.
- Fix: keep `i18n/en-US.json` and `i18n/zh-TW.json` as JSON objects, embed them with `//go:embed i18n/*.json`, and call `ms.RegisterMessages(i18nFS, "i18n")` before `declare.Register()`.

### permission falls back to admin-only
- Text: `no RegisterPermission found — defaulting to admin-only. Declare it via ms.RegisterPermission.`
- Cause: a route uses `ms.RequirePermission("<name>")` (or a tool uses `ms.ToolPermission`) for a name that was never registered, or registered after the route was mounted. First registration wins, so a later declaration is ignored. The warning shows only in local development; a deployed module is silently admin-only.
- Fix: in `declare/register.go` call `ms.RegisterPermission("<name>", ms.PermissionOpts{DefaultRole: roles.Viewer(), Label: ms.T("permissions.<key>")})`, add `permissions.<key>` to every `i18n/*.json`, and make `declare.Register()` run before `handlers.Register()` in `main.go`.

### storage and dependency reads
- Text: `mirrorstack: table is not exposed to this module`
- Also: `mirrorstack/storage: storage was not declared — call ms.RequireStorage() during module startup before using ms.Storage(ctx)`
- Cause: the producer's released version does not expose the table (`ms.ExposeTable`), or the app owner never consented at install (local development does not check consent, so this shows first in production). Or `ms.RequireStorage()` was not called at start-up.
- Fix: ask the producer's author to expose the table in a released version, and handle `ms.ErrNotExposed` as a normal runtime outcome (`errors.Is`). Call `ms.RequireStorage()` before `ms.Start()`.

### undefined: removed APIs
- Text: `undefined: ms.Describe` <!-- sdk-absent -->
- Also: `undefined: ms.Needs`, `undefined: ms.RegisterMetric` (both removed), `too many arguments in call to ms.RequirePermission`, `too many arguments in call to ms.Emits`
- Cause: code copied from the SDK's older docs or examples. Those APIs were removed, or the docs show more arguments than the function takes.
- Fix: the removed `ms.Describe` becomes `Config.Description`; the removed `ms.Needs` becomes `ms.DependsOn(spec, func(n *ms.Need){ n.Optional() })` (v0.4.20+) or `ms.OptionalDependOn` for an event; `ms.RegisterMetric`, which no longer exists, becomes `ms.Meter`; `ms.RequirePermission("<name>")` takes one name; one `ms.Emits("<event>")` per event. `sdk-api.md` section 17 has the full list.

### unavailable APIs
- Text: `NOT AVAILABLE YET`
- Also: `ms.MintMemberAssertion`, `ms.Resolve`, `ms.MCPResource` (unavailable or deprecated)
- Cause: SDK doc comments. The calls compile but fail or do nothing at run time: `ms.MintMemberAssertion` returns an error on every call, `ms.Resolve` always returns the zero value and `false`, `ms.MCPResource` is deprecated and nothing can reach a resource.
- Fix: do not build on them. Expose the same data as a no-argument `ms.MCPTool` marked `ms.ToolReadOnly()`.

### missing go.sum entry
- Text: `missing go.sum entry`
- Also: `missing go.sum entry for module providing package`
- Cause: the starter has no `go.sum` and the module cache is empty. Also seen inside a release build error.
- Fix: run `go mod tidy` in the module folder (needs the public Go module proxy) and commit `go.mod` and `go.sum`.

### 400 invalid invocation context
- Text: `invalid invocation context`
- Cause: a module on app-module-sdk v0.4.9 to v0.4.13 receiving the current platform's requests: the v0.4.14 changelog calls it a flag day, and a module left on v0.4.13 rejects every typed invocation with a 400. (v0.4.9 to v0.4.12 share the older check: inferred.)
- Fix: upgrade to v0.4.14 or newer (SKILL.md, Known limits).

## 3. What a caller gets back from a route

Error bodies are `{"error": "<text>"}`, plus `"code"` when the SDK sets one. On a Platform route the order is: proxy guard (403), platform auth (401 or 503), `RequirePermission` (401 or 403), then your handler.

| Situation | Status | Body | Fix |
|---|---|---|---|
| A Platform or Public route called directly (no platform proxy token) while a platform secret is configured | 403 | `{"error":"request did not come through the platform proxy","code":"not_proxied"}` | Call it through the platform, from an installed app or a dev tunnel. For a quick local check run with no `MS_INTERNAL_SECRET` and never expose the port. |
| Platform route, secret check fails after the guard let the request in (rare) | 401 | `{"error":"authentication required"}` | Check the caller. |
| Platform route, identity incomplete | 401 | `{"error":"platform identity required"}` or `{"error":"platform identity headers required"}` | The platform credential came without the full user, app and role identity. Check the caller. |
| Platform route, no usable secret | 503 | `{"error":"service unavailable"}` | The module has no usable platform secret configured. |
| Internal route, wrong or missing secret | 401 | `{"error":"internal authentication required"}` | Check the caller. |
| `RequirePermission`, no identity or role on the request | 401 | `{"error":"authentication required"}` | The route is Public or Internal (anonymous, cron, task or event call). Keep `RequirePermission` on Platform routes only. |
| `RequirePermission`, role not in the permission's set | 403 | `{"error":"forbidden"}` | Check `DefaultRole` and `CustomRoles`, and the app's Roles page. |
| `ms.WriteServerError` | 500 | `{"error":"request could not be completed"}` | The cause is in the module's log, tagged with the request id. |
| A handler read more than the body cap | read error | none from the SDK | Every route caps the body at 1 MB. Answer `413` through `ms.WriteError`. |

## 4. Migrations

### missing down file
- Text: `mirrorstack/migration: missing down file for version <n>`
- Cause: a rollback needs a `.down.sql` for every migration it reverses.
- Fix: add `NNNN_name.down.sql` in your next version (`migrations.md` section 1).

### unknown target version
- Text: `unknown target version <n>`
- Cause: a move asked for a number that no file prefix equals as exact text, for example the file is `2_notes.up.sql` or `00002_...` instead of `0002_...`.
- Fix: use four-digit prefixes. If the file belongs to a released version, ask the user before touching it.

### migration SQL rejected
- Text: `mirrorstack/migration: apply <n>: exec migration sql: ...`
- Also: `relation "..." already exists` (Postgres), `relation "..." does not exist` (Postgres)
- Cause: Postgres rejected the SQL; its message follows. `already exists`: a table name without the `__MODULE_ID__` token collides with another module, the file lacks `IF NOT EXISTS`, or the migration ran twice. `does not exist` after a successful migration: the table was created under another name than the query uses.
- Fix: fix the SQL in a file that is not yet released; for a released file, fix forward with a new numbered file. Add the token prefix and `IF NOT EXISTS`. If both are there, tell the user.

## 5. Release errors that need a code change

Release is `module deploy`, which the user runs themselves (never the agent, SKILL.md). Many messages start with `release candidate: `; search for the part after it. The CLI explains most of its own messages (missing CHANGELOG section, bad version key, `-dev` key, oversized README, lockfile and web build problems, upload codes): follow its text.

### release probe timed out (usually an old SDK pin)
- Text: ``release candidate: `go run -trimpath -buildvcs=false .` exceeded its 180s timeout``
- Cause: the deploy step runs the module once to read its manifest and expects it to exit. The SDK reads the manifest that way from v0.4.12; an older SDK has no such mode and keeps serving. A new module from `module init` pins v0.4.6. Module code that blocks during start-up has the same effect. Nothing is recorded when this fails.
- Fix, in order:
  1. `go list -m github.com/mirrorstack-ai/app-module-sdk` shows the pin. Older than v0.4.12: continue. Newer: look for code that blocks or waits for input before `ms.Start()` instead.
  2. With the user's OK (it edits `go.mod`), run `go get github.com/mirrorstack-ai/app-module-sdk@v0.4.20` and `go mod tidy` in the module folder. This also writes the missing `go.sum`.
  3. `go build ./... && go vet ./...`. The one source-breaking change found after v0.4.6 is a three-argument `PresignPut` (`sdk-api.md` section 15); a removed or renamed symbol is in section 17.
  4. Show the `go.mod` diff and leave `go.mod` and `go.sum` for the user to commit. The user runs `module deploy` again themselves (never the agent, SKILL.md).
  5. If the newest `Versions` key was already recorded, that deploy is refused as immutable (below): add a higher key first.

### manifest probe failed
- Text: `release candidate: SDK release manifest probe failed:`
- Also: `release candidate: SDK manifest stdout contained extra output`, `release candidate: SDK manifest stdout must be exactly one newline-terminated JSON line`
- Cause: running the module to read its manifest failed (the real reason follows `failed:`: a compile error, or a start-up panic such as `Config.ID is required`), or module code printed to standard output while starting.
- Fix: use the entry for the text after `failed:`. Run `go build ./...` and `go vet ./...`. Remove prints to standard output that run before `ms.Start()` (for example `fmt.Println` in `init` or `main`); log to standard error.

### manifest does not match
- Text: `release candidate: SDK manifest does not contain final source version key "<key>"`
- Also: `release candidate: SDK manifest module id <a> does not match owned module <b>`, `release candidate: SDK manifest slug <a> does not match deploy slug <b>`
- Cause: `Versions` is not one literal map in `main.go` (an earlier `Versions:` in the file, or a map built in code) or lacks the newest key; or the module's code does not take its identity from the release run: the release sets `MS_MODULE_ID` to the registered module's ID, so a `Config.ID` that is a literal or read from another variable, and differs from the registered ID, fails with the "module id" message, and the "slug" message means the `Slug:` text the CLI read from `main.go` differs from the `Config.Slug` the module runs with (an earlier `Slug:` in the file, or a slug built in code).
- Fix: keep one literal `Versions` map, a literal `Slug:`, and `ID: os.Getenv("MS_MODULE_ID")` in `ms.Config`; the `.env` files play no part in a release. After a rename use `module rename`, never `register`.

### Linux build failed
- Text: `release candidate: Linux/arm64 module build failed:`
- Cause: the release build compiles for Linux arm64 with cgo off, only the public Go module proxy, `go.sum` as it is, the Go installed on this machine, and no `go.work`. Typical causes: cgo, private Go modules, an incomplete `go.sum`, a Go older than the `go` line in `go.mod`, a module that builds only through `go.work`.
- Fix: reproduce in the module folder (macOS and Linux shell) and fix what it prints: `GOWORK=off GOFLAGS=-mod=readonly GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build ./...`. Typical fixes: `go mod tidy`, remove cgo or private modules, update Go.

### version is immutable
- Text: `existing <slug>@<version> is immutable and its <field> does not match this attested release candidate; bump the Versions key in main.go before deploying different bytes`
- Also: `version_exists`, `version is already recorded with different immutable evidence (<fields>); versions are immutable — bump the version before deploying different bytes`, `version expects a different artifact`
- Cause: that `Versions` key was already recorded and something in it changed since: the frozen source (the whole repository, so a `go.mod` or `go.sum` change from an SDK upgrade counts), the manifest, the artifact, the web bundle or the changelog. A recorded version can never be changed or deleted.
- Fix: put the change in a new numbered migration, add a NEW higher key to `Versions` (the next patch, for example) with its `## <version>` changelog section, then release again with the user's confirmation. Never edit or renumber a released key. Running again with identical source is a safe no-op.

### not inside a Git worktree
- Text: `release candidate: <dir> is not inside a Git worktree:`
- Also: `release candidate: --dir must name a module directory inside the Git worktree, not the worktree root`, `release candidate: Git is required to define the canonical source working set`
- Cause: the release freezes the Git repository that holds the module. `module init` creates no repository, and the module folder cannot be the repository root itself. Files need not be committed: the release takes the files Git tracks plus untracked files that are not ignored.
- Fix: with the user's OK, run `git init` in the folder that contains the module folder (the one that holds `go.work`), so the module is a subfolder, and keep `.env` and `.secret/` ignored (`sdk-patterns.md` section 1). Git must be installed. A module that already sits at a repository root has to move into a subfolder: tell the user, that is a restructure.

### repository content
- Text: `release candidate: staged module <dir> has no go.mod`
- Also: `release candidate: symlink source input is not allowed: <path>`, `release candidate: source has <n> files (cap: 50000)`, ``release candidate: absolute local Go replace `<path>` is not allowed; use a relative path inside the Git worktree``
- Cause: the release freezes the whole Git repository that holds the module (files Git tracks or does not ignore, up to 512 MiB, 50,000 files and 64 MiB per file). `go.mod` is missing or ignored by Git, the repository holds a symbolic link or too many or too large files, or `go.mod` has a `replace` that points outside the repository.
- Fix: check `git check-ignore -v go.mod`; remove the link; add large and generated files to `.gitignore`; point a `replace` at a relative folder inside the repository or drop it, then `go mod tidy`.

### manifest rejected by the platform
- Text: `manifest_graph_invalid`
- Also: `dependency "<id>" does not resolve to a module owned by the publisher`, `contribution host "<host>" does not resolve to a module owned by the publisher`, `dependency "<id>" is the module itself`, `duplicate dependency "<id>"`, `manifest_slug_mismatch`, `manifest_invalid`, `manifest_mcp_invalid`, `manifest_migration_invalid`
- Cause: a `DependsOn` or `ContributesTo` points at a module the platform cannot find among the modules you own (cross-owner dependencies are not accepted yet), at the module itself, or twice; the manifest slug differs from the registered slug; an agent tool names a permission that is not registered, or tool names repeat; a `Versions` migration number is not a non-negative integer string such as `"0001"`. This text comes from the platform and cannot be checked against the public source.
- Fix: depend only on modules owned by the same account, with the exact `@owner/slug`; remove self and duplicate dependencies; for `manifest_slug_mismatch` use `module rename`, never `register`; register the permission a tool uses; fix the `Versions` numbers.

## 6. Console messages caused by module code

These come from the web console and cannot be checked against the public source; their wording can change.

### Couldn't load module bundle
- Text: `Couldn't load module bundle`
- Also: `Module bundle at <url> doesn't export <name>().`, `Module bundle not reachable`
- Cause: the web bundle (`web/dist/index.js`) is not built, does not export the function the console expects (the `Export` of the `ms.UIPage` or `ms.UIComponent`), or the platform has no bundle for this install. The console's own hint says to publish the module; there is no publish command.
- Fix: make the web build produce `web/dist/index.js` exporting the function named in the message (a release runs the `web/` build itself and ships that output, so check the build script and lockfile, not only a local `web/dist`), then release a version again or run the module under a tunnel.

### Page not declared
- Text: `Page not declared`
- Also: `The module "<name>" does not declare a page at "<route>".`, `Module not installed`, `No module with slug "<slug>" is installed on this app.`
- Cause: the module declares no UI page at that route (`ms.RegisterUI`), or the module is not installed in that app.
- Fix: declare the page with `ms.RegisterUI` (for example in `declare/ui.go`) and restart the module; or have the user install the module in the app from the console.
