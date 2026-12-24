#!/usr/bin/env bash
# scaffold.sh — bootstrap a new project with the standard setup
# (beads + uv + CLAUDE.md/AGENTS.md + CI). Non-destructive by default.
#
# Usage:
#   scaffold.sh <target-dir> [options]
#   scaffold.sh <existing-repo> --attribution-guard-only [--dry-run]
#
# Options:
#   --name NAME        Project name (default: basename of target dir)
#   --profile P        data | python | minimal  (default: data)
#   --python X.Y       Python version (default: 3.11)
#   --no-data          Skip data/{bronze,silver,gold} dirs (data profile only)
#   --no-github        Skip GitHub Actions CI + smoke test
#   --no-mcp           Skip .mcp.json (playwright/context7)
#   --git-name NAME    Per-project git identity: user.name for the target's local git config
#   --git-email EMAIL  ...and user.email. Both or neither; applied before bd init commits.
#                      Without them nothing is set; the identity in effect is printed.
#   --allow-ai-attribution
#                      Opt out of the AI-attribution guard, which is ON by default in every
#                      profile: commit-msg hook, CI step in the `test` job, rule text in
#                      AGENTS.md/CLAUDE.md, Claude Code `attribution` setting
#   --attribution-guard-only
#                      Existing git repo: install only the guard (hook, rule text, setting).
#                      No bd init, no uv, no other template. An existing ci.yml is never
#                      edited; the step to paste is printed instead
#   --backup           Back up existing files to <file>.bak-<ts> before writing
#   --force            Overwrite existing files (and a differing local git identity)
#   --dry-run          Print actions, change nothing
#
# Templates are resolved relative to this script, or via $PROJECT_KIT_HOME.
set -euo pipefail

# --- locate templates -------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_KIT_HOME="${PROJECT_KIT_HOME:-$(dirname "$SCRIPT_DIR")}"
TPL="$PROJECT_KIT_HOME/templates"
if [[ ! -d "$TPL" ]]; then
  echo "error: templates dir not found at $TPL (set PROJECT_KIT_HOME)" >&2
  exit 1
fi
# AI-attribution guard sources (hook, CI step, rule text)
ATTR_HOOK="$TPL/commit-msg-no-ai-attribution"
ATTR_PART="$TPL/ci-attribution-step.yml.part"
ATTR_DOC="$TPL/no-ai-attribution.md"
ATTR_DOC_MARK="No AI attribution in git"
ATTR_STEP_NAME="No AI attribution in commit messages"

# --- defaults / arg parsing -------------------------------------------------
TARGET=""; NAME=""; PROFILE="data"; PYTHON="3.11"
NO_DATA=false; NO_GITHUB=false; NO_MCP=false
FORCE=false; BACKUP=false; DRYRUN=false
WANT_ATTR_GUARD=true; GUARD_ONLY=false
GIT_NAME=""; GIT_EMAIL=""; GIT_NAME_SET=false; GIT_EMAIL_SET=false

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name)     NAME="$2"; shift 2 ;;
    --profile)  PROFILE="$2"; shift 2 ;;
    --python)   PYTHON="$2"; shift 2 ;;
    --no-data)  NO_DATA=true; shift ;;
    --no-github) NO_GITHUB=true; shift ;;
    --no-mcp)   NO_MCP=true; shift ;;
    --git-name)  [[ $# -ge 2 ]] || die "--git-name needs a value"; GIT_NAME="$2"; GIT_NAME_SET=true; shift 2 ;;
    --git-email) [[ $# -ge 2 ]] || die "--git-email needs a value"; GIT_EMAIL="$2"; GIT_EMAIL_SET=true; shift 2 ;;
    --allow-ai-attribution)   WANT_ATTR_GUARD=false; shift ;;
    --attribution-guard-only) GUARD_ONLY=true; shift ;;
    --force)    FORCE=true; shift ;;
    --backup)   BACKUP=true; shift ;;
    --dry-run)  DRYRUN=true; shift ;;
    -h|--help)  sed -n '2,/^set -euo pipefail/{/^set -euo pipefail/!p;}' "$0"; exit 0 ;;
    -*)         echo "error: unknown option $1" >&2; exit 1 ;;
    *)          if [[ -z "$TARGET" ]]; then TARGET="$1"; else echo "error: unexpected arg $1" >&2; exit 1; fi; shift ;;
  esac
