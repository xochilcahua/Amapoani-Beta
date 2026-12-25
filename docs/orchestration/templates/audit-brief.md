# Blind audit: <batch>

You did not write this and know nothing about how it was made. Find what the tests miss. Change, commit, push and publish nothing. Build only in `<scratch folder>` and delete it afterwards.

**Parts:** <ticket, branch, commit, diff command, for each part>

**Goals and "Done when" lines:** <links or copies>

**Rules:** <AGENTS.md, decisions>. Judge in this order: <the project's priorities>.

**The gate already passed:** <results>. Spot-check it, don't repeat it.

**Check**
1. Does a test prove each "Done when" line? Was any test weakened or lost?
2. Wrong results: extreme, random, changing and concurrent input; reuse after reset; invalid data.
3. Worse than before or than the reference, in any measure?
4. Scope, recorded decisions, naming, duplicated code, licences, secrets.
5. Does the evidence match what you reproduce?

**Blocking:** a wrong result, missed criterion, weakened test, licence or security problem, or broken build. Everything else is advice.

**Report, at most 400 words:** PASS or FAIL per part; blocking points with file:line, reproduction and smallest fix; a results table; advice; what you did not check.
