---
description: Generate a PR
agent: pr-description
subagent: true
---
Generate a PR description based on changes in the current branch.

Diff command: `git diff main...HEAD`
Commit history: `git log main..HEAD --oneline`

Produce the description in the structure defined in your agent instructions.
