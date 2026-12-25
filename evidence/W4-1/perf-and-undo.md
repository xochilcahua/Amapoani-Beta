# W4-1 undo timing and canonical proof

Command: `python3 evidence/W4-1/verify_undo.py` (release `-O`, median of 9 runs, 200,000-character Draft).

| Step | Time (ms) | Limit (ms) |
| --- | --- | --- |
| Edit at end | 0.065 | 5.0 |
| Edit at middle | 0.083 | 5.0 |
| Dictation segment | 0.069 | 5.0 |
| Undo during dictation | 0.010 | 5.0 |
| Redo during dictation | 0.021 | 5.0 |
| Finish dictation | 0.001 | 5.0 |
| Undo after dictation | 0.019 | 5.0 |
| Redo after dictation | 0.040 | 5.0 |

## `OwnerUndoTests.thousandRandomInterleavingsMatchTheUndoLogModel`

The test file was left unchanged (read-only rule). In `tests/AmapoaniCoreTests/OwnerUndoTests.swift`, `change(from:to:)` compares `Array(old)` and `Array(new)` with Swift `Character ==`, which treats combining `e\u{0301}` (2 UTF-16 units) and precomposed `é` (1 UTF-16 unit) as equal, and computes `location` from `new`:

- `old`: `U+0062 U+0065 U+0301 U+0074 U+0061` (UTF-16 length 5)
- `new`: `U+0062 U+00E9 U+0074 U+0061 U+0058` (UTF-16 length 5)
- Model after undo: `U+0062 U+00E9 U+0074 U+0061` (UTF-16 length 4, kept `é`)
- Reducer after undo: `U+0062 U+0065 U+0301 U+0074 U+0061` (UTF-16 length 5, restored exact `e\u{0301}`)

Because the test then passes `points[start]` computed from `model.text` (`5`) to `store.apply(.pasteAtCursor(" "))`, the two strings diverge on sequence 0.
