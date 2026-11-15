---
name: mirrorstack-module
description: "Writes and changes the code of a MirrorStack module with the Go SDK (app-module-sdk): routes and handlers, scopes and permissions, SQL migrations and the Versions map, events, cron, MCP agent tools and i18n labels, and fixes the module start-up, build and release errors that need a code change. Use when the user works on a MirrorStack module, mentions app-module-sdk, the ms.* API or the mirrorstack CLI, edits main.go, declare/, internal/handlers/, sql/ or i18n/ in a module, or pastes a module error. Commands come from the CLI itself, via mirrorstack --help, never from memory."
compatibility: "Go 1.26+ and a MirrorStack module on app-module-sdk v0.4.x (tested v0.4.20, mirrorstack CLI 0.3.x). Edits local files; the mirrorstack CLI does everything it can."
metadata:
  version: "0.1.0"
  tested-cli: "0.3.0"
  tested-sdk: "v0.4.20"
---

# MirrorStack module development

A MirrorStack module is plain Go on `github.com/mirrorstack-ai/app-module-sdk`: the code is the manifest. The `mirrorstack` CLI does the account and platform work. This skill covers what the CLI cannot do: writing the module's code. Human guide: https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/en/concepts/module-structure.md. SDK API: https://pkg.go.dev/github.com/mirrorstack-ai/app-module-sdk.

## CLI first

- The CLI is the source of truth for commands. Run `mirrorstack --help`, then `mirrorstack <command> --help`, for exact usage. This skill never lists flags, defaults or command output, so do not answer those from memory.
- When a command fails, read the CLI's own error text and hint first and do what it says. Only an error that needs a change to the module's code or config is covered here: `references/errors.md`.
- A CLI hint can name a command that does not exist (a `dev` error points at `mirrorstack app module list`): trust `--help`.
- The CLI has no `list`, `install`, `uninstall`, `logs`, `status`, `upgrade` or `publish` command. <!-- cli-absent -->

| Task | Command to ask `--help` about |
|---|---|
| Install or update the CLI | the README of https://github.com/mirrorstack-ai/mirrorstack-cli |
| Sign in, sign out, who am I | `login`, `logout`, `whoami` (the user runs `login` in their own terminal) |
| Create a module (registers it, writes a starter) | `module init` |
| Register a module that has no ID, rename a slug | `module register`, `module rename` |
| See what the modules in a workspace declare | `module capabilities` |
| Run or preview locally | `dev`, `preview` (see Known limits) |
| Record and ship a version | `module deploy` (user runs) |
| Move an app to another version | `module move` (user runs) |
| Create an app, ship its website, install module clients | `apps create`, `apps web deploy` (user runs), `apps client install` |
| Install, uninstall or delete a module; username; Developer mode | console only, no CLI command |

## Starting a new module

The CLI creates it: ask the user for the display name and the slug (do not invent them), then show the `module init` command and confirm it (it registers the module on the account). What it leaves to you, in order:

1. Upgrade the SDK pin and write `go.sum` (Known limits).
2. Layout and workspace files: a subfolder of a Git repository, `go.work`, the ID line in the `.env` beside it, `.gitignore` lines (`references/sdk-patterns.md` section 1).
3. In `main.go`, with the user: `Description`, `Icon` and `Name`. Keep the key `v0.1.0-dev` in `Versions` until the first release.
4. `go build ./...`, then add routes, tables and the rest with the workflow below. Ignore the `next:` line the CLI prints: it ends in `mirrorstack dev`, which needs the Compose workspace described in Known limits.

## Workflow for module code

1. Orient, read-only: `go.mod` (module path and the pinned SDK: `go list -m github.com/mirrorstack-ai/app-module-sdk`), `main.go`, and the folders `declare/`, `internal/handlers/`, `i18n/`, `sql/app/`. Several modules in the workspace: ask which one.
2. Pick the concern and read its reference (table below): the section you need, not the whole file.
3. Check the API against the pinned version before writing. Look the symbol up in `references/sdk-api.md` and read its do-not-use section (17) first: the SDK repository's own README and docs still teach removed APIs, so the source wins. Confirm with `go doc github.com/mirrorstack-ai/app-module-sdk <Symbol>`. If the pinned SDK lacks it, say so and name the first version that has it; never substitute a similar symbol. An upgrade edits `go.mod`: ask first.
4. Put code where the layout puts it: route mounting and request handlers in `internal/handlers/`; pure declarations (permissions, events, meters, UI) in `declare/`; `OnEvent` and `Cron` handlers beside their subscription in `declare/`. `main.go` stays short and keeps this order: `ms.Init`, `ms.RegisterMessages`, `declare.Register()`, `handlers.Register()`, `ms.Start()`. Never a file named `handlers.go`.
5. The CLI reads `main.go` as text: keep `Slug:` and `Name:` quoted literals, `Client:` an inline `&system.ClientSpec{...}`, and `Versions` one literal map.
6. Verify with `go build ./... && go vet ./...`. Duplicate names and bad routes fail only when the module starts: run it once as `references/sdk-api.md` section 16 describes. Say what that does not prove: a bare local run treats every caller as an admin, so it cannot show that a permission gate works.
7. Report what you ran and what it printed. A new route, permission or table reaches an app only in a newly released version. That is a CLI step with its own gate (below).

