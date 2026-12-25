# Amapoani

A keyboard-first local dictation and read-aloud desktop utility for Apple Silicon Macs. These terms define the domain language used across specifications, code, and tests.

## Language

### Surface & Lifecycle

**Capsule**:
The floating, bottom-anchored window that hosts speech controls, live **Dictation** text, **Follow Along**, and the **Draft**.
_Avoid_: Overlay, popup, widget, modal

**Invocation**:
One request to show the **Capsule**, associated with the external **Selection** and **Destination** observed before the **Capsule** takes focus.
_Avoid_: Trigger, summon event, open call

**Compact mode**:
A single-row **Capsule** state showing only transport controls and timing (Idle, Compact **Dictation**, or Compact **Reading**).
_Avoid_: Mini mode, collapsed bar

**Expanded mode**:
A two-area **Capsule** state that grows upward from its bottom anchor to show either the auto-growing live **Dictation** editor or the fixed-height **Follow Along** / **Draft** area above the control bar.
_Avoid_: Drawer, full view, detail sheet

**Interaction store**:
The single serialized owner of **Capsule** state, **Draft** revisions, **Invocation** and speech-task identity, **Delivery** state, and the **Automatic unload** deadline.
_Avoid_: Session manager, global state, controller

### External Text & Delivery

**Selection**:
Text highlighted in an external application at **Invocation** or **Reading** start. It is distinct from the system clipboard.
_Avoid_: Highlight, clipboard text

**Destination**:
The verified external editable control and insertion position captured when **Dictation** starts. An application or window alone is insufficient identification.
_Avoid_: Target app, active window, cursor

**Delivery**:
An attempt to insert completed **Dictation** into a verified **Destination**. A successful transcription does not by itself establish successful **Delivery**.
_Avoid_: Paste, auto-type, insertion

**Smart auto-insert**:
The **Delivery** rule used when stopping **Dictation**: if **Dictation** started with a verified **Destination**, completed text is delivered there as edited, in **Compact mode** or **Expanded mode**; otherwise (no **Destination**, started at the cursor in the open **Draft**, or unverified/failed **Delivery**), the transcript lands in the **Draft** inside **Expanded mode**.
_Avoid_: Review mode, auto-paste

**Desktop capability**:
What the active external application, OS permissions, and desktop session currently allow for shortcut capture, **Selection** reading, **Destination** inspection, or **Delivery**.
_Avoid_: Permission state, accessibility flag

### Dictation & Reading

**Draft**:
Editable text held inside the **Capsule**'s own text area. It can be typed, pasted, copied, cleared, and spoken aloud.
_Avoid_: Buffer, scratchpad, transcript box

**Dictation**:
Recording spoken audio and transcribing it in its spoken language without translation. In **Expanded mode**, incoming speech segments append while preserving any inline edits the user made earlier in the text.
_Avoid_: Voice typing, speech capture

**Reading**:
Synthesizing and playing spoken audio from an external **Selection** or the **Draft**.
_Avoid_: TTS playback, narration

**Reading snapshot**:
The immutable copy of source text captured when **Reading** starts. Pausing and resuming without edits continues the same **Reading snapshot**; editing the **Draft** while paused and pressing Play captures a fresh **Reading snapshot** from the beginning.
_Avoid_: Playback text, active copy

**Follow Along**:
The **Expanded mode** playback view of the active **Reading snapshot**, showing spoken words at full opacity and unspoken words dimmed. In a **Reading** of the **Draft**, clicking the text pauses and switches inline to editing it. In a **Reading** of a **Selection**, the **Draft** is shown instead, for notes, unless the user switches Follow Along on; timeline seeking is performed on the bottom progress hairline.
_Avoid_: Karaoke view, read-along seek

### Speech Runtime & Models

**Model library**:
The catalog and verifier that discovers, downloads, validates, and resolves local **Asset sets** in a shared model folder without disturbing unrelated models owned by other apps.
_Avoid_: Model manager, weight store

**Asset set**:
The model weights, tokenizer, voice files, and metadata a speech engine requires for a named capability (**Reading** or **Dictation**).
_Avoid_: Checkpoint, bundle, pack

**Model residency**:
Whether an **Asset set** is currently loaded in runtime memory. Installed **Asset sets** occupy disk space independently of **Model residency**.
_Avoid_: Installed state, cached model

**First-time preparation**:
The one-time compilation of an **Asset set** for this Mac's Neural Engine after download, and again after a system update. The capability is unavailable until it ends.
_Avoid_: Warm-up, loading, installation

**Speech worker**:
A disposable child process that owns **Model residency** and inference for one speech capability (**Reading** or **Dictation**), ensuring clean memory reclamation on exit and safe cancellation on hang.
_Avoid_: Inference thread, sidecar daemon

**Automatic unload**:
The policy that terminates idle **Speech workers** and clears the **Draft** and its undo history after the configured interval with the **Capsule** hidden and no speech task active (default: 5 minutes, unloading both **Reading** and **Dictation** workers).
_Avoid_: Garbage collection, idle timeout

**Keep Loaded**:
A user preference that suspends **Automatic unload** (for both engines or per engine) so already-loaded **Speech workers** remain resident while the **Capsule** is hidden.
_Avoid_: Always warm, disable timeout

**Frozen baseline**:
The reviewed acceptance tests, fixtures, expected results, and scoring rules whose approved bytes cannot be weakened during implementation.
_Avoid_: Golden suite, reference tests
