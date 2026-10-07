#!/usr/bin/env bash
# Every `mirrorstack <subcommand> [flags]` and every `ms.<Symbol>` / `roles.<Symbol>` that a skill mentions in a
# code span or a code block must exist in the PUBLIC sources:
#   https://github.com/mirrorstack-ai/mirrorstack-cli      (subcommands and flags, read from the clap definitions)
#   https://github.com/mirrorstack-ai/app-module-sdk       (exported identifiers of the root package and roles/)
# Needs bash, git (only when cloning) and python3.
#
# The CLI is the source of truth for commands (the skill says "run `mirrorstack --help`"), so this check also keeps
# the skill from becoming a second copy of it:
#   - the task -> command table (a table whose header cell starts with "Command") names commands without the
#     `mirrorstack` prefix; each code span in that column must resolve in the CLI's command tree
#   - a skill must not carry a flag table: three or more consecutive table rows or list items that each start with
#     a flag in a code span, a line naming four or more different --flags, or text shaped like clap's --help output
#     (a `Usage: mirrorstack` line, or two or more option rows such as `  -d, --dir <DIR>   text`) fail the check
#     (a reviewed rule that names one or two flags in a sentence is fine)
#
# Usage: scripts/check-cli-refs.sh [CLI_SRC_DIR [SDK_SRC_DIR]]
#   no argument   shallow-clones both repositories at their default branch into a temp dir (what CI does)
#   a path        reads that checkout instead (no network); give both, or the missing one is cloned
#   CLI_REPO_URL / SDK_REPO_URL override the clone URLs.
#
# A skill can say a command or symbol is gone, on purpose, with a marker on the line (or alone on the line above
# a code block):
#   <!-- cli-absent -->  every mirrorstack command in this line or block must NOT exist (fails the day it appears,
#                        so the skill is updated), e.g. there is no `mirrorstack module publish`
#   <!-- sdk-absent -->  the line says an ms.X / roles.X is gone or unusable (removed, Deprecated, NOT AVAILABLE).
#                        At least one symbol on the line must really be absent or marked Deprecated / NOT AVAILABLE in
#                        the SDK; the other symbols on the line (the replacement) may be live.
#                        A bare lowercase word in a code span on that line (`publish`, `install`) must not be a
#                        top-level command, nor a direct subcommand of `module` or `apps`.
# Without a marker, a line in do-not-use.md, or a line that says in words that something is gone ("does not exist",
# "removed", "unavailable", "deprecated", "there is no"), is not judged: it may name things that are gone next to gotchas about
# live ones. The marker is the strict form that fails the day the thing comes back.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v python3 >/dev/null 2>&1 || { echo "::error::python3 is required"; exit 2; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
CLI_DIR=${1:-}
SDK_DIR=${2:-}
if [ -z "$CLI_DIR" ]; then
  git clone --depth 1 --quiet "${CLI_REPO_URL:-https://github.com/mirrorstack-ai/mirrorstack-cli}" "$TMP/cli"
  CLI_DIR=$TMP/cli
fi
if [ -z "$SDK_DIR" ]; then
  git clone --depth 1 --quiet "${SDK_REPO_URL:-https://github.com/mirrorstack-ai/app-module-sdk}" "$TMP/sdk"
  SDK_DIR=$TMP/sdk
fi
[ -d "$CLI_DIR/src/commands" ] || { echo "::error::$CLI_DIR has no src/commands (is it the mirrorstack-cli checkout?)"; exit 2; }
[ -f "$SDK_DIR/mirrorstack.go" ] || { echo "::error::$SDK_DIR has no mirrorstack.go (is it the app-module-sdk checkout?)"; exit 2; }

python3 - "$CLI_DIR" "$SDK_DIR" <<'PYEOF'
import glob
import os
import re
import sys

CLI_DIR, SDK_DIR = sys.argv[1], sys.argv[2]
ROOT = os.environ.get("SKILLS_REPO_ROOT") or os.getcwd()
SKILLS = os.path.join(ROOT, "skills")

errors = 0
warnings = 0


