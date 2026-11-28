# project-kit

A Claude Code **plugin + marketplace** that bootstraps a new project with the standard setup —
**beads** (issue tracking), **uv** (Python), twin **CLAUDE.md**/**AGENTS.md** instruction files,
and **GitHub Actions CI** — and gives a repeatable way to **research new tooling** for that setup.

The defaults encode the github-map profile: an applied-ML / data-engineering archetype, agentic dev
(beads + Claude Code), and **CI on every new repo** — the highest-return gap that `github-map/story`
identified (only 3 of 83 repos had active CI).

## Skills

| Skill | Command | What it does |
|-------|---------|--------------|
| scaffold | `/project-kit:scaffold` | Lay down the standard scaffold into a new project, then help fill `CLAUDE.md`. |
| research-setup | `/project-kit:research-setup <need>` | Research, score, and record a candidate tool; wire it in if adopted. |
| humanizar | `/project-kit:humanizar <draft>` | Review your own academic draft with explained edits, preserving citations and flagging unsupported claims. |

## Agent workflow laboratory

Use a dedicated lab branch to trial skills, playbooks and runbooks, then promote
validated changes through small PRs. See the [laboratory playbook](docs/agent-workflow-lab.md)
and its [experiment record](docs/experiments/TEMPLATE.md). This is an opt-in
manual workflow; scaffolding does not create branches or install capabilities.

## The scaffold

`scripts/scaffold.sh <target-dir> [options]` does the deterministic work (the skill drives it):

```
--name NAME        Project name (default: basename of target dir)
--profile P        data | python | minimal   (default: data)
--python X.Y       Python version (default: 3.11)
--no-data          Skip data/{bronze,silver,gold}
--no-github        Skip .github/ (CI + smoke test, dependabot, PR template, CODEOWNERS)
--no-mcp           Skip .mcp.json (playwright/context7)
--backup           Back up existing files to <file>.bak-<ts>
--force            Overwrite existing files
--dry-run          Print actions, change nothing
```

**Non-destructive by default**: existing files are skipped (no overwrite without `--force`/`--backup`),
and `bd init` is skipped if `.beads/` already exists.

**Profiles**
- `data` (default) — data-eng archetype: `src/` layout, `data/{bronze,silver,gold}`, polars/duckdb deps, data-conventions in `CLAUDE.md`.
- `python` — plain uv library, no data dirs.
- `minimal` — beads + `CLAUDE.md`/`AGENTS.md` + `.gitignore` only; no build/CI.

What gets laid down (data profile): `pyproject.toml`, `.gitignore`, `src/<pkg>/`, `data/{bronze,silver,gold}/`,
`.claude/settings.json` (bd-prime hooks) + `.claude/settings.local.json` (minimal safe perms),
`CLAUDE.md` + `AGENTS.md`, `.beads/` (via `bd init`), a collab-ready `.github/`
(`workflows/ci.yml` + `tests/test_smoke.py`, `dependabot.yml`, `pull_request_template.md`, a commented
`CODEOWNERS`), and optional `.mcp.json`. Then `uv sync`.

## Install

```bash
/plugin marketplace add ~/Code/project-kit
/plugin install project-kit@project-kit-local
```

Or add to `~/.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "project-kit-local": { "source": { "source": "directory", "path": "/path/to/project-kit" } }
  },
  "enabledPlugins": { "project-kit@project-kit-local": true }
}
```

Restart the session for Claude Code to load the plugin. To use the script standalone, set
`PROJECT_KIT_HOME` to this repo (defaults to `~/Code/project-kit`).

## Global installs (optional, outside the scaffold)

Tools the research log adopted for needs that not every project has. They are installed once per
machine, not by `scripts/scaffold.sh`; see `catalog/setup-options.md` for the verdicts.

| Need | Install | Verdict |
|------|---------|---------|
| Editable diagrams that export to PNG/SVG for a report | `/plugin marketplace add jgraph/drawio-mcp` then `/plugin install drawio@drawio` | adopt (2026-11-02) |
| Programmatic video and animated diagrams | `npx skills add remotion-dev/skills -g` (needs Node and Chrome) | trial (2026-11-02) |
| Algorithm and math animations in Python | `uv add --dev manim` in the project | trial (2026-11-02) |

## Capability versioning

The [capability versioning contract](docs/capability-versioning.md) defines how
skills, playbooks and runbooks are released, pinned and upgraded per repository.
The first pilot is manual; a package manager and generated lockfile are not
implemented by this contract.

## Requirements

`bd` (beads) and `uv` on PATH for those steps; the script prints a hint and continues if either is missing.
