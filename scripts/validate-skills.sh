#!/usr/bin/env bash
# Validate the skills and the plugin manifests. Needs bash and python3 (both are on ubuntu-latest and macOS).
#
# Per skill (skills/<name>/SKILL.md), the Agent Skills spec rules plus this repo's own:
#   - YAML frontmatter with name (== directory name, 1-64 chars, lowercase letters/digits/single hyphens,
#     prefix "mirrorstack-"), description (1-1024 chars), optional license, compatibility (<= 500 chars),
#     metadata (string to string), allowed-tools; no other keys except disable-model-invocation
#   - plain (unquoted) YAML values must not contain ": " (real YAML parsers reject them: quote the value)
#   - body under 500 lines; links one level deep (SKILL.md -> references/<file>, never file -> file)
#   - files in references/ over 100 lines start with a table of contents
#   - markdown only: no scripts/ inside a skill, no hooks/, .mcp.json or bin/ at the repo root, no shell injection
#   - safety: allowed-tools never pre-approves a release, move, rename, register, init or tunnel command;
#     no release/move/redeploy command carrying -y or --yes; no reading credentials.json; no token on a
#     command line
# The repository ships ONE skill, mirrorstack-module (the CLI is the source of truth for commands, so there is
# no skill per command). Plus, for that skill:
#   - CLI first: SKILL.md tells the agent to run `mirrorstack --help` and carries a task -> command table
#   - its "Before anything outward or irreversible" section names every deploy-like command: the hand-off
#     commands (deploy, move, redeploy, web deploy) are never run by the agent, the rest (rename, uninstall,
#     delete) still need the user's explicit yes
#   - metadata.version equals the plugin version; tested-cli / tested-sdk equal compat.json
# Plus: manifests parse and agree, the expected skill exists, README names it, and no retired skill name is left
# anywhere in the repository.
#
# Usage: scripts/validate-skills.sh           (run from anywhere; checks this repository)
# Marker a skill may put on a line (or alone on the line above a code block) to exempt it on purpose:
#   <!-- never-run -->   the command in this line or block is shown as something NOT to run
set -euo pipefail
cd "$(dirname "$0")/.."
command -v python3 >/dev/null 2>&1 || { echo "::error::python3 is required"; exit 2; }
exec python3 - "$@" <<'PYEOF'
import json
import os
import re
import sys

ROOT = os.environ.get("SKILLS_REPO_ROOT") or os.getcwd()
SKILLS_DIR = os.path.join(ROOT, "skills")

# The repository ships ONE skill on purpose (owner decision 2026-10-07: the CLI does what it can, a skill does not
# duplicate it). Adding a second skill is a product decision: edit this list, README.md and sources.json together.
EXPECTED_SKILLS = [
    "mirrorstack-module",
]
# The names of the skills this repository shipped in drafts and dropped. They must not reappear anywhere.
RETIRED_SKILLS = [
    "mirrorstack-setup",
    "mirrorstack-create-module",
    "mirrorstack-add-endpoint",
    "mirrorstack-add-migration",
    "mirrorstack-sdk-reference",
    "mirrorstack-debug-errors",
    "mirrorstack-run-dev",
    "mirrorstack-release-version",
]
if os.environ.get("SKILLS_EXPECTED"):  # test hook
    EXPECTED_SKILLS = [s for s in os.environ["SKILLS_EXPECTED"].split(",") if s]

PREFIX = "mirrorstack-"
ALLOWED_KEYS = {"name", "description", "license", "compatibility", "metadata", "allowed-tools",
                "disable-model-invocation"}
MAX_BODY_LINES = 500
MAX_DESCRIPTION = 1024
MAX_COMPATIBILITY = 500
TOC_OVER_LINES = 100
USER_INVOKE_ONLY = set()  # skills only the user may start (disable-model-invocation: true); none today

NAME_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$")
KEBAB_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
RESERVED_MARKETPLACE = {"agent-skills", "anthropic-agent-skills", "claude-plugins-official", "claude-community"}