def rel(path):
    return os.path.relpath(path, ROOT)


def error(path, msg, line=None):
    global errors
    errors += 1
    print("::error file=%s%s::%s" % (rel(path), ",line=%d" % line if line else "", msg))


def warn(path, msg, line=None):
    global warnings
    warnings += 1
    print("::warning file=%s%s::%s" % (rel(path), ",line=%d" % line if line else "", msg))


def fatal(msg):
    print("::error::%s" % msg)
    sys.exit(2)


def read(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()


# ======================================================================== CLI model (clap derive, read as text)
class Struct(object):
    def __init__(self, name, path):
        self.name = name
        self.path = path
        self.longs = set()
        self.shorts = set()
        self.subcommand = None   # enum name
        self.flatten = []        # struct names


class Variant(object):
    def __init__(self, name):
        self.name = name         # command word
        self.aliases = set()
        self.hidden = False
        self.payload = None      # type path text, or None
        self.inline = False


class Node(object):
    def __init__(self, name):
        self.name = name
        self.longs = set()
        self.shorts = set()
        self.subs = {}           # word -> Node (aliases map to the same Node)
        self.permissive = False  # args struct could not be resolved: do not judge flags
        self.root = False

    def accepts(self, flag):
        if self.permissive:
            return True
        if flag.startswith("--"):
            return flag in self.longs or flag == "--help" or (self.root and flag == "--version")
        return flag[1:] in self.shorts or flag == "-h" or (self.root and flag == "-V")


STRUCT_RE = re.compile(r"^(?:pub(?:\([^)]*\))?\s+)?struct\s+(\w+)\s*(?:\{\}|\{(.*?)^\})", re.M | re.S)
ENUM_RE = re.compile(r"^(?:pub(?:\([^)]*\))?\s+)?enum\s+(\w+)\s*\{(.*?)^\}", re.M | re.S)
FIELD_RE = re.compile(r"^\s*(?:pub(?:\([^)]*\))?\s+)?(\w+)\s*:\s*([^,]+?),?\s*$")
VARIANT_RE = re.compile(r"^\s*([A-Z][A-Za-z0-9]*)\b\s*(.*)$")

STRUCTS = {}   # name -> [Struct]
ENUMS = {}     # name -> [(path, [Variant])]


def decls(body_lines):
    """Yield (attribute texts, declaration line); doc comments are dropped, multi-line attributes joined."""
    attrs = []
    buf = None
    depth = 0
    for line in body_lines:
        st = line.strip()
        if buf is not None:
            buf += " " + st
            depth += st.count("[") - st.count("]")
            if depth <= 0:
                attrs.append(buf)
                buf = None
            continue
        if not st or st.startswith("//"):
            continue
        if st.startswith("#["):
            depth = st.count("[") - st.count("]")
            if depth > 0:
                buf = st
            else:
                attrs.append(st)
            continue
        yield attrs, line
        attrs = []


def kebab(name):
    return re.sub(r"(?<=[a-z0-9])([A-Z])", r"-\1", name).lower()


def last_segments(type_path):
    t = type_path.strip()
    m = re.match(r"^Option<(.+)>$", t)
    if m:
        t = m.group(1)
    segs = [s for s in t.split("::") if s]
    return segs[-1], (segs[-2] if len(segs) > 1 and segs[-2] not in ("super", "crate", "self") else None)


def parse_struct(path, name, body):
    st = Struct(name, path)
    for attrs, line in decls((body or "").split("\n")):
        m = FIELD_RE.match(line)
        if not m:
            continue
        fname, ftype = m.group(1), m.group(2)
        text = " ".join(attrs)
        if re.search(r"#\[command\([^\]]*\bsubcommand\b", text):
            st.subcommand = last_segments(ftype)[0]
            continue
        if re.search(r"#\[command\([^\]]*\bflatten\b", text):
            st.flatten.append(last_segments(ftype)[0])
            continue
        arg = " ".join(re.findall(r"#\[arg\((.*)\)\]", text))
        if not arg:
            continue  # positional
        if re.search(r"\blong\b", arg):
            lm = re.search(r'\blong\s*=\s*"([^"]+)"', arg)
            st.longs.add("--" + (lm.group(1) if lm else fname.replace("_", "-")))
        if re.search(r"\bshort\b", arg):
            sm = re.search(r"\bshort\s*=\s*'(.)'", arg)
            st.shorts.add(sm.group(1) if sm else fname[0])
    return st


def parse_enum(body):
    variants = []
    for attrs, line in decls(body.split("\n")):
        m = VARIANT_RE.match(line)
        if not m:
            continue
        v = Variant(m.group(1))
        text = " ".join(attrs)
        nm = re.search(r'\bname\s*=\s*"([^"]+)"', text)
        v_name = nm.group(1) if nm else kebab(m.group(1))
        v.name = v_name
        for am in re.finditer(r'\b(?:visible_)?alias\s*=\s*"([^"]+)"', text):
            v.aliases.add(am.group(1))
        v.hidden = bool(re.search(r"\bhide\s*=\s*true\b", text))
        rest = m.group(2).strip()
        if rest.startswith("("):
            v.payload = rest[1:rest.find(")")] if ")" in rest else rest[1:]
        elif rest.startswith("{"):
            v.inline = True
        variants.append(v)
    return variants


def load_cli():
    base = os.path.join(CLI_DIR, "src")
    for dirpath, _, files in os.walk(base):
        for f in sorted(files):
            if not f.endswith(".rs"):
                continue
            full = os.path.join(dirpath, f)
            path = os.path.relpath(full, CLI_DIR).replace(os.sep, "/")
            text = read(full)
            for m in STRUCT_RE.finditer(text):
                STRUCTS.setdefault(m.group(1), []).append(parse_struct(path, m.group(1), m.group(2)))
            for m in ENUM_RE.finditer(text):
                if "derive(" in text[max(0, m.start() - 200):m.start()] and "Subcommand" in text[max(0, m.start() - 200):m.start()]:
                    ENUMS.setdefault(m.group(1), []).append((path, parse_enum(m.group(2))))


def find_struct(type_path, enum_path):
    name, hint = last_segments(type_path)
    cands = STRUCTS.get(name, [])
    if hint:
        for c in cands:
            if c.path.endswith("/%s.rs" % hint) or c.path.endswith("/%s/mod.rs" % hint):
                return c
    for c in cands:
        if c.path == enum_path:
            return c
    return cands[0] if len(cands) == 1 else None


def build_from_struct(node, st, seen):
    node.longs |= st.longs
    node.shorts |= st.shorts
    for fl in st.flatten:
        for sub in STRUCTS.get(fl, [])[:1]:
            build_from_struct(node, sub, seen)
    if st.subcommand:
        build_from_enum(node, st.subcommand, st.path, seen)


def build_from_enum(node, enum_name, near_path, seen):
    entries = ENUMS.get(enum_name, [])
    if not entries:
        fatal("cannot find the clap enum '%s' in %s: the CLI source layout changed, update scripts/check-cli-refs.sh" % (enum_name, CLI_DIR))
    entry = next((e for e in entries if e[0] == near_path), entries[0])
    epath, variants = entry
    if enum_name in seen:
        return
    for v in variants:
        child = Node(v.name)
        if v.payload:
            st = find_struct(v.payload, epath)
            if st is None:
                child.permissive = True
                warn(os.path.join(CLI_DIR, epath), "cannot resolve the args struct '%s' of '%s': its flags are not checked" % (v.payload, v.name))
            else:
                build_from_struct(child, st, seen | {enum_name})
        elif not v.inline:
            pass
        node.subs[v.name] = child
        for a in v.aliases:
            node.subs[a] = child
    node.subs["help"] = Node("help")


def build_cli():
    load_cli()
    root = Node("mirrorstack")
    root.root = True
    path = "src/commands/mod.rs"
    if "Command" not in ENUMS:
        fatal("cannot find the clap enum 'Command' in %s/src/commands/mod.rs: the CLI source layout changed, update scripts/check-cli-refs.sh" % CLI_DIR)
    build_from_enum(root, "Command", path, set())
    return root


# ======================================================================== SDK model
def go_symbols(directory):
    """Exported top-level identifiers of the Go files in directory -> True when the doc comment says it is unusable."""
    out = {}
    for f in sorted(glob.glob(os.path.join(directory, "*.go"))):
        if f.endswith("_test.go"):
            continue
        group = False
        comment = []
        for line in read(f).split("\n"):
            st = line.strip()
            if st.startswith("//"):
                comment.append(st)
                continue
            dep = bool(re.search(r"deprecated|not available", " ".join(comment), re.I))
            if group:
                if line.startswith(")"):
                    group = False
                else:
                    m = re.match(r"^\t([A-Z]\w*)\b", line)
                    if m:
                        out.setdefault(m.group(1), dep)
            else:
                m = re.match(r"^func\s+([A-Z]\w*)\b", line) or re.match(r"^(?:type|var|const)\s+([A-Z]\w*)\b", line)
                if m:
                    out[m.group(1)] = dep
                elif re.match(r"^(?:var|const|type)\s*\($", line):
                    group = True
            comment = []
    return out


# ======================================================================== markdown references
MARK_RE = re.compile(r"<!--\s*(cli-absent|sdk-absent)\s*-->")
FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")
SPAN_RE = re.compile(r"(?<!`)`([^`\n]+)`(?!`)")
CMD_RE = re.compile(r"(?<![\w./@:~$-])mirrorstack(?![\w@:-]|\.\w)")
SYM_RE = re.compile(r"(?<![\w./-])(ms|roles)\.([A-Z]\w*)")
STOP = {"|", "||", "&&", ";", ">", ">>", "<", "&", "2>&1"}
# A line that says in words that something does not exist is read like an explicit marker, but leniently.
GONE_RE = re.compile(r"does not exist|do not exist|doesn't exist|no longer exist|never existed|there is no |"
                     r"\bremoved\b|not available|unavailable|deprecated|unusable|do not use|don't use|never use|no such ", re.I)


def iter_segments(lines):
    fence = None
    fence_marks = set()
    pending = set()
    for n, line in enumerate(lines, 1):
        found = set(MARK_RE.findall(line))
        bare = MARK_RE.sub("", line).strip()
        if fence:
            if re.match(r"^\s*%s{%d,}\s*$" % (re.escape(fence[0]), fence[1]), line):
                fence, fence_marks = None, set()
                continue
            yield n, line, fence_marks | found, line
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
            yield n, sp.group(1), marks, line


def resolve(tokens, root):
    """Walk the tokens of one invocation down the command tree; return (problems, command path words)."""
    node = root
    path = ["mirrorstack"]
    problems = []
    for tok in tokens:
        if tok in STOP or tok.startswith(("#", ">", "|")):
            break
        t = tok.strip("`\"',;()")
        if not t:
            continue
        if t.startswith("-"):
            if t == "--":
                break
            flag = t.split("=")[0]
            if flag.startswith("--"):
                if not re.fullmatch(r"--[A-Za-z][A-Za-z0-9-]*", flag):
                    break
                if not node.accepts(flag):
                    problems.append("`%s` has no flag %s" % (" ".join(path), flag))
            elif re.fullmatch(r"-[A-Za-z]+", flag):
                for ch in flag[1:]:
                    if not node.accepts("-" + ch):
                        problems.append("`%s` has no flag -%s" % (" ".join(path), ch))
            continue
        if node.subs:
            if t == "help":
                break
            if t in node.subs:
                node = node.subs[t]
                path.append(t)
                continue
            if re.fullmatch(r"[a-z][a-z0-9_-]*", t):
                problems.append("`%s` has no subcommand '%s'" % (" ".join(path), t))
            break
    return problems, path



# ======================================================================== the skill must not copy --help
FLAG_LEAD_RE = re.compile(r"^`-{1,2}[A-Za-z][\w-]*")
CLAP_ROW_RE = re.compile(r"^\s{1,4}(?:-[A-Za-z],\s+)?--[a-z][a-z0-9-]*(?:[ =]<[A-Za-z_|-]+>)?\s{2,}\S")
USAGE_RE = re.compile(r"^\s*Usage:\s+mirrorstack\b", re.I)
LONG_FLAG_RE = re.compile(r"(?<![\w-])--[a-z][a-z0-9-]*")
SEPARATOR_RE = re.compile(r"^\s*\|[\s:|-]+\|?\s*$")
MAX_FLAGS_PER_LINE = 3
MAX_FLAG_RUN = 2


def split_row(line):
    return [c.strip() for c in line.strip().strip("|").split("|")]


def lead_of(line):
    """The first cell of a table row, or the text after a list marker; None for any other line."""
    st = line.strip()
    if st.startswith("|"):
        cells = split_row(st)
        return cells[0] if cells else ""
    m = re.match(r"^(?:[-*+]|\d+[.)])\s+(.*)$", st)
    return m.group(1) if m else None


def check_flag_copy(path, lines):
    """Fail on text that looks copied from `mirrorstack ... --help`: the CLI prints that, the skill must not."""
    clap_rows = []
    run = 0
    run_reported = False
    for n, line in enumerate(lines, 1):
        if USAGE_RE.match(line):
            error(path, "looks like pasted `--help` output (a 'Usage: mirrorstack' line): the CLI prints its own usage, "
                        "tell the agent to run `mirrorstack <command> --help` instead", n)
        if CLAP_ROW_RE.match(line):
            clap_rows.append(n)
        flags = set(LONG_FLAG_RE.findall(line)) - {"--help"}
        if len(flags) > MAX_FLAGS_PER_LINE:
            error(path, "names %d different flags in one line (%s): that restates `--help`; name only the flag a rule is about"
                  % (len(flags), ", ".join(sorted(flags))), n)
        if SEPARATOR_RE.match(line):
            continue
        lead = lead_of(line)
        if lead is not None and FLAG_LEAD_RE.match(lead):
            run += 1
            if run > MAX_FLAG_RUN and not run_reported:
                error(path, "a flag table or flag list (%d or more rows that each start with a flag): that is `--help` copied "
                            "into the skill. Delete it and tell the agent to run `mirrorstack <command> --help`" % (MAX_FLAG_RUN + 1), n)
                run_reported = True
        else:
            run = 0
            run_reported = False
    if len(clap_rows) >= 2:
        error(path, "looks like pasted `--help` output (option rows such as '  -d, --dir <DIR>   text'): "
                    "tell the agent to run `mirrorstack <command> --help` instead", clap_rows[0])


def fenced_lines(lines):
    out = set()
    fence = None
    for i, line in enumerate(lines):
        fm = FENCE_RE.match(line)
        if fence:
            out.add(i)
            if fm and fm.group(1)[0] == fence[0] and len(fm.group(1)) >= fence[1] and not line.strip().strip("`~"):
                fence = None
        elif fm:
            fence = (fm.group(1)[0], len(fm.group(1)))
            out.add(i)
    return out


def check_command_map(path, lines, root):
    """Tables whose header cell starts with 'Command' are task -> command maps: every code span there must be a command."""
    fenced = fenced_lines(lines)
    count = 0
    i = 0
    while i < len(lines) - 1:
        if i in fenced or not lines[i].lstrip().startswith("|") or not SEPARATOR_RE.match(lines[i + 1]):
            i += 1
            continue
        header = split_row(lines[i])
        col = next((k for k, c in enumerate(header) if re.match(r"^commands?\b", c, re.I)), None)
        j = i + 2
        while j < len(lines) and j not in fenced and lines[j].lstrip().startswith("|"):
            row = split_row(lines[j])
            if col is not None and col < len(row):
                for sp in SPAN_RE.finditer(row[col]):
                    tokens = sp.group(1).split()
                    if tokens and tokens[0] == "mirrorstack":
                        tokens = tokens[1:]
                    if not tokens or tokens[0].startswith("-"):
                        continue
                    count += 1
                    problems, _ = resolve(tokens, root)
                    for pr in problems:
                        error(path, "task -> command table names something that is not in the CLI: %s" % pr, j + 1)
            j += 1
        i = j
    return count


def top_level_or_module_command(word, root):
    for node in (root, root.subs.get("module"), root.subs.get("apps")):
        if node is not None and word != "help" and word in node.subs:
            return True
    return False


def main():
    root_cmd = build_cli()
    ms_syms = go_symbols(SDK_DIR)
    roles_syms = go_symbols(os.path.join(SDK_DIR, "roles"))
    tables = {"ms": ms_syms, "roles": roles_syms}

    files = []
    for dirpath, _, names in os.walk(SKILLS):
        for n in sorted(names):
            if n.endswith(".md"):
                files.append(os.path.join(dirpath, n))
    files.sort()

    n_cmd = n_sym = n_map = 0
    for path in files:
        negative_file = os.path.basename(path) == "do-not-use.md"
        per_line = {}   # line number -> (marks, [(pkg, symbol)], raw line)
        cli_lines = {}  # line number -> (marks, [(problems, command words)], raw line)
        absent_words = {}  # line number -> bare words in code spans on a cli-absent line
        lines = read(path).split("\n")
        check_flag_copy(path, lines)
        n_map += check_command_map(path, lines, root_cmd)
        for lineno, text, marks, raw in iter_segments(lines):
            if "cli-absent" in marks and re.fullmatch(r"[a-z][a-z-]*", text):
                absent_words.setdefault(lineno, []).append(text)
            for cm in CMD_RE.finditer(text):
                n_cmd += 1
                problems, words = resolve(text[cm.end():].split(), root_cmd)
                cli_lines.setdefault(lineno, (marks, [], raw))[1].append((problems, words))
            for sm in SYM_RE.finditer(text):
                n_sym += 1
                per_line.setdefault(lineno, (marks, [], raw))[1].append((sm.group(1), sm.group(2)))
        for lineno, (marks, refs, raw) in sorted(cli_lines.items()):
            if "cli-absent" in marks:
                for problems, words in refs:
                    if not problems:
                        error(path, "marked cli-absent, but `%s` exists in the CLI now: update the skill" % " ".join(words), lineno)
            elif GONE_RE.search(raw):
                continue  # the line says in words that something is gone: it may name commands that do not exist
            else:
                for problems, _ in refs:
                    for pr in problems:
                        error(path, "not in the CLI source: %s" % pr, lineno)
        for lineno, words in sorted(absent_words.items()):
            for w in words:
                if top_level_or_module_command(w, root_cmd):
                    error(path, "marked cli-absent, but `%s` is a command in the CLI now: update the skill" % w, lineno)
        for lineno, (marks, syms, raw) in sorted(per_line.items()):
            if "sdk-absent" in marks or negative_file or GONE_RE.search(raw):
                # A line that says something is gone: at least one of its symbols must really be gone (absent or
                # Deprecated / NOT AVAILABLE). The others may be the replacement or a gotcha and may be live.
                # Only the explicit marker is strict; a file named do-not-use.md and lines that say "does not exist" in
                # words may also hold gotchas that name live symbols, so they are not judged.
                gone = [s for s in syms if s[1] not in tables[s[0]] or tables[s[0]][s[1]]]
                if "sdk-absent" in marks and not gone:
                    error(path, "marked sdk-absent, but every symbol on this line (%s) is exported by the SDK and live: "
                                "the skill is stale" % ", ".join("%s.%s" % s for s in syms), lineno)
                continue
            for pkg, sym in syms:
                table = tables[pkg]
                if sym not in table:
                    error(path, "%s.%s does not exist in app-module-sdk" % (pkg, sym), lineno)
                elif table[sym]:
                    warn(path, "%s.%s is deprecated or not available in the SDK; name it in do-not-use.md instead of recommending it" % (pkg, sym), lineno)
    print("check-cli-refs: %d command mention(s), %d task-map command(s), %d SDK symbol mention(s) in %d file(s); "
          "%d error(s), %d warning(s)" % (n_cmd, n_map, n_sym, len(files), errors, warnings))
    return 1 if errors else 0


sys.exit(main())
PYEOF
