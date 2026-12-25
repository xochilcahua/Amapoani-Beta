import AppKit
import Darwin
import Foundation
import AmapoaniFeatures

if CommandLine.arguments.contains("--self-test") {
    let args = Array(CommandLine.arguments.dropFirst())
    let waitForSIGTERM = args.contains("--wait-sigterm")
    var modelFolders: [URL] = []
    var audioFile: URL?
    var soakMinutes: Double?
    var index = 0
    while index < args.count {
        let arg = args[index]
        if arg == "--models", index + 1 < args.count {
            modelFolders.append(URL(fileURLWithPath: args[index + 1], isDirectory: true))
            index += 2
            continue
        }
        if arg == "--audio", index + 1 < args.count {
            audioFile = URL(fileURLWithPath: args[index + 1])
            index += 2
            continue
        }
        if arg == "--soak", index + 1 < args.count {
            soakMinutes = Double(args[index + 1])
            index += 2
            continue
        }
        index += 1
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let delegate = MainActor.assumeIsolated {
        SelfTestAppDelegate(
            waitForSIGTERM: waitForSIGTERM,
            modelFolders: modelFolders,
            audioFile: audioFile,
            soakMinutes: soakMinutes
        )
    }
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
    exit(waitForSIGTERM ? EXIT_SUCCESS : EXIT_FAILURE)
}

let handoff = LaunchHandoff(backend: SystemLaunchHandoffBackend())
switch handoff.claim() {
case .primary:
    break
case .forwarded:
    exit(EXIT_SUCCESS)
case .unavailable:
    fputs("Amapoani could not connect to its running session.\n", stderr)
    exit(EXIT_FAILURE)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
handoff.showCapsule = {
    Task { @MainActor in
        (NSApp.delegate as? AppDelegate)?.shell?.handleReopen()
    }
}
withExtendedLifetime(handoff) {
    app.run()
}