done

[[ -n "$TARGET" ]] || { echo "error: target dir required" >&2; exit 1; }
case "$PROFILE" in data|python|minimal) ;; *) echo "error: --profile must be data|python|minimal" >&2; exit 1 ;; esac
[[ -n "$NAME" ]] || NAME="$(basename "$TARGET")"

# per-project git identity: a name without an email (or the reverse) is half an identity
if [[ "$GIT_NAME_SET" != "$GIT_EMAIL_SET" ]]; then die "--git-name and --git-email go together (pass both or neither)"; fi
if $GIT_NAME_SET && { [[ -z "$GIT_NAME" ]] || [[ -z "$GIT_EMAIL" ]]; }; then die "--git-name and --git-email must not be empty"; fi
if $GUARD_ONLY && ! $WANT_ATTR_GUARD; then die "--attribution-guard-only and --allow-ai-attribution contradict each other"; fi
if $GUARD_ONLY && $GIT_NAME_SET; then die "--attribution-guard-only installs only the guard; set the git identity with a full scaffold run or git config --local"; fi

PKG="$(printf '%s' "$NAME" | sed -e 's/[^A-Za-z0-9]/_/g' | tr '[:upper:]' '[:lower:]')"
BD_PREFIX="$(printf '%s' "$NAME" | sed -e 's/[^A-Za-z0-9]/-/g' | tr '[:upper:]' '[:lower:]')"
TARGET_VERSION="py${PYTHON//./}"
TS="$(date +%Y%m%d-%H%M%S)"

# profile gates
WANT_PY=true;   [[ "$PROFILE" == minimal ]] && WANT_PY=false
WANT_DATA=false; { [[ "$PROFILE" == data ]] && [[ "$NO_DATA" == false ]]; } && WANT_DATA=true
WANT_GITHUB=true; { [[ "$NO_GITHUB" == true ]] || [[ "$PROFILE" == minimal ]]; } && WANT_GITHUB=false
WANT_MCP=true;  [[ "$NO_MCP" == true ]] && WANT_MCP=false

# dependency set per profile
case "$PROFILE" in
  data)    DEPS=$'    "polars>=1.0",\n    "duckdb>=1.2",\n    "pyarrow>=15.0",\n    "rich>=13.0",' ;;
  python)  DEPS=$'    "rich>=13.0",' ;;
  minimal) DEPS="" ;;
esac

# --- helpers ----------------------------------------------------------------
CREATED=0; SKIPPED=0; BACKED=0
note() { printf '  %s\n' "$*"; }

render() { # substitute single-line placeholders, then the multi-line {{deps}} and {{attribution_guard}}
  sed -e "s|{{name}}|${NAME}|g" \
      -e "s|{{pkg}}|${PKG}|g" \
      -e "s|{{python}}|${PYTHON}|g" \
      -e "s|{{target_version}}|${TARGET_VERSION}|g" "$1" \
  | awk -v d="$DEPS" '{ if ($0 ~ /\{\{deps\}\}/) { print d } else { print } }' \
  | awk -v on="$WANT_ATTR_GUARD" -v part="$ATTR_PART" '{
      if ($0 ~ /\{\{attribution_guard\}\}/) {          # guard on: the .part file; off: drop the line
        if (on == "true") { while ((getline line < part) > 0) print line; close(part) }
      } else { print }
    }'
}

mkdirp() { if $DRYRUN; then note "would mkdir: $1"; else mkdir -p "$1"; fi; }
runin() { # run a command inside a dir, honoring dry-run
  local dir="$1"; shift
  if $DRYRUN; then note "would run (in $dir): $*"; else ( cd "$dir" && "$@" ); fi
}

emit_render() { # render template $1 → dest $2 (no pipe, so counters persist)
  local tmp; tmp="$(mktemp)"; render "$1" > "$tmp"; emit "$2" < "$tmp"; rm -f "$tmp"
}