# Commands that change something outside the local checkout, or cannot be undone.
ASK_FIRST = re.compile(r"\bmodule\s+(deploy|move|rename|register|init)\b|\bapps?\s+web\s+deploy\b|--tunnel\b|--share\b")
# Commands no skill may recommend (only a "never" line may name them).
NEVER_CMD = re.compile(r"\bmodule\s+(redeploy|transports)\b|__oauth-deliver|\bdev\s+--all\b|--allow-new\b|MIRRORSTACK_TOKEN|--oidc\b")
NEGATION = re.compile(r"\b(never|not|no longer|refuse|avoid|cannot|unsupported|operator)\b|n't|do not", re.I)
# allowed-tools may pre-approve read-only commands only.
RISKY_ALLOWED = re.compile(r"deploy|move|rename|register|init|redeploy|transports|login|logout|tunnel|share|"
                           r"\bBash\s*(\(\s*\*?\s*\))?\s*(?=$|\s)|\(\s*\*\s*\)|rm\b|curl|git\s+push")

errors = 0
warnings = 0
SKILL_META = {}  # skill name -> its metadata map, for the cross-checks against plugin.json and compat.json


def rel(path):
    return os.path.relpath(path, ROOT)


def error(path, msg, line=None):
    global errors
    errors += 1
    loc = "file=%s" % rel(path) + (",line=%d" % line if line else "")
    print("::error %s::%s" % (loc, msg))


def warn(path, msg, line=None):
    global warnings
    warnings += 1
    loc = "file=%s" % rel(path) + (",line=%d" % line if line else "")
    print("::warning %s::%s" % (loc, msg))


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


# ---------------------------------------------------------------- markdown helpers
MARK_RE = re.compile(r"<!--\s*(never-run)\s*-->")
FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")
SPAN_RE = re.compile(r"(?<!`)`([^`\n]+)`(?!`)")


def iter_segments(lines, start=1):
    """Yield (lineno, text, markers) for every inline code span and every line inside a fenced block."""
    fence = None
    fence_marks = set()
    pending = set()
    for n, line in enumerate(lines, start):
        found = set(MARK_RE.findall(line))
        bare = MARK_RE.sub("", line).strip()
        if fence:
            if re.match(r"^\s*%s{%d,}\s*$" % (re.escape(fence[0]), fence[1]), line):
                fence, fence_marks = None, set()
                continue
            yield n, line, fence_marks | found
            continue
        fm = FENCE_RE.match(line)
        if fm:
            fence = (fm.group(1)[0], len(fm.group(1)))
            fence_marks = pending | found
            pending = set()
            continue
        if found and not bare:
            pending |= found
            continue
        if not line.strip():
            continue
        marks = pending | found
        pending = set()
        for sp in SPAN_RE.finditer(line):
            yield n, sp.group(1), marks


