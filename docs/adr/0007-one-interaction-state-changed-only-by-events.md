# One Interaction State, Changed Only by Events

All Capsule state is one Swift value, `InteractionState` in `AmapoaniCore`. A pure function, `reduce(state, event)`, returns the next state and a list of effects, such as "start reading". `InteractionStore` on the main thread owns the value and is the only place that changes it. This is how the typed store of [ADR-0001](0001-pure-swift-macos-15-apple-silicon.md) works.

## Context & Rationale
- State used to be split between the Rust core and `app/main.swift`, so the two could disagree.
- Dictation, Reading, typing and Delivery overlap in time. With one ordered list of events, 10,000 random sequences can be tested without audio, windows or waiting.
- What the Capsule is doing is one enum: nothing, a Dictation or a Reading. A Capsule that records and plays at once cannot be written down.

## Considered Options
- **State held by each coordinator or view:** Rejected. It repeats the split we are removing, and overlaps could only be tested in the running app.
- **Separate fields for mode, phase and task:** This was the first draft. Rejected, because it allows combinations that make no sense and needs checks everywhere.

## Consequences
- Views draw a `CapsuleViewState` and send a `CapsuleAction`. They never change state themselves.
- Engines, clipboard and windows are reached only through effects. Their results return as events that carry a task ID, and a result from an old task changes nothing.
- Each piece of dictated speech reaches the store exactly once: segments as they are final, then only the text after the last segment. Nothing is sent twice, so nothing has to be compared with what the user may have edited.
- Time enters through events, so automatic unload is tested without waiting.
- Text positions are UTF-16 offsets, as in AppKit.
- `AmapoaniCore` imports only Foundation.
- A new behaviour needs an event and usually an effect, which is more typing than setting a property.