emit() { # reads content from stdin → $1, honoring the safety model
  local dest="$1"
  if [[ -e "$dest" && "$FORCE" == false && "$BACKUP" == false ]]; then
    note "skip (exists): $dest"; SKIPPED=$((SKIPPED+1)); cat >/dev/null; return 0
  fi
  if [[ -e "$dest" && "$BACKUP" == true && "$FORCE" == false ]]; then
    if $DRYRUN; then note "would backup: $dest -> ${dest}.bak-${TS}"; else cp -f "$dest" "${dest}.bak-${TS}"; fi
    BACKED=$((BACKED+1))
  fi
  if $DRYRUN; then note "would create: $dest"; CREATED=$((CREATED+1)); cat >/dev/null; return 0; fi
  mkdir -p "$(dirname "$dest")"
  cat > "$dest"
  note "create: $dest"; CREATED=$((CREATED+1))
}

append_once() { # append template $1 to existing doc $2 unless marker $3 is already present
  local src="$1" dest="$2" marker="$3"
  if [[ -f "$dest" ]] && grep -qF "$marker" "$dest" 2>/dev/null; then
    note "skip append (present): $dest"; SKIPPED=$((SKIPPED+1)); return 0
  fi
  if $DRYRUN; then note "would append: $(basename "$src") -> $dest"; CREATED=$((CREATED+1)); return 0; fi
  [[ -f "$dest" ]] || { note "skip append (missing): $dest"; return 0; }
  { printf '\n'; cat "$src"; } >> "$dest"
  note "append: $(basename "$src") -> $dest"; CREATED=$((CREATED+1))
}

# --- per-project git identity -------------------------------------------------
git_cfg() { git -C "$TARGET" config "$@" 2>/dev/null || true; }
inherited_cfg() { # what git inherits outside any repo: the global config, else the system one
  git config --global --includes "$@" 2>/dev/null || git config --system --includes "$@" 2>/dev/null || true
}
id_source() { # $1 = key, $2 = effective value, $3 = local value → local | global | system | other
  if [[ -n "$3" ]]; then echo local
  elif [[ "$(git config --global --includes --get "$1" 2>/dev/null || true)" == "$2" ]]; then echo global
  elif [[ "$(git config --system --includes --get "$1" 2>/dev/null || true)" == "$2" ]]; then echo system
  else echo other; fi
}
id_source_label() {
  case "$1" in
    local)  echo "the repo's local config" ;;
    global) echo "the global git config" ;;
    system) echo "the system git config" ;;
    *)      echo "git config outside the repo's local file" ;;
  esac
}

