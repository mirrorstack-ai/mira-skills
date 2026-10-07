# Changelog

All notable changes to the skill are listed here. The plugin version lives only in
`.claude-plugin/plugin.json`; bump it in the same pull request as any change under `skills/`.

## 0.1.0 (unreleased)

- First version: one skill, `mirrorstack-module`. It writes and changes module code with the Go SDK (routes
  and handlers, scopes and permissions, migrations and the `Versions` map, events, cron, MCP agent tools,
  labels), keeps the SDK API map and the list of removed APIs, and fixes the errors that need a code change.
- CLI first: the skill hands usage to `mirrorstack --help` and never restates flags, defaults or command
  output. Anything outward or irreversible (deploy, move, rename, redeploy, website deploy, uninstall,
  deleting data) is shown as the exact command and runs only after the user's explicit yes.
- Checks: `scripts/validate-skills.sh`, `scripts/check-links.sh`, `scripts/check-internal.sh` and
  `scripts/check-cli-refs.sh` (every command name, flag and `ms.` symbol exists in the public CLI and SDK,
  and the skill carries no flag table copied from `--help`).
