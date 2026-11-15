# Migrations and the Versions map

## Contents

1. Write a migration, step by step
2. How a migration file reaches a database
3. What `Versions` is and what reads it
4. Worked `Versions` examples
5. Format rules
6. Migration never runs: checklist
7. Failed migrations and rollbacks

A module keeps its schema in numbered SQL files under `sql/`. `Versions` in `main.go` lists each release and the highest file number it contains. Error texts for this area (missing down file, unknown target version, relation already exists, immutable version) are in `errors.md`. Read from the SDK and CLI source at app-module-sdk v0.4.20 and CLI 0.3.x. Recording a version and moving an app to it are CLI steps with their own confirmation (SKILL.md); this file stops before them.

## 1. Write a migration, step by step

1. Orient, read-only. Work in the folder whose `main.go` calls `ms.Init(`. List `sql/app` and `sql/module` (`sql/module` is optional). Read the `Versions:` map, `SQL: sqlFS` and `//go:embed sql/*` in `main.go`. Ask what schema change is wanted, and whether the newest `Versions` key has been deployed: no read-only CLI command lists deployed versions, so only the user knows. Never guess.
2. Pick the folder. `sql/app/` is the default: every app that installs the module gets its own tables. `sql/module/` holds tables shared by every app; use it only if it already exists or the user asks for shared data. Each folder has its own number sequence.
3. Write the up file `sql/app/NNNN_name.up.sql`, `NNNN` the next four-digit number after the highest in that folder, never reused.
   - In `sql/app/` every table name starts with the token `__MODULE_ID__` plus `_`, so it reads `__MODULE_ID___notes` (three underscores). Use it in `CREATE`, `ALTER`, `DROP`, `INSERT`, `REFERENCES` and `ON <table>`, and give index and constraint names the same prefix, because the modules installed in one app share a schema. Never write a real module ID, never schema-qualify a name, never set `search_path`. In `sql/module/` the token is not rewritten: do not use it there.
   - The queries in handlers use the same `__MODULE_ID___<table>` names: add or change them with the migration (`sdk-patterns.md` section 3).
   - Use `IF NOT EXISTS` and `IF EXISTS`, as the starter does. Prefer additive changes: a new table, a new nullable column, a new index.
   - Each file runs inside one transaction, so `CREATE INDEX CONCURRENTLY`, `VACUUM` and similar statements fail. Stop and ask instead of working around it.
   - Before writing `DROP`, `TRUNCATE`, `DELETE`, `ALTER ... DROP COLUMN`, a type change or a rename, show the exact statement and say it runs on the data of every app that moves to this version, with no undo. Write it only after an explicit yes.
4. Write the down file `NNNN_name.down.sql` that reverses it. Without one a rollback fails before any SQL runs. The starter writes only `0001_init.up.sql`, so if `sql/app/0001_init.down.sql` is missing, add `DROP TABLE IF EXISTS __MODULE_ID___items;`. A down file normally drops what the up file created, which deletes the app's rows on rollback: tell the user.
5. Update `Versions` in `main.go` (section 3 and 4). The value is the highest file number of that release, written exactly like the file prefix: `"0002"`, not `"2"`.
   - Newest key not deployed yet (for example `v0.1.0-dev`): raise its number in place.
   - Newest key deployed, or the user is not sure: add a new key for the next SemVer, higher than the newest (propose one, let the user confirm), keep every older key untouched, and add one non-empty `## <version>` section to the changelog that mentions the schema change.
   - If `sql/module/` has migrations, add `Module: "NNNN"` too, and repeat the previous `Module` number in every later key.
6. Verify (each check passes when it prints nothing):

```bash
find sql -name '*.up.sql' | while read -r f; do [ -f "${f%.up.sql}.down.sql" ] || echo "no down file: $f"; done
grep -rn -i "create table" --include='*.up.sql' sql/app | grep -v "__MODULE_ID___"
go build ./... && go vet ./...
```

Then compare by eye: `ls sql/app` shows unique, increasing four-digit names, and the newest `Versions` key holds the highest number. The grep sees only a `CREATE TABLE` written on one line, so read the new file too. These checks prove the module compiles and the files are named and listed consistently; they do not run the SQL. To see it run, the user needs a Postgres database they control: with a plain `go run .` they set `MS_LOCAL_DB_URL` to it and the SDK applies the embedded migrations on start. Do not set that up yourself. Say in your report what was and was not verified.

