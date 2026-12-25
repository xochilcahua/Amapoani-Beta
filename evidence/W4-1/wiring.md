# W4-1 time-limit wiring

`Sources/AmapoaniFeatures/Dictation/DictationTimeLimit.swift` provides `DictationTimeLimitNotifier`, and `Sources/AHAMPO/TimeLimitSound.swift` provides `SystemDictationTimeLimitSound` (soft built-in `"Tink"` chime at volume `0.25`, copied before setting volume).

How to wire it in the real dictation coordinator / composition:
1. Create one `DictationTimeLimitNotifier(sound: SystemDictationTimeLimitSound())` per dictation task (resetting per recording so each new recording can announce once).
2. When a dictation ends, call `let message = notifier.recordingEnded(ending, captureStopped: true)` only after audio capture has actually stopped (`ending` is `.timeLimit`, `.stop`, `.cancel`, or `.failure`).
3. Calling with `captureStopped: false`, or with `.stop`/`.cancel`/`.failure`, or a second time returns `nil` and plays no sound.
4. When `message` is non-nil (`"Time is up. Your words are kept."`), show it with `.setMessage(message)` while keeping all recognised words in the Draft or delivery path.