| You need | Read |
|---|---|
| A route with a permission, reading data in a handler, scopes, labels, events, cron, MCP tools, module layout and workspace files | `references/sdk-patterns.md` (sections 2 to 8, layout in 1) |
| A new migration, the `Versions` map, CHANGELOG headings, a migration that never runs | `references/migrations.md` (section 1 is step by step) |
| Which `ms.*` symbol, its signature and first version, removed or unavailable APIs, running a module locally | `references/sdk-api.md` |
| An error text from module start-up, build or release, including a deploy that fails on an old SDK | `references/errors.md` (search one key phrase, read one entry) |

## Rules that always hold

- Edit only inside the module folder and the workspace files named in `references/sdk-patterns.md` section 1. Never read, print or commit `.env`, anything under `.secret/` or `credentials.json`; ask for key names, never values (copying the ID line without printing it, as that section shows, is fine). Never put a token on a command line.
- Identity comes from the request context (`ms.AppID`, `ms.UserID`, `ms.AppRole`), never from headers, query or body. Never put `err.Error()` in a response: use `ms.WriteServerError`.
- `ms.RequirePermission` takes one argument and goes on every Platform route that touches real data. Declare the permission with `ms.RegisterPermission` first and label it in every `i18n/*.json`.
- Table names in `sql/app/` start with `__MODULE_ID___`, every migration has a `.down.sql`, and a released migration or `Versions` key is never edited: fix forward with a new number and a higher key.
- Names of events, cron jobs, tasks, tools and permissions contain no `/`, `\`, whitespace or `..`. Event handlers are idempotent (delivery is at-least-once). Cron is five-field UTC.
- A price (`ms.Price`), absorbing platform costs (`ms.AbsorbInfra`), heavier compute (`ms.Heavy`, `ms.GPU`) and a dependency on another owner's module spend money or change install conditions: ask the user, never choose.

## Before anything outward or irreversible

`module deploy`, `module move`, `module redeploy` and `apps web deploy` put a module version or a website live. The agent never runs these four commands, for any reason: it writes the exact command, says what it changes, and hands it to the user to run in their own terminal. A "yes" in chat does not change this — it is not a confirmation gate, it is a hand-off. This is the owner's rule for now (the module design and implement workflow is not stable yet) and may be revisited once it is.

The other commands that write to the account or go outward — `module init`, `module register` and `apps create` (write to the account), `module rename`, `dev --tunnel` and `dev --share` (send real app traffic to this machine, publish a bundle), uninstalling a module, deleting a module or data, wiping a local database volume, and running SQL against a database you were not given — keep the older rule: show the exact command, say what it changes, and wait for the user to confirm it with an explicit yes. A yes given before you showed the command does not count.

- Never add `-y` or `--yes` to a deploy, move, rename or register, and never `--allow-downgrade` on your own. The CLI stopping at a prompt is never a reason to add `-y`: for the four hand-off commands above the user runs it themselves in their own terminal; for the others, wait for the explicit yes.
- A move to an older version destroys rows with no undo: the CLI says so in its own warning, so relay that text to the user before you hand over the `module move` command.
- A slug that was renamed in code is fixed with `module rename`, never `module register` (register mints a new module ID and orphans the installs).
- A recorded version is immutable: a fix is a higher `Versions` key, never another deploy of the same version.
- Never run `login` yourself (a person has to sign in on a web page). Uninstall, delete and Developer mode are console actions for the user.
- Honest limit: if the user is already signed in to the CLI on this same machine, the agent could technically type a hand-off command itself. The only thing stopping that is this rule, not a technical barrier — do not look for or suggest a way around it.

## Known limits (say them plainly)

- A fresh `module init` pins app-module-sdk v0.4.6 and writes no `go.sum`. Before the user runs `module deploy` (never the agent), offer to run `go get github.com/mirrorstack-ai/app-module-sdk@v0.4.20` and `go mod tidy` (ask first: it edits `go.mod`), then `go build ./... && go vet ./...` and show the `go.mod` diff. Older than v0.4.12 is expected to fail at release (`references/errors.md`, "release probe timed out"), and v0.4.14 is the release a module must adopt for the current platform. `go list -m -versions github.com/mirrorstack-ai/app-module-sdk` lists newer tags; use one only if the user asks. If the newest `Versions` key was already deployed, the upgrade changes the source under a recorded version: add a higher key instead (`references/migrations.md` section 1, step 5).
- `dev` needs a `go.work` and a Docker Compose workspace that the CLI does not write yet, and `module init` creates neither. Until it does, the first run is `go run .` (`references/sdk-api.md` section 16). Do not invent a Compose file or a runner.
- Layout: keep the module in a subfolder of a Git repository (deploy refuses a module at the repo root) and give workspace commands a `go.work` plus the module's ID line in the `.env` beside it (`references/sdk-patterns.md` section 1).
- Releasing needs the user's own interactive sign-in; a module cannot be released from CI. Public publishing is switched off, so a deployed version is private and installed in no app. <!-- cli-absent --> There is no `mirrorstack module install` command, no `publish` command, and no way to delete a recorded version.

## Stop and ask the user when

- It is unclear which module, which scope, or who calls a route.
- A change renames or removes a permission or `Versions` key a released version has, or drops, truncates or retypes data.
- You do not know whether the newest `Versions` key was already deployed (no read-only CLI command lists recorded versions).
- The pinned SDK lacks a symbol and an upgrade would edit `go.mod`, or the SDK docs and its source disagree.
- A command from the section above is the next step: never run `module deploy`, `module move`, `module redeploy` or `apps web deploy` yourself, hand it over and stop; show the command and wait for an explicit yes for the others.
