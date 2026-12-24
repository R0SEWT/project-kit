#!/usr/bin/env bash
# test-scaffold.sh — end-to-end checks for scaffold.sh: the AI-attribution guard and the
# per-project git identity.
#
# Needs only bash, git, python3 and coreutils. bd and uv are hidden from PATH, and git runs
# against an isolated HOME, so the result is the same on a dev machine and on the CI runner
# and the real global git config is neither read nor written.
#
# Usage: scripts/test-scaffold.sh        (exit 0 = all checks passed)
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCAFFOLD="$ROOT/scripts/scaffold.sh"
TPL="$ROOT/templates"
HOOK_TPL="$TPL/commit-msg-no-ai-attribution"
PART_TPL="$TPL/ci-attribution-step.yml.part"
MARK="No AI attribution in git"
STEP="No AI attribution in commit messages"

WORK="$(mktemp -d)"
PASS=0; FAIL=0
cleanup() { if [[ "$FAIL" -eq 0 ]]; then rm -rf "$WORK"; else echo "outputs kept in $WORK"; fi; }
trap cleanup EXIT

# --- isolation ---------------------------------------------------------------
export HOME="$WORK/home"; mkdir -p "$HOME"
export XDG_CONFIG_HOME="$HOME/.config"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_SYSTEM="$WORK/system-gitconfig"; : > "$GIT_CONFIG_SYSTEM"
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_DIR GIT_WORK_TREE
unset PROJECT_KIT_HOME

# Hide bd and uv: drop every PATH entry that provides either one.
_clean=""
IFS=: read -ra _dirs <<< "$PATH"
for _d in "${_dirs[@]}"; do
  [[ -n "$_d" ]] || continue
  if [[ -x "$_d/bd" || -x "$_d/uv" ]]; then continue; fi
  _clean="${_clean:+$_clean:}$_d"
done
PATH="$_clean"
for _t in bash git python3 awk sed grep cmp mktemp; do
  command -v "$_t" >/dev/null 2>&1 || { echo "FATAL: '$_t' is not on PATH once bd/uv are hidden"; exit 2; }
done
if command -v bd >/dev/null 2>&1 || command -v uv >/dev/null 2>&1; then echo "FATAL: could not hide bd/uv"; exit 2; fi

# --- helpers -----------------------------------------------------------------
ok()  { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; }
check()  { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
refute() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
has()    { grep -qF -- "$2" "$1"; }                      # file $1 contains fixed string $2
count()  { grep -cF -- "$2" "$1" || true; }              # lines of $1 containing $2
eq()     { [[ "$1" == "$2" ]]; }
refute_has_braces() { ! grep -qE '\{\{[a-z_]+\}\}' "$1"; }   # no unrendered {{placeholder}} in $1 (GitHub's ${{ … }} is fine)
scaffold() { bash "$SCAFFOLD" "$@"; }
set_global_identity() { git config --global user.name "Global Tester"; git config --global user.email "global@example.com"; }
clear_global_config() { : > "$GIT_CONFIG_GLOBAL"; }
tree_sum() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 cksum); }

yaml_ok() { # parse $1 with whatever YAML parser the machine has
  if python3 -c 'import yaml' 2>/dev/null; then python3 -c 'import sys, yaml; yaml.safe_load(open(sys.argv[1]))' "$1"
  elif command -v ruby >/dev/null 2>&1; then ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$1"
  else return 3; fi
}
check_yaml() { # $1 = description, $2 = file. No parser on the machine is a skip, never a failure.
  local rc=0
  yaml_ok "$2" >/dev/null 2>&1 || rc=$?
  if [[ $rc -eq 0 ]]; then ok "$1"
  elif [[ $rc -eq 3 ]]; then printf '  skip  %s (neither PyYAML nor Ruby here)\n' "$1"
  else bad "$1"; fi
}
ci_step_script() { # the `run:` body of the guard step in rendered workflow $1
  awk -v step="$STEP" '
    index($0, "- name: " step) { found = 1; next }
    found && /^ *run: \|/      { body = 1; next }
    body && /^ *$/             { exit }
    body                       { sub(/^          /, ""); print }' "$1"
}
ZERO=0000000000000000000000000000000000000000
ci_step() { # run the extracted CI step in repo $1 as the runner would; the rest are VAR=value for the event
  local repo="$1"; shift
  ( cd "$repo" && env -u BASE_SHA -u HEAD_SHA -u BEFORE_SHA GITHUB_REF_NAME=main DEFAULT_BRANCH=main "$@" bash -e "$WORK/ci-step.sh" )
}
snippet() { sed -n '/----8<----/,/---->8----/p' "$1"; }   # the block the script printed to paste
settings_attr() { # prints the attribution value of settings file $1 as compact JSON, or "absent"
  python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(json.dumps(d["attribution"], sort_keys=True) if "attribution" in d else "absent")' "$1"
}