# ---------------------------------------------------------------- frontmatter
def unquote(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == "'" and v[-1] == "'":
        return v[1:-1].replace("''", "'")
    if len(v) >= 2 and v[0] == '"' and v[-1] == '"':
        try:
            return json.loads(v)
        except ValueError:
            return v[1:-1]
    return v


def parse_frontmatter(path, text):
    """Return (data, body_lines, first_body_lineno). Reports YAML mistakes as errors; (None, None, 1) when there is no block."""
    lines = text.split("\n")
    if not lines or lines[0].rstrip() != "---":
        error(path, "SKILL.md must start with a YAML frontmatter block (a first line of ---)", 1)
        return None, None, 1
    end = None
    for i in range(1, len(lines)):
        if lines[i].rstrip() == "---":
            end = i
            break
    if end is None:
        error(path, "frontmatter is not closed (no second --- line)", 1)
        return None, None, 1
    fm = lines[1:end]
    body = lines[end + 1:]
    data = {}
    i = 0
    while i < len(fm):
        line = fm[i]
        lineno = i + 2
        if not line.strip() or line.lstrip().startswith("#"):
            i += 1
            continue
        if line[0] in " \t":
            error(path, "unexpected indentation in frontmatter", lineno)
            i += 1
            continue
        m = re.match(r"^([A-Za-z0-9_-]+):(?:[ \t]+(.*))?$", line)
        if not m:
            error(path, "frontmatter line is not 'key: value'", lineno)
            i += 1
            continue
        key, val = m.group(1), (m.group(2) or "").rstrip()
        i += 1
        block = []
        while i < len(fm) and (fm[i].startswith((" ", "\t")) or not fm[i].strip()):
            block.append(fm[i])
            i += 1
        while block and not block[-1].strip():
            block.pop()
        if key in data:
            error(path, "duplicate frontmatter key '%s'" % key, lineno)
        if val in (">", "|", ">-", "|-", ">+", "|+"):
            parts = [b.strip() for b in block]
            data[key] = " ".join(p for p in parts if p) if val[0] == ">" else "\n".join(parts)
        elif val == "":
            if not block:
                data[key] = ""
            elif all(re.match(r"^[ \t]*-[ \t]", b) or not b.strip() for b in block):
                data[key] = " ".join(re.sub(r"^[ \t]*-[ \t]+", "", b).strip() for b in block if b.strip())
            else:
                meta = {}
                for b in block:
                    if not b.strip():
                        continue
                    mm = re.match(r"^[ \t]+([A-Za-z0-9_.-]+):[ \t]*(.*)$", b)
                    if not mm:
                        error(path, "frontmatter map entry is not 'key: value': %s" % b.strip(), lineno)
                        continue
                    k, raw = mm.group(1), mm.group(2).strip()
                    if raw and raw[0] not in "'\"" and re.fullmatch(
                            r"-?\d+(\.\d+)?|true|false|null|yes|no|on|off|~", raw, re.I):
                        error(path, "%s.%s would be read as a number or boolean, not a string: quote it" % (key, k), lineno)
                    meta[k] = unquote(raw)
                data[key] = meta
        else:
            quoted = val[0] in "'\""
            if block:
                val = val + " " + " ".join(b.strip() for b in block)
            if not quoted:
                val = re.sub(r"\s+#.*$", "", val)
                if ": " in val or val.endswith(":"):
                    error(path, "'%s' is an unquoted YAML value that contains ': ' (a YAML parser rejects it). "
                                "Wrap the whole value in double quotes." % key, lineno)
                if val[:1] in ("@", "`", "%") or (val[:1] in ("[", "{") and key in ("name", "description")):
                    error(path, "'%s' starts with a character YAML does not allow in a plain value: quote it" % key, lineno)
            data[key] = unquote(val)
    return data, body, end + 2


# ---------------------------------------------------------------- per-skill checks
LINK_RE = re.compile(r"\]\(([^)\s]+)\)")
PATHISH_RE = re.compile(r"(?<![\w/.~-])((?:references|assets)/[\w.-]+(?:/[\w.-]+)*)")


def check_tree(skill_dir):
    for entry in sorted(os.listdir(skill_dir)):
        p = os.path.join(skill_dir, entry)
        if entry == "SKILL.md":
            continue
        if os.path.isdir(p):
            if entry == "scripts":
                error(p, "skills ship no scripts (markdown only: the agent runs the individual commands the skill names)")
            elif entry not in ("references", "assets"):
                warn(p, "unexpected directory '%s' in a skill (use references/ or assets/)" % entry)
            for sub in sorted(os.listdir(p)):
                if os.path.isdir(os.path.join(p, sub)):
                    error(os.path.join(p, sub), "nested directory: keep files directly inside %s/ (one level deep)" % entry)
        elif entry.upper() not in ("LICENSE", "LICENSE.TXT", "LICENSE.MD"):
            warn(p, "unexpected file '%s' next to SKILL.md (put supporting text in references/)" % entry)
    return os.path.join(skill_dir, "SKILL.md")


def prose_lines(text):
    """The lines of text with fenced blocks and inline code blanked (Go generics such as F[T](key) look like links)."""
    out = []
    fence = False
    for line in text.split("\n"):
        if FENCE_RE.match(line):
            fence = not fence
            out.append("")
        elif fence:
            out.append("")
        else:
            out.append(re.sub(r"`[^`]*`", "", line))
    return out


def check_links(path, text, skill_dir, is_skill_md):
    for n, line in enumerate(prose_lines(text), 1):
        for target in LINK_RE.findall(line):
            t = target.split("#")[0]
            if not t or re.match(r"^(https?:|mailto:)", t):
                continue
            full = os.path.normpath(os.path.join(os.path.dirname(path), t))
            if not full.startswith(os.path.normpath(skill_dir) + os.sep):
                error(path, "link '%s' leaves the skill directory (an installed skill is copied alone)" % target, n)
                continue
            if not os.path.exists(full):
                error(path, "broken link '%s'" % target, n)
                continue
            depth = len(os.path.relpath(full, skill_dir).split(os.sep))
            if depth > 2:
                error(path, "link '%s' is more than one level deep" % target, n)
            if not is_skill_md and os.path.basename(full) != "SKILL.md" and full.endswith(".md"):
                error(path, "reference chain: a reference file must not link to another file ('%s'); link it from SKILL.md instead" % target, n)


def check_toc(path, lines):
    if len(lines) <= TOC_OVER_LINES:
        return
    if not any(re.match(r"^#{1,6}\s*(table of contents|contents)\b", h, re.I) for h in lines[:40]):
        error(path, "file has %d lines (> %d): start it with a '## Contents' table of contents" % (len(lines), TOC_OVER_LINES))


def check_safety(path, lines, start=1):
    for n, text, marks in iter_segments(lines, start):
        if "never-run" in marks:
            continue
        if re.search(r"\bmirrorstack\b(?:\s+apps?)?\s+module\s+(deploy|move|redeploy)\b", text) and re.search(r"(^|\s)(-y|--yes)\b", text):
            error(path, "'-y/--yes' on a release, move or redeploy command skips the user's confirmation; never put it in a skill", n)
        if re.search(r"MIRRORSTACK_TOKEN\s*=\s*\S", text):
            error(path, "never put a token on a command line", n)
        if re.search(r"\b(cat|less|more|head|tail|bat|type|source|echo)\b[^|;&]*credentials\.json", text):
            error(path, "never read or print credentials.json", n)


def check_tier_x(path, lines, start=1):
    heading = ""
    fence = False
    for n, line in enumerate(lines, start):
        if re.match(r"^\s*(`{3,}|~{3,})", line):
            fence = not fence
        m = re.match(r"^#{1,6}\s+(.*)$", line)
        if m and not fence:
            heading = m.group(1)
        if "never-run" in MARK_RE.findall(line):
            continue
        hit = NEVER_CMD.search(line)
        if hit and not (NEGATION.search(line) or NEGATION.search(heading)):
            warn(path, "names something a skill must never recommend (%s) outside a 'never / do not' context" % hit.group(0), n)


# A deploy-like command may appear in a skill only as a hand-off (owner's rule OD-1): the agent writes it and the user
# runs it. Every line that names one must say so in the same line (or carry the never-run marker), and no line may
# tell the agent to run it. This scans the prose, tables and code blocks of SKILL.md and every reference, not only
# the 'Before anything outward or irreversible' section.
HANDOFF_CMD = re.compile(r"\b(?:module\s+(?:deploy|move|redeploy)|apps?\s+web\s+deploy)\b")
HANDOFF_OK = re.compile(r"\bhand(?:s|ed)?\s+(?:it|them|that|this|the|over|off)\b|\bhand-?off\b|\bnever\s+(?:run|the\s+agent)\b|"
                        r"\buser\s+runs\b|\b(?:you|they)\s+run\b|\bthemselves\b|\btheir\s+own\s+terminal\b|"
                        r"\bnot\s+(?:run\s+)?by\s+the\s+agent\b", re.I)
AGENT_RUN = re.compile(r"\b(?:run|execute|invoke)\s+(?:the\s+|a\s+)?(?:`[^`]*)?" + HANDOFF_CMD.pattern, re.I)
# In a task table row the loose words above are not enough: every hand-off command in the row is followed by the exact
# marker, so a reader (or this check) sees at a glance that the user runs it.
TABLE_MARK = re.compile(r"[^`|]*`?\s*\((?:user runs|hand off)\)", re.I)
AGENT_RUN_NEG = re.compile(r"(?:never|not|n't|user|themselves|they|their|you)\W+(?:\w+\W+){0,2}$", re.I)


def check_handoff(path, lines, start=1):
    pending = False
    fence = None
    fence_exempt = False
    for n, line in enumerate(lines, start):
        found = bool(MARK_RE.search(line))
        bare = MARK_RE.sub("", line).strip()
        fm = FENCE_RE.match(line)
        if fence:
            if fm and fm.group(1)[0] == fence[0] and len(fm.group(1)) >= fence[1] and not bare.strip("`~"):
                fence, fence_exempt = None, False
                continue
            exempt = fence_exempt or found
        elif fm:
            fence, fence_exempt = (fm.group(1)[0], len(fm.group(1))), pending or found
            pending = False
            continue
        else:
            if found and not bare:
                pending = True
                continue
            exempt = pending or found
            pending = False if line.strip() else pending
        if exempt or not HANDOFF_CMD.search(line):
            continue
        if line.lstrip().startswith("|"):
            for m in HANDOFF_CMD.finditer(line):
                if not TABLE_MARK.match(line, m.end()):
                    error(path, "table row names a hand-off command ('%s') without the marker '(user runs)' right after it: "
                                "the agent never runs it, the user does" % m.group(0), n)
        elif not HANDOFF_OK.search(line):
            error(path, "names a hand-off command (module deploy / move / redeploy, apps web deploy) without saying the user runs it "
                        "and the agent never does: add 'the user runs it, never the agent' to the line, or '(user runs)' to a table row, "
                        "or mark a 'do not run' example with <!-- never-run -->", n)
        for m in AGENT_RUN.finditer(line):
            if not AGENT_RUN_NEG.search(line[:m.start()]):
                error(path, "tells the agent to run a hand-off command ('%s'): the agent shows it and the user runs it" % m.group(0), n)



# Deploy-like commands the skill must hand to the user and never run itself (owner's rule OD-1).
HANDOFF_COMMANDS = ["module deploy", "module move", "module redeploy", "apps web deploy"]
# The other outward commands: the confirm section must still name them, with an explicit yes.
CONFIRM_COMMANDS = ["module rename", "uninstall", "deleting"]


def section(lines, heading_re):
    """The lines under the first '## ' heading that matches heading_re, up to the next '## ' heading."""
    out = []
    inside = False
    fence = False
    for line in lines:
        if FENCE_RE.match(line):
            fence = not fence
        m = re.match(r"^##\s+(.*)$", line) if not fence else None
        if m:
            if inside:
                break
            inside = bool(re.search(heading_re, m.group(1), re.I))
            continue
        if inside:
            out.append(line)
    return out


def check_cli_first(skill_md, body, first):
    """CLI first: the skill hands exact usage to the CLI, maps tasks to command names, and gates outward commands."""
    text = "\n".join(body)
    if not re.search(r"`mirrorstack --help`", text):
        error(skill_md, "SKILL.md must tell the agent to run `mirrorstack --help` (the CLI, not the skill, is the source of truth for usage)")
    if not re.search(r"`mirrorstack <command> --help`", text):
        error(skill_md, "SKILL.md must tell the agent to run `mirrorstack <command> --help` for a command's exact usage")
    has_map = False
    for i, line in enumerate(body):
        if re.match(r"^\|[^|]*\|[^|]*\bcommand\b[^|]*\|\s*$", line, re.I) and i + 1 < len(body) and re.match(r"^\|\s*:?-+", body[i + 1]):
            has_map = True
    if not has_map:
        error(skill_md, "SKILL.md must carry a task -> command table (a header row with a 'Command' column): one line per task, command name only")
    gate = section(body, r"outward|irreversible")
    if not gate:
        error(skill_md, "SKILL.md needs a '## Before anything outward or irreversible' section that lists the hand-off and the confirm-with-yes commands")
    else:
        gtext = "\n".join(gate)
        for name in HANDOFF_COMMANDS + CONFIRM_COMMANDS:
            if name not in gtext:
                error(skill_md, "the 'Before anything outward or irreversible' section must name '%s'" % name)
        if not re.search(r"explicit yes", gtext, re.I):
            error(skill_md, "the 'Before anything outward or irreversible' section must say the user gives an explicit yes")
        if not (re.search(r"never run", gtext, re.I) and re.search(r"\bhand\b", gtext, re.I)):
            error(skill_md, "the 'Before anything outward or irreversible' section must say the agent never runs the hand-off commands (%s) and hands them to the user"
                  % ", ".join(HANDOFF_COMMANDS))


def check_skill(skill_dir):
    name = os.path.basename(skill_dir)
    skill_md = check_tree(skill_dir)
    if not os.path.isfile(skill_md):
        error(skill_dir, "missing SKILL.md")
        return
    text = read(skill_md)
    data, body, first = parse_frontmatter(skill_md, text)
    if data is None:
        return
    for key in data:
        if key not in ALLOWED_KEYS:
            error(skill_md, "frontmatter key '%s' is not allowed (allowed: %s)" % (key, ", ".join(sorted(ALLOWED_KEYS))))
    nm = data.get("name")
    if not isinstance(nm, str) or not nm:
        error(skill_md, "frontmatter 'name' is required")
    else:
        if nm != name:
            error(skill_md, "name '%s' must equal its directory name '%s'" % (nm, name))
        if len(nm) > 64 or not NAME_RE.match(nm):
            error(skill_md, "name '%s' must be 1-64 chars of lowercase letters, digits and single hyphens (no leading, trailing or double hyphen)" % nm)
        if not nm.startswith(PREFIX):
            error(skill_md, "name '%s' must start with '%s' (flat skill namespaces would collide)" % (nm, PREFIX))
    desc = data.get("description")
    if not isinstance(desc, str) or not desc.strip():
        error(skill_md, "frontmatter 'description' is required (what the skill does and when to use it)")
    else:
        if len(desc) > MAX_DESCRIPTION:
            error(skill_md, "description is %d chars; the limit is %d" % (len(desc), MAX_DESCRIPTION))
        if not re.search(r"\buse\b[^.]*\b(when|if)\b", desc, re.I):
            warn(skill_md, "description should say when to use the skill ('Use when ...')")
        if re.match(r"^(i|you|we)\b", desc.strip(), re.I):
            warn(skill_md, "write the description in the third person")
    comp = data.get("compatibility")
    if comp is not None and (not isinstance(comp, str) or len(comp) > MAX_COMPATIBILITY):
        error(skill_md, "compatibility must be a string of at most %d chars" % MAX_COMPATIBILITY)
    meta = data.get("metadata")
    if meta is not None and not isinstance(meta, dict):
        error(skill_md, "metadata must be a map of string keys to string values")
    lic = data.get("license")
    if lic is not None and not isinstance(lic, str):
        error(skill_md, "license must be a string")
    elif lic and not any(os.path.isfile(os.path.join(ROOT, n)) for n in ("LICENSE", "LICENSE.md", "LICENSE.txt")):
        error(skill_md, "license '%s' is declared but the repository has no LICENSE file (the license is to be announced): "
                        "drop the license line until the LICENSE file is added" % lic)
    tools = data.get("allowed-tools")
    if tools is not None:
        if not isinstance(tools, str):
            error(skill_md, "allowed-tools must be a space-separated string")
        elif RISKY_ALLOWED.search(tools):
            error(skill_md, "allowed-tools may pre-approve read-only commands only (found '%s'): a release, move, rename, "
                            "register, init, tunnel or blanket Bash entry would skip the host's permission prompt" % tools)
    dmi = data.get("disable-model-invocation")
    if name in USER_INVOKE_ONLY and str(dmi).lower() != "true":
        error(skill_md, "%s must set 'disable-model-invocation: true' (the user alone starts it)" % name)
    if dmi is not None and str(dmi).lower() not in ("true", "false"):
        error(skill_md, "disable-model-invocation must be true or false")

    if len(body) >= MAX_BODY_LINES:
        error(skill_md, "body is %d lines; keep it under %d (move detail into references/)" % (len(body), MAX_BODY_LINES))
    if not "".join(body).strip():
        error(skill_md, "the body is empty")
    if re.search(r"!`", text) or any(re.match(r"^\s*(`{3,}|~{3,})\s*!", ln) for ln in body):
        error(skill_md, "no shell injection (!`...`): an org policy may disable it and it hides what runs")

    check_links(skill_md, text, skill_dir, True)
    for m in PATHISH_RE.finditer(text):
        if not os.path.exists(os.path.join(skill_dir, m.group(1))):
            error(skill_md, "mentions '%s' but that file does not exist" % m.group(1))
    check_safety(skill_md, body, first)
    check_tier_x(skill_md, body, first)
    check_handoff(skill_md, body, first)
    if name == "mirrorstack-module":
        check_cli_first(skill_md, body, first)
    SKILL_META[name] = meta if isinstance(meta, dict) else {}

    combined = text
    refdir = os.path.join(skill_dir, "references")
    if os.path.isdir(refdir):
        for ref in sorted(os.listdir(refdir)):
            rp = os.path.join(refdir, ref)
            if os.path.isdir(rp):
                continue
            if not ref.endswith(".md"):
                warn(rp, "reference files should be markdown")
                continue
            rtext = read(rp)
            combined += "\n" + rtext
            rlines = rtext.split("\n")
            check_toc(rp, rlines)
            check_links(rp, rtext, skill_dir, False)
            check_safety(rp, rlines)
            check_tier_x(rp, rlines)
            check_handoff(rp, rlines)
    # Heuristic: a skill that names an outward or irreversible command should say it asks first.
    names_outward = any(ASK_FIRST.search(t) for _, t, m in iter_segments(body) if "never-run" not in m)
    if names_outward and not re.search(r"confirm", combined, re.I):
        warn(skill_md, "names a command that changes something outside the checkout (release, move, rename, register, "
                       "init, tunnel, share) but never says the user must confirm it first")


# ---------------------------------------------------------------- repository-level checks
def load_json(path):
    try:
        return json.loads(read(path))
    except FileNotFoundError:
        error(path, "missing file")
    except ValueError as exc:
        error(path, "not valid JSON: %s" % exc)
    return None


def check_manifests():
    mp = os.path.join(ROOT, ".claude-plugin", "marketplace.json")
    pp = os.path.join(ROOT, ".claude-plugin", "plugin.json")
    market = load_json(mp)
    plugin = load_json(pp)
    if isinstance(plugin, dict):
        pname = plugin.get("name")
        if not isinstance(pname, str) or not KEBAB_RE.match(pname) or re.match(r"^(claude|anthropic)", pname):
            error(pp, "name must be kebab-case and must not start with claude- or anthropic-")
        ver = plugin.get("version")
        if not isinstance(ver, str) or not SEMVER_RE.match(ver):
            error(pp, "version must be a SemVer string such as 0.1.0 (it lives only here)")
        for key in ("homepage", "repository"):
            if key in plugin and not re.match(r"^https?://\S+$", str(plugin[key])):
                error(pp, "%s must be an http(s) URL (a placeholder makes the plugin fail to load)" % key)
        if "skills" in plugin:
            error(pp, "do not set 'skills': the default skills/ directory already holds all of them")
        changelog = os.path.join(ROOT, "CHANGELOG.md")
        if os.path.exists(changelog) and isinstance(ver, str):
            if not re.search(r"^##\s+%s\b" % re.escape(ver), read(changelog), re.M):
                warn(changelog, "no '## %s' heading for the plugin version" % ver)
    if isinstance(market, dict):
        mname = market.get("name")
        if not isinstance(mname, str) or not KEBAB_RE.match(mname) or mname in RESERVED_MARKETPLACE or re.match(r"^(claude|anthropic)", mname):
            error(mp, "marketplace name must be kebab-case and not a reserved or Anthropic-looking name")
        if not isinstance(market.get("owner"), dict) or not market["owner"].get("name"):
            error(mp, "owner.name is required")
        entries = market.get("plugins")
        if not isinstance(entries, list) or not entries:
            error(mp, "plugins must be a non-empty list")
        else:
            for entry in entries:
                if not isinstance(entry, dict) or not entry.get("name") or not entry.get("source"):
                    error(mp, "every plugin entry needs name and source")
                    continue
                if not str(entry["source"]).startswith("./"):
                    error(mp, "a relative source must start with ./")
                if isinstance(plugin, dict) and entry["name"] != plugin.get("name"):
                    error(mp, "entry name '%s' must equal plugin.json name '%s' (the install fails otherwise)" % (entry["name"], plugin.get("name")))
                if "version" in entry:
                    error(mp, "do not set a version on the marketplace entry: plugin.json is the only place")
    load_json(os.path.join(ROOT, "compat.json"))
    sources = load_json(os.path.join(ROOT, "sources.json"))
    if isinstance(sources, dict) and set(sources) != set(EXPECTED_SKILLS):
        error(os.path.join(ROOT, "sources.json"), "keys must be exactly the skills (difference: %s)" % sorted(set(sources) ^ set(EXPECTED_SKILLS)))
    for forbidden in ("hooks", ".mcp.json", "bin", "CLAUDE.md"):
        if os.path.exists(os.path.join(ROOT, forbidden)):
            error(os.path.join(ROOT, forbidden), "the plugin is markdown only: no %s at the repository root" % forbidden)



TEXT_EXT = (".md", ".json", ".yml", ".yaml", ".sh", ".txt")


def check_retired_names():
    """None of the retired skill names may appear in any text file (README, CONTRIBUTING, manifests, skills)."""
    me = os.path.join("scripts", "validate-skills.sh")
    for dirpath, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in (".git", "node_modules")]
        for f in sorted(files):
            full = os.path.join(dirpath, f)
            r = rel(full)
            if not f.endswith(TEXT_EXT) or r == me or r == "CHANGELOG.md":
                continue
            for n, line in enumerate(read(full).split("\n"), 1):
                for name in RETIRED_SKILLS:
                    if re.search(r"(?<![\w-])%s(?![\w-])" % re.escape(name), line):
                        error(full, "names the retired skill '%s': this repository ships only %s" % (name, ", ".join(EXPECTED_SKILLS)), n)


