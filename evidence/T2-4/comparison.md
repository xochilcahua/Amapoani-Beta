Prototype reference: `docs/specs/Minimalist-Desktop-Capsule-Prototype.html` (CSS tokens and layout units).

The prototype is HTML/CSS at 1x, so it was not rendered: no browser or web view was launched and no new software was installed. Sizes and colours of both follow instead.

## Colours

| Token | Prototype light | Capsule light | Prototype dark | Capsule dark |
| --- | --- | --- | --- | --- |
| `bg` | `#FFFFFF` | `#FFFFFF` | `#15171B` | `#15171B` |
| `fg` | `#111318` | `#111318` | `#F4F5F7` | `#F4F5F7` |
| `fg-muted` | `#6B7280` | `#6B7280` | `#8E95A2` | `#8E95A2` |
| `border` | `#C8CBD0` | `#C8CBD0` | `#3C3F46` | `#3C3F46` |
| `divider` | `#E5E7EB` | `#E5E7EB` | `#272A30` | `#272A30` |
| `hover` | `#F3F4F6` | `#F3F4F6` | `#22252B` | `#22252B` |
| `active` | `#E5E7EB` | `#E5E7EB` | `#2C3038` | `#2C3038` |
| `red` | `#D93829` | `#D93829` | `#F05246` | `#F05246` |
| `blue` | `#2563EB` | `#2563EB` | `#60A5FA` | `#60A5FA` |
| `blue-track` | `#E5E7EB` | `#E5E7EB` | `#272A30` | `#272A30` |
| `scroll-thumb` | `#D1D5DB` | `#D1D5DB` | `#3F434D` | `#3F434D` |

| Token | Prototype | Capsule light | Capsule dark |
| --- | --- | --- | --- |
| unspoken word opacity | 0.40 | 0.4 | 0.4 |

## Sizes

| State | Specification / prototype | Capsule |
| --- | --- | --- |
| Idle | 116 x 38 | 116x38 |
| Compact Dictation | 210 x 38 | 210x38 |
| Expanded Dictation | 360 wide, auto-grow 64-260 plus 38 bar and 1 divider | 360x103 |
| Compact Playback | 256 x 38 | 256x38 |
| Expanded Follow Along / Draft | 360 wide, text box auto-grows 72-108 with 10 px insets plus 38 bar and 1 divider | 360x111 |

Shared tokens: border 1.0 px, corner radius 6.0 px, compact row height 38.0 px (prototype: border 1 px, radius 6 px, row 36 px plus 2 px border).

See `owner-notes.md` for the visible differences and the questions for the owner.