## 2. How a migration file reaches a database

| | Local run (`MS_LOCAL_DB_URL` set) | App that installed the module |
|---|---|---|
| Which files run | Every `.up.sql` under `sql/` not yet recorded as applied for this module in the local database. `Versions` is not read. | Fresh install: every file embedded in the deployed build, in number order. Move to another version: the files after the number the app is on, up to the highest number recorded for the target version. The SDK never reads the `Versions` values. |
| When | `sql/module/` when the module starts. `sql/app/` the next time a request that carries an app reaches the module. | When the app installs the module or moves to a version. Deploying a version does not by itself put it in any app (an app set to `Always update` in the console may move on its own). |
| A file you edit after it ran | Skipped: applied files are tracked by number. | Not run again on apps that already applied it. A new install would run the edited text, so installs could end with different tables (inferred: the SDK keeps no record of what ran). |
| No `MS_LOCAL_DB_URL` | Nothing is applied at start (`DATABASE_URL` is honored for non-CLI flows). | Not applicable. |

A migration can work locally and still not reach an installed app, because the build that contains it was never deployed or the app was never moved to that version. Always finish by checking that the new file is under `sql/` and that the newest `Versions` key holds its number. Each file runs in its own transaction: if file N fails, the files before it in the same run stay applied and file N is rolled back as a whole.

## 3. What `Versions` is and what reads it

- `Versions` is `map[string]system.MigrationVersions` in `ms.Config`. A key is a release, a value is `{App: "NNNN", Module: "NNNN"}`: the highest migration number of that release in `sql/app/` and `sql/module/`. It is cumulative and append-only: one entry per CHANGELOG version. Never edit, renumber or delete a released key, and a newer version never gets a lower number than an older one.
- The SDK serves the map in the module manifest as `versions`, next to `migration.app` and `migration.module`, which are the highest numbers it finds in the embedded `sql/` folders (not taken from the map). The SDK never reads the map when it runs migrations.
- The deploy step requires the newest key to exist in `versions` and records the highest file numbers it finds on disk. It never compares the map's values with the files, so a wrong value is silent: keep it exact. The developer guide says a migration that no `Versions` entry reaches never runs in an installed app; the source does not show that. Exact values are right under either reading.
- The CLI reads `main.go` as text. It finds the first `Versions:` in the file, then treats every quoted string followed by `:` at the top level of that literal as a key; `//` comments are skipped. So keep `Versions` one literal map in `main.go` with quoted keys, and write the text `Versions:` nowhere earlier in the file.
- The newest key is the one a release ships: highest SemVer, a release outranks its own prereleases, keys that are not SemVer are ignored, keys keep their `v` prefix.
- A recorded version keeps the exact source and manifest it was built with, including the highest file numbers. Changing a SQL file, or anything else, under the same newest key makes the next deploy refuse (`is immutable`, `errors.md`). The fix is always a new numbered file and a higher key.

## 4. Worked `Versions` examples

First release. The starter writes one migration and one `-dev` key:

```go
Versions: map[string]system.MigrationVersions{
	"v0.1.0-dev": {App: "0001"},
},
```

You add `sql/app/0002_add_notes.up.sql` and its `.down.sql` before the first release. The key is not deployed, so raise it in place: `"v0.1.0-dev": {App: "0002"},`. A `-dev` key is not released as it is: the interactive `module deploy` (the user runs it, never the agent) offers to rename it itself, so leave that to its prompt unless the user asks you to pick the number. The starter's changelog already has the matching `## 0.1.0` section.

Second release adds a table. `v0.1.0` is deployed and stays exactly as it is:

```go
	"v0.1.0": {App: "0002"},
	"v0.2.0": {App: "0003"},
```

Add `## 0.2.0` to the changelog. A release with no schema change reuses the number (`"v0.2.1": {App: "0003"}`). Two tracks: the module-wide number only moves when `sql/module/` changes, and it is repeated in later keys:

```go
	"v0.1.0": {App: "0001", Module: "0001"},
	"v0.2.0": {App: "0002", Module: "0001"},
	"v0.3.0": {App: "0002", Module: "0002"},
```

Wrong, and why:

