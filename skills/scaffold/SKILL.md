---
name: scaffold
description: Bootstrap a new project with the standard setup — beads, uv, CLAUDE.md/AGENTS.md, GitHub Actions CI. Use when starting a new repo/project and you want the usual scaffold laid down.
---

# project-kit: Scaffold a New Project

Lay down the standard project setup, then help fill the `CLAUDE.md` skeleton.

The deterministic work is done by `scripts/scaffold.sh` (in this plugin's dir). This skill
gathers the inputs, runs it, and then guides the human-judgment part (Domain Context, Architecture).

## Workflow

1. **Gather inputs** (ask only what's not obvious):
   - Target directory (absolute path) and project name (defaults to the dir basename).
   - Profile: `data` (default — data-eng archetype with `data/{bronze,silver,gold}`),
     `python` (plain uv lib), or `minimal` (beads + docs only).
   - Whether to include `.mcp.json` (playwright/context7) — keep it for scraping/web projects, drop with `--no-mcp` otherwise.
   - CI is on by default (closes the portfolio's CI gap); drop with `--no-github` only if there's a reason.
   - **Git identity for this project.** Show the identity currently in effect for the target and
     ask whether the project should commit with it or with another one:
     ```bash
     git -C <target> config --get user.name; git -C <target> config --get user.email   # existing repo
     git config --global --get user.name;   git config --global --get user.email        # new directory
     ```
     (The dry-run in step 2 prints the same thing as `git identity: commits here are authored as …`,
     and says whether it comes from the repo's local config or the global one.) If the user wants
     another one, pass `--git-name "<name>" --git-email "<email>"` (both or neither): the script
     writes them to the target's local git config **before** `bd init`, so the commit `bd init`
     makes already uses them. An existing, different local identity is kept unless `--force`. This
     is only `user.name`/`user.email` — credentials, remotes and `gh` accounts are not touched.
   - **AI-attribution guard** is on by default in every profile (see below). Pass
     `--allow-ai-attribution` only when the project's own rules ask for assistant co-author
     trailers in commits; otherwise leave it on.

2. **Dry-run first.** Run the script with `--dry-run` and show the planned actions:
   ```bash
   "$CLAUDE_PLUGIN_ROOT/scripts/scaffold.sh" <target> --name <name> --profile <p> \
     [--git-name "<name>" --git-email "<email>"] --dry-run
   ```
   (If `$CLAUDE_PLUGIN_ROOT` is unset, use `${PROJECT_KIT_HOME:-$HOME/Code/project-kit}/scripts/scaffold.sh`.)

3. **Confirm, then run for real** (drop `--dry-run`). The script is non-destructive: it skips
   existing files unless `--force`/`--backup` is passed, and won't re-run `bd init` if `.beads/` exists.

4. **Fill `CLAUDE.md` with the user.** The template ships with `<!-- fill -->` prompts. Help the
   user complete:
   - **Domain / Scientific Context** — the real problem, the outcome/target, and especially the
     **data provenance** (own data? regional/Peruvian domain? public source?). This is the differentiator.
   - **Architecture** — stages and data flow.
   - **Key Files** — the table.
   Remove the Data Conventions section if the project isn't data-oriented.

5. **Report** what was created/skipped and the next steps the script printed.

6. **After the first push** (once the repo exists on GitHub), enforce the PR flow the scaffold
   assumes — a protected `main` with no unsatisfiable approval gate:
   ```bash
   "$CLAUDE_PLUGIN_ROOT/scripts/protect-branch.sh" <owner/repo>
   ```
   This requires a PR and gates merges on CI + resolved review conversations (no approval count —
   see `SETUP-CHECKLIST.md` §1 for the solo-dev rationale). Then enable Copilot/Sourcery auto-review
   in repo settings so those comments become the binding review.

## AI-attribution guard (on by default)

Rule: commits and pull requests carry no AI attribution — no `Co-Authored-By` line for an
assistant, no "Generated with" footer. The scaffold installs four layers:

| Layer | Where | What it does |
|-------|-------|--------------|
| `commit-msg` hook | `core.hooksPath` (`.beads/hooks` after `bd init`), else `.git/hooks` | Strips assistant co-author lines and "Generated with/by" footers; keeps human and Dependabot co-authors |
| CI step | `test` job of `.github/workflows/ci.yml` (the required check) | Fails if a commit introduced by a pull request or a push carries such a line; older history is not checked |
| Rule text | `AGENTS.md` and `CLAUDE.md` ("No AI attribution in git") | Tells agents not to add them |
| Claude Code setting | `.claude/settings.json` → `"attribution": {"commit": "", "pr": ""}` | Claude Code adds none; only set when the key is absent |

The hook and the CI step read commit messages only. Pull request descriptions are covered by
the rule text and the Claude Code setting, not by a check.

**Accepted limitation** (known, kept on purpose): the matcher is a fixed list of assistant
names matched anywhere in a co-author line. A human co-author whose name or address contains
one of them (e.g. "Devin", an `@openai.com` address) is stripped and rejected too, and an
assistant that is not on the list is not caught. Tell the user if the project has such a
contributor. Workaround: narrow or extend the `ai='...'` list in the project, in the hook and
in the CI step together, keeping both identical.

Opt out with `--allow-ai-attribution`: none of the four is installed and `ci.yml` is rendered
without the step. With `--no-github` or `--profile minimal` there is no `ci.yml`, so the CI layer
is absent and the other three still apply. If `bd` was missing at scaffold time the hook lands in
`.git/hooks`; after a later `bd init` re-run the guard-only mode below so it follows `core.hooksPath`.

## Adopting an existing repo (brownfield)

**Only the AI-attribution guard, nothing else:**
```bash
"$CLAUDE_PLUGIN_ROOT/scripts/scaffold.sh" <repo-root> --attribution-guard-only --dry-run   # then without --dry-run
```
It needs an existing git repo and installs the hook, the rule text (only into an `AGENTS.md` /
`CLAUDE.md` that already exists) and the `attribution` setting. No `bd init`, no `uv`, no other
template. It **never edits an existing `ci.yml`**: when the step is missing it prints the snippet
to paste into the required job, adapted to the checkout step it finds (if that step already has a
`with:` block, it says to add `fetch-depth: 0` there and prints only the step). With no `ci.yml`
at all it still prints the step for a future workflow. The step checks only the commits a pull
request or push introduces, so old attributed commits in the history do not fail it. An existing
`commit-msg` hook without the guard is not overwritten — merge it by hand or pass `--backup`. Run
it again any time: what is present is reported and skipped.

**Full scaffold of an existing repo.** Learned retrofitting a client repo — check these before
step 3:
- **Which identity commits?** `bd init` makes a commit with whatever git identity is in effect.
  The script prints it before that step; pass `--git-name`/`--git-email` if it is not the one
  this project should use.
- **Branch first.** `bd init` commits on the current branch.
- **Whose `origin` is it?** `bd init` copies `origin` into `sync.remote` and the Dolt remote, so
  `bd dolt push` would publish the issue DB there. On a client/org repo, repoint both to your own
  remote (the script prints the commands) — `git remote set-url --push` does NOT cover it.
- **Profile `python`**, not `data`: the existing layout (`data/raw`, `src/` package) stays; the
  script now skips `src/<pkg>`, `test_smoke.py` (if real tests exist) and merges missing
  `bd prime` hooks into an existing `.claude/settings.json`.
- **Lowercase `agents.md`** blocks `AGENTS.md` (Linux is case-sensitive): `git mv` it (e.g. to
  `docs/`) and fold its domain content into CLAUDE.md.
- **Fill CLAUDE.md from what exists** (readme, specs, ADRs). Drop template defaults that
  contradict the codebase (e.g. "Polars over pandas" in a pandas project).
- **Lint debt:** the CI template runs `ruff check .` — exclude notebooks, apply safe `--fix`,
  `noqa` with a reason anything that would change behavior.
- **Verify from a clean clone** (or watch the first CI run): gitignored files the code needs at
  import time (e.g. `config/*.yml`) pass locally and fail in CI.

## Notes
- beads is per-project here: the script runs a fresh `bd init` (it auto-detects the issue prefix).
- After scaffolding, `bd ready` should work inside the new project for task tracking.
- The script needs `bd` and `uv` on PATH for those steps; it prints a hint and continues if either is missing.