echo "scaffold tests (work dir: $WORK)"
set_global_identity

# === 1. a real scaffold has all four layers ====================================
echo "1. full scaffold: four guard layers"
P1="$WORK/p1"
scaffold "$P1" --name demo > "$WORK/out1" 2>&1; rc=$?
check "scaffold exits 0" eq "$rc" 0
check "hook installed in .git/hooks" test -f "$P1/.git/hooks/commit-msg"
check "hook is executable" test -x "$P1/.git/hooks/commit-msg"
check "hook equals the template" cmp -s "$P1/.git/hooks/commit-msg" "$HOOK_TPL"
CI1="$P1/.github/workflows/ci.yml"
check "ci.yml has the guard step" has "$CI1" "- name: $STEP"
check "ci.yml has no leftover placeholder" refute_has_braces "$CI1"
check_yaml "ci.yml is valid YAML" "$CI1"
check "checkout fetches full history" eq "$(grep -A2 -F 'uses: actions/checkout@v4' "$CI1" | tr -d ' \n')" "-uses:actions/checkout@v4with:fetch-depth:0"
check "guard step sits in the test job, before Install uv" eq \
  "$(sed -n '/^jobs:/,$p' "$CI1" | grep -E '^  [a-z_-]+:$|^      - name:' | tr -s ' ' | head -n 3 | tr '\n' '|')" " test:| - name: $STEP| - name: Install uv|"
check "AGENTS.md has the rule once" eq "$(count "$P1/AGENTS.md" "## $MARK")" 1
check "CLAUDE.md has the rule once" eq "$(count "$P1/CLAUDE.md" "## $MARK")" 1
check "settings.json sets attribution to empty strings" eq "$(settings_attr "$P1/.claude/settings.json")" '{"commit": "", "pr": ""}'
check "settings.json keeps the bd prime hooks" eq "$(python3 -c 'import json,sys; print(sorted(json.load(open(sys.argv[1]))["hooks"]))' "$P1/.claude/settings.json")" "['PreCompact', 'SessionStart']"

# the hook really runs on `git commit`
(
  cd "$P1" && git add -A >/dev/null 2>&1 &&
  git commit -q -m "feat: first commit" -m "Co-Authored-By: Claude <noreply@anthropic.com>
Co-authored-by: Jane Doe <jane@example.com>"
) > "$WORK/out1-commit" 2>&1
check "git commit succeeds through the hook" git -C "$P1" rev-parse -q --verify HEAD
refute "committed message lost the assistant trailer" bash -c "git -C '$P1' log -1 --format=%B | grep -qi 'anthropic'"
check "committed message kept the human co-author" bash -c "git -C '$P1' log -1 --format=%B | grep -qF 'Co-authored-by: Jane Doe <jane@example.com>'"

# the CI step passes on that history and fails once attribution gets in
ci_step_script "$CI1" > "$WORK/ci-step.sh"
check "CI step script was extracted" test -s "$WORK/ci-step.sh"
check "CI step has valid shell syntax" bash -n "$WORK/ci-step.sh"
check "CI step passes on the first push of a clean history" ci_step "$P1" GITHUB_EVENT_NAME=push BEFORE_SHA="$ZERO"
_p1_clean="$(git -C "$P1" rev-parse HEAD)"
(cd "$P1" && git commit -q --no-verify --allow-empty -m "chore: slipped past the hook" -m "Co-Authored-By: Claude <noreply@anthropic.com>") >/dev/null 2>&1
refute "CI step fails when a pushed commit carries attribution" ci_step "$P1" GITHUB_EVENT_NAME=push BEFORE_SHA="$_p1_clean"

