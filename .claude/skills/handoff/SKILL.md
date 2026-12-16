---
name: handoff
description: Write or read a handoff so the next agent starts small. Use
  when stopping with work unfinished, near 60% of the context budget,
  when passing a diagnosis to the fixing Builder, and when starting
  on an issue or pull request that already has a Handoff comment.
---
# Handoff

A new agent should start from a short note, not by re-reading a long
conversation or re-exploring the repository (AGENTS.md section 5).

## Write

Builder to Reviewer needs no note: the pull request description is the
handoff (AGENTS.md section 6). Otherwise post one comment on the issue
(no issue access: the pull request description; neither: your final
reply to the owner, never an extra file). Start it with
`Handoff:` and keep it under 150 words. Fill every line; write `none`
rather than dropping one.

```text
Handoff: <issue> <one-line goal>
State: branch <name>, PR <link or none>, last commit <sha>
Done: <what is finished, with the check and its result>
Next: <the first concrete action, one line>
Read: <only the files the next agent needs, paths>
Decided: <choices already made by the owner; do not re-ask>
Open: <questions for the owner, or none>
Not verified: <what was not run, or none>
```

- Facts only. No narration of how you got there.
- `Read` lists paths, never file contents. Short and exact beats complete.
- A newer handoff replaces older ones: edit or note "superseded".

## Read

1. Read the issue and its latest `Handoff:` comment. Nothing else yet.
2. Run the check named in `Done` first. Fails: trust the code, not the
   note, and say so in the issue.
3. Open only the files in `Read`. Look wider only when the task needs it.
4. Never re-ask what `Decided` lists (AGENTS.md section 1).
