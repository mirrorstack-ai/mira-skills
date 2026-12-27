# MirrorStack skills

English | [繁體中文](#繁體中文)

An agent skill that helps an AI coding agent write [MirrorStack](https://mirrorstack.ai) **modules** correctly. A module is plain Go code on the module SDK, and this repository ships exactly one skill for it: `mirrorstack-module`.

**CLI first.** The `mirrorstack` command-line tool is the source of truth for commands, so the skill tells the agent to ask the CLI (`mirrorstack --help`) and never copies usage, flags or output; the skill covers only what the CLI cannot do, which is writing module code with the SDK.

The skill follows the open [Agent Skills](https://agentskills.io) format (`skills/<name>/SKILL.md`), so one copy works in Claude Code, Gemini CLI, Codex, Cursor and other agents that read skills.

> [!WARNING]
> **Breaking change ahead.** MirrorStack v2 is planned for the end of June 2027 and changes how modules are written. This skill and the modules you write with it today will need changes then. Until v2 is out, use the skill as it is. [Why v2 of the SDK is a breaking change](https://mirrorstack.ai/blog/why-v2-breaks-things)

Status: early (version 0.1.0). It needs the `mirrorstack` CLI (install steps are in the [CLI's README](https://github.com/mirrorstack-ai/mirrorstack-cli)) and Go 1.26 or newer.

## Install

| Agent | Install |
|---|---|
| Claude Code | `/plugin marketplace add mirrorstack-ai/mira-skills`, then `/plugin install mirrorstack@mira-skills`. From a shell: `claude plugin marketplace add mirrorstack-ai/mira-skills` and `claude plugin install mirrorstack@mira-skills` |
| Claude Code, whole team | In the module repository run `claude plugin marketplace add mirrorstack-ai/mira-skills --scope project` and commit the `.claude/settings.json` it writes. Each teammate then runs `claude plugin install mirrorstack@mira-skills --scope project` once |
| Any agent that reads skills | `npx skills add mirrorstack-ai/mira-skills` (add `-a <agent>` to pick an agent). This is a third-party tool that sends anonymous telemetry unless you set `DISABLE_TELEMETRY=1` |
| Gemini CLI | `gemini skills install https://github.com/mirrorstack-ai/mira-skills.git --consent` |
| Manual | Copy the folder `skills/mirrorstack-module` into `.claude/skills/` (Claude Code) or `.agents/skills/` (Codex, Cursor, Gemini CLI) |

Plugin packages for Codex and Cursor are planned and not available yet; use `npx skills` or the manual copy for them.

The skill starts by itself when you work on a module. In Claude Code you can also run it as `/mirrorstack:mirrorstack-module`. Claude Code does not update third-party catalogs unless you turn auto-update on; to update by hand run `/plugin marketplace update mira-skills`.

## The skill: `mirrorstack-module`

[skills/mirrorstack-module/SKILL.md](skills/mirrorstack-module/SKILL.md) covers what the CLI cannot do:

- Writing module code with the SDK: routes and handlers, scopes and permissions, SQL migrations and the `Versions` map, events, cron, MCP agent tools and i18n labels.
- The SDK API map, and the list of removed or renamed APIs that the SDK's own docs still teach.
- Fixes for the start-up, build and release errors that need a change to the module's code or config. Errors the CLI already explains with a hint are not repeated.

Everything a command does is left to the CLI: signing in, creating or registering a module, running and previewing it, releasing a version, moving an app, deploying a website. The skill holds a short task-to-command map (one line per task, the command name only) so the agent knows which command to ask `--help` about, and it tells the agent to read the CLI's own error text and hints.

## Safety: the skill never deploys; you do

- `module deploy`, `module move`, `module redeploy` and `apps web deploy` put a module version or a website live. The skill never runs these four, for any reason, and a "yes" in chat does not change that: it writes the exact command, says what it changes, and hands it to you to run in your own terminal.
- Before `module rename`, uninstalling a module or deleting data, the skill shows you the exact command, says what it changes and waits for your explicit yes. A "go ahead" given before the command was shown does not count. The same holds for anything else that writes to your account, goes online or cannot be undone.
- It never adds `-y` or `--yes` to those commands and never passes `--allow-downgrade` on its own.
- Honest limit: if you are already signed in to the CLI on this same machine, the agent could technically type a hand-off command itself. The only thing stopping that is this rule, not a technical barrier.
- A released version is recorded as immutable and cannot be deleted, so a mistake is fixed with a higher version.
- It never reads or prints your sign-in file, `.env` or `.secret/` files, never puts a token on a command line and never runs `login` for you. The skill pre-approves no commands, so your agent's own permission prompts still appear.

## Known limits

- A fresh `module init` pins app-module-sdk v0.4.6. Upgrade to v0.4.20 before you deploy; the skill offers the upgrade and asks first.
- `mirrorstack dev` needs a `go.work` and a Docker Compose workspace that the CLI does not write yet, so the first run of a new module is `go run .`.
- Public publishing is switched off for now: a version you deploy is private and installed in no app.

## Tested against

| Part | Version |
|---|---|
| `mirrorstack` CLI | 0.3.0 (commit `dd2197a`; the CLI has no tagged releases yet) |
| Go module SDK (`github.com/mirrorstack-ai/app-module-sdk`) | v0.4.20 |
| Go | 1.26 |

The numbers live in [compat.json](compat.json). A check runs on every pull request and every week: it reads the public CLI and SDK sources and fails if the skill names a command, flag or `ms.*` function that no longer exists, or if it starts to copy the CLI's `--help`. When it fails, the skill is updated, not the check. See [CONTRIBUTING.md](CONTRIBUTING.md).

## The developer guide

The skill is the short procedure for an agent. The full explanation is the MirrorStack developer guide, in English and 繁體中文, kept in the [mirrorstack-docs](https://github.com/mirrorstack-ai/mirrorstack-docs) repository: [start here](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/en/README.md), [module structure](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/en/concepts/module-structure.md), [create a module](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/en/guides/create-module.md), [deploy a version](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/en/guides/deploy.md), [CLI reference](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/en/reference/cli.md) and [troubleshooting](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/en/troubleshooting.md).

Console: [account.mirrorstack.ai](https://account.mirrorstack.ai) (sign in, username, Developer mode) and [apps.mirrorstack.ai](https://apps.mirrorstack.ai) (your modules and your apps).

## License

[Apache License 2.0](LICENSE).

## 繁體中文

[English](#mirrorstack-skills) | 繁體中文

這是一個代理技能（agent skill），協助 AI 程式開發代理正確地開發 [MirrorStack](https://mirrorstack.ai) **模組**。模組就是建立在模組 SDK 之上的 Go 程式碼，這個儲存庫只提供一個對應的技能：`mirrorstack-module`。

**CLI 優先。** `mirrorstack` 命令列工具（CLI）是命令的唯一依據，所以技能只會要求代理去詢問 CLI（`mirrorstack --help`），絕不抄寫用法、旗標或輸出；技能只負責 CLI 做不到的事，也就是用 SDK 撰寫模組程式碼。

技能採用開放的 [Agent Skills](https://agentskills.io) 格式（`skills/<name>/SKILL.md`），因此同一份內容可用於 Claude Code、Gemini CLI、Codex、Cursor，以及其他會讀取技能的代理。

> [!WARNING]
> **之後會有不相容的改版。** MirrorStack v2 預計 2027 年 6 月底前推出，模組的寫法會改變。這個技能，還有你現在用它寫的模組，到時候都要跟著改。v2 推出以前，照現在的方式使用就好。[為什麼 SDK 到 v2 要大改](https://mirrorstack.ai/zh-tw/blog/why-v2-breaks-things)

狀態：早期版本（0.1.0）。需要安裝 `mirrorstack` CLI（安裝步驟在 [CLI 的 README](https://github.com/mirrorstack-ai/mirrorstack-cli)）與 Go 1.26 或更新版本。

### 安裝

| 代理 | 安裝方式 |
|---|---|
| Claude Code | `/plugin marketplace add mirrorstack-ai/mira-skills`，再執行 `/plugin install mirrorstack@mira-skills`。在終端機中則使用 `claude plugin marketplace add mirrorstack-ai/mira-skills` 與 `claude plugin install mirrorstack@mira-skills` |
| Claude Code，整個團隊 | 在模組的儲存庫中執行 `claude plugin marketplace add mirrorstack-ai/mira-skills --scope project`，並提交它寫入的 `.claude/settings.json`。之後每位團隊成員各自執行一次 `claude plugin install mirrorstack@mira-skills --scope project` |
| 任何會讀取技能的代理 | `npx skills add mirrorstack-ai/mira-skills`（用 `-a <agent>` 指定代理）。這是第三方工具，除非設定 `DISABLE_TELEMETRY=1`，否則會傳送匿名遙測資料 |
| Gemini CLI | `gemini skills install https://github.com/mirrorstack-ai/mira-skills.git --consent` |
| 手動安裝 | 將資料夾 `skills/mirrorstack-module` 複製到 `.claude/skills/`（Claude Code）或 `.agents/skills/`（Codex、Cursor、Gemini CLI） |

Codex 與 Cursor 的外掛套件已列入規劃，目前尚未提供；請改用 `npx skills` 或手動複製。

當你處理模組時，技能會自動啟動。在 Claude Code 中也可以用 `/mirrorstack:mirrorstack-module` 執行它。除非你開啟自動更新，否則 Claude Code 不會自動更新第三方的外掛目錄（marketplace）；要手動更新，請執行 `/plugin marketplace update mira-skills`。

### 技能：`mirrorstack-module`

[skills/mirrorstack-module/SKILL.md](skills/mirrorstack-module/SKILL.md) 涵蓋 CLI 做不到的部分：

- 用 SDK 撰寫模組程式碼：路由與處理函式、範圍（scope）與權限、SQL migration 與 `Versions` 對照表、事件、Cron 排程、MCP 代理工具與 i18n 標籤。
- SDK 的 API 對照表，以及 SDK 自己的文件仍在教、但其實已移除或改名的 API 清單。
- 修正需要改動模組程式碼或設定的啟動、建置與發行錯誤。CLI 已經用提示說明清楚的錯誤，不會重複列出。

凡是由命令完成的事都交給 CLI：登入、建立或註冊模組、在本機執行與預覽、發行版本、移動應用程式、部署網站。技能內有一張簡短的「任務對應命令」表（一個任務一行，只寫命令名稱），讓代理知道該對哪個命令詢問 `--help`，並要求代理閱讀 CLI 自己的錯誤訊息與提示。

### 安全：技能絕不會部署；由你自己執行

- `module deploy`、`module move`、`module redeploy` 與 `apps web deploy` 會讓模組版本或網站上線。技能絕不會執行這四個命令，不論任何理由；在聊天中說「好」也不會改變這點：它會寫出確切的命令、說明它會改變什麼，並交給你在自己的終端機執行。
- 在執行 `module rename`、解除安裝模組或刪除資料之前，技能會把確切的命令呈現給你、說明它會改變什麼，並等待你明確地說「好」。在命令呈現之前就說的「直接做吧」不算數。任何其他會寫入你的帳號、讓內容上線或無法復原的操作也一樣。
- 這些命令絕不會加上 `-y` 或 `--yes`，也不會自行加上 `--allow-downgrade`。
- 誠實面對限制：如果你已經在同一台機器上登入 CLI，代理技術上仍可以自行輸入要交接的命令。唯一的阻止方式就是這條規則，而不是技術上的限制。
- 你發行的版本會被記錄為不可變更，也無法刪除，因此發錯時是用更高的版本修正。
- 它不會讀取或顯示你的登入檔、`.env` 或 `.secret/` 內的檔案，不會把 token 放在命令列上，也不會替你執行 `login`。技能不會預先核准任何命令，所以你的代理本身的權限提示仍會出現。

### 目前的限制

- 剛用 `module init` 建立的模組會固定使用 app-module-sdk v0.4.6。部署前請升級到 v0.4.20；技能會提出升級，並且先詢問你。
- `mirrorstack dev` 需要 `go.work` 與 Docker Compose 工作區，而 CLI 目前還不會建立，所以新模組第一次執行是 `go run .`。
- 公開發布目前已停用：你部署的版本是私有的，也沒有安裝到任何應用程式。

### 測試對應的版本

| 項目 | 版本 |
|---|---|
| `mirrorstack` CLI | 0.3.0（commit `dd2197a`；CLI 目前還沒有標記的發行版本） |
| Go 模組 SDK（`github.com/mirrorstack-ai/app-module-sdk`） | v0.4.20 |
| Go | 1.26 |

這些數字記錄在 [compat.json](compat.json)。每個 pull request 與每週都會執行一項檢查：它會讀取公開的 CLI 與 SDK 原始碼，若技能提到的命令、旗標或 `ms.*` 函式已不存在，或技能開始抄寫 CLI 的 `--help`，就會失敗。失敗時要更新的是技能，而不是這項檢查。詳見 [CONTRIBUTING.md](CONTRIBUTING.md)。

### 開發者指南

技能是給代理的簡短操作程序；完整的說明在 MirrorStack 開發者指南，提供英文與繁體中文，放在 [mirrorstack-docs](https://github.com/mirrorstack-ai/mirrorstack-docs) 儲存庫：[從這裡開始](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/zh-TW/README.md)、[模組結構](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/zh-TW/concepts/module-structure.md)、[建立模組](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/zh-TW/guides/create-module.md)、[部署版本](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/zh-TW/guides/deploy.md)、[CLI 參考](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/zh-TW/reference/cli.md)與[疑難排解](https://github.com/mirrorstack-ai/mirrorstack-docs/blob/main/zh-TW/troubleshooting.md)。

主控台：[account.mirrorstack.ai](https://account.mirrorstack.ai)（登入、使用者名稱、開發者模式）與 [apps.mirrorstack.ai](https://apps.mirrorstack.ai)（你的模組與你的應用程式）。

### 授權條款

[Apache License 2.0](LICENSE)。
