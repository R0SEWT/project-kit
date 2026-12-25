## No AI attribution in git

Never add `Co-Authored-By` lines for Claude or any other AI assistant, nor a "Generated with"
footer, to commits or pull requests. Commits are authored by the human who makes them.

- The `commit-msg` hook (in `core.hooksPath`, else `.git/hooks`) strips such lines before the
  commit is created. Human and Dependabot co-authors are kept.
- When the project has GitHub Actions CI, the `test` job fails if a commit introduced by a
  pull request or a push carries one.
- `.claude/settings.json` sets `attribution` to empty strings, so Claude Code adds none.

The hook and CI read commit messages only; for pull request descriptions this rule and the
Claude Code setting are the guard.

Accepted limitation: the hook and CI match a fixed list of assistant names (`ai='...'`)
anywhere in a co-author line. A human co-author whose name or address contains one of them
(for example "Devin", or an `@openai.com` address) is stripped and rejected too, and an
assistant that is not on the list is not caught. Workaround: narrow or extend that list in the
hook and in the CI step together, keeping the two identical.

When AI use has to be disclosed, do it in the project's documentation (for example
`README.md`), not in git metadata.
