# Contributing

This repository holds ONE agent skill, `mirrorstack-module` (see the [README](README.md)). A skill is a short, checked procedure for an AI coding agent. It is not documentation: the explanations live in the developer guide, and the skill links to it instead of copying it.

The repository has no license file yet (the license is to be announced). Keep that in mind before you contribute, and open an issue before you start a large change.

## The CLI-first rule

The `mirrorstack` CLI already does most of the work, and it documents itself. So the skill never duplicates it:

- **Never copy `--help` into the skill.** No flag tables or flag lists, no defaults, no usage lines, no command output. The skill tells the agent to run `mirrorstack --help` and `mirrorstack <command> --help` and to read the CLI's own error text and hint. The CLI changes faster than a copy would.
- **One short task-to-command map is allowed**: one line per task, the command name only, so the agent knows which command to ask `--help` about. Every name in it is checked against the CLI source.
- **Errors the CLI already explains are not repeated.** `references/errors.md` holds only the errors whose fix is a change to the module's code or config.
- **The skill is for what the CLI cannot do**: writing module code with the SDK (routes and handlers, scopes and permissions, migrations and the `Versions` map, events, cron, MCP agent tools, labels), the SDK API map and the list of removed or renamed APIs, and the safety rules around the commands that deploy or delete.

If you are about to add a table of flags, ask whether `mirrorstack <command> --help` already prints it. It does. `scripts/check-cli-refs.sh` fails on a flag table (three or more rows or list items that each start with a flag), on a line that names four or more different flags, and on text shaped like pasted `--help` output. Naming the one flag a rule is about, such as "never add `-y`", is fine.

## Keep the skill in step with the SDK and the CLI

The CLI and SDK are the source of truth for commands and symbols; the developer guide is the source for explanations. The skill holds only the distilled procedure.