def check_versions():
    """metadata.version equals the plugin version; tested-cli and tested-sdk equal compat.json."""
    pp = os.path.join(ROOT, ".claude-plugin", "plugin.json")
    cp = os.path.join(ROOT, "compat.json")
    try:
        plugin = json.loads(read(pp))
        compat = json.loads(read(cp))
    except (OSError, ValueError):
        return  # load_json already reported it
    for name, meta in sorted(SKILL_META.items()):
        path = os.path.join(SKILLS_DIR, name, "SKILL.md")
        if isinstance(plugin, dict) and meta.get("version") != plugin.get("version"):
            error(path, "metadata.version '%s' must equal the plugin version '%s' in .claude-plugin/plugin.json"
                  % (meta.get("version"), plugin.get("version")))
        if isinstance(compat, dict):
            want_cli = (compat.get("cli") or {}).get("version")
            want_sdk = (compat.get("sdk") or {}).get("tag")
            if meta.get("tested-cli") != want_cli:
                error(path, "metadata.tested-cli '%s' must equal cli.version '%s' in compat.json" % (meta.get("tested-cli"), want_cli))
            if meta.get("tested-sdk") != want_sdk:
                error(path, "metadata.tested-sdk '%s' must equal sdk.tag '%s' in compat.json" % (meta.get("tested-sdk"), want_sdk))


