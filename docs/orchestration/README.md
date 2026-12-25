# Orchestrated delivery kit

A way of working for AI coding agents: one strong model plans, cheap or free models do the work, scripts prove it, and a fresh model audits it. It isn't tied to a tool or a language.

| File | What it is |
|---|---|
| `SKILL.md` | The workflow. The only file an agent must read |
| `templates/` | Ticket, worker brief, audit brief and model roster |
| `scripts/jobs.py` | Runs long commands and waits for them without using tokens. Works with any agent |
| `scripts/remote-check.sh` | Tests a branch on a second computer over SSH |
| `scripts/oc-task`, `oc-task.json` | Optional: starts, continues and reads OpenCode workers |

## Use it in a project

1. Copy this folder into the project as `docs/orchestration/`, and the scripts into `scripts/`.
2. Add this line to `AGENTS.md`, or to the instruction file your tool reads:
   `Read docs/orchestration/SKILL.md before planning or delegating work, and follow it.`
3. Fill in `templates/roster.md` with your models, the command lists in `agent-rules.json`, and the model lists in `oc-task.json` if you use OpenCode.
4. Say to your agent: *"You are the orchestrator. Set this project up as SKILL.md section 2 says, then show me the ticket breakdown."*

In Claude Code you can also install it for every project: copy the folder to `~/.claude/skills/orchestrated-delivery/`. For any other tool, step 2 is enough, or attach `SKILL.md` to your first message.

## OpenCode workers

```bash
scripts/oc-task start login opencode-go/deepseek-v4.1-flash@high .worktrees/login brief.md
scripts/oc-task wait-idle login
scripts/oc-task say login "The gate failed: ..."
```

A worker wakes itself after a long command with:

```bash
python3 scripts/jobs.py run tests --wake 'scripts/oc-task say login "$JOB_MESSAGE"' -- "make test"
```

The human answers permission questions in the OpenCode app. The permission list prevents accidents. It isn't a sandbox.

## Antigravity workers

```bash
scripts/agy-task run gemini-helium-medium .worktrees/login brief.md
scripts/agy-task run gemini-helium-medium .worktrees/login fix.md --conversation <id> --timeout 20m
```

Both scripts read their command rules from `scripts/agent-rules.json`, and agree on every command listed there. They differ on the rest: OpenCode asks the human, while headless `agy` refuses, because nobody can answer. `agy-task` exits non-zero when anything was refused or the call failed. `agy` expands each wildcard into one rule for every word count from 1 to 200. Doubled spaces are not normalised: OpenCode asks where `agy` refuses or allows, but neither lets a denied command run.
