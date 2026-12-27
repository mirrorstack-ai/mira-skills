# Changelog

All notable changes to the skill are listed here. The plugin version lives only in
`.claude-plugin/plugin.json`; bump it in the same pull request as any change under `skills/`.

## 0.1.0 (unreleased)

- The README warns that MirrorStack v2 (planned for the end of June 2027) changes how modules are written, so the
  skill and modules written with it will need changes then.
- First version: one skill, `mirrorstack-module`. It writes and changes module code with the Go SDK (routes
  and handlers, scopes and permissions, migrations and the `Versions` map, events, cron, MCP agent tools,
  labels), keeps the SDK API map and the list of removed APIs, and fixes the errors that need a code change.
- CLI first: the skill hands usage to `mirrorstack --help` and never restates flags, defaults or command
  output. A deploy-like command (`module deploy`, `module move`, `module redeploy`, `apps web deploy`) is
  shown as the exact command and handed to the user to run in their own terminal — the agent never runs
  it. Anything else outward
  or irreversible (rename, uninstall, deleting data) is shown as the exact command and runs only after the
  user's explicit yes.
- The hand-off is enforced: the validator fails any line in `SKILL.md` or a reference that names one of the four
  commands without saying the user runs it, and any line that tells the agent to run one;
  `scripts/test-validate-skills.sh` proves it on crafted bad skills (run in CI).
- In a table row, each hand-off command must be followed by the exact marker `(user runs)` (or `(hand off)`);
  loose words are not enough there. The task-to-command table in `SKILL.md` carries it on every such row.
- Checks: `scripts/validate-skills.sh`, `scripts/check-links.sh`, `scripts/check-internal.sh` and
  `scripts/check-cli-refs.sh` (every command name, flag and `ms.` symbol exists in the public CLI and SDK,
  and the skill carries no flag table copied from `--help`).
