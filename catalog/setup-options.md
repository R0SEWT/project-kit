# Setup Options — Research Log

Append-only log of tooling evaluated for the kit. Newest first. Each entry is produced by the
`research-setup` skill. Verdicts: **adopt** (wire into the kit) · **trial** (use once, revisit) ·
**reject** (not a fit).

Format per entry:

```
## YYYY-MM-DD — <need>
- **Candidate**: <name> (<link>)
  - What it does: <one line>
  - Fit: <stack/profile fit, overlap notes>
  - Maintenance: <last release / activity>
  - Verdict: adopt | trial | reject — <rationale>
  - Wiring (if adopt): <what changed in templates/ or README>
```

---

<!-- entries below -->

## 2026-11-28 — Reviewing claims and evidence in an academic draft

An author working in Claude Code needs to review a Spanish-language manuscript, see the reason for each proposed edit, and follow the course's disclosure policy. The main fit criterion is whether a reviewer can connect each claim to its evidence.

- **Candidate** — [humanizar](../skills/humanizar/SKILL.md), maintained in project-kit.
  - Fit: high. In two Claude Code trials the skill preserved a numerical interval and citation, questioned a national extrapolation, and honored a comments-only course policy. The bundled instructions need no extra runtime.
  - Maintenance: the editorial guidance and its [sources and examples](../skills/humanizar/references/criterios.md) ship together in the plugin and can be reviewed in Git.
  - Verdict: **adopt** as an optional plugin command. The README and plugin listings expose `/project-kit:humanizar`.
