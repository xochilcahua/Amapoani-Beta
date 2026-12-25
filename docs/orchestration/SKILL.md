---
name: orchestrated-delivery
description: Deliver a large software project with one orchestrator and many cheap worker agents. Use when work must be split into tickets and waves, routed to models by difficulty, proved by tests and evidence, checked on several machines, and audited blind, while keeping token use low.
---

# Orchestrated delivery

One strong model plans and judges. Cheap or free models do most of the work. Scripts prove the results and wait for slow things, so nobody pays tokens for waiting or for trust.

The workflow fits any agent (Claude Code, Codex, Antigravity, OpenCode or another) and any project with checkable results. Where your tool lacks a feature named here, use the fallback given.

## 1. The rules in short

1. The **orchestrator** plans, writes briefs, reads proof, decides and merges. It writes no production code or tests.
2. Every ticket says, in measurable terms, what "done" is **before** work starts.
3. Difficulty picks the model. Start with the cheapest one that can do the job, and escalate on evidence.
4. A worker's report is a claim. Exit codes, tests and measurements are proof.
5. Anything a script can check is never a question for a model.
6. The author of a change never audits it. Auditors get the goal and the change, not the author's report.
7. Wait with scripts, never by asking again and again.
8. Do reversible things without asking. Never do irreversible things without the human's yes.
9. Only the gate plus an audit PASS merges a ticket.

## 2. Set up a project

Do this once. Keep each file short, because every agent reads them.

| File | Holds |
|---|---|
| `AGENTS.md` | What the project is, its ordered priorities, layout, code style, exact build and test commands, and a link to this workflow |
| `CONTEXT.md` | Glossary: one name per concept |
| `docs/adr/` | One short record per decision that is hard to reverse |
| `docs/agents/roster.md` | Available models, their limits and what each has proved good at (`templates/roster.md`) |
| `docs/handoff/` | Where the project stands, written at the end of each long session |
| `evidence/<ticket>/` | Committed proof: measurements, images, logs |

Then:

1. Ask the human for the **priority order** when goals conflict, for example: it works, then quality, then scaling, then cost. Every ticket and audit judges in that order.
2. Ask which models, subscriptions, free quotas and machines may be used, and which may see the code. Never put secrets in a worktree.
3. Build the **evidence toolkit first**: a test runner, a headless way to run the product, a script that measures its output, and a screenshot tool if it has a UI. Later tickets depend on it.
4. Get one trivial change through the whole pipeline before you start real work.

## 3. Roles

| Role | Model | Does | Never |
|---|---|---|---|
| Orchestrator | Strong | Plans, splits, briefs, reads proof, merges | Writes code or tests; reads whole transcripts |
| Worker | By difficulty | One brief, in its own worktree: tests first, then code, gate and evidence | Pushes, merges, widens scope, weakens a committed test |
| Test author | Worker other than the implementer; for core or risky tickets | Writes and freezes the failing tests | Writes the implementation |
| Auditor | Strong and fresh | Looks for what the tests miss | Fixes code |
| Human | – | Approves the breakdown and one-way doors; settles taste | Has to watch over the agents |

If your tool has no sub-agents, start separate headless sessions or play one role per fresh session. A fresh context is what makes an audit blind.

## 4. From idea to waves

1. **Orient:** read the setup files and the newest handoff.
2. **Research** unknowns first, with sources, so that tickets don't contain guesses.
3. **Spec:** one page with scope, non-goals and the checks that mean "finished".
4. **Tickets:** thin vertical slices, each testable alone (`templates/ticket.md`).
5. **Waves:** tickets in one wave don't block each other and don't edit the same files. Foundations and shared interfaces come first.
6. **Checkpoint:** show the human the breakdown once. After approval, run without asking except as section 10 says.

**Ticket size.** One worker session, one clear goal. Group small similar items in one ticket, because each session pays for its context again. Split a ticket when it has independent parts, or when it fails its gate twice.

**"Done when" lines** must be decidable by someone who doesn't trust you:

| Weak | Strong |
|---|---|
| Works well | `<test command>` passes, including 6 named new cases |
| Fast | p95 under 50 ms at 1,000 rows, median of 9 runs |
| Looks right | Screenshot differs from the reference by less than 1 % of pixels |
| Handles errors | Empty, huge, malformed and duplicate input each give the documented error; 10,000 random inputs never crash |

Check a limit against its extremes before you send it. A wrong number in a brief is followed faithfully, and one bad limit can make the product worse while every test passes.

## 5. Difficulty and models

