# Brief: <ticket and name>

You are the <implementer | test author>. Work only in this worktree, on branch `t/<ticket>`.

**Goal:** <one sentence>

**Done when:** <copied from the ticket>

**Read first:** `AGENTS.md`, <exact files and sections>. Copy the pattern of `<finished file>`.

**You may change:** <paths>. Nothing else. Other findings go in your report.

**Already decided:** <decision, reason>

**Steps**
1. Write the failing tests and commit them. Check that they fail for the right reason.
2. Implement in small commits.
3. Plant at least <n> faults in your code. Each must fail a test. Undo them.
4. Run the gate: `<commands>`.
5. Save the evidence.

**Rules**
- Never weaken, skip or delete a committed test. If one is wrong, stop and show why.
- If a requirement is impossible or makes the product worse, stop and say so. Don't satisfy it by its letter.
- No push, no merge. Scratch files only in `<ignored folder>`. No secrets, no personal details.
- Commands over two minutes: `python3 scripts/jobs.py run <label> --wake '<command>' -- "<command>"`. Never end your turn with a job that nobody watches.
- Finish with a clean worktree.

**Report, at most 150 words:** commits; a table of criterion, number and test; gate results with the commit; faults planted and caught; deviations and why; what is not verified.
