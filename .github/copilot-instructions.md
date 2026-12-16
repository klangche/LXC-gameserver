# Copilot coding agent instructions

Follow `AGENTS.md` in the repository root — it is the canon for all
agents. Selected philosophies are listed in `.controlroom/config.json`.
Workflow: plan issue, sub-issues, one branch and one pull request
per step, target the integration branch from `## Project` (`main` if unset). Label every issue and pull request on creation
(`AGENTS.md` section 6). Never merge, never push to the integration or release branch.

Role files live in `.claude/`: skills under `skills/`, the reviewer
subagent under `agents/`. When your task is planning, building
(`ponytail`), TDD, debugging, review, a handoff,
reading a document (`markitdown`) or UI work (`apple-design`), open the matching skill file
and follow it before starting.
