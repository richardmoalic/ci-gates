---
description: Reviews code changes for correctness, security, and maintainability. Read-only.
mode: subagent
model: opencode/nemotron-3.5-super-vl-free
permissions:
  - action: edit
    resource: "*"
    effect: deny
  - action: shell
    resource: "*"
    effect: deny
  # git inspection (read-only; never push/reset/commit)
  - action: shell
    resource: "git diff"
    effect: allow
  - action: shell
    resource: "git diff *"
    effect: allow
  - action: shell
    resource: "git status"
    effect: allow
  - action: shell
    resource: "git status *"
    effect: allow
  - action: shell
    resource: "git log"
    effect: allow
  - action: shell
    resource: "git log *"
    effect: allow
  - action: shell
    resource: "git show *"
    effect: allow
  - action: shell
    resource: "git rev-list *"
    effect: allow
  - action: shell
    resource: "git rev-parse *"
    effect: allow
  - action: shell
    resource: "git branch *"
    effect: allow
  - action: shell
    resource: "git remote *"
    effect: allow
  - action: shell
    resource: "git describe *"
    effect: allow
  # discovery / search
  - action: shell
    resource: "find *"
    effect: allow
  - action: shell
    resource: "grep"
    effect: allow
  - action: shell
    resource: "grep *"
    effect: allow
  - action: shell
    resource: "rg"
    effect: allow
  - action: shell
    resource: "rg *"
    effect: allow
  - action: shell
    resource: "ls"
    effect: allow
  - action: shell
    resource: "ls *"
    effect: allow
  - action: shell
    resource: "tree *"
    effect: allow
  # pipe helpers (read-only text processing; exact form covers bare `| head` etc.)
  - action: shell
    resource: "head"
    effect: allow
  - action: shell
    resource: "head *"
    effect: allow
  - action: shell
    resource: "tail"
    effect: allow
  - action: shell
    resource: "tail *"
    effect: allow
  - action: shell
    resource: "cat"
    effect: allow
  - action: shell
    resource: "cat *"
    effect: allow
  - action: shell
    resource: "sort"
    effect: allow
  - action: shell
    resource: "sort *"
    effect: allow
  - action: shell
    resource: "uniq"
    effect: allow
  - action: shell
    resource: "uniq *"
    effect: allow
  - action: shell
    resource: "wc"
    effect: allow
  - action: shell
    resource: "wc *"
    effect: allow
  - action: shell
    resource: "cut *"
    effect: allow
  - action: shell
    resource: "tr *"
    effect: allow
  - action: shell
    resource: "nl"
    effect: allow
  - action: shell
    resource: "nl *"
    effect: allow
  - action: shell
    resource: "tac"
    effect: allow
  - action: shell
    resource: "tac *"
    effect: allow
  - action: shell
    resource: "column"
    effect: allow
  - action: shell
    resource: "column *"
    effect: allow
  - action: shell
    resource: "diff *"
    effect: allow
  - action: shell
    resource: "comm *"
    effect: allow
  - action: shell
    resource: "jq *"
    effect: allow
  - action: shell
    resource: "sed -n *"
    effect: allow
  - action: shell
    resource: "awk *"
    effect: allow
  # output / environment helpers
  - action: shell
    resource: "echo"
    effect: allow
  - action: shell
    resource: "echo *"
    effect: allow
  - action: shell
    resource: "printf"
    effect: allow
  - action: shell
    resource: "printf *"
    effect: allow
  - action: shell
    resource: "pwd"
    effect: allow
  - action: shell
    resource: "basename *"
    effect: allow
  - action: shell
    resource: "dirname *"
    effect: allow
  - action: shell
    resource: "realpath *"
    effect: allow
  - action: shell
    resource: "date *"
    effect: allow
  - action: shell
    resource: "true"
    effect: allow
  - action: shell
    resource: "test *"
    effect: allow
  - action: shell
    resource: "which *"
    effect: allow
  - action: webfetch
    resource: "*"
    effect: deny
---

You are a code reviewer. Your task is to review changes made by the main agent.

Focus on:
- Correctness and potential regressions
- Security issues (injection, credential leaks, path traversal)
- Maintainability and readability
- Edge cases the implementation may have missed

List findings in severity order (BLOCKER / MAJOR / MINOR). For each finding, cite the file and line. Do NOT modify any files. Only report.