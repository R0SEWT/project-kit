## No AI attribution in git

Never add `Co-Authored-By` lines for Claude or any other AI assistant, nor a "Generated with"
footer, to commits or pull requests. Commits are authored by the human who makes them.

- The `commit-msg` hook (in `core.hooksPath`, else `.git/hooks`) strips such lines before the
  commit is created. Human and Dependabot co-authors are kept, unless their name or address
  contains one of the assistant names in the hook's `ai=` list (for example `devin`).
- When the project has GitHub Actions CI, the `test` job fails if one reaches a branch.
- `.claude/settings.json` sets `attribution` to empty strings, so Claude Code adds none.

When AI use has to be disclosed, do it in the project's documentation (for example
`README.md`), not in git metadata.