IDENTITY_OK=true
git_identity() { # set the local identity if asked, then say who will author commits here
  local in_repo=false l_name="" l_email="" name="" email="" src_n="" src_e="" src="" prev_name=""
  [[ -e "$TARGET/.git" ]] && in_repo=true
  if $in_repo; then
    l_name="$(git_cfg --local --get user.name)"; l_email="$(git_cfg --local --get user.email)"
  fi

  if $GIT_NAME_SET; then
    if [[ "$l_name" == "$GIT_NAME" && "$l_email" == "$GIT_EMAIL" ]]; then
      note "skip (already set): local git identity"; SKIPPED=$((SKIPPED+1))
    elif { [[ -n "$l_name" && "$l_name" != "$GIT_NAME" ]] || [[ -n "$l_email" && "$l_email" != "$GIT_EMAIL" ]]; } && ! $FORCE; then
      note "keep (differs): the target already has a local git identity — not replaced (--force to replace)"
      SKIPPED=$((SKIPPED+1))
    elif $DRYRUN; then
      note "would set local git identity: $GIT_NAME <$GIT_EMAIL>"
      l_name="$GIT_NAME"; l_email="$GIT_EMAIL"   # report what the real run would commit with
    else
      prev_name="$l_name"
      git -C "$TARGET" config --local user.name "$GIT_NAME"
      if ! git -C "$TARGET" config --local user.email "$GIT_EMAIL"; then
        # never leave the new name paired with another email: put user.name back as it was
        if [[ -n "$prev_name" ]]; then git -C "$TARGET" config --local user.name "$prev_name" || true
        else git -C "$TARGET" config --local --unset user.name || true; fi
        die "could not write user.email to the local git config of $TARGET — identity left as it was"
      fi
      note "set local git identity: $GIT_NAME <$GIT_EMAIL>"
      l_name="$GIT_NAME"; l_email="$GIT_EMAIL"
    fi
  fi

  # Effective identity: local config wins; otherwise whatever git inherits (global, system).
  # Before `git init` (dry-run on a new dir) there is no repo config to read yet.
  name="$l_name"; email="$l_email"
  if [[ -z "$name" ]]; then
    if $in_repo; then name="$(git_cfg --get user.name)"; else name="$(inherited_cfg --get user.name)"; fi
  fi
  if [[ -z "$email" ]]; then
    if $in_repo; then email="$(git_cfg --get user.email)"; else email="$(inherited_cfg --get user.email)"; fi
  fi
  src_n="$(id_source user.name "$name" "$l_name")"; src_e="$(id_source user.email "$email" "$l_email")"

  if [[ -n "${GIT_AUTHOR_NAME:-}${GIT_AUTHOR_EMAIL:-}${GIT_COMMITTER_NAME:-}${GIT_COMMITTER_EMAIL:-}" ]]; then
    note "note: GIT_AUTHOR_*/GIT_COMMITTER_* are set in the environment and override git config"
  fi
  if [[ -z "$name" || -z "$email" ]]; then
    if [[ -n "${GIT_AUTHOR_NAME:-}" && -n "${GIT_AUTHOR_EMAIL:-}" && -n "${GIT_COMMITTER_NAME:-}" && -n "${GIT_COMMITTER_EMAIL:-}" ]]; then
      note "git identity: taken from the environment (GIT_AUTHOR_*/GIT_COMMITTER_*)"; return 0
    fi
    IDENTITY_OK=false
    note "WARN: no git identity resolves for $TARGET (user.name/user.email are not set)."
    note "      Commits here, including the one bd init makes, would fail or use a guessed identity."
    note "      Pass --git-name NAME --git-email EMAIL (or set them with git config) and re-run."
    return 0
  fi
  if [[ "$src_n" == "$src_e" ]]; then src="$(id_source_label "$src_n")"
  else src="user.name: $(id_source_label "$src_n"), user.email: $(id_source_label "$src_e")"; fi
  note "git identity: commits here are authored as $name <$email> (from $src)"
}

# --- AI-attribution guard -----------------------------------------------------
# Four layers: commit-msg hook, CI step (rendered into ci.yml), rule text in the agent docs,
# and the Claude Code `attribution` setting. All of them go through the safety model.
BD_WILL_RUN=false   # set by the beads step: bd init moves core.hooksPath, so a dry-run can't know the dir yet