- **When the SDK changes, update the skill.** A symbol that is added, renamed or removed, a changed signature, a new first version, or a new gotcha goes into `references/sdk-api.md` (the API map and its do-not-use section) and, if it changes how code is written, `references/sdk-patterns.md` or `references/migrations.md`. Then update `compat.json` (SDK tag), the `tested-*` values in `SKILL.md`, the plugin version and `CHANGELOG.md`.
- **When the CLI changes**, the skill usually needs no edit, because it does not restate the CLI. It does need one when a command is renamed or removed (the task-to-command map), when a limit stated in "Known limits" is fixed (for example the scaffold's SDK pin, or `dev` getting its workspace files), or when an error the CLI explains stops being a code problem.
- CI (`lint`) runs on every pull request, every week and on demand. `scripts/check-cli-refs.sh` clones the public CLI and SDK at `main` and fails when the skill names something that no longer exists. A red weekly run means the CLI or SDK changed: update the skill. Do not weaken the check.
- If you change a command, a flag, the scaffold or an error message in the CLI or SDK, expect this repository's weekly check to fail until the skill follows.
- The CLI scaffold and the SDK pin move: do not hard-code a version in the skill body beyond the stated known limit. Read it from the module's `go.mod` and compare it with `compat.json`.

## Layout

```
.claude-plugin/marketplace.json   the catalog: one plugin, "mirrorstack", source "./"
.claude-plugin/plugin.json        the plugin; the ONLY place the version lives
skills/mirrorstack-module/SKILL.md           the one skill; the folder name equals the skill name
skills/mirrorstack-module/references/*.md    detail loaded on demand, one level deep, linked from SKILL.md
compat.json                       the CLI, SDK and Go versions the skill was tested against
sources.json                      skill -> developer-guide pages it was distilled from
scripts/                          checks that run in CI; never shipped inside the skill
```

The plugin is markdown only. No `hooks/`, `.mcp.json`, `bin/` or scripts inside the skill (a markdown-only plugin is the easiest one to trust, and shell scripts do not run on Windows, which the CLI supports). No shell injection (`` !`cmd` ``) in the skill.

## Change the skill

1. Frontmatter, spec fields only:

   ```yaml
   ---
   name: mirrorstack-module
   description: "Third person, what it does AND when to use it, under 1024 characters. Use when the user ..."
   compatibility: "Go 1.26+ and a MirrorStack module on app-module-sdk v0.4.x (tested v0.4.20, mirrorstack CLI 0.3.x)."
   metadata:
     version: "0.1.0"
     tested-cli: "0.3.0"
     tested-sdk: "v0.4.20"
   ---
   ```

   Quote the `description`: a plain YAML value that contains `: ` is rejected by real parsers. Quote every `metadata` value too. `metadata.version` equals the plugin version and `tested-cli` and `tested-sdk` equal `compat.json` (the check enforces it). Add a `license:` line only together with a `LICENSE` file, once the license is announced. The only extra key allowed is `disable-model-invocation`.
2. Body under 500 lines. Keep it a procedure: what to check, what to write, what to tell the user. Put long tables in `references/<file>.md` (a file over 100 lines starts with a `## Contents` list) and link them from `SKILL.md`. A reference file never links to another reference file.
3. `SKILL.md` keeps three things the check requires: the pointers to `mirrorstack --help` and `mirrorstack <command> --help`, the task-to-command table (a header cell starting with "Command"), and the section "Before anything outward or irreversible" naming every command that needs the hand-off (`module deploy`, `module move`, `module redeploy`, `apps web deploy`: the user runs these, never the agent) and every command that still needs the user's explicit yes (`module rename`, uninstalling, deleting).
   Every other line that names one of those four commands (prose, table row, code block) must say the user runs it (a table row ends in "(user runs)"), or carry `<!-- never-run -->`; `scripts/validate-skills.sh` fails otherwise and `scripts/test-validate-skills.sh` tests that.
4. Bump `version` in `.claude-plugin/plugin.json` (and `metadata.version`) in the same pull request as any change under `skills/` (users only receive a change when the version changes), and add a line to `CHANGELOG.md`. Release tags are `mirrorstack--v<version>`.

One skill is on purpose: a skill per command would copy the CLI. Adding a second skill is a product decision; open an issue first. It then needs a folder `skills/mirrorstack-<topic>/`, a name that starts with `mirrorstack-`, an entry in `EXPECTED_SKILLS` in `scripts/validate-skills.sh`, in `sources.json` and in the README (English and 繁體中文).

## Rules the skill follows

- **Only real things.** Every `mirrorstack ...` command and flag, every name in the task-to-command table, and every `ms.<Symbol>` and `roles.<Symbol>` must exist in the public [CLI](https://github.com/mirrorstack-ai/mirrorstack-cli) and [SDK](https://github.com/mirrorstack-ai/app-module-sdk) sources. CI reads those sources; you do not have to remember. Write a UI label exactly as the console shows it.
- **Say what is gone.** To say that something does not exist (for example that there is no publish command), put `<!-- cli-absent -->` on that line, or alone on the line above a code block. The check then fails the day the command appears, so the skill is updated; a bare word in a code span on that line (`` `publish` ``) must not be a top-level command or a direct subcommand of `module` or `apps`. For an SDK function that was removed or is unusable, use `<!-- sdk-absent -->`. To show a command as something NOT to run, put `<!-- never-run -->` on the line.
- **Hand off a deploy, never run it.** `module deploy`, `module move`, `module redeploy` and `apps web deploy` put a module version or a website live: the skill writes the exact command and the user runs it in their own terminal. The agent never runs these, not even after a "yes" in chat (owner's rule, revisit when the module design and implement workflow is stable).
- **Ask before anything else outward or irreversible.** A command that registers or renames a module, opens a dev tunnel, shares a bundle, or deletes data must be shown to the user as the exact command, and run only after the user confirms it with an explicit yes. Never add `-y`. `allowed-tools` may pre-approve read-only commands only. Never read or print `credentials.json`, `.env` secrets or `.secret/` files.
- **Be honest about limits.** A fresh `module init` pins an old SDK, `mirrorstack dev` needs workspace files the CLI does not write yet, and public publishing is off. Say so; never invent a workaround.
- **Nothing internal.** This repository is public. No internal repository names, database schema names, cloud account or resource identifiers, internal hosts, runner names, ticket or task ids, or secrets. Cite only public pages and public source. `scripts/check-internal.sh` fails the build on these shapes.
- **Paraphrase and link, do not paste** the developer guide.

## Run the checks locally

Needs bash and python3. From the repository root:

```sh
scripts/validate-skills.sh                 # frontmatter, structure, manifests, safety and CLI-first rules
scripts/check-links.sh                     # relative Markdown links resolve
scripts/check-internal.sh                  # nothing internal in a public repo
scripts/check-cli-refs.sh                  # clones the public CLI and SDK at main
scripts/check-cli-refs.sh ../mirrorstack-cli ../app-module-sdk   # or use checkouts you already have
```

The `lint` workflow runs all of them plus a secret scan. It runs on GitHub-hosted runners only, because a public repository must never run a fork's pull request on a machine we own.