| Mistake | Result |
|---|---|
| Changing the number of a key that is already deployed | On the newest key, the next deploy of that version is refused (source and manifest differ from what was recorded). On an older key nothing notices, but the map no longer matches what was released. |
| A highest file named `2_notes.up.sql` instead of `0002_notes.up.sql` | A move to that version asks for a number like `0002`, finds no file with that exact prefix and fails with `unknown target version`. |
| A new file, but `Versions` still shows the old number | Nothing fails: the release records the highest file number it finds. The map is just wrong, so fix the number. |
| A newer version whose highest file number is lower than an older version's (a released file was deleted) | The platform also compares migration numbers when it decides whether a move goes backwards, so the move can be refused as a downgrade. Never delete released files; keep numbers non-decreasing. |
| Reusing a number after deleting a file that a deployed version reached | Apps that already applied that number skip your new file (inferred). Use the next free number. |

## 5. Format rules

- Up file `NNNN_name.up.sql`, down file `NNNN_name.down.sql`. The SDK matches `^(\d+)_(.+)\.up\.sql$` and `^(\d+)_(.+)\.down\.sql$`. The name part is documentation, up to 255 bytes. A file that does not match, and any sub-folder, is skipped without a message.
- Numbers sort numerically, but a number the SDK is asked for is matched against file prefixes as exact text, and the SDK documents them as four-digit strings. Use four digits.
- Two `.up.sql` files with the same number: one is dropped silently. Pick the next free number, especially when two branches add a migration.
- `sql/app/` and `sql/module/` are separate tracks with separate numbering.
- A `Versions` key is SemVer with a `v` prefix like the starter (`v1.2.0`, `v1.2.0-beta.1`); `v1.0` and `v1.2.3.4` are not SemVer, and a key the CLI cannot parse is ignored when it picks the newest, so a typo can silently make an older key the one that ships.
- Changelog: one non-empty `## <version>` section per deployed version. You write its content (what changed, including the schema change); the CLI's own error says what is wrong with a missing, duplicate, empty or oversized one.

## 6. Migration never runs: checklist

Local run:
1. Is `MS_LOCAL_DB_URL` set in the module's environment, pointing at a Postgres database the user controls? If not, nothing is applied.
2. Does the file name match `NNNN_name.up.sql`, with an underscore after the number and `.up.sql` at the end?
3. Is the number unique in its folder?
4. Does `main.go` embed it? The starter has `//go:embed sql/*` and `SQL: sqlFS`. After a change the module must be rebuilt: a plain `go run` needs a restart.
5. Was a file with that number already applied? Editing it does nothing. Add a new number.
6. Is the missing table in `sql/app/`? Those tables are created for an app when its first request reaches the module, so nothing exists before that request.
7. Does a query fail with `relation "..." does not exist` while the migration succeeded? The table name in the migration probably lacks `__MODULE_ID__`, so it was created under another name than the query uses.

Installed app:
1. Was the version deployed? Deploying records a version and makes it available but puts it in no app. An app stays on its version until someone moves it, unless its `Module updates` setting is `Always update`.
2. Was the file under `sql/` when that version was built? A file added after the deploy is in no deployed version. Its `Versions` entry should hold the number too, though the release does not check it.
3. Was the app moved to that version? The console offers `Update to <version>` when the latest version differs from the installed one (not when another installed module holds it back). A move from the CLI (`module move`) is a hand-off: the user runs it themselves, never the agent (SKILL.md).
4. Did the move report a migration error? The SDK prefixes it with `mirrorstack/migration: apply <n>:`.

## 7. Failed migrations and rollbacks

- A deployed version cannot be changed. If its migration is wrong, fix forward: a new numbered file, a new `Versions` key, a higher version.
- Moving an app to an older version runs the `.down.sql` files in reverse, and the CLI refuses unless the user passes `--allow-downgrade` (SKILL.md gate). A usual down file drops the table, so the app's rows are lost, with no snapshot. A rollback fails before it runs any SQL if one of the reversed migrations has no down file, and the console has no downgrade option.
- A version move waits up to 120 seconds for the app's migrations. A migration that backfills a large table may not finish in that time: stop and ask the user how to run it (a background task, `ms.OnTask`, is one option: `sdk-api.md` section 7).
- Uninstalling a module keeps the app's tables; installing it again reconnects to the same data.
