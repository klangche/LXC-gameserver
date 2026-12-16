# Context management

- Read only the files needed for the current task.
- Split work when the required context becomes too large for reliable execution. Hand over with the `handoff` skill: a short `Handoff:` note in the issue, so the next agent does not re-read the conversation.
- Starting on an issue with a `Handoff:` comment: read that first and follow the `handoff` skill.
- Use specialized agents or skills for planning, implementation, debugging, and review when available.
- Prefer quiet test, build, and lint output. Expand output only when diagnosing a failure.
- Do not paste large skill bodies into canonical instructions. Reference the source module instead.