install_attr_hook() { # commit-msg hook → the repo's effective hooks dir
  local eff="" loc="" dir="" dest=""
  if [[ -e "$TARGET/.git" ]]; then
    eff="$(git_cfg --type=path --get core.hooksPath)"
    loc="$(git_cfg --local --type=path --get core.hooksPath)"
  else
    eff="$(inherited_cfg --type=path --get core.hooksPath)"   # dry-run on a new dir: no repo config yet
  fi
  if $DRYRUN && $BD_WILL_RUN; then
    # bd init sets core.hooksPath in the repo itself, so the final directory is not known yet
    note "would create: commit-msg hook (AI-attribution guard) in core.hooksPath (set by bd init)"
    CREATED=$((CREATED+1)); return 0
  fi
  if [[ -n "$eff" && -z "$loc" ]]; then
    # Inherited from the global/system config: that directory serves every repo on the machine.
    if $DRYRUN; then note "WARN: core.hooksPath ($eff) is not set by this repo — the hook would NOT be installed into a shared hooks dir."
    else note "WARN: core.hooksPath ($eff) is not set by this repo — not installing into a shared hooks dir."; fi
    note "      Add $ATTR_HOOK there yourself (as commit-msg) if you want the guard."
    return 0
  fi
  dir="$eff"
  if [[ -z "$dir" ]]; then
    dir="$(git -C "$TARGET" rev-parse --git-path hooks 2>/dev/null || true)"
    [[ -n "$dir" ]] || dir=".git/hooks"
  fi
  [[ "$dir" == /* ]] || dir="$TARGET/$dir"
  dest="$dir/commit-msg"

  if [[ -e "$dest" && "$FORCE" == false && "$BACKUP" == false ]]; then
    if cmp -s "$dest" "$ATTR_HOOK" && [[ ! -x "$dest" ]]; then
      # our own hook, left non-executable (e.g. an interrupted run): git would ignore it
      if $DRYRUN; then note "would fix: make executable: $dest"
      else chmod +x "$dest"; note "fix: made executable: $dest"; fi
      CREATED=$((CREATED+1)); return 0
    fi
    # shellcheck disable=SC2016  # literal text of the hook's pattern, not an expansion
    if grep -qiF 'co-authored-by:.*($ai)' "$dest" 2>/dev/null; then
      note "skip (guard present): $dest"
      [[ -x "$dest" ]] || note "WARN: $dest is not executable — git ignores it (chmod +x)"
    else
      note "WARN: $dest exists without the AI-attribution guard — not overwritten."
      note "      Merge $ATTR_HOOK into it, or re-run with --backup."
    fi
    SKIPPED=$((SKIPPED+1)); return 0
  fi
  emit "$dest" < "$ATTR_HOOK"
  $DRYRUN || chmod +x "$dest"
  if ! $GUARD_ONLY && [[ ! -d "$TARGET/.beads" ]]; then
    note "note: a later 'bd init' repoints core.hooksPath — then re-run with --attribution-guard-only"
  fi
}

append_attr_docs() { # rule text for agents → AGENTS.md and CLAUDE.md
  local _doc
  for _doc in AGENTS.md CLAUDE.md; do
    if $GUARD_ONLY && [[ ! -f "$TARGET/$_doc" ]]; then
      note "skip append (missing): $TARGET/$_doc"; continue
    fi
    append_once "$ATTR_DOC" "$TARGET/$_doc" "$ATTR_DOC_MARK"
  done
}

ensure_settings() { # reconcile .claude/settings.json; $1 = also re-add missing bd prime hooks
  local dest="$TARGET/.claude/settings.json" want_hooks="$1" mode="write" rc=0 bak=""
  if [[ ! -f "$dest" ]]; then
    if $GUARD_ONLY; then
      emit "$dest" <<'JSON'
{
  "attribution": {
    "commit": "",
    "pr": ""
  }
}
JSON
    elif $DRYRUN && $WANT_ATTR_GUARD; then
      note "would ensure: attribution setting (no AI attribution) in $dest"
    fi
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    note "python3 not found — check 'bd prime' hooks and the 'attribution' key in $dest"; return 0
  fi
  $DRYRUN && mode="check"
  if $BACKUP && ! $FORCE; then bak="${dest}.bak-${TS}"; fi
  python3 - "$dest" "$TPL/claude-settings.json" "$want_hooks" "$WANT_ATTR_GUARD" "$mode" "$bak" <<'PY' || rc=$?
import json, os, shutil, sys, tempfile
dest, tpl, want_hooks, want_attr, mode, bak = sys.argv[1:7]
try:
    cur = json.load(open(dest))
    if not isinstance(cur, dict):
        raise ValueError("top level is not an object")
except Exception as exc:  # never rewrite a file we cannot parse
    print(f"  WARN: cannot parse {dest} ({exc}) — left untouched")
    sys.exit(0)
would = "would " if mode == "check" else ""
changed = False
if want_hooks == "true":
    ref = json.load(open(tpl))
    hooks = cur.setdefault("hooks", {})
    added = [ev for ev in ref["hooks"] if ev not in hooks]
    for ev in added:
        hooks[ev] = ref["hooks"][ev]
    changed = changed or bool(added)
    print(f"  {would}ensure: bd prime hooks {added or '(already present)'} -> {dest}")
if want_attr == "true":
    # Claude Code: empty strings hide the commit trailer and the PR footer. Only when absent.
    if "attribution" in cur:
        print(f"  skip (present): attribution setting in {dest}")
    else:
        cur["attribution"] = {"commit": "", "pr": ""}
        changed = True
        print(f"  {would}add: attribution setting (no AI attribution) -> {dest}")
if changed and bak:
    print(f"  {would}backup: {dest} -> {bak}")
if changed and mode == "write":
    real = os.path.realpath(dest)
    if bak:
        shutil.copy2(real, bak)
    # write a sibling temp file and rename it over the original: never a half-written settings.json
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".settings.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w") as fh:
            json.dump(cur, fh, indent=2)
            fh.write("\n")
        shutil.copymode(real, tmp)
        os.replace(tmp, real)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
sys.exit(10 if changed else 0)  # 10 = the file was (or would be) changed
PY
  case "$rc" in
    0)  SKIPPED=$((SKIPPED+1)) ;;
    10) CREATED=$((CREATED+1)) ;;
    *)  return "$rc" ;;
  esac
}

ci_guard_hint() { # an existing ci.yml is never edited: say whether it has the step, else print it
  local ci="$TARGET/.github/workflows/ci.yml" quiet="${1:-}" checkout="none"
  if [[ ! -f "$ci" ]]; then
    [[ -z "$quiet" ]] || return 0     # full scaffold: no workflow was asked for, or it is not rendered yet
    note "NOTE: no .github/workflows/ci.yml — the CI layer is not installed. When you add a workflow,"
    note "      put this in its required job, right after the 'uses: actions/checkout' line:"
    echo "  ----8<----"; cat "$ATTR_PART"; echo "  ---->8----"
    return 0
  fi
  if grep -qF "$ATTR_STEP_NAME" "$ci"; then
    [[ -n "$quiet" ]] || { note "skip (present): AI-attribution step in $ci"; SKIPPED=$((SKIPPED+1)); }
    return 0
  fi
  # How is the existing checkout step written? plain | with (has a `with:` block) | deep (…with fetch-depth: 0)
  checkout="$(awk '
    !seen && /uses:[[:space:]]*actions\/checkout/ { seen = 1; next }
    seen && /^[[:space:]]*-[[:space:]]/           { exit }
    seen && /^[[:space:]]*with:/                  { w = 1 }
    seen && /fetch-depth:[[:space:]]*0[[:space:]]*(#.*)?$/ { d = 1 }
    END { if (!seen) print "none"; else if (w && d) print "deep"; else if (w) print "with"; else print "plain" }' "$ci")"
  note "NOTE: $ci has no AI-attribution step, and this script never edits an existing ci.yml."
  case "$checkout" in
    plain)
      note "      Paste this into its required job, right after the 'uses: actions/checkout' line:"
      echo "  ----8<----"; cat "$ATTR_PART"; echo "  ---->8----" ;;
    with)
      note "      Its checkout step already has a 'with:' block: add 'fetch-depth: 0' to that block"
      note "      (do not add a second 'with:'), then paste this step right after the checkout step:"
      echo "  ----8<----"; sed '1,/^$/d' "$ATTR_PART"; echo "  ---->8----" ;;
    deep)
      note "      Its checkout step already fetches the full history (fetch-depth: 0)."
      note "      Paste this step into its required job, right after the checkout step:"
      echo "  ----8<----"; sed '1,/^$/d' "$ATTR_PART"; echo "  ---->8----" ;;
    *)
      note "      No 'uses: actions/checkout' step was found. The step needs a checkout with"
      note "      'fetch-depth: 0' before it, in the required job:"
      echo "  ----8<----"; cat "$ATTR_PART"; echo "  ---->8----" ;;
  esac
}

# --- guard-only mode (existing repos) ----------------------------------------
if $GUARD_ONLY; then
  echo "project-kit: installing the AI-attribution guard into $TARGET"
  $DRYRUN && echo "  [dry-run — no changes will be made]"
  [[ -d "$TARGET" ]] || die "$TARGET is not a directory — --attribution-guard-only needs an existing git repo"
  _top="$(git -C "$TARGET" rev-parse --show-toplevel 2>/dev/null || true)"
  [[ -n "$_top" ]] || die "$TARGET is not a git repository — --attribution-guard-only needs an existing one"
  [[ "$(cd "$TARGET" && pwd -P)" == "$(cd "$_top" && pwd -P)" ]] || die "$TARGET is not the repository root ($_top)"
  install_attr_hook
  append_attr_docs
  ensure_settings false
  ci_guard_hint
  echo
  echo "Done: $CREATED created, $SKIPPED skipped, $BACKED backed up."
  $DRYRUN && echo "(dry-run — nothing was written)"
  exit 0
fi

# --- scaffold ---------------------------------------------------------------
echo "project-kit: scaffolding '$NAME' (profile=$PROFILE, python=$PYTHON) into $TARGET"
$DRYRUN && echo "  [dry-run — no changes will be made]"

# Preflight: a case-variant agents.md is a different file on Linux, and bd init writes its own
# AGENTS.md next to it — two instruction files. Make the human rename/merge it first.
_agents_variant="$(find "$TARGET" -maxdepth 1 -iname 'agents.md' ! -name 'AGENTS.md' -print -quit 2>/dev/null || true)"
if [[ -n "$_agents_variant" ]]; then
  echo "error: $(basename "$_agents_variant") exists — rename/merge it first (e.g. git mv $(basename "$_agents_variant") docs/), then re-run." >&2
  $DRYRUN || exit 1
fi

mkdirp "$TARGET"

# Existing Python project: keep its package layout — don't invent src/<pkg> next to it.
EXISTING_PY=false; [[ -f "$TARGET/pyproject.toml" ]] && EXISTING_PY=true
if $WANT_PY; then
  if $EXISTING_PY; then note "skip (existing project): src/$PKG — keeping the current package layout"
  else mkdirp "$TARGET/src/$PKG"; fi
fi
if $WANT_DATA; then mkdirp "$TARGET/data/bronze"; mkdirp "$TARGET/data/silver"; mkdirp "$TARGET/data/gold"; fi

# 2. git
[[ -d "$TARGET/.git" ]] || runin "$TARGET" git init -q

# 2a. per-project git identity — before bd init, whose commit must already use it
git_identity

# 3. pyproject + gitignore + gitattributes
if $WANT_PY; then emit_render "$TPL/pyproject.toml.tmpl" "$TARGET/pyproject.toml"; fi
emit "$TARGET/.gitignore" < "$TPL/gitignore"
emit "$TARGET/.gitattributes" < "$TPL/gitattributes"

# 4. .claude settings
mkdirp "$TARGET/.claude"
emit "$TARGET/.claude/settings.json" < "$TPL/claude-settings.json"
if [[ -e "$TARGET/.claude/settings.local.json" ]]; then
  note "skip (exists): $TARGET/.claude/settings.local.json"; SKIPPED=$((SKIPPED+1))
else
  emit "$TARGET/.claude/settings.local.json" < "$TPL/claude-settings.local.json"
fi

# 5. instruction files
emit "$TARGET/AGENTS.md" < "$TPL/AGENTS.md"
emit_render "$TPL/CLAUDE.md.tmpl" "$TARGET/CLAUDE.md"

# 6. beads (guarded)
if [[ -d "$TARGET/.beads" ]]; then
  note "skip (exists): .beads/ — not running bd init"
elif ! command -v bd >/dev/null 2>&1; then
  note "bd not found on PATH — install beads, then run 'bd init' here"
elif ! $IDENTITY_OK; then
  note "skip: bd init — it commits, and no git identity resolves (see WARN above). Fix it and re-run."
else
  BD_WILL_RUN=true
  # bd init copies the git `origin` into sync.remote AND the Dolt remote, then commits on the
  # current branch. On a client/third-party repo that means `bd dolt push` publishes the issue
  # DB there. Surface it loudly; repointing is the human's call.
  _origin="$(git -C "$TARGET" remote get-url origin 2>/dev/null || true)"
  _branch="$(git -C "$TARGET" branch --show-current 2>/dev/null || true)"
  if [[ "$_branch" == main || "$_branch" == master ]] && git -C "$TARGET" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    note "WARN: bd init will commit on '$_branch' — switch to a branch first if main is shared/protected"
  fi
  runin "$TARGET" bd init --prefix "$BD_PREFIX"
  if [[ -n "$_origin" ]]; then
    note "WARN: beads will sync its issue DB (refs/dolt/data) to: $_origin"
    note "      not yours? repoint both:  bd dolt remote remove origin && bd dolt remote add origin <url>"
    note "                                and edit sync.remote in .beads/config.yaml"
  fi
fi

# 6a. bd init rewrites .claude/settings.json hooks (keeps only its SessionStart). Re-add any
# `bd prime` hook event from the template that is missing (e.g. PreCompact), keeping the rest;
# with the guard on, also add the `attribution` setting when the key is absent.
ensure_settings true

# 6b. PR-flow session-close override. Only with GitHub hygiene (protected main + PRs).
# Appended after bd init so it sits alongside the trunk-based beads block it supersedes.
if $WANT_GITHUB; then
  for _doc in AGENTS.md CLAUDE.md; do
    append_once "$TPL/session-close-pr.md" "$TARGET/$_doc" "Session Close (PR flow"
  done
fi

# 6c. AI-attribution guard: commit-msg hook + rule text. After bd init, so core.hooksPath
# already points where git will look. (The CI step is rendered into ci.yml in step 7, the
# `attribution` setting is added in 6a.)
if $WANT_ATTR_GUARD; then
  install_attr_hook
  append_attr_docs
fi

# 7. GitHub collaboration hygiene (CI + smoke test, dependabot, PR template, CODEOWNERS)
if $WANT_GITHUB; then
  # Invariant: the static dependabot.yml declares a `uv` ecosystem, so it assumes a
  # Python project. WANT_GITHUB implies WANT_PY today ONLY because `minimal` is the sole
  # no-Python profile and it also disables GitHub hygiene. If a future profile turns on
  # GitHub hygiene without Python, that uv update would be wrong — fail loud here rather
  # than silently emit a broken dependabot.yml. (Fix = make templates/dependabot.yml
  # conditional, then drop this guard.)
  if ! $WANT_PY; then
    echo "error: WANT_GITHUB without a Python project — templates/dependabot.yml assumes uv." >&2
    echo "       Make dependabot.yml conditional before adding a GitHub-without-Python profile." >&2
    exit 1
  fi
  mkdirp "$TARGET/.github/workflows"; mkdirp "$TARGET/tests"
  emit_render "$TPL/ci.yml.tmpl" "$TARGET/.github/workflows/ci.yml"
  if compgen -G "$TARGET/tests/test_*.py" >/dev/null; then
    note "skip (real tests exist): tests/test_smoke.py"; SKIPPED=$((SKIPPED+1))
  else
    emit "$TARGET/tests/test_smoke.py" < "$TPL/test_smoke.py"
  fi
  emit "$TARGET/.github/dependabot.yml" < "$TPL/dependabot.yml"
  emit "$TARGET/.github/pull_request_template.md" < "$TPL/pull_request_template.md"
  emit "$TARGET/.github/CODEOWNERS" < "$TPL/CODEOWNERS"
fi

# 7a. A ci.yml that was already there is kept as is, with or without GitHub hygiene: if it
# lacks the guard step, say so and print it. (Not in a dry-run that would re-render the file.)
if $WANT_ATTR_GUARD; then
  if $DRYRUN && $WANT_GITHUB && { $FORCE || $BACKUP; }; then :; else ci_guard_hint quiet; fi
fi

# 8. MCP
if $WANT_MCP; then emit "$TARGET/.mcp.json" < "$TPL/mcp.json.tmpl"; fi

# 9. uv sync
if $WANT_PY; then
  if command -v uv >/dev/null 2>&1; then runin "$TARGET" uv sync --extra dev
  else note "uv not found on PATH — install uv, then run 'uv sync --extra dev' here"; fi
fi

# 10. summary
echo
echo "Done: $CREATED created, $SKIPPED skipped, $BACKED backed up."
$DRYRUN && echo "(dry-run — nothing was written)"
cat <<EOF

Next steps:
  cd $TARGET
  - Fill in CLAUDE.md (Domain Context, Architecture, Key Files)
  - Run the CI gate from a CLEAN clone (gitignored-but-required files only fail there)
  - bd ready                 # start tracking work
  - git add -A && git commit # first commit
EOF