def check_repo():
    if not os.path.isdir(SKILLS_DIR):
        error(SKILLS_DIR, "skills/ directory is missing")
        return
    present = sorted(d for d in os.listdir(SKILLS_DIR) if os.path.isdir(os.path.join(SKILLS_DIR, d)) and not d.startswith("."))
    for missing in sorted(set(EXPECTED_SKILLS) - set(present)):
        error(os.path.join(SKILLS_DIR, missing), "expected skill is missing")
    for extra in sorted(set(present) - set(EXPECTED_SKILLS)):
        error(os.path.join(SKILLS_DIR, extra), "unexpected skill: add it to EXPECTED_SKILLS in scripts/validate-skills.sh, to sources.json and to the README table")
    for d in present:
        check_skill(os.path.join(SKILLS_DIR, d))
    readme = os.path.join(ROOT, "README.md")
    if os.path.exists(readme):
        rtext = read(readme)
        for s in EXPECTED_SKILLS:
            if s not in rtext:
                error(readme, "README does not list the skill %s" % s)
    else:
        error(readme, "missing README.md")
    check_manifests()
    check_versions()
    check_retired_names()


check_repo()
print("validate-skills: %d error(s), %d warning(s)" % (errors, warnings))
sys.exit(1 if errors else 0)
PYEOF
