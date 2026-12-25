# Model roster

Copy to `docs/agents/roster.md` and keep it current. The rows are the setup this workflow was developed with in December 2026. Replace them with what you have: names, prices and limits change.

| Tier | Example | Paid by | Use for | Limits |
|---|---|---|---|---|
| Free, fast | DeepSeek V4.1 Flash free, through OpenCode | Free quota, resets daily (18:00 local time here) | Levels 1–2, one or two tickets a day | When the quota ends, move the same session to the default. The service may refuse free models while the paid plan is active |
| Cheap default | DeepSeek V4.1 Flash, thinking level high, through OpenCode Go | Subscription | Levels 1–4: most of the work, tests, fixes, cross-checks | Plan limit |
| Free, strong, slow | Kimi K3.1 Pro, thinking level high, through NVIDIA's API | Free | One hard, isolated task at a time that nothing waits for | Time-outs when busy. Retry the same session; never switch its model. Never the only worker running |
| Strong | Claude Sonnet or Opus sub-agent | Subscription | Take-over after three failed audits | One at a time |
| Judge | Claude Opus | Subscription | Orchestrator and blind auditor | Batch the audits |

**Privacy:** a model's provider sees the code in the worktree. List here which providers may see this project.

## Record

| Date | Model | Task and level | Rounds to PASS | Notes |
|---|---|---|---|---|