| Level | Meaning | Goes to |
|---|---|---|
| 1 | Mechanical: renames, lists, documents | Free model |
| 2 | Standard, one subsystem, a pattern exists to copy | Free model while its quota lasts, else the cheap default |
| 3 | Standard, two subsystems, or needs careful tests | Cheap default |
| 4 | Cross-cutting, performance-sensitive, subtle | Cheap default in small steps, after the orchestrator has fixed the interfaces |
| 5 | Novel or research-like | Slow strong free model if nothing waits for it; else a strong paid model |

Two more questions decide the route:

- **Does anything wait for it?** Isolated hard work suits a strong but slow or unreliable free model, for example overnight. Never put a blocking ticket there.
- **When do quotas reset?** Give free models one or two tickets right after the reset. When one runs out, move the *same session* to the paid version of the *same* model, so its context isn't paid for twice. Don't switch other models without the human's rule for it.

**Escalation**

1. The gate fails twice: split the ticket or change the model.
2. An audit fails: only the failed part goes back, to the session that knows the code.
3. Three failed audits: a strong model takes over. It gets every audit's findings and may redesign the part.
4. Its work fails two audits as well: stop and ask the human.

Keep unblocked work running on cheap models while a hard ticket is being escalated. Record in the roster what each model did well or badly, and route by that record.

## 6. The brief

A worker knows only what the brief says (`templates/brief.md`). Include:

- the goal and the "Done when" lines, copied from the ticket
- the exact files to read, the files it may change, and a finished file to copy the pattern from
- design decisions already made, with the reason
- the gate commands
- commit rules, no push, scratch files in one ignored folder
- a word limit for the report, and what it must contain, including what was **not** verified

Point to rules instead of repeating them. Freeze the scope once work starts: later wishes become new tickets.

**Worktrees.** One worker, one branch, one worktree: `git worktree add -b t/<ticket> .worktrees/<ticket> main`. Two writers never share one. After the merge, check for unsaved files and remove it, because build folders fill disks.

## 7. Proof

Tests come first: commit them failing, check that they fail for the right reason, then implement. If a committed test is wrong, the worker reports it and doesn't edit it quietly.

**The gate** runs before any audit. All of it must pass on the exact commit that will merge:

| Check | Catches |
|---|---|
| Full test suite, from a clean build | Broken behaviour |
| The ticket's own check script | A missed "Done when" line |
| Sanitizers, type checker, linter | Hidden memory, type and undefined-behaviour faults |
| Fault injection: plant small faults and see whether a test fails (mutmut, Stryker, cargo-mutants, PIT, Mull, or by hand) | Tests that prove nothing |
| Test history: did tests come first, was one weakened later? | Tests bent to fit the code |
| Random and extreme input | Cases nobody thought of |
| Comparison with the old version, theory or a reference | Quiet regressions |
| A second machine or operating system | "Works on my machine" |

**Three places to run it,** from cheap to costly:

1. **The development machine:** every change.
2. **A second computer over SSH**, with another OS or CPU: every branch before its merge (`scripts/remote-check.sh`). It costs nothing per run and replaces hosted CI when that is blocked or out of minutes.
3. **Hosted CI** (such as GitHub Actions): the branch before merge, and platforms you don't own. Run costly platforms by hand. Watch the minutes, and pin actions to commits.

If you use the second computer in place of hosted CI, write that down as a rule. Never skip the check.

**Measurements.** State machine, settings and number of runs. Compare alternating runs and use the median. Repeat a failed timing test alone before you believe it. Never relax a limit just to make a test pass.

**Evidence** goes in `evidence/<ticket>/`: numbers in a small table, plus a picture or sample a human can judge. Make it reproducible from a committed script.

## 8. The audit

Audits are the most expensive step, so protect them:

- **Gate first.** Never spend an audit on what a script would have found.
- **Batch.** One auditor for several finished tickets that share code, not one per ticket or per round.
- **Give results, not repetition.** The auditor gets the gate's output and spot-checks it.
- **Keep it blind.** Give the goal, the rules and the diff. Leave out the author's reasoning and your opinion.
- **Bound it.** Say what counts as blocking: a wrong result, a missed criterion, a weakened test, a licence or security problem, a broken build. The rest is advice for later.
- **Short report:** PASS or FAIL per part, file and line, a reproduction, the smallest fix, and what was not checked.

Use `templates/audit-brief.md`. A recheck covers only the changes since the last verdict and what they touch. When an audit finds a kind of fault that a script could find, add that script to the gate.