- **Candidate** — [Vale](https://docs.vale.sh/topics/styles), a configurable prose linter.
  - Fit: partial. A reproducible rule can flag a disallowed phrase or inconsistent term. Such alerts alone cannot decide whether a result from one site supports a national conclusion. This comparison used its documentation.
  - Maintenance: [v3.29.0](https://github.com/vale-cli/vale/releases/tag/v3.29.0) was released on 2026-11-26.
  - Verdict: **reject** for this task. Configuring a separate linter adds a dependency while leaving the evidence review to the author.

## 2026-11-02 — diagrams for a Quarto→Word report and animated diagrams for a project video

Need: (a) architecture and pipeline diagrams that land as PNG in a Quarto→Word report and stay
editable, and (b) animated diagrams (a concurrent pipeline, K-Means iterating) for a graded project
video. Constraint: CLI-driven, free, reproducible from the repo; no paid API. Context: TB2 of the
concurrency course (`aire-distribuido`), where the video was first assembled by hand with
asciinema + edge-tts + ffmpeg.

- **Candidate**: draw.io official plugin + MCP (https://github.com/jgraph/drawio-mcp)
  - What it does: the `drawio` skill writes native `.drawio` files from XML/Mermaid, exports PNG/SVG/PDF
    with the XML embedded (so the export stays editable), or opens a URL in app.diagrams.net; the same
    repo ships `@drawio/mcp` (stdio tool server) and a hosted MCP App server; `search_shapes` covers
    10,000+ shapes (AWS, Azure, GCP, Kubernetes, UML, BPMN).
  - Fit: strong. Report diagrams become a versioned `.drawio` next to the PNG, which is what the
    reproducibility value asks for. Mermaid input means the diagrams in `CLAUDE.md`/docs can be reused.
    PNG export needs draw.io Desktop; the URL route needs nothing. No overlap with installed tools.
  - Maintenance: ★5.7k, Apache-2.0, pushed 2026-11-02; npm `@drawio/mcp` 1.10.1 (2026-10-30).
  - Verdict: **adopt** — official, zero-config, and it fills a gap every report-bearing project has.
  - Wiring: README "Global installs" lists the plugin (`/plugin marketplace add jgraph/drawio-mcp`,
    `/plugin install drawio@drawio`). Not added to `templates/mcp.json.tmpl`: the plugin bundles the MCP.
- **Candidate**: Remotion Agent Skills (https://github.com/remotion-dev/skills)
  - What it does: official skills (`/remotion-create`, `/remotion-markup`, `/remotion-render`, captions,
    maps) for programmatic video in React, rendered headless with Chrome; `npx skills add remotion-dev/skills`.
  - Fit: good for the video need (animated pipeline, counters, transitions) and far above hand-made
    ffmpeg montages in polish. Costs a Node/React toolchain in a uv/Python stack, so it stays a
    per-project install, not a scaffold default. Renders need Chrome (present on this machine).
  - Maintenance: ★6.1k, pushed 2026-11-02; remotion 4.0.540 on npm (2026-11-02). Free for individuals
    and small teams (company license above 3 people: check before using at work).
  - Verdict: **trial** — use it for the TB2 video in `aire-distribuido`; revisit after that render.
- **Candidate**: Manim skill (https://github.com/awesome-skills/manim-skill) over ManimCE
  - What it does: a skill that teaches Claude ManimCE 0.22 (Python ≥3.11) for algorithm and math animations.
  - Fit: ManimCE itself fits the stack perfectly (uv-installable, Python, no Node) and is the better
    tool for "watch K-Means iterate"; the skill wrapper is tiny (★10) and could be replaced by the
    ManimCE docs via context7. Overlaps with Remotion for everything that is not math.
  - Maintenance: skill pushed 2026-10-30, MIT; ManimCE is mature and active.
  - Verdict: **trial** — only for the algorithm scenes, via `uv add --dev manim`; the skill is optional.
- **Candidate**: claude-mermaid MCP (https://github.com/veelenga/claude-mermaid)
  - What it does: live-reload preview of Mermaid diagrams while Claude edits them.
  - Fit: Mermaid already renders in GitHub and in Quarto, and draw.io accepts Mermaid as input, so the
    preview is the only thing it adds. Not worth a third diagram tool.
  - Maintenance: ★221, MIT, pushed 2026-11-02.
  - Verdict: **reject** — overlap with draw.io (Mermaid input) and with GitHub's own rendering.
- **Not adopted as defaults**: none of these enter `scripts/scaffold.sh`; diagrams and video are
  per-project needs, so the kit records them as global/optional installs and the research verdict.

## 2026-09-24 — a home for a project's gitignored data

Need: every data project gitignores `data/{bronze,silver,gold}`, but the kit never says where that
data lives or how to rebuild it. Constraint: CLI-driven, no secrets in the repo, private data stays
private, and the profile's differentiator (own data, Peruvian regional domain) can be published when
it is ours to publish.

- **Candidate**: Hugging Face dataset repos (https://huggingface.co/docs/hub/datasets)
  - What it does: versioned (git + Xet) dataset hosting with a card, a viewer and one-line download
    (`hf download`, `datasets.load_dataset`); public or private.
  - Fit: strong for **publishing own data** — a card, a license and a download line are the visibility
    the profile lacks. Weak as working storage: deleting a file frees no quota until history is squashed.
    Free accounts get 100 GB private; public storage is best-effort, and HF expects large public
    datasets to carry a card and be reusable by others.
  - Maintenance: `huggingface_hub` 2.0.0 (2026-09-24), very active.
- **Candidate**: Hugging Face Storage Buckets (https://huggingface.co/docs/hub/storage-buckets)
  - What it does: S3-like, non-versioned, mutable storage on the Hub (`hf sync`, `hf buckets cp`, or an
    S3-compatible gateway that rclone and DVC can use).
  - Fit: good for private working data (bronze/silver, checkpoints, rolling backups): deleting frees
    quota. Shares the 100 GB private tier. **A bucket is created public unless `--private` is passed**:
    create it private and check its visibility before uploading.
  - Maintenance: same library and CLI as above.
- **Candidate**: DVC (https://dvc.org)
  - What it does: pointer files in git, content in a remote (S3, GCS, SSH, Google Drive; an HF bucket
    through its S3 gateway).
  - Fit: a second versioning system next to git, for data the stack mostly regenerates. Worth it only
    when exact dataset versions must travel with the code.
  - Maintenance: 3.67.1 (2026-03-31), ★15.9k, active.
- **Candidate**: git-annex with rclone (`rclone gitannex`)
  - What it does: large files tracked by git-annex, content in any rclone remote.
  - Fit: DVC's niche with a steeper learning curve, and it overlaps with the HF path. Not needed.
  - Maintenance: rclone v1.75.1 (2026-09-04).
- **Current practice** (kept): remote silver on an own server via `$SILVER` (tesis_redes), or data
  regenerable from source (infelix).
- **Verdict**: **trial** — no project in the stack uses HF yet. In the next data project: an HF dataset
  repo (card + license) for data we publish and a **private** HF Storage Bucket for working data; DVC
  or git-annex only if a project needs dataset versions pinned to commits. Never publish third-party or
  personal data (course material, class recordings, PII). Revisit after one project ships.
- **Wiring**: not a default. `templates/CLAUDE.md.tmpl` gains a "Where it lives" fill prompt in Data
  Conventions listing these options next to `$SILVER` and regenerate-from-source, so every new data
  project states where its gitignored data lives and how to rebuild it.
  A deliberate exception to wiring only adopted tools: the prompt asks the question and lists the
  options, but installs no HF tooling. Ships in plugin 0.2.0.

## 2026-09-11 — tooling for a verified literature review (+ BibTeX for a LaTeX report)

Need: find, verify and cite ~9 recent papers (≤5 years) for a course deliverable, and produce a
`.bib` for a LaTeX report. Constraints: every DOI/venue/figure must be checkable (the deliverable
is graded on source quality), no paid API, and it must work from the CLI.

- **Candidate**: `claude-scholar` plugin — already installed (`openalex`, `doi-bibtex`,
  `check-refs`, `arxiv-metadata` skills)
  - What it does: OpenAlex queries, DOI → BibTeX, and a reference checker for LaTeX `.bib` files.
  - Fit: strong. No key, free, and `check-refs` closes the loop against the written report — which
    matches the reproducibility value better than a search-only tool.
  - Maintenance: installed plugin, in use.
  - Verdict: **adopt** — primary tool. Used for the PC1 review in `cursos/concurrente` (R0SEWT/concurrente#5).
- **Candidate**: direct REST calls to OpenAlex + Crossref + `doi.org` content negotiation (curl)
  - What it does: same data, one layer down; `api.crossref.org/works?query.bibliographic=` turned
    out to be **better than OpenAlex for CS venues** (found the ICPP/IEEE Access papers that
    OpenAlex relevance search buried), and `Accept: application/x-bibtex` on `doi.org` gives BibTeX.
  - Verdict: **adopt** as the fallback whenever a skill's results look thin. Worth knowing that
    OpenAlex `title_and_abstract.search` silently misses records with no stored abstract.
- **Candidate**: an academic MCP server — ScholarMCP (https://github.com/lstudlo/scholarmcp),
  `openags/paper-search-mcp` (https://github.com/openags/paper-search-mcp),
  `oksure/openalex-research-mcp` (https://github.com/oksure/openalex-research-mcp)
  - What they do: wrap OpenAlex/Crossref/Semantic Scholar/arXiv search, PDF ingestion, citation export.
  - Fit: heavy overlap with `claude-scholar` + `exa`, both already installed. PDF ingestion is the
    only real gap, and it did not come up: the deliverable needs metadata and DOIs, not full texts.
  - Verdict: **reject** for the template — revisit only if a project needs bulk PDF ingestion.
- **Candidate**: `exa` plugin (installed) for discovery
  - Verdict: **trial**, complementary — good at finding the *non-indexed* material (vendor blogs,
    a paper accepted but not yet in a DOI registry), weak for bibliographic metadata.
    It runs on a metered Exa API key, so under the no-paid-API constraint it stays optional —
    never part of the required verification path.
- **Friction found**: the **dblp API is behind a bot check** (`dblp.org/search/publ/api` returns an
  Anubis HTML challenge, HTTP 200). Don't script it; use Crossref for CS-venue coverage instead.
- **Wiring**: none. All adopted pieces are already installed or plain `curl`; nothing to add to
  `templates/`. Recorded here so the next literature task starts with Crossref in hand.

## 2026-06-02 — an MCP for SQLite

Need: an MCP server to let Claude query a local SQLite DB. Constraint: must fit the local data
stack and run as a stdio server (like the existing playwright/context7 npx servers).

- **Candidate**: `jparkerweb/mcp-sqlite` — eQuill Labs (https://github.com/jparkerweb/mcp-sqlite)
  - What it does: full SQLite interaction — `list_tables`, `get_table_schema`, CRUD, raw `query`.
  - Runtime: Node/`npx` (matches the existing MCP pattern). stdio: yes.
  - Maintenance: v1.0.9 (2026-04-04), 107★, MIT — actively maintained.
  - Fit: clean, but **the stack is DuckDB/Parquet + Polars, not SQLite** (and beads uses dolt).
    Low default-fit; only useful in a project that actually ships a `.sqlite` file.
- **Candidate**: official `modelcontextprotocol/sqlite` reference server
  (https://glama.ai/mcp/servers/@modelcontextprotocol/sqlite)
  - What it does: SELECT/INSERT/UPDATE/DELETE, schema mgmt, `memo://insights` resource.
  - Fit: it's a reference/demo server; same SQLite-vs-DuckDB mismatch.
- **Verdict**: **trial** (per-project only, never in the default template) — if a project uses SQLite,
  add `jparkerweb/mcp-sqlite` to that project's `.mcp.json`. Do **not** wire into `templates/mcp.json.tmpl`.
- **Follow-up (higher value)**: research a **DuckDB MCP server** — that matches the real stack
  (DuckDB over parquet, `$SILVER`) and would be a stronger candidate for the template.