# only the commits being introduced are checked: an old trailer in the history is not held
# against a clean new commit, and a new commit with a trailer still fails
H="$WORK/hist"; mkdir -p "$H"; git -C "$H" -c init.defaultBranch=main init -q
hcommit() { git -C "$H" commit -q --allow-empty "$@" >/dev/null 2>&1; git -C "$H" rev-parse HEAD; }
_old="$(hcommit -m "feat: old work" -m "Co-Authored-By: Claude <noreply@anthropic.com>")"
_clean="$(hcommit -m "feat: clean new commit")"
_bad="$(hcommit -m "fix: new commit with a trailer" -m "Co-authored-by: Codex <codex@openai.com>")"
git -C "$H" update-ref refs/remotes/origin/main "$_old"
git -C "$H" checkout -q --detach "$_clean"
check "old trailer in history + clean push: passes" ci_step "$H" GITHUB_EVENT_NAME=push BEFORE_SHA="$_old"
check "old trailer in history + clean pull request: passes" ci_step "$H" GITHUB_EVENT_NAME=pull_request BASE_SHA="$_old" HEAD_SHA="$_clean"
check "new branch (no 'before'), clean commits over the default branch: passes" ci_step "$H" GITHUB_EVENT_NAME=push BEFORE_SHA="$ZERO" GITHUB_REF_NAME=feature
check "forced push ('before' unknown here), clean commits: passes" ci_step "$H" GITHUB_EVENT_NAME=push BEFORE_SHA=1111111111111111111111111111111111111111 GITHUB_REF_NAME=feature
refute "first push of the default branch checks all of it" ci_step "$H" GITHUB_EVENT_NAME=push BEFORE_SHA="$ZERO"
git -C "$H" checkout -q --detach "$_bad"
refute "push of a new commit with a trailer: fails" ci_step "$H" GITHUB_EVENT_NAME=push BEFORE_SHA="$_clean"
refute "pull request with a new commit with a trailer: fails" ci_step "$H" GITHUB_EVENT_NAME=pull_request BASE_SHA="$_old" HEAD_SHA="$_bad"
refute "new branch with a new commit with a trailer: fails" ci_step "$H" GITHUB_EVENT_NAME=push BEFORE_SHA="$ZERO" GITHUB_REF_NAME=feature
check "an event that introduces no commits is not checked" ci_step "$H" GITHUB_EVENT_NAME=workflow_dispatch
refute "an unreadable range fails loudly instead of passing" ci_step "$H" GITHUB_EVENT_NAME=pull_request BASE_SHA=2222222222222222222222222222222222222222 HEAD_SHA="$_clean"

# === 2. the hook on a fixture message ==========================================
echo "2. hook behaviour on a fixture message"
cat > "$WORK/msg" <<'EOF'
feat: add parser

Pairing notes: Claude suggested the tokenizer, Copilot was off.
The table below was generated by hand, not with a tool.

Co-Authored-By: Claude <noreply@anthropic.com>
Co-authored-by: Codex <codex@openai.com>
  co-authored-by: Copilot <copilot@users.noreply.github.com>
