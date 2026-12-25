# Picture changes

Old pictures: the T2-4 set before this branch. New pictures: `evidence/T2-4/screenshots/`, regenerated with `./scripts/capsule-screenshots.sh`. 39 PNGs changed; `metrics.txt` and `comparison.md` are byte-identical.

Reasons: **A** text masks and content clipped to the rounded shape and the expanded border drawn above content; **B** progress bar clipped to the rounded bottom corners; **C** divider drawn before the edge marks and dictation stripe; **D** follow-along scrolled to the current paragraph.

| Pictures | Reason |
| --- | --- |
| `message-one-line-light/dark`, `message-two-lines-light/dark`, `message-three-lines-light/dark`, `phase-idle-message-light/dark`, `phase-compact-dictation-failed-light/dark` | C: the divider no longer cuts the red and blue edge marks or the red dictation stripe. |
| `state-compact-playback-light/dark` | B: the 2 px progress track no longer paints over the rounded bottom corners. |
| `state-expanded-dictation-light/dark`, `state-expanded-draft-light/dark`, `state-expanded-draft-empty-light/dark`, `state-expanded-preview-light/dark`, `state-expanded-preview-middle-light/dark`, `phase-expanded-dictation-delivering-light/dark`, `phase-expanded-dictation-failed-light/dark`, `phase-expanded-dictation-finishing-light/dark`, `phase-expanded-follow-along-loading-light/dark` | A: the text masks no longer square off the corners or cover the border. |
| `state-expanded-follow-along-light/dark`, `phase-expanded-selection-notes-light/dark` | A and B. |
| `state-expanded-follow-along-middle-light/dark`, `edge-top-light/dark` | A, B and D: the paragraph under the spoken word now starts at the top instead of an empty line. |
| `overview.png` | Composite sheet containing every changed card above. |

Every other picture in the T2-4 set is unchanged.
