import Testing
@testable import AmapoaniSpeech

@Suite("Speech worker environment")
struct SpeechWorkerEnvironmentTests {
    @Test("Only the listed variables reach the worker")
    func filtersToAllowlist() {
        let environment = [
            "HOME": "/Users/tester",
            "PATH": "/usr/bin:/bin",
            "TMPDIR": "/tmp/scratch",
            "LANG": "en_US.UTF-8",
            "DYLD_LIBRARY_PATH": "/somewhere",
            "AMAPOANI_SECRET": "do-not-share",
            "SSH_AUTH_SOCK": "/tmp/agent",
        ]
        let filtered = SpeechWorkerEnvironment.filtered(environment)
        #expect(filtered == [
            "HOME": "/Users/tester",
            "PATH": "/usr/bin:/bin",
            "TMPDIR": "/tmp/scratch",
            "LANG": "en_US.UTF-8",
        ])
        #expect(filtered["DYLD_LIBRARY_PATH"] == nil)
        #expect(filtered["AMAPOANI_SECRET"] == nil)
        #expect(filtered["SSH_AUTH_SOCK"] == nil)
        #expect(Set(SpeechWorkerEnvironment.allowedKeys).isSuperset(of: Set(filtered.keys)))
    }

    @Test("An empty environment stays empty")
    func emptyEnvironment() {
        #expect(SpeechWorkerEnvironment.filtered([:]).isEmpty)
    }
}