Co-authored-by: Jane Doe <jane@example.com>
Co-authored-by: dependabot[bot] <dependabot[bot]@users.noreply.github.com>
🤖 Generated with [Claude Code](https://claude.com/claude-code)
Generated with ChatGPT
EOF
cat > "$WORK/msg.expected" <<'EOF'
feat: add parser

Pairing notes: Claude suggested the tokenizer, Copilot was off.
The table below was generated by hand, not with a tool.

Co-authored-by: Jane Doe <jane@example.com>
Co-authored-by: dependabot[bot] <dependabot[bot]@users.noreply.github.com>
EOF
sh "$HOOK_TPL" "$WORK/msg" > "$WORK/out2" 2>&1; rc=$?
check "hook exits 0" eq "$rc" 0
check "message equals the expected one (5 assistant lines gone, rest kept)" cmp -s "$WORK/msg" "$WORK/msg.expected"
refute "Claude co-author removed" has "$WORK/msg" "Co-Authored-By: Claude"
refute "Codex co-author removed" has "$WORK/msg" "Codex <"
refute "Copilot co-author removed" has "$WORK/msg" "Copilot <"
refute "Claude Code footer removed" has "$WORK/msg" "Generated with [Claude Code]"
refute "ChatGPT footer removed" has "$WORK/msg" "Generated with ChatGPT"
check "human co-author kept" has "$WORK/msg" "Co-authored-by: Jane Doe <jane@example.com>"
check "Dependabot co-author kept" has "$WORK/msg" "Co-authored-by: dependabot[bot]"
check "prose that mentions Claude kept" has "$WORK/msg" "Claude suggested the tokenizer"
cp -f "$WORK/msg.expected" "$WORK/msg.clean"
sh "$HOOK_TPL" "$WORK/msg.clean" > "$WORK/out2b" 2>&1
check "a clean message is left byte-identical" cmp -s "$WORK/msg.clean" "$WORK/msg.expected"

# === 3. opt-out ================================================================
echo "3. --allow-ai-attribution: no layer"
P3="$WORK/p3"
scaffold "$P3" --name demo --allow-ai-attribution > "$WORK/out3" 2>&1; rc=$?
check "scaffold exits 0" eq "$rc" 0
CI3="$P3/.github/workflows/ci.yml"
refute "no commit-msg hook" test -e "$P3/.git/hooks/commit-msg"
refute "ci.yml has no guard step" has "$CI3" "$STEP"
refute "ci.yml has no fetch-depth" has "$CI3" "fetch-depth"
check "ci.yml has no leftover placeholder" refute_has_braces "$CI3"
check_yaml "ci.yml is valid YAML" "$CI3"
check "checkout is followed directly by Install uv" eq "$(grep -A2 -F 'uses: actions/checkout@v4' "$CI3" | tr -d ' \n')" "-uses:actions/checkout@v4-name:Installuv"
refute "AGENTS.md has no rule text" has "$P3/AGENTS.md" "$MARK"
refute "CLAUDE.md has no rule text" has "$P3/CLAUDE.md" "$MARK"
check "settings.json has no attribution key" eq "$(settings_attr "$P3/.claude/settings.json")" "absent"

# === 4. existing repo ==========================================================
echo "4. --attribution-guard-only on a repo with its own ci.yml"
P4="$WORK/p4"
mkdir -p "$P4/.github/workflows" "$P4/.claude"
git -C "$P4" init -q
cat > "$P4/.github/workflows/ci.yml" <<'EOF'
name: Their CI
on: [push]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: make test   # tabs	and trailing spaces stay as they are
EOF
cp -f "$P4/.github/workflows/ci.yml" "$WORK/p4-ci.before"
printf '# Agents\n\nTheir own rules.\n' > "$P4/AGENTS.md"
printf '# Project\n\nTheir own context.\n' > "$P4/CLAUDE.md"
printf '{\n  "permissions": {"allow": ["Bash(make:*)"]}\n}\n' > "$P4/.claude/settings.json"
tree_sum "$P4" > "$WORK/p4.before"
scaffold "$P4" --attribution-guard-only --dry-run > "$WORK/out4-dry" 2>&1; rc=$?
check "dry-run exits 0" eq "$rc" 0
tree_sum "$P4" > "$WORK/p4.after-dry"
check "dry-run changes nothing" cmp -s "$WORK/p4.before" "$WORK/p4.after-dry"
check "dry-run says the hook would be created" has "$WORK/out4-dry" "would create: $P4/.git/hooks/commit-msg"
check "dry-run says the setting would be added" has "$WORK/out4-dry" "would add: attribution setting"

scaffold "$P4" --attribution-guard-only > "$WORK/out4" 2>&1; rc=$?
check "guard-only exits 0" eq "$rc" 0
check "their ci.yml is byte-identical" cmp -s "$P4/.github/workflows/ci.yml" "$WORK/p4-ci.before"
check "hook installed and executable" test -x "$P4/.git/hooks/commit-msg"
check "AGENTS.md got the rule" eq "$(count "$P4/AGENTS.md" "## $MARK")" 1
check "CLAUDE.md got the rule" eq "$(count "$P4/CLAUDE.md" "## $MARK")" 1
check "their AGENTS.md content is kept" has "$P4/AGENTS.md" "Their own rules."
check "attribution added to their settings.json" eq "$(settings_attr "$P4/.claude/settings.json")" '{"commit": "", "pr": ""}'
check "their settings.json keys are kept" has "$P4/.claude/settings.json" "Bash(make:*)"
refute "no bd prime hooks pushed into their settings" has "$P4/.claude/settings.json" "bd prime"
snippet "$WORK/out4" > "$WORK/out4.snippet"
check "snippet printed: step name" has "$WORK/out4.snippet" "- name: $STEP"
check "snippet printed: with + fetch-depth (their checkout has no 'with:')" eq "$(grep -cE '^ +(with:|fetch-depth: 0)$' "$WORK/out4.snippet")" 2
check "snippet printed: pattern line" has "$WORK/out4.snippet" "$(grep -m1 "ai='" "$PART_TPL")"
for _f in .beads pyproject.toml .gitignore .gitattributes .mcp.json tests src data .claude/settings.local.json .github/dependabot.yml; do
  refute "nothing else emitted: $_f" test -e "$P4/$_f"
done

tree_sum "$P4" > "$WORK/p4.installed"
scaffold "$P4" --attribution-guard-only --dry-run > "$WORK/out4-dry2" 2>&1
check "dry-run after install: hook reported present" has "$WORK/out4-dry2" "skip (guard present): $P4/.git/hooks/commit-msg"
check "dry-run after install: rule text reported present (both docs)" eq "$(count "$WORK/out4-dry2" "skip append (present)")" 2
check "dry-run after install: setting reported present" has "$WORK/out4-dry2" "skip (present): attribution setting"
refute "dry-run after install: nothing 'would' happen" grep -qE '^ +would ' "$WORK/out4-dry2"
scaffold "$P4" --attribution-guard-only > "$WORK/out4-again" 2>&1
tree_sum "$P4" > "$WORK/p4.again"
check "second guard-only run changes nothing" cmp -s "$WORK/p4.installed" "$WORK/p4.again"

# no settings.json, no docs, a foreign hook: created / skipped / not overwritten
P4B="$WORK/p4b"; mkdir -p "$P4B"; git -C "$P4B" init -q
printf '#!/bin/sh\necho theirs\n' > "$P4B/.git/hooks/commit-msg"
scaffold "$P4B" --attribution-guard-only > "$WORK/out4b" 2>&1; rc=$?
check "guard-only without docs/settings exits 0" eq "$rc" 0
check "a foreign commit-msg hook is not overwritten" has "$P4B/.git/hooks/commit-msg" "echo theirs"
check "…and the script says so" has "$WORK/out4b" "exists without the AI-attribution guard"
check "settings.json created with attribution only" eq "$(settings_attr "$P4B/.claude/settings.json")" '{"commit": "", "pr": ""}'
refute "missing AGENTS.md is not created" test -e "$P4B/AGENTS.md"
check "no ci.yml: says the CI layer is not installed" has "$WORK/out4b" "CI layer is not installed"
snippet "$WORK/out4b" > "$WORK/out4b.snippet"
check "no ci.yml: the step is printed all the same" has "$WORK/out4b.snippet" "- name: $STEP"
refute "no ci.yml: none is created" test -e "$P4B/.github"

# their checkout step already has a `with:` block: no second `with:` in what is printed
P4E="$WORK/p4e"; mkdir -p "$P4E/.github/workflows"; git -C "$P4E" init -q
cat > "$P4E/.github/workflows/ci.yml" <<'EOF'
name: Their CI
on: [push]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout
        uses: actions/checkout@v4
        with:
          submodules: true
      - run: make test
EOF
cp -f "$P4E/.github/workflows/ci.yml" "$WORK/p4e-ci.before"
scaffold "$P4E" --attribution-guard-only > "$WORK/out4e" 2>&1
snippet "$WORK/out4e" > "$WORK/out4e.snippet"
check "checkout with 'with:': told to add fetch-depth to that block" has "$WORK/out4e" "add 'fetch-depth: 0' to that block"
check "checkout with 'with:': the step is printed" has "$WORK/out4e.snippet" "- name: $STEP"
refute "checkout with 'with:': no second 'with:' is printed" grep -qE '^ +with:' "$WORK/out4e.snippet"
check "checkout with 'with:': their ci.yml is byte-identical" cmp -s "$P4E/.github/workflows/ci.yml" "$WORK/p4e-ci.before"
sed 's/submodules: true/fetch-depth: 0/' "$WORK/p4e-ci.before" > "$P4E/.github/workflows/ci.yml"
scaffold "$P4E" --attribution-guard-only > "$WORK/out4e2" 2>&1
snippet "$WORK/out4e2" > "$WORK/out4e2.snippet"
check "checkout already deep: says so" has "$WORK/out4e2" "already fetches the full history"
refute "checkout already deep: no 'with:' and no fetch-depth printed" grep -qE '^ +(with:|fetch-depth)' "$WORK/out4e2.snippet"

# a full scaffold over a repo that has its own ci.yml keeps the file and prints the step
P4F="$WORK/p4f"; mkdir -p "$P4F/.github/workflows"; git -C "$P4F" init -q
cp -f "$WORK/p4-ci.before" "$P4F/.github/workflows/ci.yml"
scaffold "$P4F" --name demo --profile python > "$WORK/out4f" 2>&1; rc=$?
check "full scaffold over an existing ci.yml: exits 0" eq "$rc" 0
check "full scaffold: their ci.yml is byte-identical" cmp -s "$P4F/.github/workflows/ci.yml" "$WORK/p4-ci.before"
check "full scaffold: says the step is missing" has "$WORK/out4f" "has no AI-attribution step"
snippet "$WORK/out4f" > "$WORK/out4f.snippet"
check "full scaffold: prints the step" has "$WORK/out4f.snippet" "- name: $STEP"
P4G="$WORK/p4g"; mkdir -p "$P4G/.github/workflows"; git -C "$P4G" init -q
cp -f "$WORK/p4-ci.before" "$P4G/.github/workflows/ci.yml"
scaffold "$P4G" --name demo --no-github > "$WORK/out4g" 2>&1
check "full scaffold --no-github over an existing ci.yml: still says the step is missing" has "$WORK/out4g" "has no AI-attribution step"
refute "a freshly rendered ci.yml gets no such notice" has "$WORK/out1" "has no AI-attribution step"

# --backup keeps a copy of a settings.json that is about to change
P4H="$WORK/p4h"; mkdir -p "$P4H/.claude"; git -C "$P4H" init -q
printf '{"permissions": {"allow": []}}\n' > "$P4H/.claude/settings.json"
cp -f "$P4H/.claude/settings.json" "$WORK/p4h-settings.before"
scaffold "$P4H" --attribution-guard-only --backup > "$WORK/out4h" 2>&1
_bak="$(find "$P4H/.claude" -name 'settings.json.bak-*' | head -n 1)"
check "--backup: a copy of settings.json is kept" test -n "$_bak"
check "--backup: the copy is the original" cmp -s "$_bak" "$WORK/p4h-settings.before"
check "--backup: no temp file left behind" eq "$(find "$P4H/.claude" -name '.settings.*' | wc -l | tr -d ' ')" 0

# our own hook left non-executable (an interrupted run) is repaired, not reported as fine
P4I="$WORK/p4i"; mkdir -p "$P4I"; git -C "$P4I" init -q
cp -f "$HOOK_TPL" "$P4I/.git/hooks/commit-msg"; chmod -x "$P4I/.git/hooks/commit-msg"
scaffold "$P4I" --attribution-guard-only > "$WORK/out4i" 2>&1
check "non-executable copy of our hook is made executable" test -x "$P4I/.git/hooks/commit-msg"

mkdir -p "$WORK/notrepo"
scaffold "$WORK/notrepo" --attribution-guard-only > "$WORK/out4c" 2>&1; rc=$?
refute "guard-only refuses a directory that is not a git repo" eq "$rc" 0
check "…and writes nothing there" eq "$(find "$WORK/notrepo" -mindepth 1 | wc -l | tr -d ' ')" 0
scaffold "$P4" --attribution-guard-only --allow-ai-attribution > "$WORK/out4d" 2>&1; rc=$?
refute "guard-only + opt-out is rejected" eq "$rc" 0

# === 5. one pattern, two places ================================================
echo "5. hook and CI step share the pattern"
_h="$(grep -m1 "ai='" "$HOOK_TPL" | sed 's/^[[:space:]]*//')"
_p="$(grep -m1 "ai='" "$PART_TPL" | sed 's/^[[:space:]]*//')"
check "ai='...' line is non-empty" test -n "$_h"
check "ai='...' line identical in hook and CI step" eq "$_h" "$_p"
_hr="$(grep -m1 -oE '"\^\[\[:space:\]\]\*co-authored-by:[^"]*"' "$HOOK_TPL")"
_pr="$(grep -m1 -oE '"\^\[\[:space:\]\]\*co-authored-by:[^"]*"' "$PART_TPL")"
check "regex is non-empty" test -n "$_hr"
check "regex identical in hook and CI step" eq "$_hr" "$_pr"

# === 6. idempotence ============================================================
echo "6. a second run skips everything"
cp -f "$P1/.claude/settings.json" "$WORK/p1-settings.before"
cp -f "$P1/.github/workflows/ci.yml" "$WORK/p1-ci.before"
cp -f "$P1/AGENTS.md" "$WORK/p1-agents.before"
cp -f "$P1/CLAUDE.md" "$WORK/p1-claude.before"
scaffold "$P1" --name demo > "$WORK/out6" 2>&1; rc=$?
check "second run exits 0" eq "$rc" 0
check "second run reports 0 created" has "$WORK/out6" "Done: 0 created"
refute "second run creates/appends/adds nothing" grep -qE '^ +(create|append|add|set)' "$WORK/out6"
check "hook still equals the template" cmp -s "$P1/.git/hooks/commit-msg" "$HOOK_TPL"
check "settings.json unchanged" cmp -s "$P1/.claude/settings.json" "$WORK/p1-settings.before"
check "ci.yml unchanged" cmp -s "$P1/.github/workflows/ci.yml" "$WORK/p1-ci.before"
check "AGENTS.md unchanged (rule not duplicated)" cmp -s "$P1/AGENTS.md" "$WORK/p1-agents.before"
check "CLAUDE.md unchanged (rule not duplicated)" cmp -s "$P1/CLAUDE.md" "$WORK/p1-claude.before"
check "one guard step in ci.yml" eq "$(count "$P1/.github/workflows/ci.yml" "- name: $STEP")" 1

# === 7. per-project git identity ===============================================
echo "7. per-project git identity"
P7A="$WORK/p7a"
scaffold "$P7A" --name demo --git-name "Jane Doe" --git-email "jane@example.com" > "$WORK/out7a" 2>&1; rc=$?
check "both flags: exits 0" eq "$rc" 0
check "both flags: local user.name set" eq "$(git -C "$P7A" config --local --get user.name)" "Jane Doe"
check "both flags: local user.email set" eq "$(git -C "$P7A" config --local --get user.email)" "jane@example.com"
check "both flags: identity reported from the local config" has "$WORK/out7a" "authored as Jane Doe <jane@example.com> (from the repo's local config)"
check "global identity untouched" eq "$(git config --global --get user.name)" "Global Tester"
scaffold "$P7A" --name demo --git-name "Jane Doe" --git-email "jane@example.com" > "$WORK/out7a2" 2>&1
check "both flags again: reported as already set" has "$WORK/out7a2" "skip (already set): local git identity"

P7B="$WORK/p7b"
scaffold "$P7B" --name demo > "$WORK/out7b" 2>&1; rc=$?
check "no flags: exits 0" eq "$rc" 0
check "no flags: no local user.name" eq "$(git -C "$P7B" config --local --get user.name)" ""
check "no flags: no local user.email" eq "$(git -C "$P7B" config --local --get user.email)" ""
check "no flags: effective identity printed, from the global config" has "$WORK/out7b" "authored as Global Tester <global@example.com> (from the global git config)"
scaffold "$WORK/p7b-dry" --name demo --dry-run > "$WORK/out7b-dry" 2>&1
check "no flags, dry-run: identity printed too" has "$WORK/out7b-dry" "authored as Global Tester <global@example.com> (from the global git config)"
refute "no flags, dry-run: target not created" test -e "$WORK/p7b-dry"

scaffold "$WORK/p7c" --name demo --git-name "Jane Doe" > "$WORK/out7c" 2>&1; rc=$?
refute "only --git-name: exits non-zero" eq "$rc" 0
scaffold "$WORK/p7c" --name demo --git-email "jane@example.com" > "$WORK/out7c2" 2>&1; rc=$?
refute "only --git-email: exits non-zero" eq "$rc" 0
refute "only one flag: target not created" test -e "$WORK/p7c"

P7D="$WORK/p7d"; mkdir -p "$P7D"; git -C "$P7D" init -q
git -C "$P7D" config --local user.name "Existing Person"
git -C "$P7D" config --local user.email "existing@example.com"
scaffold "$P7D" --name demo --git-name "Jane Doe" --git-email "jane@example.com" --dry-run > "$WORK/out7d-dry" 2>&1
check "differing identity, dry-run: kept" eq "$(git -C "$P7D" config --local --get user.name)" "Existing Person"
scaffold "$P7D" --name demo --git-name "Jane Doe" --git-email "jane@example.com" > "$WORK/out7d" 2>&1; rc=$?
check "differing identity: exits 0" eq "$rc" 0
check "differing identity: user.name kept without --force" eq "$(git -C "$P7D" config --local --get user.name)" "Existing Person"
check "differing identity: user.email kept without --force" eq "$(git -C "$P7D" config --local --get user.email)" "existing@example.com"
check "differing identity: the script says it was kept" has "$WORK/out7d" "keep (differs)"
check "differing identity: the one in effect is printed" has "$WORK/out7d" "authored as Existing Person <existing@example.com> (from the repo's local config)"
scaffold "$P7D" --name demo --git-name "Jane Doe" --git-email "jane@example.com" --force > "$WORK/out7d-force" 2>&1
check "differing identity: replaced with --force" eq "$(git -C "$P7D" config --local --get user.name) <$(git -C "$P7D" config --local --get user.email)>" "Jane Doe <jane@example.com>"

scaffold "$WORK/p7e" --name demo --git-name "Jane Doe" --git-email "jane@example.com" --dry-run > "$WORK/out7e" 2>&1
check "both flags, dry-run: announced" has "$WORK/out7e" "would set local git identity: Jane Doe <jane@example.com>"
refute "both flags, dry-run: target not created" test -e "$WORK/p7e"

# bd init must commit with the identity just set, and the hook must follow core.hooksPath.
# A stand-in `bd` does what matters here: creates .beads/, repoints core.hooksPath, commits.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/bd" <<'EOF'
#!/usr/bin/env sh
[ "$1" = init ] || exit 0
mkdir -p .beads/hooks
git config core.hooksPath .beads/hooks
git commit -q --allow-empty -m "bd init"
EOF
chmod +x "$WORK/bin/bd"
clear_global_config
P7F="$WORK/p7f"
PATH="$WORK/bin:$PATH" scaffold "$P7F" --name demo --git-name "Jane Doe" --git-email "jane@example.com" > "$WORK/out7f" 2>&1; rc=$?
check "with bd: exits 0" eq "$rc" 0
check "with bd: the commit bd init makes uses the per-project identity" eq "$(git -C "$P7F" log -1 --format='%an <%ae> / %cn <%ce>')" "Jane Doe <jane@example.com> / Jane Doe <jane@example.com>"
check "with bd: hook lands in core.hooksPath" test -x "$P7F/.beads/hooks/commit-msg"
refute "with bd: no stray hook in .git/hooks" test -e "$P7F/.git/hooks/commit-msg"

# no identity anywhere: say so, and do not let bd init commit
P7G="$WORK/p7g"
PATH="$WORK/bin:$PATH" scaffold "$P7G" --name demo > "$WORK/out7g" 2>&1; rc=$?
check "no identity: exits 0" eq "$rc" 0
check "no identity: clear warning" has "$WORK/out7g" "WARN: no git identity resolves"
check "no identity: bd init skipped" has "$WORK/out7g" "skip: bd init"
refute "no identity: bd init did not run" test -e "$P7G/.beads"
refute "no identity: no commit was made" git -C "$P7G" rev-parse -q --verify HEAD

# a hooks dir inherited from the global config is shared by every repo: never written to
set_global_identity
mkdir -p "$WORK/shared-hooks"
git config --global core.hooksPath "$WORK/shared-hooks"
scaffold "$WORK/p7h" --name demo > "$WORK/out7h" 2>&1; rc=$?
scaffold "$WORK/p7h-dry" --name demo --dry-run > "$WORK/out7h-dry" 2>&1
PATH="$WORK/bin:$PATH" scaffold "$WORK/p7h-dry" --name demo --dry-run > "$WORK/out7h-dry-bd" 2>&1
git config --global --unset core.hooksPath
check "global core.hooksPath: exits 0" eq "$rc" 0
check "global core.hooksPath, dry-run: says the hook would not be installed" has "$WORK/out7h-dry" "would NOT be installed into a shared hooks dir"
refute "global core.hooksPath, dry-run: does not promise the hook" grep -qE 'would create: .*commit-msg' "$WORK/out7h-dry"
check "global core.hooksPath, dry-run with bd: the hook follows bd init's hooks dir" has "$WORK/out7h-dry-bd" "would create: commit-msg hook"
check "global core.hooksPath: nothing written to the shared dir" eq "$(find "$WORK/shared-hooks" -mindepth 1 | wc -l | tr -d ' ')" 0
check "global core.hooksPath: the script says so" has "$WORK/out7h" "not installing into a shared hooks dir"

# an identity that exists only in the system config is found before `git init` too
clear_global_config
git config --file "$GIT_CONFIG_SYSTEM" user.name "System Tester"
git config --file "$GIT_CONFIG_SYSTEM" user.email "system@example.com"
(unset GIT_CONFIG_NOSYSTEM; scaffold "$WORK/p7i" --name demo --dry-run > "$WORK/out7i" 2>&1)
: > "$GIT_CONFIG_SYSTEM"
check "system-scope identity, dry-run on a new dir: printed with its source" has "$WORK/out7i" "authored as System Tester <system@example.com> (from the system git config)"

echo
echo "passed: $PASS   failed: $FAIL"
[[ "$FAIL" -eq 0 ]]