## 9. Waiting without spending tokens

Every wake-up makes a model read its whole conversation again. Asking "is it done?" twenty times can cost more than the work.

**`scripts/jobs.py`** runs any command detached from the agent, records its exit code and log, and can wake an agent at the end:

```bash
python3 scripts/jobs.py run tests -- "make test"
python3 scripts/jobs.py run w1 -- "<headless agent command> < brief.md"
python3 scripts/jobs.py wait tests w1
python3 scripts/jobs.py run bench --wake '<command that messages the agent>' -- "make bench"
```

Choose the first of these that your tool supports:

1. **It wakes you when a background command ends** (Claude Code does): run `jobs.py wait ...` as a background command and end your turn.
2. **It accepts messages from outside** (OpenCode's service does): pass `--wake`. The command gets the result in `$JOB_MESSAGE`.
3. **Neither:** run `jobs.py wait ...` in the foreground with the longest time limit allowed. A blocked command uses no tokens. If the limit is short, end the turn and let the human or a scheduler continue you.

Use **one** wait for a whole group of workers. For OpenCode sessions, `scripts/oc-task wait-idle <names>` returns when all have been idle for some minutes and have no job running.

Workers follow the same rule: anything over two minutes goes through `jobs.py`. A worker that ends its turn with an unwatched job running has simply stopped.

**A stopped worker is not a finished one.** Sessions stop silently on quotas, time-outs and overload. Compare the report with the git log and status, and check that the report isn't the previous round's. If work is missing, tell the same session exactly what is left.

## 10. Asking the human

**Two-way door:** git or a small edit restores the old state, and nobody outside relied on it. Do it and report it.

**One-way door:** it can't be undone, or others may already have relied on it. Examples: publishing, releasing, sending messages, spending money, deleting the only copy, rewriting pushed history, public formats and ids, licences, weaker security. If in doubt, treat it as one-way. Before taking one:

1. Rehearse it on a copy.
2. Get PASS from two blind auditors who don't see each other's verdicts.
3. Get the human's yes to that one action. It doesn't carry over to the next.

Otherwise stop for the human only for the breakdown approval, a conflict with a recorded decision, or step 4 of the escalation.

Write to the human in plain language, once per wave or when something needs them: what works now, what failed, what it means for them, and the one decision needed. Say what isn't verified. Files you didn't create belong to someone: look, and ask before you remove or restore them.

## 11. Token budget

Biggest costs first, with the usual cure:

| Cost | Cure |
|---|---|
| Strong sub-agents. In the project this came from, one deep audit used 220,000 to 310,000 tokens | One at a time, only after the gate, in batches |
| Many wake-ups in a long conversation | One combined wait; compact or hand off between waves |
| Repeated rounds because the brief was wrong | Check numbers and extremes before sending |
| Long command output | Print only failures and totals: `\| tail`, `\| cut -c1-200`; keep the full log in a file |
| Starting fresh sessions for known code | Continue the session that knows it |
| Reading files to check a worker | Read the diff summary and exit codes, then only the code in doubt |

Report what each wave cost. When a usage limit is near, stop starting strong agents, let cheap workers finish, and write the handoff.

## 12. The loop for each wave

```text
1  pick unblocked tickets, set level and model, write briefs
2  create a worktree per ticket, start the workers, start ONE wait, end the turn
3  woken: read report, git status, exit codes, diff summary
4  gate incomplete or red  -> back to the same session with the exact gap
5  all green               -> gate on the second machine, on the exact commit
6  one blind audit for the batch
7  FAIL -> only that part goes back (escalation, section 5)
   PASS -> bring the branch up to date with main; if that changed it, repeat 5; merge; close with evidence
8  remove worktrees, update the roster, tell the human, record the cost
9  next wave
```

## 13. Mistakes this workflow has already paid for

- **All tests green, still wrong.** Audits found real faults behind full green suites, mostly in moving or extreme conditions. Test changes over time, not only steady states.
- **Obeying a bad limit.** A "never above X" rule that included absurd settings led a worker to make a feature quieter instead of louder. Say what the limit is for.
- **A checker that checks only what exists.** A licence checker passed files whose notice had been deleted. Test every checker by planting the fault it should catch.
- **A rewritten test that lost cases.** When a test is replaced, run the old one against the same planted faults.
- **Fixes that cause new faults.** Compare each fix with the last good version on all measures, not only the reported one.
- **Cheap workers left idle** while the orchestrator waited for a decision. Always keep some unblocked work ready.
